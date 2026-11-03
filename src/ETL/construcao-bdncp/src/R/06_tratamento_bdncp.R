# ============================================================
# 06_tratamento_bdncp.R
# Aplica os tratamentos de qualidade sobre o dataset unificado
# gerado pelo script 05 (bdncp_raw.parquet).
#
# BLOCO 3 — Verificação de duplicatas e coluna ObsMGI
#   Verifica id_compra_item (nível item). Duplicatas em id_compra
#   (nível contratação) são marcadas no script 05 via obs_versao_cont;
#   nenhuma linha é removida em nenhum dos dois blocos.
#
#   Check 1 — id_compra_item (nível item):
#     Detecta id_compra_item que aparecem > 1 vez na base unificada.
#     Critério de desempate: r_data_atualizacao > r_data_inclusao >
#       i_data_atualizacao > i_data_inclusao (todos DESC NULLS LAST).
#     ObsMGI baseado nesta chave (grain da base):
#       ''                          — sem duplicata
#       '[DUPLICATA_MANTIDA] ...'   — versão mais recente do grupo
#       '[DUPLICATA_EXCLUIDA] ...'  — versão mais antiga do grupo
#     id_compra incluído na mensagem do ObsMGI para rastreabilidade.
#
# BLOCO 4 — Campo OutMGI
#   Aplica critérios unificados (colunas de contratações,
#   resultados e ObsMGI estão todos na mesma tabela):
#     i)   c_contratacao_excluida IS DISTINCT FROM FALSE
#     ii)  c_situacao_compra_nome IS DISTINCT FROM 'Divulgada no PNCP'
#     iii) c_valor_total_homologado > 8.000.000.000
#     iv)  r_situacao_compra_item_resultado_id IS DISTINCT FROM 1
#           (exclui Cancelado id=2 E resultados NULL)
#     v)   i_situacao_compra_item IS DISTINCT FROM 2
#     vi)  ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%'
#     vii) c_obs_versao_cont = '[VERSAO_EXCLUIDA_CONT]'
#
# Entrada: dados/bdncp_raw.parquet
# Saída:   dados/bdncp_tratado.parquet
#          src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_duplicatas.xlsx
# ============================================================

library(DBI)
library(duckdb)
library(fs)
library(glue)
library(here)
library(openxlsx)

# ---- Configuração de caminhos ----
dir_dados <- here("dados")
dir_diag  <- here("src", "ETL", "construcao-bdncp", "outputs", "diagnosticos")
dir_create(dir_diag)

pqt_raw_path  <- path(dir_dados, "bdncp_raw.parquet")
pqt_tmp_path  <- path(dir_dados, "bdncp_tmp.parquet")
pqt_trat_path <- path(dir_dados, "bdncp_tratado.parquet")

pqt_raw_sql  <- normalizePath(pqt_raw_path,  winslash = "/", mustWork = FALSE)
pqt_tmp_sql  <- normalizePath(pqt_tmp_path,  winslash = "/", mustWork = FALSE)
pqt_trat_sql <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_raw_path)) {
  stop(glue("Arquivo não encontrado: {pqt_raw_path}\nRode o script 05_construir_bdncp.R primeiro."))
}

con <- dbConnect(duckdb::duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, "SET threads = 2")
dbExecute(con, "SET memory_limit = '10GB'")
dbExecute(con, "SET preserve_insertion_order = false")
dbExecute(con, glue("SET temp_directory = '{normalizePath(dir_dados, winslash='/')}'"))

# ================================================================
# BLOCO 3 — Verificação de duplicatas e coluna ObsMGI
# ================================================================
sep <- strrep("=", 60)
cat(glue("\n{sep}\nBLOCO 3: Verificação de duplicatas (base unificada)\n{sep}\n\n"))

cat("[1/3] Contando registros totais...\n")

n_total <- dbGetQuery(con, glue(
  "SELECT COUNT(*) AS n FROM read_parquet('{pqt_raw_sql}')"
))$n

cat(glue("  Total de registros: {format(n_total, big.mark = '.')}\n\n"))

# ---- Check 1: duplicatas em id_compra_item (nível item) ----
# Alinhado ao Bloco 3 do script R/04_tratamento_parquet.R (família itens)
# e ao protocolo (seção 3): o grain da base é id_compra_item.
cat("[2/3] Detectando duplicatas em id_compra_item (nível item)...\n")

dupes_item_df <- dbGetQuery(con, glue("
  SELECT i_id_compra_item,
         COUNT(*)                AS n_registros,
         MAX(i_data_atualizacao) AS data_mais_recente
  FROM   read_parquet('{pqt_raw_sql}')
  GROUP  BY i_id_compra_item
  HAVING COUNT(*) > 1
"))

n_ids_item_dup  <- nrow(dupes_item_df)
n_regs_item_dup <- if (n_ids_item_dup > 0) sum(dupes_item_df$n_registros) else 0L

cat(glue(
  "  id_compra_item duplicados:          {format(n_ids_item_dup,  big.mark = '.')}\n",
  "  Registros em grupos dup. (item):    {format(n_regs_item_dup, big.mark = '.')}\n\n"
))

# ---- Coluna ObsMGI (baseada em id_compra_item; id_compra incluído na msg) ----
cat("[3/3] Adicionando coluna ObsMGI...\n")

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
      SELECT *,
        COUNT(*) OVER (PARTITION BY i_id_compra_item) AS n_dup,
        ROW_NUMBER() OVER (
          PARTITION BY i_id_compra_item
          ORDER BY r_data_atualizacao DESC NULLS LAST,
                   r_data_inclusao    DESC NULLS LAST,
                   i_data_atualizacao DESC NULLS LAST,
                   i_data_inclusao    DESC NULLS LAST
        ) AS rn_dup
      FROM read_parquet('{pqt_raw_sql}')
    )
  ) TO '{pqt_tmp_sql}' (FORMAT 'parquet', COMPRESSION 'zstd')
