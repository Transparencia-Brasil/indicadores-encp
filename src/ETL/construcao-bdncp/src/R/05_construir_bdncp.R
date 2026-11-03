# ============================================================
# 05_construir_bdncp.R
# Constrói o dataset analítico unificado BDNCP (sem tratamentos).
#
# Lê os parquets normalizados (saída do script 04) e os parquets
# de fornecedores (saída do script 03), faz o LEFT JOIN e exporta:
#   - dados/bdncp_raw.parquet  (dataset bruto unificado)
#   - dados/bdncp.duckdb       (banco com 5 views)
#   - src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_bdncp_raw.xlsx
#
# Os tratamentos de qualidade (duplicatas, ObsMGI, OutMGI) são
# aplicados na etapa seguinte pelo script 06_tratamento_bdncp.R.
#
# Entrada:
#   dados/parquet_normalizado/{contratacoes,itens,resultados}/ano=*/dados.parquet
#   dados/parquet/fornecedores/bloco_*.parquet
# ============================================================

library(DBI)
library(duckdb)
library(fs)
library(glue)
library(here)
library(openxlsx)

# ---- Configuração de diretórios ----
dir_norm  <- here("dados", "parquet_normalizado")
dir_forn  <- here("dados", "parquet", "fornecedores")
dir_dados <- here("dados")
dir_diag  <- here("src", "ETL", "construcao-bdncp", "outputs", "diagnosticos")

dir_create(dir_dados)
dir_create(dir_diag)

cat("\n==== FASE 1: Schema Discovery ====\n")

con_mem <- dbConnect(duckdb(), ":memory:")
# con_mem é desconectada manualmente na Fase 3; não registrar on.exit para evitar dupla desconexão.

describe_familia <- function(fam) {
  pqt <- Sys.glob(path(dir_norm, fam, "ano=*", "dados.parquet"))[1]
  if (is.na(pqt)) {
    cat(glue("[erro] nenhum arquivo encontrado para familia '{fam}'\n"))
    return(NULL)
  }
  dbGetQuery(con_mem, glue("DESCRIBE SELECT * FROM read_parquet('{normalizePath(pqt, winslash='/')}')"))
}

describe_fornec <- function() {
  pqt <- Sys.glob(path(dir_forn, "bloco_*.parquet"))[1]
  if (is.na(pqt)) {
    cat("[erro] nenhum arquivo bloco_*.parquet encontrado\n")
    return(NULL)
  }
  dbGetQuery(con_mem, glue("DESCRIBE SELECT * FROM read_parquet('{normalizePath(pqt, winslash='/')}')"))
}

sc_cont  <- describe_familia("contratacoes")
sc_iten  <- describe_familia("itens")
sc_res   <- describe_familia("resultados")
sc_forn  <- describe_fornec()

if (is.null(sc_cont) || is.null(sc_iten) || is.null(sc_res) || is.null(sc_forn)) {
  stop("Erro ao descobrir schemas. Verifique se os arquivos parquet existem.")
}

col_forn_iten <- sc_iten$column_name[grepl("^cod_forn", sc_iten$column_name, ignore.case = TRUE)][1]
col_forn_res  <- sc_res$column_name[grepl("^ni_forn",  sc_res$column_name,  ignore.case = TRUE)][1]

if (is.na(col_forn_iten) || is.na(col_forn_res)) {
  stop(glue("Erro: não encontrado coluna fornecedor. itens={col_forn_iten}, resultados={col_forn_res}"))
}

cat(glue("Chave fornecedor em itens:      {col_forn_iten}\n"))
cat(glue("Chave fornecedor em resultados: {col_forn_res}\n\n"))

# ---- Fase 2: Construção de listas de colunas ----
cat("==== FASE 2: Construção de listas de colunas ====\n")

# Itens: todas as colunas, prefixadas com i_
cols_iten_raw <- sc_iten$column_name
cols_iten_sql <- paste0("i.", cols_iten_raw, " AS i_", cols_iten_raw, collapse = ", ")

