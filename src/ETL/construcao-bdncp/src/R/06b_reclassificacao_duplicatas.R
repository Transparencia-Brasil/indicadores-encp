# ============================================================
# 06b_reclassificacao_duplicatas.R
# Recalcula ObsMGI e OutMGI sobre bdncp_tratado.parquet com
# critérios de desempate estendidos para id_compra_item.
#
# ORDER BY da janela ROW_NUMBER (após o PARTITION BY):
#   1. r_data_atualizacao       DESC NULLS LAST
#   2. r_data_inclusao          DESC NULLS LAST
#   3. i_data_atualizacao       DESC NULLS LAST
#   4. i_data_inclusao          DESC NULLS LAST
#   5. c_valor_total_homologado DESC NULLS LAST
#   6. n_nao_nulos              DESC
#      contado em colunas c_, i_ e r_ — f_ excluídas pois
#      NULL em fornecedores indica ausência de match, não dado
#      incompleto.
#
# ObsMGI e OutMGI são os únicos campos alterados.
#
# Entrada: dados/bdncp_tratado.parquet
# Saída:   dados/bdncp_tratado.parquet (sobrescreve)
#          src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_duplicatas_v2.xlsx
# ============================================================

library(DBI)
library(duckdb)
library(fs)
library(glue)
library(here)
library(openxlsx)

dir_dados <- here("dados")
dir_diag  <- here("src", "ETL", "construcao-bdncp", "outputs", "diagnosticos")
dir_create(dir_diag)

pqt_trat_path <- path(dir_dados, "bdncp_tratado.parquet")
pqt_tmp_path  <- path(dir_dados, "bdncp_tmp2.parquet")

pqt_trat_sql <- normalizePath(pqt_trat_path, winslash = "/",
                               mustWork = FALSE)
pqt_tmp_sql  <- normalizePath(pqt_tmp_path,  winslash = "/",
                               mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue(
    "Arquivo não encontrado: {pqt_trat_path}\n",
    "Rode o script 06_tratamento_bdncp.R primeiro."
  ))
}

