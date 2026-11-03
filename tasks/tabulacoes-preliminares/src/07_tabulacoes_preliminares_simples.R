# ============================================================
# PACOTES
library(DBI)
library(duckdb)
library(fs)
library(glue)
library(here)
library(writexl)

# ---- Configurações ----
dir_diag      <- here("tasks", "tabulacoes-preliminares", "outputs")
dir_create(dir_diag)

pqt_trat_path <- here("dados", "bdncp_tratado.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06_tratamento_bdncp.R primeiro."))
}

# ---- Conexão ----
con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
"))

##############################################################################

# Tabela 1: valor total homologado por poder e esfera
# Filtro: YEAR(r_data_resultado) = 2024 e OutMGI = 0
# (o MAX resolve o grain item — cada contrato tem um único valor total homologado)

tab1_poder_esfera <- dbGetQuery(con, "
  SELECT
    c_orgao_entidade_poder_id,
    c_orgao_entidade_esfera_id,
    SUM(r_valor_total_homologado) AS r_valor_total_homologado
  FROM bdncp
  WHERE OutMGI = 0
    AND YEAR(r_data_resultado) = 2024
  GROUP BY c_orgao_entidade_poder_id, c_orgao_entidade_esfera_id
  ORDER BY r_valor_total_homologado DESC
")

##############################################################################

# Tabela 2: valor total homologado por natureza da compra — Executivo Federal
# Filtro adicional: poder = 'E' (Executivo) e esfera = 'F' (Federal)
# A natureza de cada contrato é definida pela natureza dominante entre seus itens
# (aquela com maior soma de i_valor_total)

tab2_natureza <- dbGetQuery(con, "
  SELECT
    i_material_ou_servico_nome,
    SUM(r_valor_total_homologado) AS r_valor_total_homologado
  FROM bdncp
  WHERE OutMGI = 0
    AND YEAR(r_data_resultado) = 2024
    AND c_orgao_entidade_poder_id  = 'E'
    AND c_orgao_entidade_esfera_id = 'F'
  GROUP BY i_material_ou_servico_nome
  ORDER BY r_valor_total_homologado DESC
")

##############################################################################

# Tabela 3: valor total homologado por órgão SIORG — Executivo Federal
# Filtro adicional: poder = 'E' e esfera = 'F'

tab3_orgao_siorg <- dbGetQuery(con, "
  SELECT
    c_codigo_orgao,
    c_orgao_entidade_razao_social,
    SUM(r_valor_total_homologado) AS r_valor_total_homologado
  FROM bdncp
  WHERE OutMGI = 0
    AND YEAR(r_data_resultado) = 2024
    AND c_orgao_entidade_poder_id  = 'E'
    AND c_orgao_entidade_esfera_id = 'F'
  GROUP BY c_codigo_orgao, c_orgao_entidade_razao_social
  ORDER BY r_valor_total_homologado DESC
")

##############################################################################

# Tabela 4: valor total homologado por UF
# Filtro: YEAR(r_data_resultado) = 2024 e OutMGI = 0

tab4_uf <- dbGetQuery(con, "
  SELECT
    c_unidade_orgao_uf_sigla,
    SUM(r_valor_total_homologado) AS r_valor_total_homologado
  FROM bdncp
  WHERE OutMGI = 0
    AND YEAR(r_data_resultado) = 2024
  GROUP BY c_unidade_orgao_uf_sigla
  ORDER BY r_valor_total_homologado DESC
")

##############################################################################

# Tabela 5: valor total homologado por modalidade de contratação
# Filtro: YEAR(r_data_resultado) = 2024 e OutMGI = 0

tab5_modalidade <- dbGetQuery(con, "
  SELECT
    c_modalidade_nome,
    SUM(r_valor_total_homologado) AS r_valor_total_homologado
  FROM bdncp
  WHERE OutMGI = 0
    AND YEAR(r_data_resultado) = 2024
  GROUP BY c_modalidade_nome
  ORDER BY r_valor_total_homologado DESC
")

##############################################################################

# Exportar: um arquivo xlsx com uma aba por tabela

write_xlsx(
  list(
    "01_poder_esfera" = tab1_poder_esfera,
    "02_natureza"     = tab2_natureza,
    "03_orgao_siorg"  = tab3_orgao_siorg,
    "04_uf"           = tab4_uf,
    "05_modalidade"   = tab5_modalidade
  ),
  path(dir_diag, "tabulacoes_preliminares_simples.xlsx")
)