cat(glue("Itens: {length(cols_iten_raw)} colunas (prefixo i_)\n"))

# Contratações: excluir id_compra (chave de join) e ano; prefixar com c_
excl_cont     <- c("id_compra", "ano")
cols_cont_raw <- setdiff(sc_cont$column_name, excl_cont)
cols_cont_sql <- paste0(
  paste0("c.", cols_cont_raw, " AS c_", cols_cont_raw, collapse = ", "),
  ",\n  c.obs_versao_cont AS c_obs_versao_cont"
)

cat(glue("Contratações: {length(cols_cont_raw)} colunas (prefixo c_, excluído id_compra, ano) + c_obs_versao_cont\n"))

# Resultados: excluir id_compra_item (chave), ano e col_forn_res (duplicada com itens); prefixar com r_
excl_res     <- c("id_compra_item", "ano", col_forn_res)
cols_res_raw <- setdiff(sc_res$column_name, excl_res)
cols_res_sql <- paste0("r.", cols_res_raw, " AS r_", cols_res_raw, collapse = ", ")

cat(glue("Resultados: {length(cols_res_raw)} colunas (prefixo r_, excluído id_compra_item, ano, {col_forn_res})\n"))

# Fornecedores: excluir cnpj (chave de join); prefixar com f_
excl_forn     <- c("cnpj")
cols_forn_raw <- setdiff(sc_forn$column_name, excl_forn)
cols_forn_sql <- paste0("f.", cols_forn_raw, " AS f_", cols_forn_raw, collapse = ", ")

cat(glue("Fornecedores: {length(cols_forn_raw)} colunas (prefixo f_, excluído cnpj)\n\n"))

# ---- Fase 3: Criar banco DuckDB persistente ----
cat("==== FASE 3: Criar banco DuckDB persistente ====\n")

dbDisconnect(con_mem, shutdown = TRUE)

bdncp_duckdb_path <- path(dir_dados, "bdncp.duckdb")
con_db <- dbConnect(duckdb(), dbdir = bdncp_duckdb_path)
on.exit(dbDisconnect(con_db, shutdown = TRUE), add = TRUE)

pqt_cont <- normalizePath(path(dir_norm, "contratacoes", "*", "dados.parquet"), winslash = "/", mustWork = FALSE)
pqt_iten <- normalizePath(path(dir_norm, "itens",        "*", "dados.parquet"), winslash = "/", mustWork = FALSE)
pqt_res  <- normalizePath(path(dir_norm, "resultados",   "*", "dados.parquet"), winslash = "/", mustWork = FALSE)

pqt_forn_list <- Sys.glob(path(dir_forn, "bloco_*.parquet"))
pqt_forn_sql  <- paste0("[",
  paste0("'", normalizePath(pqt_forn_list, winslash = "/", mustWork = FALSE), "'", collapse = ", "),
"]")