con <- dbConnect(duckdb::duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

tmp_dir <- normalizePath(dir_dados, winslash = "/")
dbExecute(con, "SET threads = 2")
dbExecute(con, "SET memory_limit = '10GB'")
dbExecute(con, "SET preserve_insertion_order = false")
dbExecute(con, glue("SET temp_directory = '{tmp_dir}'"))

# ================================================================
# FASE 1: Schema e expressão dinâmica de não-nulos
# ================================================================
sep <- strrep("=", 60)
cat(glue("\n{sep}\nFASE 1: Schema e expressão de não-nulos\n{sep}\n\n"))

schema <- dbGetQuery(con, glue(
  "DESCRIBE SELECT * FROM read_parquet('{pqt_trat_sql}')"
))
todas_colunas <- schema$column_name

if (!all(c("ObsMGI", "OutMGI") %in% todas_colunas)) {
  stop(paste(
    "ObsMGI ou OutMGI não encontrados em bdncp_tratado.parquet.",
    "Rode o script 06 primeiro."
  ))
}

# Conta nulos apenas em c_, i_ e r_ — colunas f_ (fornecedores)
# são NULL para itens sem match de CNPJ, não indicam dado
# incompleto.
colunas_dado <- todas_colunas[grepl("^(c_|i_|r_)", todas_colunas)]

cat(glue("  Colunas totais: {length(todas_colunas)}\n"))
cat(glue(
  "  Colunas p/ contagem de nulos:",
  " {length(colunas_dado)} (c_, i_, r_)\n\n"
))

# Expressão SQL gerada dinamicamente — robusta a mudanças de schema.
not_null_terms <- paste0(
  "(CASE WHEN ", colunas_dado, " IS NOT NULL THEN 1 ELSE 0 END)"
)
not_null_expr <- paste(not_null_terms,
                       collapse = " +\n               ")

# ================================================================
# FASE 2: Distribuição ANTES (para comparação no diagnóstico)
# ================================================================
cat(glue(
  "\n{sep}\n",
  "FASE 2: Distribuição anterior (antes do recálculo)\n",
  "{sep}\n\n"
))

n_total <- dbGetQuery(con, glue(
  "SELECT COUNT(*) AS n FROM read_parquet('{pqt_trat_sql}')"
))$n
cat(glue("  Total de registros: {format(n_total, big.mark = '.')}\n"))

sql_dist <- paste0(
  "SELECT CASE",
  "    WHEN ObsMGI = '' THEN 'unico'",
  "    WHEN ObsMGI LIKE '[DUPLICATA_MANTIDA]%' THEN 'mantida'",
  "    WHEN ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%' THEN 'excluida'",
  "    ELSE 'outro' END AS categoria,",
  "  COUNT(*) AS n FROM read_parquet('{arq}')",
  "  GROUP BY 1 ORDER BY 1"
)

antes_dist <- dbGetQuery(con,
  glue(sql_dist, arq = pqt_trat_sql))

cat("  Distribuição ObsMGI (antes):\n")
for (i in seq_len(nrow(antes_dist))) {
  n_fmt <- format(antes_dist$n[i], big.mark = ".")
  cat(glue("    {antes_dist$categoria[i]}: {n_fmt}\n"))
}

antes_outmgi <- dbGetQuery(con, glue(
  "SELECT OutMGI, COUNT(*) AS n",
  " FROM read_parquet('{pqt_trat_sql}')",
  " GROUP BY OutMGI ORDER BY OutMGI"
))
cat("\n  Distribuição OutMGI (antes):\n")
for (i in seq_len(nrow(antes_outmgi))) {
  pct   <- round(100 * antes_outmgi$n[i] / n_total, 2)
  n_fmt <- format(antes_outmgi$n[i], big.mark = ".")
  cat(glue("    OutMGI={antes_outmgi$OutMGI[i]}: {n_fmt} ({pct}%)\n"))
}

# ================================================================
# FASE 3: Recalcular ObsMGI com ORDER BY estendido → tmp2
# ================================================================
cat(glue("\n{sep}\nFASE 3: Recalculando ObsMGI\n{sep}\n\n"))
cat("[1/1] ROW_NUMBER estendido → bdncp_tmp2.parquet...\n")

dbExecute(con, glue("
  COPY (
    SELECT * EXCLUDE (n_dup, rn_dup),
      CASE
        WHEN n_dup = 1
          THEN ''
        WHEN rn_dup = 1
          THEN '[DUPLICATA_MANTIDA] id_compra_item='
               || CAST(i_id_compra_item AS VARCHAR)
               || '; id_compra=' || CAST(i_id_compra AS VARCHAR)
        ELSE
          '[DUPLICATA_EXCLUIDA] id_compra_item='
          || CAST(i_id_compra_item AS VARCHAR)
          || '; id_compra=' || CAST(i_id_compra AS VARCHAR)
      END AS ObsMGI
    FROM (
      SELECT * EXCLUDE (ObsMGI, OutMGI),
        COUNT(*) OVER (PARTITION BY i_id_compra_item) AS n_dup,
        ROW_NUMBER() OVER (
          PARTITION BY i_id_compra_item
          ORDER BY
            r_data_atualizacao       DESC NULLS LAST,
            r_data_inclusao          DESC NULLS LAST,
            i_data_atualizacao       DESC NULLS LAST,
            i_data_inclusao          DESC NULLS LAST,
            c_valor_total_homologado DESC NULLS LAST,
            ({not_null_expr}) DESC
        ) AS rn_dup
      FROM read_parquet('{pqt_trat_sql}')
    )
  ) TO '{pqt_tmp_sql}' (FORMAT 'parquet', COMPRESSION 'zstd')
"))

depois_obmgi <- dbGetQuery(con,
  glue(sql_dist, arq = pqt_tmp_sql))

cat("\n  Distribuição ObsMGI (depois):\n")
for (i in seq_len(nrow(depois_obmgi))) {
  n_fmt <- format(depois_obmgi$n[i], big.mark = ".")
  cat(glue("    {depois_obmgi$categoria[i]}: {n_fmt}\n"))
}
cat("\n")

# ================================================================
# FASE 4: Recalcular OutMGI → bdncp_tratado.parquet (sobrescreve)
# ================================================================
cat(glue(
  "\n{sep}\n",
  "FASE 4: Recalculando OutMGI\n",
  "{sep}\n\n"
))
cat("[1/1] Adicionando OutMGI → bdncp_tratado.parquet...\n")

dbExecute(con, glue("
  COPY (
    SELECT *,
      CASE
        WHEN c_contratacao_excluida IS DISTINCT FROM FALSE       THEN 1
        WHEN c_situacao_compra_nome IS DISTINCT FROM
             'Divulgada no PNCP'                                 THEN 1
        WHEN c_valor_total_homologado > 8000000000               THEN 1
        WHEN r_situacao_compra_item_resultado_id IS DISTINCT
             FROM 1                                              THEN 1
        WHEN i_situacao_compra_item IS DISTINCT FROM 2           THEN 1
        WHEN ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%'                 THEN 1
        WHEN c_obs_versao_cont = '[VERSAO_EXCLUIDA_CONT]'        THEN 1
        ELSE 0
      END AS OutMGI
    FROM read_parquet('{pqt_tmp_sql}')
  ) TO '{pqt_trat_sql}' (FORMAT 'parquet', COMPRESSION 'zstd')
"))

if (file_exists(pqt_tmp_path)) file_delete(pqt_tmp_path)

depois_outmgi <- dbGetQuery(con, glue(
  "SELECT OutMGI, COUNT(*) AS n",
  " FROM read_parquet('{pqt_trat_sql}')",
  " GROUP BY OutMGI ORDER BY OutMGI"
))

cat("\n  Distribuição OutMGI (depois):\n")
for (i in seq_len(nrow(depois_outmgi))) {
  pct   <- round(100 * depois_outmgi$n[i] / n_total, 2)
  n_fmt <- format(depois_outmgi$n[i], big.mark = ".")
  cat(glue("    OutMGI={depois_outmgi$OutMGI[i]}: {n_fmt} ({pct}%)\n"))
}

# ================================================================
# FASE 5: Diagnóstico Excel
# ================================================================
cat(glue("\n{sep}\nFASE 5: Diagnóstico\n{sep}\n\n"))

comparacao <- merge(
  antes_dist, depois_obmgi,
  by = "categoria", suffixes = c("_antes", "_depois"),
  all = TRUE
)
comparacao[is.na(comparacao)] <- 0L
comparacao$diferenca <- comparacao$n_depois - comparacao$n_antes

dupes_item_df <- dbGetQuery(con, glue("
  SELECT i_id_compra_item,
         COUNT(*) AS n_registros,
         MAX(r_data_atualizacao) AS r_data_atualizacao_max,
         MAX(c_valor_total_homologado) AS c_valor_homologado_max
  FROM   read_parquet('{pqt_trat_sql}')
  GROUP  BY i_id_compra_item
  HAVING COUNT(*) > 1
"))

get_n <- function(df, col, val) {
  df[[col]][df[[names(df)[1]]] == val]
}

resumo <- data.frame(
  metrica = c(
    "total_registros",
    "id_compra_item_com_duplicata",
    "registros_em_grupos_duplicados",
    "ObsMGI_unico_antes",     "ObsMGI_unico_depois",
    "ObsMGI_mantida_antes",   "ObsMGI_mantida_depois",
    "ObsMGI_excluida_antes",  "ObsMGI_excluida_depois",
    "OutMGI_0_antes",         "OutMGI_0_depois",
    "OutMGI_1_antes",         "OutMGI_1_depois"
  ),
  valor = c(
    n_total,
    nrow(dupes_item_df),
    if (nrow(dupes_item_df) > 0) sum(dupes_item_df$n_registros) else 0L,
    antes_dist$n[antes_dist$categoria == "unico"],
    depois_obmgi$n[depois_obmgi$categoria == "unico"],
    antes_dist$n[antes_dist$categoria == "mantida"],
    depois_obmgi$n[depois_obmgi$categoria == "mantida"],
    antes_dist$n[antes_dist$categoria == "excluida"],
    depois_obmgi$n[depois_obmgi$categoria == "excluida"],
    antes_outmgi$n[antes_outmgi$OutMGI == 0],
    depois_outmgi$n[depois_outmgi$OutMGI == 0],
    antes_outmgi$n[antes_outmgi$OutMGI == 1],
    depois_outmgi$n[depois_outmgi$OutMGI == 1]
  ),
  stringsAsFactors = FALSE
)

criterios_df <- data.frame(
  ordem = 1:6,
  criterio = c(
    "r_data_atualizacao DESC NULLS LAST",
    "r_data_inclusao DESC NULLS LAST",
    "i_data_atualizacao DESC NULLS LAST",
    "i_data_inclusao DESC NULLS LAST",
    "c_valor_total_homologado DESC NULLS LAST",
    paste0(
      "n_nao_nulos DESC (",
      length(colunas_dado),
      " colunas c_/i_/r_, excl. f_ e colunas computadas)"
    )
  ),
  stringsAsFactors = FALSE
)

arq_diag <- path(dir_diag, "diagnostico_duplicatas_v2.xlsx")

tryCatch({
  wb <- createWorkbook()

  addWorksheet(wb, "01_resumo")
  writeData(wb, "01_resumo", resumo)

  addWorksheet(wb, "02_comparacao_obmgi")
  writeData(wb, "02_comparacao_obmgi", comparacao)

  addWorksheet(wb, "03_duplicatas_item")
  writeData(wb, "03_duplicatas_item",
    if (nrow(dupes_item_df) > 0) dupes_item_df
    else data.frame(mensagem = "Nenhuma duplicata em id_compra_item")
  )

  addWorksheet(wb, "04_criterios_desempate")
  writeData(wb, "04_criterios_desempate", criterios_df)

  saveWorkbook(wb, arq_diag, overwrite = TRUE)
  cat(glue("[ok] Diagnóstico salvo: {arq_diag}\n"))
}, error = function(e) {
  cat(glue("[aviso] erro ao salvar: {conditionMessage(e)}\n"))
})

n0_ant <- antes_outmgi$n[antes_outmgi$OutMGI == 0]
n1_ant <- antes_outmgi$n[antes_outmgi$OutMGI == 1]
n0_dep <- depois_outmgi$n[depois_outmgi$OutMGI == 0]
n1_dep <- depois_outmgi$n[depois_outmgi$OutMGI == 1]

cat("\n==== RESUMO ====\n")
cat(glue("Entrada/Saída: {pqt_trat_path}\n"))
cat(glue("Registros totais: {format(n_total, big.mark = '.')}\n"))
cat(glue(
  "id_compra_item com duplicata:",
  " {format(nrow(dupes_item_df), big.mark = '.')}\n"
))
cat(glue("OutMGI=0 (antes → depois): {n0_ant} → {n0_dep}\n"))
cat(glue("OutMGI=1 (antes → depois): {n1_ant} → {n1_dep}\n"))
cat(glue(
  "\n[fim] Script 06b concluído.",
  " Rode 07_tabulacoes.R para regenerar as tabulações.\n"
))