"))

n_mantidas  <- dbGetQuery(con, glue(
  "SELECT COUNT(*) AS n FROM read_parquet('{pqt_tmp_sql}')",
  " WHERE ObsMGI LIKE '[DUPLICATA_MANTIDA]%'"
))$n
n_excluidas <- dbGetQuery(con, glue(
  "SELECT COUNT(*) AS n FROM read_parquet('{pqt_tmp_sql}')",
  " WHERE ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%'"
))$n

if (n_ids_item_dup == 0) {
  cat("  Nenhuma duplicata em id_compra_item — ObsMGI vazio para todos.\n\n")
} else {
  cat(glue(
    "  [DUPLICATA_MANTIDA]:  {format(n_mantidas,  big.mark = '.')}\n",
    "  [DUPLICATA_EXCLUIDA]: {format(n_excluidas, big.mark = '.')}\n\n"
  ))
}

# ---- Diagnóstico Excel ----
arq_dupes <- path(dir_diag, "diagnostico_duplicatas.xlsx")

resumo_b3 <- data.frame(
  metrica = c(
    "total_registros",
    "id_compra_item_duplicados", "registros_em_grupos_item_dup"
  ),
  valor = c(
    n_total,
    n_ids_item_dup, n_regs_item_dup
  ),
  stringsAsFactors = FALSE
)

tryCatch({
  wb3 <- createWorkbook()

  addWorksheet(wb3, "01_resumo")
  writeData(wb3, "01_resumo", resumo_b3)

  addWorksheet(wb3, "02_duplicatas_item")
  writeData(wb3, "02_duplicatas_item",
    if (n_ids_item_dup > 0) dupes_item_df
    else data.frame(mensagem = "Nenhuma duplicata em id_compra_item")
  )

  saveWorkbook(wb3, arq_dupes, overwrite = TRUE)
  cat(glue("[ok] Diagnóstico salvo: {arq_dupes}\n\n"))
}, error = function(e) {
  cat(glue("[aviso] erro ao salvar {arq_dupes}: {conditionMessage(e)}\n\n"))
})

cat("[fim] Bloco 3 concluído.\n\n")

# ================================================================
# BLOCO 4 — Campo OutMGI (critérios unificados)
# ================================================================
sep <- strrep("=", 60)
cat(glue("\n{sep}\nBLOCO 4: Campo OutMGI (base unificada)\n{sep}\n\n"))

cat("[1/1] Adicionando coluna OutMGI...\n")

dbExecute(con, glue("
  COPY (
    SELECT *,
      CASE
        WHEN c_contratacao_excluida IS DISTINCT FROM FALSE                      THEN 1
        WHEN c_situacao_compra_nome IS DISTINCT FROM 'Divulgada no PNCP'       THEN 1
        WHEN c_valor_total_homologado > 8000000000                              THEN 1
        WHEN r_situacao_compra_item_resultado_id IS DISTINCT FROM 1             THEN 1
        WHEN i_situacao_compra_item IS DISTINCT FROM 2                          THEN 1
        WHEN ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%'                                THEN 1
        WHEN c_obs_versao_cont = '[VERSAO_EXCLUIDA_CONT]'                       THEN 1
        ELSE 0
      END AS OutMGI
    FROM read_parquet('{pqt_tmp_sql}')
  ) TO '{pqt_trat_sql}' (FORMAT 'parquet', COMPRESSION 'zstd')
"))

# Remover arquivo temporário
if (file_exists(pqt_tmp_path)) file_delete(pqt_tmp_path)

# Distribuição do OutMGI
outmgi_dist <- dbGetQuery(con, glue("
  SELECT OutMGI, COUNT(*) AS n
  FROM read_parquet('{pqt_trat_sql}')
  GROUP BY OutMGI
  ORDER BY OutMGI
"))

cat("  Distribuição OutMGI:\n")
for (i in seq_len(nrow(outmgi_dist))) {
  pct <- round(100 * outmgi_dist$n[i] / n_total, 2)
  cat(glue("    OutMGI={outmgi_dist$OutMGI[i]}: {format(outmgi_dist$n[i], big.mark='.')} ({pct}%)\n"))
}
cat("\n")

tam <- round(file_info(pqt_trat_path)$size / 1024^3, 2)
cat(glue("[ok] bdncp_tratado.parquet gerado ({tam} GB)\n\n"))

cat("[fim] Bloco 4 concluído.\n\n")

cat("==== RESUMO ====\n")
cat(glue("Entrada:  {pqt_raw_path}\n"))
cat(glue("Saída:    {pqt_trat_path}\n"))
cat(glue("Registros totais:              {format(n_total, big.mark = '.')}\n"))
cat(glue("id_compra_item duplicados:     {format(n_ids_item_dup, big.mark = '.')}\n"))
cat(glue("OutMGI = 0:  {format(outmgi_dist$n[outmgi_dist$OutMGI == 0], big.mark = '.')}\n"))
cat(glue("OutMGI = 1:  {format(outmgi_dist$n[outmgi_dist$OutMGI == 1], big.mark = '.')}\n"))
cat("\n[fim] Script 06 concluído. Rode 07_tabulacoes.R para gerar as tabulações.\n")
