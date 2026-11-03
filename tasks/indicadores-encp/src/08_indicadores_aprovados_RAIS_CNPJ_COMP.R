# ================================================================================
# 08_indicadores_aprovados_RAIS_CNPJ_COMP.R
# Versão alternativa: unidade de análise = ESTABELECIMENTO (CNPJ 14 dígitos)
#
# Diferenças em relação a 08_indicadores_aprovados_RAIS.R:
#   - Não há heurística de "estabelecimento principal": cada CNPJ completo é
#     tratado como unidade independente.
#   - CNAE, UF e porte são observados diretamente para cada estabelecimento.
#   - Porte SEBRAE calculado pelo número de vínculos do próprio estabelecimento.
#   - "Fornecedora" = estabelecimento com CNPJ exato no BDNCP (não a empresa toda).
#   - Cruzamento BDNCP × RAIS por CNPJ completo (14 dígitos).
#
# Este script é mantido em paralelo para comparação metodológica com a versão
# que agrega por CNPJ raiz (empresa). Indicadores e fórmulas são idênticos;
# apenas a granularidade do universo muda.
# ================================================================================

library(DBI)
library(duckdb)
library(dplyr)
library(fs)
library(glue)
library(here)
library(tibble)
library(openxlsx)
library(writexl)

options(OutDec = ",", scipen = 999)

# ================================================================================
# PARÂMETROS E CONFIGURAÇÕES — idênticos ao script principal
# ================================================================================

ANOS     <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

sm_por_ano <- tibble(
  ano = c(2023L, 2024L, 2025L),
  sm  = c(1320,  1412,  1518)
)
SM_MIN <- 0.3
SM_MAX <- 150
SM_MIN_sql <- "0.3"
SM_MAX_sql <- "150"

COD_PRETO  <- 4L
COD_PARDO  <- 8L
COD_BRANCO <- 2L

PORTE_IND_MICRO_MAX   <- 19L
PORTE_IND_PEQUENA_MAX <- 99L
PORTE_IND_MEDIA_MAX   <- 499L
PORTE_COM_MICRO_MAX   <- 9L
PORTE_COM_PEQUENA_MAX <- 49L
PORTE_COM_MEDIA_MAX   <- 99L
CNAE_DIV_IND_MIN      <- 5L
CNAE_DIV_IND_MAX      <- 43L

PCT_CAMPEAS_10 <- 0.10
PCT_CAMPEAS_20 <- 0.20

# S3: cortes para "principais microempresas fornecedoras", ranqueadas por
# valor_contratado (= SUM(r_valor_total_homologado), definido na pré-ag. 2)
PCT_PRINCIPAIS_10 <- 0.10
PCT_PRINCIPAIS_20 <- 0.20

pqt_bdncp <- here("dados", "bdncp_executivo_federal.parquet")
dir_rais  <- Sys.getenv("DIR_RAIS", "C:/Users/55349/OneDrive - Universidade Federal de Uberlândia/Área de Trabalho/RAIS ID/dados/rais_identificada")

# Aliases de colunas — idênticos ao script principal
col_cnpj_estab  <- '"CNPJ / CEI"'
col_cnpj_basico <- '"CNPJ Raiz"'
col_ativo       <- '"Ind Vínculo Ativo 31/12 - Código"'
col_tp_vinculo  <- '"Tipo Vínculo - Código"'
col_sexo        <- '"Sexo - Código"'
col_raca_cor    <- '"Raça Cor - Código"'
col_port_defic  <- '"Ind Portador Defic - Código"'
col_cbo2002     <- '"CBO 2002 Ocupação - Código"'
col_cnae_classe <- '"CNAE 2.0 Classe - Código"'
col_remun_dez   <- '"Vl Rem Dezembro Nom"'
col_mun         <- '"Município - Código"'
col_ano         <- "ano"

expr_uf     <- paste0('SUBSTR(', col_mun, ', 1, 2)')
expr_uf_r   <- paste0('SUBSTR(r.', col_mun, ', 1, 2)')
sql_remun_r <- paste0('TRY_CAST(r.', col_remun_dez, ' AS DOUBLE)')

dir_out <- here("tasks", "indicadores-encp", "outputs")
dir_create(dir_out)

if (!file_exists(pqt_bdncp)) stop(glue("BDNCP não encontrado: {pqt_bdncp}"))
if (!dir_exists(dir_rais))   stop(glue("Diretório RAIS não encontrado: {dir_rais}"))

arquivos_rais <- dir_ls(dir_rais, recurse = TRUE, glob = "*.parquet")
if (length(arquivos_rais) == 0) stop(glue("Nenhum .parquet em: {dir_rais}"))
cat(glue("\n[ok] {length(arquivos_rais)} parquet(s) RAIS em: {dir_rais}\n"))

pqt_bdncp_sql <- normalizePath(pqt_bdncp, winslash = "/", mustWork = FALSE)
rais_dir_sql  <- normalizePath(dir_rais,   winslash = "/", mustWork = FALSE)

# ================================================================================
# CONEXÃO E VIEWS
# ================================================================================

cat("\n==== Conexão DuckDB (CNPJ completo) ====\n")

con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_bdncp_sql}', union_by_name = TRUE)
  WHERE OutMGI = 0
"))