cat("[view] v_contratacoes (versoes marcadas por id_compra)... ")
dbExecute(con_db, glue("
  CREATE OR REPLACE VIEW v_contratacoes AS
  SELECT * EXCLUDE (rn_cont),
    CASE WHEN rn_cont = 1 THEN '[VERSAO_MANTIDA_CONT]'
         ELSE                  '[VERSAO_EXCLUIDA_CONT]'
    END AS obs_versao_cont
  FROM (
    SELECT *,
      ROW_NUMBER() OVER (
        PARTITION BY id_compra
        ORDER BY contratacao_excluida ASC  NULLS LAST,
                 data_atualizacao    DESC NULLS LAST,
                 data_inclusao       DESC NULLS LAST
      ) AS rn_cont
    FROM read_parquet('{pqt_cont}', union_by_name=true)
  )
"))
cat("OK\n")

cat("[view] v_itens... ")
dbExecute(con_db, glue("
  CREATE OR REPLACE VIEW v_itens AS
  SELECT * FROM read_parquet('{pqt_iten}', union_by_name=true)
"))
cat("OK\n")

cat("[view] v_resultados... ")
dbExecute(con_db, glue("
  CREATE OR REPLACE VIEW v_resultados AS
  SELECT * FROM read_parquet('{pqt_res}', union_by_name=true)
"))
cat("OK\n")

cat("[view] v_fornecedores... ")
dbExecute(con_db, glue("
  CREATE OR REPLACE VIEW v_fornecedores AS
  SELECT * FROM read_parquet({pqt_forn_sql}, union_by_name=true)
"))
cat("OK\n")

cat("[view] bdncp_raw (LEFT JOIN)... ")
sql_bdncp <- glue("
CREATE OR REPLACE VIEW bdncp_raw AS
SELECT
  {cols_iten_sql},
  {cols_cont_sql},
  {cols_res_sql},
  {cols_forn_sql}
FROM v_itens i
LEFT JOIN v_contratacoes c  ON i.id_compra      = c.id_compra
LEFT JOIN v_resultados   r  ON i.id_compra_item = r.id_compra_item
LEFT JOIN v_fornecedores f  ON i.{col_forn_iten} = f.cnpj
")
dbExecute(con_db, sql_bdncp)
cat("OK\n\n")

# ---- Fase 3b: Exportar como Parquet ----
cat("==== FASE 3b: Exportar BDNCP bruto como Parquet ====\n")

pqt_raw_path <- path(dir_dados, "bdncp_raw.parquet")
pqt_raw_sql  <- normalizePath(pqt_raw_path, winslash = "/", mustWork = FALSE)
cat(glue("[export] bdncp_raw → {pqt_raw_path}... "))

tryCatch({
  dbExecute(con_db, glue("
    COPY (SELECT * FROM bdncp_raw)
    TO '{pqt_raw_sql}'
    (FORMAT 'parquet', COMPRESSION 'zstd')
  "))
  tam <- round(file_info(pqt_raw_path)$size / 1024^3, 2)
  cat(glue("OK ({tam} GB)\n\n"))
}, error = function(e) {
  cat(glue("ERRO: {conditionMessage(e)}\n\n"))
})

# ---- Fase 3c: Exportar parquets intermediários por família ----
cat("==== FASE 3c: Exportar parquets intermediários por família ====\n")

dir_familia <- path(dir_dados, "parquet_familia")
dir_create(dir_familia)

familias_export <- list(
  list(view = "v_contratacoes", arquivo = "contratacoes.parquet"),
  list(view = "v_itens",        arquivo = "itens.parquet"),
  list(view = "v_resultados",   arquivo = "resultados.parquet"),
  list(view = "v_fornecedores", arquivo = "fornecedores.parquet")
)

for (fam in familias_export) {
  destino <- normalizePath(path(dir_familia, fam$arquivo), winslash = "/", mustWork = FALSE)
  cat(glue("[export] {fam$view} → {fam$arquivo}... "))
  tryCatch({
    dbExecute(con_db, glue("
      COPY (SELECT * FROM {fam$view})
      TO '{destino}'
      (FORMAT 'parquet', COMPRESSION 'zstd')
    "))
    tam <- round(file_info(path(dir_familia, fam$arquivo))$size / 1024^2, 1)
    cat(glue("OK ({tam} MB)\n"))
  }, error = function(e) {
    cat(glue("ERRO: {conditionMessage(e)}\n"))
  })
}
cat("\n")

# ---- Fase 4: Diagnóstico Excel ----
cat("==== FASE 4: Diagnóstico Excel ====\n")

schema_diag <- rbind(
  cbind(familia = "contratacoes", sc_cont),
  cbind(familia = "itens",        sc_iten),
  cbind(familia = "resultados",   sc_res),
  cbind(familia = "fornecedores", sc_forn)
)
rownames(schema_diag) <- NULL

n_cont <- dbGetQuery(con_db, "SELECT COUNT(*) AS n FROM v_contratacoes")$n
n_iten <- dbGetQuery(con_db, "SELECT COUNT(*) AS n FROM v_itens")$n
n_res  <- dbGetQuery(con_db, "SELECT COUNT(*) AS n FROM v_resultados")$n
n_forn <- dbGetQuery(con_db, "SELECT COUNT(*) AS n FROM v_fornecedores")$n
n_raw  <- dbGetQuery(con_db, "SELECT COUNT(*) AS n FROM bdncp_raw")$n

n_cont_mantidas  <- dbGetQuery(con_db,
  "SELECT COUNT(*) AS n FROM v_contratacoes WHERE obs_versao_cont = '[VERSAO_MANTIDA_CONT]'")$n
n_cont_excluidas <- dbGetQuery(con_db,
  "SELECT COUNT(*) AS n FROM v_contratacoes WHERE obs_versao_cont = '[VERSAO_EXCLUIDA_CONT]'")$n

contagens <- data.frame(
  fonte       = c("v_contratacoes", "v_contratacoes [VERSAO_MANTIDA_CONT]",
                  "v_contratacoes [VERSAO_EXCLUIDA_CONT]",
                  "v_itens", "v_resultados", "v_fornecedores", "bdncp_raw"),
  n_registros = c(n_cont, n_cont_mantidas, n_cont_excluidas,
                  n_iten, n_res, n_forn, n_raw),
  stringsAsFactors = FALSE
)

arq_diag <- path(dir_diag, "diagnostico_bdncp_raw.xlsx")

tryCatch({
  wb <- createWorkbook()

  addWorksheet(wb, "01_schema")
  writeData(wb, "01_schema", schema_diag)

  addWorksheet(wb, "02_contagens")
  writeData(wb, "02_contagens", contagens)

  saveWorkbook(wb, arq_diag, overwrite = TRUE)
  cat(glue("[ok] Excel salvo em: {arq_diag}\n"))
}, error = function(e) {
  cat(glue("[aviso] erro ao salvar {arq_diag}: {conditionMessage(e)}\n"))
})

cat("\n==== RESUMO ====\n")
cat(glue("Banco DuckDB: {bdncp_duckdb_path}\n"))
cat(glue("Parquet bruto: {pqt_raw_path}\n"))
cat(glue("Views: v_contratacoes, v_itens, v_resultados, v_fornecedores, bdncp_raw\n"))
cat(glue("Grain: id_compra_item\n"))
cat(glue("Total de registros (bdncp_raw): {format(n_raw, big.mark = '.')}\n"))
cat("\n[fim] Script 05 concluído. Rode 06_tratamento_bdncp.R para aplicar os tratamentos.\n")


################################################################################################

#Verificando como ficou a base após o join


library(DBI)
library(duckdb)
library(here)

con <- dbConnect(duckdb(), ":memory:")
pqt <- normalizePath(here("dados", "bdncp_raw.parquet"), winslash = "/")
dbExecute(con, glue::glue("CREATE VIEW bdncp_raw AS SELECT * FROM read_parquet('{pqt}')"))

# Dimensões
n_linhas  <- dbGetQuery(con, "SELECT COUNT(*) AS n FROM bdncp_raw")$n
n_colunas <- ncol(dbGetQuery(con, "SELECT * FROM bdncp_raw LIMIT 0"))
cat(glue::glue("Linhas: {format(n_linhas, big.mark='.')}\nColunas: {n_colunas}\n"))

# Schema completo
schema <- dbGetQuery(con, "DESCRIBE SELECT * FROM bdncp_raw")
schema$origem <- dplyr::case_when(
  startsWith(schema$column_name, "i_") ~ "itens",
  startsWith(schema$column_name, "c_") ~ "contratacoes",
  startsWith(schema$column_name, "r_") ~ "resultados",
  startsWith(schema$column_name, "f_") ~ "fornecedores",
  TRUE                                  ~ "(sem prefixo)"
)

# Abre em aba separada (mais confortável para muitas colunas)
View(schema[, c("column_name", "column_type", "origem")])

# Contagem por origem
print(table(schema$origem))

dbDisconnect(con, shutdown = TRUE)
