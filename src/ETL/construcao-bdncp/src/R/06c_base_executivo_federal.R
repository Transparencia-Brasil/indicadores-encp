# ============================================================
# 06c_base_executivo_federal.R
# Filtra bdncp_tratado.parquet para manter apenas registros
# do Poder Executivo Federal:
#   c_orgao_entidade_poder_id  = 'E'
#   c_orgao_entidade_esfera_id = 'F'
#
# A coluna OutMGI é preservada — o filtro analítico
# (OutMGI = 0) fica a cargo dos scripts downstream.
#
# Entrada: dados/bdncp_tratado.parquet
# Saída:   dados/bdncp_executivo_federal.parquet
#          src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_exec_federal.xlsx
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
pqt_ef_path   <- path(dir_dados, "bdncp_executivo_federal.parquet")

pqt_trat_sql <- normalizePath(pqt_trat_path, winslash = "/",
                               mustWork = FALSE)
pqt_ef_sql   <- normalizePath(pqt_ef_path,  winslash = "/",
                               mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue(
    "Arquivo não encontrado: {pqt_trat_path}\n",
    "Rode o script 06b_reclassificacao_duplicatas.R primeiro."
  ))
}

con <- dbConnect(duckdb::duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

# ================================================================
# FASE 1: Contagens de referência
# ================================================================
sep <- strrep("=", 60)
cat(glue("\n{sep}\nFASE 1: Contagens de referência\n{sep}\n\n"))

n_total <- dbGetQuery(con, glue(
  "SELECT COUNT(*) AS n FROM read_parquet('{pqt_trat_sql}')"
))$n
cat(glue("  bdncp_tratado (total): {format(n_total, big.mark = '.')}\n"))

n_ef <- dbGetQuery(con, glue(
  "SELECT COUNT(*) AS n FROM read_parquet('{pqt_trat_sql}')",
  " WHERE c_orgao_entidade_poder_id  = 'E'",
  "   AND c_orgao_entidade_esfera_id = 'F'"
))$n
pct_ef <- round(100 * n_ef / n_total, 2)
cat(glue(
  "  Executivo Federal (E+F):       ",
  "{format(n_ef, big.mark = '.')} ({pct_ef}% do total)\n\n"
))

# ================================================================
# FASE 2: Exportar parquet filtrado
# ================================================================
cat(glue("\n{sep}\nFASE 2: Exportando base Executivo Federal\n{sep}\n\n"))

cat("[1/1] Filtrando e gravando parquet...\n")

dbExecute(con, glue("
  COPY (
    SELECT *
    FROM read_parquet('{pqt_trat_sql}')
    WHERE c_orgao_entidade_poder_id  = 'E'
      AND c_orgao_entidade_esfera_id = 'F'
  ) TO '{pqt_ef_sql}' (FORMAT 'parquet', COMPRESSION 'zstd')
"))

tam <- round(file_info(pqt_ef_path)$size / 1024^2, 1)
cat(glue("[ok] {pqt_ef_path} ({tam} MB)\n\n"))

# ================================================================
# FASE 3: Diagnóstico
# ================================================================
cat(glue("\n{sep}\nFASE 3: Diagnóstico\n{sep}\n\n"))

outmgi_dist <- dbGetQuery(con, glue(
  "SELECT OutMGI, COUNT(*) AS n",
  " FROM read_parquet('{pqt_ef_sql}')",
  " GROUP BY OutMGI ORDER BY OutMGI"
))

cat("  Distribuição OutMGI (Executivo Federal):\n")
for (i in seq_len(nrow(outmgi_dist))) {
  pct <- round(100 * outmgi_dist$n[i] / n_ef, 2)
  n_fmt <- format(outmgi_dist$n[i], big.mark = ".")
  cat(glue(
    "    OutMGI={outmgi_dist$OutMGI[i]}: {n_fmt} ({pct}%)\n"
  ))
}

# Distribuição por ano (i_ano)
anos_dist <- dbGetQuery(con, glue(
  "SELECT i_ano, COUNT(*) AS n_registros,",
  "  COUNT(DISTINCT i_id_compra) AS n_contratacoes",
  " FROM read_parquet('{pqt_ef_sql}')",
  " WHERE OutMGI = 0",
  " GROUP BY i_ano ORDER BY i_ano"
))

cat("\n  Registros e contratações únicas por ano (OutMGI=0):\n")
for (i in seq_len(nrow(anos_dist))) {
  cat(glue(
    "    {anos_dist$i_ano[i]}: ",
    "{format(anos_dist$n_registros[i], big.mark='.')} registros",
    " / {format(anos_dist$n_contratacoes[i], big.mark='.')}",
    " contratações\n"
  ))
}

# Diagnóstico Excel
resumo_df <- data.frame(
  metrica = c(
    "n_registros_bdncp_tratado",
    "n_registros_executivo_federal",
    "pct_executivo_federal",
    "n_outmgi_0",
    "n_outmgi_1"
  ),
  valor = c(
    n_total,
    n_ef,
    pct_ef,
    outmgi_dist$n[outmgi_dist$OutMGI == 0],
    outmgi_dist$n[outmgi_dist$OutMGI == 1]
  ),
  stringsAsFactors = FALSE
)

arq_diag <- path(dir_diag, "diagnostico_exec_federal.xlsx")

tryCatch({
  wb <- createWorkbook()

  addWorksheet(wb, "01_resumo")
  writeData(wb, "01_resumo", resumo_df)

  addWorksheet(wb, "02_por_ano")
  writeData(wb, "02_por_ano", anos_dist)

  saveWorkbook(wb, arq_diag, overwrite = TRUE)
  cat(glue("\n[ok] Diagnóstico salvo: {arq_diag}\n"))
}, error = function(e) {
  cat(glue("[aviso] erro ao salvar diagnóstico: {conditionMessage(e)}\n"))
})

n0 <- outmgi_dist$n[outmgi_dist$OutMGI == 0]
n1 <- outmgi_dist$n[outmgi_dist$OutMGI == 1]

cat("\n==== RESUMO ====\n")
cat(glue("Entrada:  {pqt_trat_path}\n"))
cat(glue("Saída:    {pqt_ef_path}\n"))
cat(glue(
  "Registros: {format(n_ef, big.mark='.')}",
  " ({pct_ef}% do bdncp_tratado)\n"
))
cat(glue("OutMGI=0: {format(n0, big.mark='.')}\n"))
cat(glue("OutMGI=1: {format(n1, big.mark='.')}\n"))
cat("\n[fim] Script 06c concluído.\n")