dbExecute(con, glue("
  CREATE VIEW rais AS
  SELECT * FROM read_parquet('{rais_dir_sql}/**/*.parquet',
    hive_partitioning = TRUE, union_by_name = TRUE)
"))

dbWriteTable(con, "sm_anos", sm_por_ano, overwrite = TRUE)
cat("[ok] Views criadas + tabela sm_anos\n")

# ================================================================================
# VERIFICAÇÃO DO ESQUEMA
# ================================================================================

schema_rais <- dbGetQuery(con, "DESCRIBE rais")
cat("\nEsquema RAIS:\n")
print(schema_rais[, c("column_name", "column_type")])

colunas_criticas_raw <- c(
  "CNPJ / CEI", "CNPJ Raiz",
  "Ind Vínculo Ativo 31/12 - Código", "Tipo Vínculo - Código",
  "Sexo - Código", "Raça Cor - Código", "Ind Portador Defic - Código",
  "CBO 2002 Ocupação - Código", "CNAE 2.0 Classe - Código",
  "Município - Código", "Vl Rem Dezembro Nom", "ano"
)
faltando <- setdiff(colunas_criticas_raw, schema_rais$column_name)
if (length(faltando) > 0) {
  cat(paste(" -", faltando, collapse = "\n"), "\n")
  stop("Colunas críticas ausentes.")
}
cat("\n[ok] Todas as colunas críticas presentes.\n")

cat("\nDistribuição por ano (todos os vínculos):\n")
print(dbGetQuery(con, glue("
  SELECT ano, COUNT(*) AS n
  FROM rais
  WHERE {col_ativo} = '1'
  GROUP BY ano
  ORDER BY ano
")))

# ================================================================================
# PRÉ-AGREGAÇÃO 1 — rais_emp: atributos por ESTABELECIMENTO (cnpj_estab, ano)
#
# DIFERENÇA CENTRAL vs. script principal:
#   - Não há rais_estab separado: CNAE, UF e porte vêm diretamente de cada
#     registro do estabelecimento, sem heurística de "mais vínculos".
#   - Porte calculado sobre os vínculos do PRÓPRIO estabelecimento.
# ================================================================================

cat("\n[Pré-Ag. 1a] Agregando atributos por estabelecimento (passo 1/2)...\n")

dbExecute(con, glue("
  CREATE OR REPLACE TABLE rais_atrib AS
  SELECT
    r.{col_cnpj_estab}                                            AS cnpj_estab,
    r.{col_ano}                                                   AS ano,
    {expr_uf_r}                                                   AS uf,
    SUBSTR(REGEXP_REPLACE(r.{col_cnae_classe}, '[^0-9]', '', 'g'), 1, 2) AS cnae_div,
    COUNT(*)                                                      AS n_vinculos,

    SUM(CASE WHEN r.{col_sexo} = '2' THEN 1 ELSE 0 END)          AS n_mulheres,
    SUM(CASE WHEN r.{col_sexo} = '1' THEN 1 ELSE 0 END)          AS n_homens,

    SUM(CASE WHEN r.{col_raca_cor} IN ('{COD_PRETO}', '{COD_PARDO}')
             THEN 1 ELSE 0 END)                                    AS n_negros,
    SUM(CASE WHEN r.{col_raca_cor} = '{COD_BRANCO}'
             THEN 1 ELSE 0 END)                                    AS n_brancos,
    SUM(CASE WHEN r.{col_raca_cor} IN ('{COD_PRETO}', '{COD_PARDO}', '{COD_BRANCO}')
             THEN 1 ELSE 0 END)                                    AS n_raca_decl,

    SUM(CASE WHEN SUBSTR(r.{col_cbo2002}, 1, 1) = '1'
             THEN 1 ELSE 0 END)                                    AS n_chefia,
    SUM(CASE WHEN SUBSTR(r.{col_cbo2002}, 1, 1) = '1'
             AND r.{col_sexo} = '2'
             THEN 1 ELSE 0 END)                                    AS n_mulheres_chefia,
    SUM(CASE WHEN SUBSTR(r.{col_cbo2002}, 1, 1) = '1'
             AND r.{col_raca_cor} IN ('{COD_PRETO}', '{COD_PARDO}')
             THEN 1 ELSE 0 END)                                    AS n_negros_chefia,
    SUM(CASE WHEN SUBSTR(r.{col_cbo2002}, 1, 1) = '1'
             AND r.{col_raca_cor} IN ('{COD_PRETO}', '{COD_PARDO}', '{COD_BRANCO}')
             THEN 1 ELSE 0 END)                                    AS n_chefia_raca_decl,

    SUM(CASE WHEN r.{col_sexo} = '2'
             THEN {sql_remun_r} ELSE 0.0 END)                     AS soma_remun_f,
    SUM(CASE WHEN r.{col_sexo} = '1'
             THEN {sql_remun_r} ELSE 0.0 END)                     AS soma_remun_m,
    SUM(CASE WHEN r.{col_raca_cor} IN ('{COD_PRETO}', '{COD_PARDO}')
             THEN {sql_remun_r} ELSE 0.0 END)                     AS soma_remun_negros,
    SUM(CASE WHEN r.{col_raca_cor} = '{COD_BRANCO}'
             THEN {sql_remun_r} ELSE 0.0 END)                     AS soma_remun_brancos,

    SUM(CASE WHEN r.{col_port_defic} = '1' THEN 1 ELSE 0 END)    AS n_pcd,

    SUM(CASE WHEN r.{col_tp_vinculo} IN ('10','30')
             THEN 1 ELSE 0 END)                                    AS n_formal_ampliado

  FROM rais r
  JOIN sm_anos s ON s.ano = r.{col_ano}
  WHERE r.{col_ano} IN ({anos_sql})
    AND r.{col_ativo} = '1'
    AND {sql_remun_r} >= {SM_MIN_sql} * s.sm
    AND {sql_remun_r} <= {SM_MAX_sql} * s.sm
  GROUP BY 1, 2, 3, 4
"))

cat("  [ok] rais_atrib criada\n")
cat("\n[Pré-Ag. 1b] Adicionando porte e setor (passo 2/2)...\n")

dbExecute(con, glue("
  CREATE OR REPLACE TABLE rais_emp AS
  SELECT
    a.*,
    CASE
      WHEN TRY_CAST(a.cnae_div AS INTEGER)
           BETWEEN {CNAE_DIV_IND_MIN} AND {CNAE_DIV_IND_MAX}
        THEN 'Industria'
      ELSE 'Comercio e Servicos'
    END AS setor_sebrae,
    CASE
      WHEN TRY_CAST(a.cnae_div AS INTEGER)
           BETWEEN {CNAE_DIV_IND_MIN} AND {CNAE_DIV_IND_MAX} THEN
        CASE
          WHEN a.n_vinculos <= {PORTE_IND_MICRO_MAX}   THEN 'Micro'
          WHEN a.n_vinculos <= {PORTE_IND_PEQUENA_MAX} THEN 'Pequena'
          WHEN a.n_vinculos <= {PORTE_IND_MEDIA_MAX}   THEN 'Media'
          ELSE 'Grande'
        END
      ELSE
        CASE
          WHEN a.n_vinculos <= {PORTE_COM_MICRO_MAX}   THEN 'Micro'
          WHEN a.n_vinculos <= {PORTE_COM_PEQUENA_MAX} THEN 'Pequena'
          WHEN a.n_vinculos <= {PORTE_COM_MEDIA_MAX}   THEN 'Media'
          ELSE 'Grande'
        END
    END AS porte
  FROM rais_atrib a
"))

cat("  [ok] rais_emp criada (nível estabelecimento)\n")
cat("  Distribuição por porte e setor:\n")
print(dbGetQuery(con, "
  SELECT ano, setor_sebrae, porte, COUNT(*) AS n_estab, SUM(n_vinculos) AS n_vinc
  FROM rais_emp GROUP BY 1, 2, 3 ORDER BY 1, 2, 3
"))

# ================================================================================
# PRÉ-AGREGAÇÃO 2 — fornecedores: match por CNPJ completo (14 dígitos)
#
# DIFERENÇA vs. script principal: chave é i_cod_fornecedor (14 dígitos),
# não SUBSTR(..., 1, 8). Um estabelecimento só é fornecedor se seu CNPJ exato
# aparece no BDNCP — contratos de outros estabelecimentos da mesma empresa
# não são contabilizados aqui.
# ================================================================================

cat("\n[Pré-Ag. 2] Agregando fornecedores BDNCP por CNPJ completo...\n")

dbExecute(con, glue("
  CREATE OR REPLACE TABLE fornecedores AS
  SELECT
    i_cod_fornecedor               AS cnpj_estab,
    YEAR(r_data_resultado)         AS ano,
    COUNT(DISTINCT i_id_compra)    AS n_contratos,
    COUNT(DISTINCT i_id_compra_item) AS n_itens,
    SUM(r_valor_total_homologado)  AS valor_contratado
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND r_data_resultado IS NOT NULL
    AND REGEXP_MATCHES(i_cod_fornecedor, '^[0-9]{{14}}$')
  GROUP BY 1, 2
"))

cat("  [ok] fornecedores criada (CNPJ 14 dígitos)\n")
print(dbGetQuery(con, "
  SELECT ano, COUNT(*) AS n_estab_forn, SUM(valor_contratado) AS valor_total
  FROM fornecedores GROUP BY ano ORDER BY ano
"))

# ================================================================================
# RELATÓRIO DE COBERTURA — taxa de match BDNCP × RAIS (por CNPJ completo)
# ================================================================================

#Dos fornecedores (cnpj com 14 dígitos) do BDNCP, quantos conseguimos encontrar na RAIS

cobertura_match <- dbGetQuery(con, glue("
  WITH forn AS (
    SELECT ano, cnpj_estab, valor_contratado FROM fornecedores WHERE ano IN ({anos_sql})
  ),
  com_rais AS (
    SELECT f.ano,
      COUNT(DISTINCT f.cnpj_estab) AS n_forn_total,
      COUNT(DISTINCT CASE WHEN r.cnpj_estab IS NOT NULL
                          THEN f.cnpj_estab END) AS n_forn_com_rais,
      SUM(f.valor_contratado) AS valor_total,
      SUM(CASE WHEN r.cnpj_estab IS NOT NULL
               THEN f.valor_contratado ELSE 0 END) AS valor_com_rais
    FROM forn f
    LEFT JOIN rais_emp r USING (cnpj_estab, ano)
    GROUP BY f.ano
  )
  SELECT ano, n_forn_total, n_forn_com_rais,
    ROUND(100.0 * n_forn_com_rais / NULLIF(n_forn_total, 0), 2) AS pct_cnpj_match,
    ROUND(valor_total / 1e9, 2)    AS valor_total_bilhoes,
    ROUND(valor_com_rais / 1e9, 2) AS valor_com_rais_bilhoes,
    ROUND(100.0 * valor_com_rais / NULLIF(valor_total, 0), 2)   AS pct_valor_match
  FROM com_rais ORDER BY ano
"))

cat("\n====== COBERTURA BDNCP × RAIS (CNPJ 14 dígitos) ======\n")
print(cobertura_match)
cat("=======================================================\n")

# ================================================================================
# PRÉ-AGREGAÇÃO 3 — rais_emp_marc: adiciona flag fornecedora
# ================================================================================

cat("\n[Pré-Ag. 3] Unindo rais_emp com fornecedores (cnpj_estab)...\n")

dbExecute(con, "
  CREATE OR REPLACE TABLE rais_emp_marc AS
  SELECT
    r.*,
    CASE WHEN f.cnpj_estab IS NOT NULL THEN 1 ELSE 0 END AS fornecedora,
    COALESCE(f.valor_contratado, 0) AS valor_contratado,
    COALESCE(f.n_contratos, 0)      AS n_contratos,
    COALESCE(f.n_itens, 0)          AS n_itens
  FROM rais_emp r
  LEFT JOIN fornecedores f USING (cnpj_estab, ano)
")

cat("  [ok] rais_emp_marc criada\n")
print(dbGetQuery(con, "
  SELECT ano, fornecedora,
    COUNT(*) AS n_estab, SUM(n_vinculos) AS n_vinc, SUM(valor_contratado) AS valor
  FROM rais_emp_marc GROUP BY 1, 2 ORDER BY 1, 2
"))

# ================================================================================
# HELPER — filtro de células com contrafactual (mesmo critério do script principal)
# ================================================================================

estrato_filtro <- "
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div)
"

celulas_validas <- dbGetQuery(con, "
  SELECT ano,
    COUNT(*) AS n_celulas_total,
    SUM(CASE WHEN n_forn >= 1 AND n_nforn >= 1 THEN 1 ELSE 0 END) AS n_celulas_validas,
    ROUND(100.0 * SUM(CASE WHEN n_forn >= 1 AND n_nforn >= 1 THEN 1 ELSE 0 END)
          / COUNT(*), 2) AS pct_celulas_validas
  FROM (
    SELECT ano, cnae_div,
      SUM(fornecedora) AS n_forn, SUM(1 - fornecedora) AS n_nforn
    FROM rais_emp_marc GROUP BY 1, 2
  )
  GROUP BY ano ORDER BY ano
")
cat("\nCélulas (ano × cnae_div) com contrafactual:\n")
print(celulas_validas)

# ================================================================================
# ─── INDICADORES (S3 a S14) ─────────────────────────────────────────────────────
# Fórmulas idênticas ao script principal. A diferença está em que agora
# cada linha de rais_emp_marc representa um ESTABELECIMENTO, não uma empresa.
# ================================================================================

# ── S3 ──────────────────────────────────────────────────────────────────────────
s3_cobertura <- dbGetQuery(con, glue("
  SELECT ano, fornecedora,
    COUNT(*) AS n_estab, SUM(n_vinculos) AS n_vinc,
    SUM(n_mulheres) AS n_mulheres, SUM(n_homens) AS n_homens,
    ROUND(100.0 * SUM(n_mulheres) / NULLIF(SUM(n_vinculos), 0), 1) AS pct_mulheres
  FROM rais_emp_marc WHERE porte = 'Micro' GROUP BY 1, 2 ORDER BY 1, 2
"))
cat("\nS3 — cobertura microestabelecimentos:\n"); print(s3_cobertura)

# S3 segue o texto do decreto (linha 4): compara as PRINCIPAIS microempresas
# fornecedoras (top X% por valor contratado) contra as microempresas do mercado
# de referência (não-fornecedoras). Estrutura análoga ao S14.
calcular_s3 <- function(limiar) {
  ntile_principais <- as.integer(1 / limiar)
  nome_col         <- glue("s3_ql_salarial_genero_micro_{limiar * 100}pct")

  dbGetQuery(con, glue("
    WITH ranked AS (
      SELECT r.cnpj_estab, r.ano,
        NTILE({ntile_principais}) OVER (PARTITION BY r.ano ORDER BY r.valor_contratado DESC) AS grupo_venda
      FROM rais_emp_marc r WHERE r.fornecedora = 1 AND r.porte = 'Micro'
    ),
    principais AS (SELECT cnpj_estab, ano FROM ranked WHERE grupo_venda = 1),
    base AS (
      SELECT r.*, CASE WHEN p.cnpj_estab IS NOT NULL THEN 1 ELSE 0 END AS principal
      FROM rais_emp_marc r LEFT JOIN principais p USING (cnpj_estab, ano)
      WHERE r.porte = 'Micro'
        AND (p.cnpj_estab IS NOT NULL OR r.fornecedora = 0)
    ),
    base_celulas AS (
      SELECT * FROM base
      JOIN (SELECT ano, cnae_div FROM base GROUP BY 1,2
            HAVING SUM(principal)>=1 AND SUM(1-principal)>=1) USING (ano, cnae_div)
    ),
    agg AS (
      SELECT ano, principal,
        SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
        SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
      FROM base_celulas GROUP BY ano, principal
    ),
    ratio AS (SELECT ano, principal,
      (sf/NULLIF(nf,0))/NULLIF(sm/NULLIF(nm,0),0) AS ratio_f_m FROM agg)
    SELECT ano,
      MAX(CASE WHEN principal=1 THEN ratio_f_m END) AS ratio_principais,
      MAX(CASE WHEN principal=0 THEN ratio_f_m END) AS ratio_ref,
      MAX(CASE WHEN principal=1 THEN ratio_f_m END)
        /NULLIF(MAX(CASE WHEN principal=0 THEN ratio_f_m END),0) AS {nome_col}
    FROM ratio GROUP BY ano ORDER BY ano
  "))
}

s3_ql_salarial_genero_micro_10pct <- calcular_s3(PCT_PRINCIPAIS_10)
s3_ql_salarial_genero_micro_20pct <- calcular_s3(PCT_PRINCIPAIS_20)
cat("\nS3 — principais micro top 10%:\n"); print(s3_ql_salarial_genero_micro_10pct)
cat("\nS3 — principais micro top 20%:\n"); print(s3_ql_salarial_genero_micro_20pct)

# Versão detalhada (top 10%): salários médios e contagens dos dois grupos
s3_ql_salarial_genero_micro_2 <- dbGetQuery(con, glue("
  WITH ranked AS (
    SELECT r.cnpj_estab, r.ano,
      NTILE({as.integer(1 / PCT_PRINCIPAIS_10)}) OVER (PARTITION BY r.ano ORDER BY r.valor_contratado DESC) AS grupo_venda
    FROM rais_emp_marc r WHERE r.fornecedora = 1 AND r.porte = 'Micro'
  ),
  principais AS (SELECT cnpj_estab, ano FROM ranked WHERE grupo_venda = 1),
  base AS (
    SELECT r.*, CASE WHEN p.cnpj_estab IS NOT NULL THEN 1 ELSE 0 END AS principal
    FROM rais_emp_marc r LEFT JOIN principais p USING (cnpj_estab, ano)
    WHERE r.porte = 'Micro'
      AND (p.cnpj_estab IS NOT NULL OR r.fornecedora = 0)
  ),
  base_celulas AS (
    SELECT * FROM base
    JOIN (SELECT ano, cnae_div FROM base GROUP BY 1,2
          HAVING SUM(principal)>=1 AND SUM(1-principal)>=1) USING (ano, cnae_div)
  ),
  agg AS (
    SELECT ano, principal,
      SUM(soma_remun_f) AS soma_remun_f, SUM(n_mulheres) AS n_mulheres,
      SUM(soma_remun_m) AS soma_remun_m, SUM(n_homens)   AS n_homens
    FROM base_celulas GROUP BY ano, principal
  ),
  ratio AS (SELECT ano, principal, soma_remun_f, n_mulheres, soma_remun_m, n_homens,
    ROUND(soma_remun_f/NULLIF(n_mulheres,0),2) AS remun_media_f,
    ROUND(soma_remun_m/NULLIF(n_homens,0),2)   AS remun_media_m,
    (soma_remun_f/NULLIF(n_mulheres,0))/NULLIF(soma_remun_m/NULLIF(n_homens,0),0) AS ratio_f_m
  FROM agg)
  SELECT ano,
    MAX(CASE WHEN principal=1 THEN n_mulheres   END) AS princ_n_mulheres,
    MAX(CASE WHEN principal=1 THEN n_homens     END) AS princ_n_homens,
    MAX(CASE WHEN principal=1 THEN remun_media_f END) AS princ_remun_media_f,
    MAX(CASE WHEN principal=1 THEN remun_media_m END) AS princ_remun_media_m,
    MAX(CASE WHEN principal=1 THEN ratio_f_m    END) AS princ_ratio_f_m,
    MAX(CASE WHEN principal=0 THEN n_mulheres   END) AS ref_n_mulheres,
    MAX(CASE WHEN principal=0 THEN n_homens     END) AS ref_n_homens,
    MAX(CASE WHEN principal=0 THEN remun_media_f END) AS ref_remun_media_f,
    MAX(CASE WHEN principal=0 THEN remun_media_m END) AS ref_remun_media_m,
    MAX(CASE WHEN principal=0 THEN ratio_f_m    END) AS ref_ratio_f_m,
    MAX(CASE WHEN principal=1 THEN ratio_f_m END)
      /NULLIF(MAX(CASE WHEN principal=0 THEN ratio_f_m END),0) AS s3_ql_salarial_genero_micro
  FROM ratio GROUP BY ano ORDER BY ano
"))

# ── S4 ──────────────────────────────────────────────────────────────────────────
s4_ql_participacao_feminina <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora, SUM(r.n_mulheres) AS num, SUM(r.n_vinculos) AS den
    FROM rais_emp_marc r {estrato_filtro} GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
    MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
    MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
      AS s4_ql_participacao_feminina
  FROM pct GROUP BY ano ORDER BY ano
"))
cat("\nS4 — QL Participação Feminina:\n"); print(s4_ql_participacao_feminina)

s4_ql_participacao_feminina_2 <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_mulheres) AS n_mulheres, SUM(r.n_vinculos) AS n_vinculos
    FROM rais_emp_marc r {estrato_filtro} GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, n_mulheres, n_vinculos,
    n_mulheres*1.0/NULLIF(n_vinculos,0) AS pct_mulheres FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN n_mulheres  END) AS forn_n_mulheres,
    MAX(CASE WHEN fornecedora=1 THEN n_vinculos  END) AS forn_n_vinculos,
    ROUND(MAX(CASE WHEN fornecedora=1 THEN pct_mulheres END)*100,2) AS forn_pct_mulheres,
    MAX(CASE WHEN fornecedora=0 THEN n_mulheres  END) AS ref_n_mulheres,
    MAX(CASE WHEN fornecedora=0 THEN n_vinculos  END) AS ref_n_vinculos,
    ROUND(MAX(CASE WHEN fornecedora=0 THEN pct_mulheres END)*100,2) AS ref_pct_mulheres,
    MAX(CASE WHEN fornecedora=1 THEN pct_mulheres END)
      /NULLIF(MAX(CASE WHEN fornecedora=0 THEN pct_mulheres END),0) AS s4_ql_participacao_feminina
  FROM pct GROUP BY ano ORDER BY ano
"))

# ── S6 ──────────────────────────────────────────────────────────────────────────
s6_ql_mulheres_direcao <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_mulheres_chefia) AS num, SUM(r.n_chefia) AS den
    FROM rais_emp_marc r {estrato_filtro} WHERE r.n_chefia > 0
    GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
    MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
    MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
      AS s6_ql_mulheres_direcao
  FROM pct GROUP BY ano ORDER BY ano
"))
cat("\nS6 — QL Mulheres em Direção:\n"); print(s6_ql_mulheres_direcao)

s6_ql_mulheres_direcao_2 <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_mulheres_chefia) AS n_mulheres_chefia, SUM(r.n_chefia) AS n_chefia
    FROM rais_emp_marc r {estrato_filtro} WHERE r.n_chefia > 0
    GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, n_mulheres_chefia, n_chefia,
    n_mulheres_chefia*1.0/NULLIF(n_chefia,0) AS pct_mulheres_chefia FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN n_mulheres_chefia END) AS forn_n_mulheres_chefia,
    MAX(CASE WHEN fornecedora=1 THEN n_chefia          END) AS forn_n_chefia,
    ROUND(MAX(CASE WHEN fornecedora=1 THEN pct_mulheres_chefia END)*100,2) AS forn_pct_mulheres_chefia,
    MAX(CASE WHEN fornecedora=0 THEN n_mulheres_chefia END) AS ref_n_mulheres_chefia,
    MAX(CASE WHEN fornecedora=0 THEN n_chefia          END) AS ref_n_chefia,
    ROUND(MAX(CASE WHEN fornecedora=0 THEN pct_mulheres_chefia END)*100,2) AS ref_pct_mulheres_chefia,
    MAX(CASE WHEN fornecedora=1 THEN pct_mulheres_chefia END)
      /NULLIF(MAX(CASE WHEN fornecedora=0 THEN pct_mulheres_chefia END),0) AS s6_ql_mulheres_direcao
  FROM pct GROUP BY ano ORDER BY ano
"))

# ── S7 ──────────────────────────────────────────────────────────────────────────
s7_ql_participacao_negros <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_negros) AS num, SUM(r.n_raca_decl) AS den
    FROM rais_emp_marc r {estrato_filtro} GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
    MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
    MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
      AS s7_ql_participacao_negros
  FROM pct GROUP BY ano ORDER BY ano
"))
cat("\nS7 — QL Inclusão Racial:\n"); print(s7_ql_participacao_negros)

s7_ql_participacao_negros_2 <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_negros) AS n_negros, SUM(r.n_raca_decl) AS n_raca_decl
    FROM rais_emp_marc r {estrato_filtro} GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, n_negros, n_raca_decl,
    n_negros*1.0/NULLIF(n_raca_decl,0) AS pct_negros FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN n_negros    END) AS forn_n_negros,
    MAX(CASE WHEN fornecedora=1 THEN n_raca_decl END) AS forn_n_raca_decl,
    ROUND(MAX(CASE WHEN fornecedora=1 THEN pct_negros END)*100,2) AS forn_pct_negros,
    MAX(CASE WHEN fornecedora=0 THEN n_negros    END) AS ref_n_negros,
    MAX(CASE WHEN fornecedora=0 THEN n_raca_decl END) AS ref_n_raca_decl,
    ROUND(MAX(CASE WHEN fornecedora=0 THEN pct_negros END)*100,2) AS ref_pct_negros,
    MAX(CASE WHEN fornecedora=1 THEN pct_negros END)
      /NULLIF(MAX(CASE WHEN fornecedora=0 THEN pct_negros END),0) AS s7_ql_participacao_negros
  FROM pct GROUP BY ano ORDER BY ano
"))

# ── S8 ──────────────────────────────────────────────────────────────────────────
s8_ql_salarial_racial <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.soma_remun_negros) AS sn, SUM(r.n_negros)  AS nn,
    SUM(r.soma_remun_brancos) AS sb, SUM(r.n_brancos) AS nb
    FROM rais_emp_marc r {estrato_filtro} GROUP BY r.ano, r.fornecedora),
  ratio AS (SELECT ano, fornecedora,
    (sn/NULLIF(nn,0))/NULLIF(sb/NULLIF(nb,0),0) AS ratio_n_b FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN ratio_n_b END) AS ratio_forn,
    MAX(CASE WHEN fornecedora=0 THEN ratio_n_b END) AS ratio_ref,
    MAX(CASE WHEN fornecedora=1 THEN ratio_n_b END)
      /NULLIF(MAX(CASE WHEN fornecedora=0 THEN ratio_n_b END),0) AS s8_ql_salarial_racial
  FROM ratio GROUP BY ano ORDER BY ano
"))
cat("\nS8 — QL Igualdade Salarial Racial:\n"); print(s8_ql_salarial_racial)

s8_ql_salarial_racial_2 <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.soma_remun_negros) AS soma_remun_negros,  SUM(r.n_negros)  AS n_negros,
    SUM(r.soma_remun_brancos) AS soma_remun_brancos, SUM(r.n_brancos) AS n_brancos
    FROM rais_emp_marc r {estrato_filtro} GROUP BY r.ano, r.fornecedora),
  ratio AS (SELECT ano, fornecedora,
    soma_remun_negros, n_negros, soma_remun_brancos, n_brancos,
    ROUND(soma_remun_negros/NULLIF(n_negros,0),2)   AS remun_media_negros,
    ROUND(soma_remun_brancos/NULLIF(n_brancos,0),2) AS remun_media_brancos,
    (soma_remun_negros/NULLIF(n_negros,0))
      /NULLIF(soma_remun_brancos/NULLIF(n_brancos,0),0) AS ratio_n_b FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN n_negros           END) AS forn_n_negros,
    MAX(CASE WHEN fornecedora=1 THEN n_brancos          END) AS forn_n_brancos,
    MAX(CASE WHEN fornecedora=1 THEN remun_media_negros  END) AS forn_remun_media_negros,
    MAX(CASE WHEN fornecedora=1 THEN remun_media_brancos END) AS forn_remun_media_brancos,
    MAX(CASE WHEN fornecedora=1 THEN ratio_n_b          END) AS forn_ratio_negros_brancos,
    MAX(CASE WHEN fornecedora=0 THEN n_negros           END) AS ref_n_negros,
    MAX(CASE WHEN fornecedora=0 THEN n_brancos          END) AS ref_n_brancos,
    MAX(CASE WHEN fornecedora=0 THEN remun_media_negros  END) AS ref_remun_media_negros,
    MAX(CASE WHEN fornecedora=0 THEN remun_media_brancos END) AS ref_remun_media_brancos,
    MAX(CASE WHEN fornecedora=0 THEN ratio_n_b          END) AS ref_ratio_negros_brancos,
    MAX(CASE WHEN fornecedora=1 THEN ratio_n_b END)
      /NULLIF(MAX(CASE WHEN fornecedora=0 THEN ratio_n_b END),0) AS s8_ql_salarial_racial
  FROM ratio GROUP BY ano ORDER BY ano
"))

# ── S9 ──────────────────────────────────────────────────────────────────────────
s9_ql_negros_chefia <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_negros_chefia) AS num, SUM(r.n_chefia_raca_decl) AS den
    FROM rais_emp_marc r {estrato_filtro} WHERE r.n_chefia_raca_decl > 0
    GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
    MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
    MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
      AS s9_ql_negros_chefia
  FROM pct GROUP BY ano ORDER BY ano
"))
cat("\nS9 — QL Negros em Chefia:\n"); print(s9_ql_negros_chefia)

s9_ql_negros_chefia_2 <- dbGetQuery(con, glue("
  WITH agg AS (SELECT r.ano, r.fornecedora,
    SUM(r.n_negros_chefia) AS n_negros_chefia, SUM(r.n_chefia_raca_decl) AS n_chefia_raca_decl
    FROM rais_emp_marc r {estrato_filtro} WHERE r.n_chefia_raca_decl > 0
    GROUP BY r.ano, r.fornecedora),
  pct AS (SELECT ano, fornecedora, n_negros_chefia, n_chefia_raca_decl,
    n_negros_chefia*1.0/NULLIF(n_chefia_raca_decl,0) AS pct_negros_chefia FROM agg)
  SELECT ano,
    MAX(CASE WHEN fornecedora=1 THEN n_negros_chefia    END) AS forn_n_negros_chefia,
    MAX(CASE WHEN fornecedora=1 THEN n_chefia_raca_decl END) AS forn_n_chefia_raca_decl,
    ROUND(MAX(CASE WHEN fornecedora=1 THEN pct_negros_chefia END)*100,2) AS forn_pct_negros_chefia,
    MAX(CASE WHEN fornecedora=0 THEN n_negros_chefia    END) AS ref_n_negros_chefia,
    MAX(CASE WHEN fornecedora=0 THEN n_chefia_raca_decl END) AS ref_n_chefia_raca_decl,
    ROUND(MAX(CASE WHEN fornecedora=0 THEN pct_negros_chefia END)*100,2) AS ref_pct_negros_chefia,
    MAX(CASE WHEN fornecedora=1 THEN pct_negros_chefia END)
      /NULLIF(MAX(CASE WHEN fornecedora=0 THEN pct_negros_chefia END),0) AS s9_ql_negros_chefia
  FROM pct GROUP BY ano ORDER BY ano
"))

# ── S13 ─────────────────────────────────────────────────────────────────────────
s13_focalizacao_inclusivas <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT r.*,
      r.n_mulheres*1.0/NULLIF(r.n_vinculos,0)  AS pct_mulheres_emp,
      r.n_negros*1.0/NULLIF(r.n_raca_decl,0)   AS pct_negros_emp,
      r.n_pcd*1.0/NULLIF(r.n_vinculos,0)        AS pct_pcd_emp
    FROM rais_emp_marc r {estrato_filtro}
  ),
  medianas AS (
    SELECT ano, cnae_div,
      MEDIAN(pct_mulheres_emp) AS med_mulheres,
      MEDIAN(pct_negros_emp)   AS med_negros,
      MEDIAN(pct_pcd_emp)      AS med_pcd
    FROM base GROUP BY 1, 2
  ),
  marcado AS (
    SELECT b.*,
      CASE WHEN b.pct_mulheres_emp >= m.med_mulheres
             OR b.pct_negros_emp   >= m.med_negros
             OR (b.n_pcd > 0 AND b.pct_pcd_emp >= m.med_pcd)
           THEN 1 ELSE 0 END AS inclusiva
    FROM base b JOIN medianas m USING (ano, cnae_div)
  )
  SELECT ano,
    COUNT(*) AS n_estab, SUM(inclusiva) AS n_inclusivas,
    ROUND(100.0*SUM(inclusiva)/COUNT(*),1) AS pct_inclusivas,
    SUM(CASE WHEN fornecedora=1 AND inclusiva=1 THEN valor_contratado ELSE 0 END)
      /NULLIF(SUM(CASE WHEN fornecedora=1 THEN valor_contratado END),0) AS pct_compras_inclusivas,
    SUM(CASE WHEN inclusiva=1 THEN n_vinculos ELSE 0 END)*1.0
      /NULLIF(SUM(n_vinculos),0) AS pct_mercado_inclusivas,
    (SUM(CASE WHEN fornecedora=1 AND inclusiva=1 THEN valor_contratado ELSE 0 END)
      /NULLIF(SUM(CASE WHEN fornecedora=1 THEN valor_contratado END),0))
      /NULLIF(SUM(CASE WHEN inclusiva=1 THEN n_vinculos ELSE 0 END)*1.0
      /NULLIF(SUM(n_vinculos),0),0) AS s13_indice_focalizacao
  FROM marcado GROUP BY ano ORDER BY ano
"))
cat("\nS13 — Índice de Focalização Empresas Inclusivas:\n"); print(s13_focalizacao_inclusivas)

# ── S14 — usa cnpj_estab como chave (diferença em relação ao script principal) ──
calcular_s14 <- function(limiar) {
  ntile_campeas <- as.integer(1 / limiar)
  nome_col      <- glue("s14_ql_formal_ampliado_{limiar * 100}pct")

  dbGetQuery(con, glue("
    WITH ranked AS (
      SELECT r.cnpj_estab, r.ano,
        NTILE({ntile_campeas}) OVER (PARTITION BY r.ano ORDER BY r.valor_contratado DESC) AS grupo_venda
      FROM rais_emp_marc r WHERE r.fornecedora = 1
    ),
    campeas AS (SELECT cnpj_estab, ano FROM ranked WHERE grupo_venda = 1),
    base AS (
      SELECT r.*, CASE WHEN c.cnpj_estab IS NOT NULL THEN 1 ELSE 0 END AS campea
      FROM rais_emp_marc r LEFT JOIN campeas c USING (cnpj_estab, ano)
      WHERE r.fornecedora = 0 OR c.cnpj_estab IS NOT NULL
    ),
    base_celulas AS (
      SELECT * FROM base
      JOIN (SELECT ano, cnae_div FROM base GROUP BY 1,2
            HAVING SUM(campea)>=1 AND SUM(1-campea)>=1) USING (ano, cnae_div)
    ),
    agg AS (SELECT ano, campea, SUM(n_formal_ampliado) AS num, SUM(n_vinculos) AS den
      FROM base_celulas GROUP BY ano, campea),
    pct AS (SELECT ano, campea, num/NULLIF(den,0) AS p FROM agg)
    SELECT ano,
      MAX(CASE WHEN campea=1 THEN p END) AS pct_campeas,
      MAX(CASE WHEN campea=0 THEN p END) AS pct_ref,
      MAX(CASE WHEN campea=1 THEN p END)/NULLIF(MAX(CASE WHEN campea=0 THEN p END),0)
        AS {nome_col}
    FROM pct GROUP BY ano ORDER BY ano
  "))
}

s14_ql_formal_10pct <- calcular_s14(PCT_CAMPEAS_10)
s14_ql_formal_20pct <- calcular_s14(PCT_CAMPEAS_20)
cat("\nS14 — campeãs top 10%:\n"); print(s14_ql_formal_10pct)
cat("\nS14 — campeãs top 20%:\n"); print(s14_ql_formal_20pct)

s14_perfil_campeas <- dbGetQuery(con, glue("
  WITH ranked AS (
    SELECT r.cnpj_estab, r.ano, r.valor_contratado,
      NTILE(10) OVER (PARTITION BY r.ano ORDER BY r.valor_contratado DESC) AS grupo
    FROM rais_emp_marc r WHERE r.fornecedora = 1
  )
  SELECT r.ano,
    SUM(CASE WHEN rk.grupo=1 THEN 1 ELSE 0 END) AS n_campeas_10pct,
    COUNT(*) AS n_forn_total,
    ROUND(100.0*SUM(CASE WHEN rk.grupo=1 THEN rk.valor_contratado ELSE 0 END)/SUM(rk.valor_contratado),1)
      AS pct_valor_campeas,
    ROUND(SUM(CASE WHEN rk.grupo=1 THEN r.n_vinculos ELSE 0 END)*1.0
      /NULLIF(SUM(CASE WHEN rk.grupo=1 THEN 1 ELSE 0 END),0),0) AS media_vinc_campeas,
    ROUND(SUM(CASE WHEN rk.grupo!=1 THEN r.n_vinculos ELSE 0 END)*1.0
      /NULLIF(SUM(CASE WHEN rk.grupo!=1 THEN 1 ELSE 0 END),0),0) AS media_vinc_demais
  FROM ranked rk JOIN rais_emp_marc r USING (cnpj_estab, ano)
  GROUP BY r.ano ORDER BY r.ano
"))
cat("\nS14 — perfil campeãs (top 10%):\n"); print(s14_perfil_campeas)

# ================================================================================
# S16 — QL Igualdade Salarial de Gênero — Pequenas Empresas (ME/EPP)
# S17 — QL Igualdade Salarial de Gênero — Demais Empresas
#
# Fórmula: QL = (razão salarial F/M fornecedoras do segmento)
#               / (razão salarial F/M mercado do mesmo segmento)
# Razão F/M = remuneração média mulheres / remuneração média homens
#
# S16 — segmento ME/EPP:
#   Fornecedoras: CNPJ no BDNCP com r_porte_fornecedor_id IN ('1','2')
#   Mercado ref:  RAIS não-fornecedoras com porte SEBRAE IN ('Micro','Pequena')
#
# S17 — segmento Demais:
#   Fornecedoras: CNPJ no BDNCP com r_porte_fornecedor_nome = 'Demais'
#   Mercado ref:  RAIS não-fornecedoras com porte SEBRAE IN ('Media','Grande')
#
# Ambos aplicam estratificação por cnae_div (células com contrafactual).
# ================================================================================

cat("\n[S16/S17] Criando tabelas de CNPJs por segmento de porte...\n")

dbExecute(con, glue("
  CREATE OR REPLACE TABLE cnpjs_pequenas AS
  SELECT DISTINCT i_cod_fornecedor AS cnpj_estab, YEAR(r_data_resultado) AS ano
  FROM bdncp
  WHERE r_porte_fornecedor_id IN ('1', '2')
    AND YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND REGEXP_MATCHES(i_cod_fornecedor, '^[0-9]{{14}}$')
"))

dbExecute(con, glue("
  CREATE OR REPLACE TABLE cnpjs_demais AS
  SELECT DISTINCT i_cod_fornecedor AS cnpj_estab, YEAR(r_data_resultado) AS ano
  FROM bdncp
  WHERE r_porte_fornecedor_nome = 'Demais'
    AND YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND REGEXP_MATCHES(i_cod_fornecedor, '^[0-9]{{14}}$')
"))

cat("  [ok] cnpjs_pequenas e cnpjs_demais criadas\n")
print(dbGetQuery(con, glue("
  SELECT p.ano,
    COUNT(DISTINCT p.cnpj_estab) AS n_cnpjs_pe,
    COUNT(DISTINCT d.cnpj_estab) AS n_cnpjs_demais
  FROM cnpjs_pequenas p
  FULL JOIN cnpjs_demais d USING (ano)
  GROUP BY p.ano ORDER BY p.ano
")))

# ── S16 ─────────────────────────────────────────────────────────────────────────
s16_ql_salarial_genero_pe <- dbGetQuery(con, glue("
  WITH forn_pe AS (
    SELECT r.*, 1 AS grupo
    FROM rais_emp_marc r
    JOIN cnpjs_pequenas cp USING (cnpj_estab, ano)
    WHERE r.fornecedora = 1
  ),
  ref_pe AS (
    SELECT r.*, 0 AS grupo
    FROM rais_emp_marc r
    WHERE r.fornecedora = 0 AND r.porte IN ('Micro', 'Pequena')
  ),
  combined AS (SELECT * FROM forn_pe UNION ALL SELECT * FROM ref_pe),
  filtrado AS (
    SELECT * FROM combined
    JOIN (
      SELECT ano, cnae_div FROM combined GROUP BY 1, 2
      HAVING SUM(CASE WHEN grupo=1 THEN 1 ELSE 0 END) >= 1
         AND SUM(CASE WHEN grupo=0 THEN 1 ELSE 0 END) >= 1
    ) USING (ano, cnae_div)
  ),
  agg AS (
    SELECT ano, grupo,
      SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
      SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
    FROM filtrado GROUP BY ano, grupo
  ),
  ratio AS (
    SELECT ano, grupo,
      (sf / NULLIF(nf,0)) / NULLIF(sm / NULLIF(nm,0), 0) AS ratio_f_m
    FROM agg
  )
  SELECT ano,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m END) AS ratio_forn_pe,
    MAX(CASE WHEN grupo=0 THEN ratio_f_m END) AS ratio_ref_pe,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m END)
      / NULLIF(MAX(CASE WHEN grupo=0 THEN ratio_f_m END), 0) AS s16_ql_salarial_genero_pe
  FROM ratio GROUP BY ano ORDER BY ano
"))
cat("\nS16 — QL Igualdade Salarial Gênero (ME/EPP):\n"); print(s16_ql_salarial_genero_pe)

s16_ql_salarial_genero_pe_2 <- dbGetQuery(con, glue("
  WITH forn_pe AS (
    SELECT r.*, 1 AS grupo
    FROM rais_emp_marc r
    JOIN cnpjs_pequenas cp USING (cnpj_estab, ano)
    WHERE r.fornecedora = 1
  ),
  ref_pe AS (
    SELECT r.*, 0 AS grupo
    FROM rais_emp_marc r
    WHERE r.fornecedora = 0 AND r.porte IN ('Micro', 'Pequena')
  ),
  combined AS (SELECT * FROM forn_pe UNION ALL SELECT * FROM ref_pe),
  filtrado AS (
    SELECT * FROM combined
    JOIN (
      SELECT ano, cnae_div FROM combined GROUP BY 1, 2
      HAVING SUM(CASE WHEN grupo=1 THEN 1 ELSE 0 END) >= 1
         AND SUM(CASE WHEN grupo=0 THEN 1 ELSE 0 END) >= 1
    ) USING (ano, cnae_div)
  ),
  agg AS (
    SELECT ano, grupo,
      SUM(n_mulheres) AS n_mulheres, SUM(n_homens) AS n_homens,
      SUM(soma_remun_f) AS soma_remun_f, SUM(soma_remun_m) AS soma_remun_m
    FROM filtrado GROUP BY ano, grupo
  ),
  ratio AS (
    SELECT ano, grupo, n_mulheres, n_homens,
      ROUND(soma_remun_f / NULLIF(n_mulheres,0), 2) AS remun_media_f,
      ROUND(soma_remun_m / NULLIF(n_homens,0),   2) AS remun_media_m,
      (soma_remun_f / NULLIF(n_mulheres,0))
        / NULLIF(soma_remun_m / NULLIF(n_homens,0), 0) AS ratio_f_m
    FROM agg
  )
  SELECT ano,
    MAX(CASE WHEN grupo=1 THEN n_mulheres   END) AS forn_n_mulheres,
    MAX(CASE WHEN grupo=1 THEN n_homens     END) AS forn_n_homens,
    MAX(CASE WHEN grupo=1 THEN remun_media_f END) AS forn_remun_media_f,
    MAX(CASE WHEN grupo=1 THEN remun_media_m END) AS forn_remun_media_m,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m    END) AS forn_ratio_f_m,
    MAX(CASE WHEN grupo=0 THEN n_mulheres   END) AS ref_n_mulheres,
    MAX(CASE WHEN grupo=0 THEN n_homens     END) AS ref_n_homens,
    MAX(CASE WHEN grupo=0 THEN remun_media_f END) AS ref_remun_media_f,
    MAX(CASE WHEN grupo=0 THEN remun_media_m END) AS ref_remun_media_m,
    MAX(CASE WHEN grupo=0 THEN ratio_f_m    END) AS ref_ratio_f_m,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m END)
      / NULLIF(MAX(CASE WHEN grupo=0 THEN ratio_f_m END), 0) AS s16_ql_salarial_genero_pe
  FROM ratio GROUP BY ano ORDER BY ano
"))

# ── S17 ─────────────────────────────────────────────────────────────────────────
s17_ql_salarial_genero_demais <- dbGetQuery(con, glue("
  WITH forn_demais AS (
    SELECT r.*, 1 AS grupo
    FROM rais_emp_marc r
    JOIN cnpjs_demais cd USING (cnpj_estab, ano)
    WHERE r.fornecedora = 1
  ),
  ref_demais AS (
    SELECT r.*, 0 AS grupo
    FROM rais_emp_marc r
    WHERE r.fornecedora = 0 AND r.porte IN ('Media', 'Grande')
  ),
  combined AS (SELECT * FROM forn_demais UNION ALL SELECT * FROM ref_demais),
  filtrado AS (
    SELECT * FROM combined
    JOIN (
      SELECT ano, cnae_div FROM combined GROUP BY 1, 2
      HAVING SUM(CASE WHEN grupo=1 THEN 1 ELSE 0 END) >= 1
         AND SUM(CASE WHEN grupo=0 THEN 1 ELSE 0 END) >= 1
    ) USING (ano, cnae_div)
  ),
  agg AS (
    SELECT ano, grupo,
      SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
      SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
    FROM filtrado GROUP BY ano, grupo
  ),
  ratio AS (
    SELECT ano, grupo,
      (sf / NULLIF(nf,0)) / NULLIF(sm / NULLIF(nm,0), 0) AS ratio_f_m
    FROM agg
  )
  SELECT ano,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m END) AS ratio_forn_demais,
    MAX(CASE WHEN grupo=0 THEN ratio_f_m END) AS ratio_ref_demais,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m END)
      / NULLIF(MAX(CASE WHEN grupo=0 THEN ratio_f_m END), 0) AS s17_ql_salarial_genero_demais
  FROM ratio GROUP BY ano ORDER BY ano
"))
cat("\nS17 — QL Igualdade Salarial Gênero (Demais):\n"); print(s17_ql_salarial_genero_demais)

s17_ql_salarial_genero_demais_2 <- dbGetQuery(con, glue("
  WITH forn_demais AS (
    SELECT r.*, 1 AS grupo
    FROM rais_emp_marc r
    JOIN cnpjs_demais cd USING (cnpj_estab, ano)
    WHERE r.fornecedora = 1
  ),
  ref_demais AS (
    SELECT r.*, 0 AS grupo
    FROM rais_emp_marc r
    WHERE r.fornecedora = 0 AND r.porte IN ('Media', 'Grande')
  ),
  combined AS (SELECT * FROM forn_demais UNION ALL SELECT * FROM ref_demais),
  filtrado AS (
    SELECT * FROM combined
    JOIN (
      SELECT ano, cnae_div FROM combined GROUP BY 1, 2
      HAVING SUM(CASE WHEN grupo=1 THEN 1 ELSE 0 END) >= 1
         AND SUM(CASE WHEN grupo=0 THEN 1 ELSE 0 END) >= 1
    ) USING (ano, cnae_div)
  ),
  agg AS (
    SELECT ano, grupo,
      SUM(n_mulheres) AS n_mulheres, SUM(n_homens) AS n_homens,
      SUM(soma_remun_f) AS soma_remun_f, SUM(soma_remun_m) AS soma_remun_m
    FROM filtrado GROUP BY ano, grupo
  ),
  ratio AS (
    SELECT ano, grupo, n_mulheres, n_homens,
      ROUND(soma_remun_f / NULLIF(n_mulheres,0), 2) AS remun_media_f,
      ROUND(soma_remun_m / NULLIF(n_homens,0),   2) AS remun_media_m,
      (soma_remun_f / NULLIF(n_mulheres,0))
        / NULLIF(soma_remun_m / NULLIF(n_homens,0), 0) AS ratio_f_m
    FROM agg
  )
  SELECT ano,
    MAX(CASE WHEN grupo=1 THEN n_mulheres    END) AS forn_n_mulheres,
    MAX(CASE WHEN grupo=1 THEN n_homens      END) AS forn_n_homens,
    MAX(CASE WHEN grupo=1 THEN remun_media_f  END) AS forn_remun_media_f,
    MAX(CASE WHEN grupo=1 THEN remun_media_m  END) AS forn_remun_media_m,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m     END) AS forn_ratio_f_m,
    MAX(CASE WHEN grupo=0 THEN n_mulheres    END) AS ref_n_mulheres,
    MAX(CASE WHEN grupo=0 THEN n_homens      END) AS ref_n_homens,
    MAX(CASE WHEN grupo=0 THEN remun_media_f  END) AS ref_remun_media_f,
    MAX(CASE WHEN grupo=0 THEN remun_media_m  END) AS ref_remun_media_m,
    MAX(CASE WHEN grupo=0 THEN ratio_f_m     END) AS ref_ratio_f_m,
    MAX(CASE WHEN grupo=1 THEN ratio_f_m END)
      / NULLIF(MAX(CASE WHEN grupo=0 THEN ratio_f_m END), 0) AS s17_ql_salarial_genero_demais
  FROM ratio GROUP BY ano ORDER BY ano
"))

# ================================================================================
# EXPORTAÇÃO
# ================================================================================

padronizar <- function(df, cod, nome, col_ql = NULL) {
  if (is.null(col_ql)) col_ql <- names(df)[ncol(df)]
  data.frame(cod = cod, indicador = nome, ano = df$ano,
             valor_ql = df[[col_ql]], stringsAsFactors = FALSE)
}

resumo_simples <- rbind(
  padronizar(s3_ql_salarial_genero_micro_10pct, "S3_10pct", "QL Igualdade Salarial Genero (Micro) - principais top 10%"),
  padronizar(s3_ql_salarial_genero_micro_20pct, "S3_20pct", "QL Igualdade Salarial Genero (Micro) - principais top 20%"),
  padronizar(s4_ql_participacao_feminina, "S4", "QL Participacao Feminina"),
  padronizar(s6_ql_mulheres_direcao,      "S6", "QL Mulheres em Direcao"),
  padronizar(s7_ql_participacao_negros,   "S7", "QL Inclusao Racial"),
  padronizar(s8_ql_salarial_racial,       "S8", "QL Igualdade Salarial Racial"),
  padronizar(s9_ql_negros_chefia,         "S9", "QL Negros em Chefia"),
  padronizar(s13_focalizacao_inclusivas,  "S13", "Indice Focalizacao Empresas Inclusivas",
             col_ql = "s13_indice_focalizacao"),
  padronizar(s14_ql_formal_10pct,  "S14_10pct", "QL Formalizacao Ampliada - Campeas top 10%"),
  padronizar(s14_ql_formal_20pct,  "S14_20pct", "QL Formalizacao Ampliada - Campeas top 20%"),
  padronizar(s16_ql_salarial_genero_pe,     "S16", "QL Igualdade Salarial Genero - ME/EPP",
             col_ql = "s16_ql_salarial_genero_pe"),
  padronizar(s17_ql_salarial_genero_demais, "S17", "QL Igualdade Salarial Genero - Demais",
             col_ql = "s17_ql_salarial_genero_demais")
)

cat("\n====== RESUMO (CNPJ completo) ======\n")
print(resumo_simples)

xlsx_path <- here("tasks", "indicadores-encp", "outputs", "indicadores_sociais_rais_cnpj_comp.xlsx")

write_xlsx(
  list(
    "Resumo"                     = resumo_simples,
    "Cobertura_BDNCP_RAIS"       = cobertura_match,
    "S3_salarial_micro_10pct"    = s3_ql_salarial_genero_micro_10pct,
    "S3_salarial_micro_20pct"    = s3_ql_salarial_genero_micro_20pct,
    "S3_cols"                    = s3_ql_salarial_genero_micro_2,
    "S4_part_feminina"           = s4_ql_participacao_feminina,
    "S4_cols"                    = s4_ql_participacao_feminina_2,
    "S6_mulheres_direcao"        = s6_ql_mulheres_direcao,
    "S6_cols"                    = s6_ql_mulheres_direcao_2,
    "S7_part_negros"             = s7_ql_participacao_negros,
    "S7_cols"                    = s7_ql_participacao_negros_2,
    "S8_salarial_racial"         = s8_ql_salarial_racial,
    "S8_cols"                    = s8_ql_salarial_racial_2,
    "S9_negros_chefia"           = s9_ql_negros_chefia,
    "S9_cols"                    = s9_ql_negros_chefia_2,
    "S13_focalizacao"            = s13_focalizacao_inclusivas,
    "S14_formal_10pct"           = s14_ql_formal_10pct,
    "S14_formal_20pct"           = s14_ql_formal_20pct,
    "S14_perfil_campeas"         = s14_perfil_campeas,
    "S16_salarial_pe"            = s16_ql_salarial_genero_pe,
    "S16_cols"                   = s16_ql_salarial_genero_pe_2,
    "S17_salarial_demais"        = s17_ql_salarial_genero_demais,
    "S17_cols"                   = s17_ql_salarial_genero_demais_2
  ),
  path = xlsx_path
)

cat(glue("\n[ok] Excel exportado: {xlsx_path}\n"))
