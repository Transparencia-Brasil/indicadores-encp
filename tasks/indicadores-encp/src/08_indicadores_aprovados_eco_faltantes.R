# ================================================================================
# 08_indicadores_aprovados_eco_faltantes.R
# Indicadores econômicos "faltantes" que exigem bases EXTERNAS ao BDNCP.
# Fonte de referência: Indicadores_Econômico, Social e Ambiental e Gestao 24-04-2026_Produto2.xlsx
# Guia metodológico: Indicadores_LQ_REGIC_Fornecedores_e_Valor_Homologado.pdf
#
# ── Indicadores calculados nesta etapa ──────────────────────────────────────
#   E1  LQ de Fornecedores por Hierarquia Urbana (REGIC)
#        LQ_c = (Forn_c / Forn_BR) / (Pop_c / Pop_BR)
#   E2  LQ do Valor Homologado Médio dos Fornecedores por Hierarquia Urbana (REGIC)
#        LQ_c = (ValorHom_c / Forn_c) / (ValorHom_BR / Forn_BR)
#   c ∈ {Metrópole, Capital Regional, Centro Sub-regional, Centro de Zona, Centro Local}
#
# ── Diferido (estrutura já prevista, cálculo em etapa posterior) ─────────────
#   E3  Índice de Dependência Externa Ponderado (IDECP) — usa f_codigoCnae +
#       tipologia OCDE + coeficientes de importação. NÃO calculado aqui.
#
# ── Bases utilizadas ─────────────────────────────────────────────────────────
#   BDNCP (Executivo Federal): dados/bdncp_executivo_federal.parquet
#         fornecedor: i_cod_fornecedor (CNPJ), f_nomeMunicipio, f_ufSigla,
#         r_valor_total_homologado.
#   DTB/IBGE 2024 (crosswalk município→código IBGE): RELATORIO_DTB_BRASIL_2024_MUNICIPIOS.xls
#   REGIC 2018/IBGE (hierarquia urbana): baixada no script (cache em dados/auxiliares/)
#   População municipal/IBGE (SIDRA): baixada no script (cache) — Censo 2022
#         (tab. 4714) para 2023 e estimativas (tab. 6579) para 2024/2025.
#
#   Casamento: o BDNCP só tem NOME do município + sigla de UF (sem código IBGE).
#   Por isso casamos (município, UF) normalizados contra a DTB → código IBGE; e a
#   REGIC e a população são casadas por código IBGE. Ver PONTOS DE ATENÇÃO.
# ================================================================================

# ================================================================================
# PACOTES
# ================================================================================

library(DBI)
library(duckdb)
library(dplyr)
library(fs)
library(glue)
library(here)
library(openxlsx)
library(writexl)
library(readxl)     # lê .xls (DTB) e .xlsx (REGIC)
library(jsonlite)   # API SIDRA (população)

options(OutDec = ",")
options(scipen = 999)
options(timeout = 600)   # downloads IBGE podem demorar

# ================================================================================
# PARÂMETROS E CONFIGURAÇÕES
# ================================================================================

dir_aux <- here("dados", "auxiliares")
dir_ind <- here("tasks", "indicadores-encp", "outputs")
dir_create(dir_aux)
dir_create(dir_ind)

pqt_trat_path <- here("dados", "bdncp_executivo_federal.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)
if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06_tratamento_bdncp.R primeiro."))
}

# Crosswalk município → código IBGE (DTB 2024, em tasks/indicadores-encp/inputs/)
caminho_dtb <- here("tasks", "indicadores-encp", "inputs", "RELATORIO_DTB_BRASIL_2024_MUNICIPIOS.xls")

# REGIC 2018 — base tabular de municípios x hierarquia urbana (IBGE, geoftp)
regic_url   <- paste0("https://geoftp.ibge.gov.br/organizacao_do_territorio/divisao_regional/",
                      "regioes_de_influencia_das_cidades/",
                      "Regioes_de_influencia_das_cidades_2018_Resultados_definitivos/base_tabular/",
                      "REGIC2018_Municipios_Hierarquia_e_regiao.xlsx")
regic_cache <- file.path(dir_aux, "REGIC2018_Municipios_Hierarquia_e_regiao.xlsx")

# Anos da janela analítica do projeto
ANOS     <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

# A fonte de população por ano de compra é definida adiante (pop_fontes): 2023 usa
# o Censo 2022; 2024/2025 usam as estimativas (tab. 6579). Ver PONTO DE ATENÇÃO 03.

# ================================================================================
# CONEXÃO E VIEW (OutMGI = 0, idêntica ao script 08)
# ================================================================================

cat("\n==== Conexão ao bdncp_executivo_federal ====\n")
con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
  WHERE OutMGI = 0
"))
cat("[ok] View bdncp criada — OutMGI = 0 aplicado universalmente\n")

# Macro de normalização textual (igual em espírito ao norm_txt() do script 08, mas
# em SQL, para casar nomes de município dos DOIS lados com a MESMA regra):
# minúsculas, sem acento (strip_accents) e só [a-z0-9].
dbExecute(con, "
  CREATE MACRO norm(x) AS
    regexp_replace(strip_accents(lower(CAST(x AS VARCHAR))), '[^a-z0-9]', '', 'g')
")

# ================================================================================
# DENOMINADORES DE REFERÊNCIA: total homologado e fornecedores distintos por ano
# (mesma base e filtros dos cálculos: anos 2023-2025, valor > 0)
# ================================================================================

ref_por_ano <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)                 AS ano,
    COUNT(*)                               AS n_itens,
    COUNT(DISTINCT i_cod_fornecedor)       AS n_fornecedores,
    SUM(r_valor_total_homologado)          AS valor_total
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado IS NOT NULL
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))
cat("\nDenominadores de referência (por ano):\n")
print(ref_por_ano)

# ================================================================================
# ─── BASES AUXILIARES ─────────────────────────────────────────────────────────
# ================================================================================
#
###########################################################################################################
#PONTO DE ATENÇÃO 01: BDNCP NÃO TEM CÓDIGO IBGE DO MUNICÍPIO DO FORNECEDOR
# O BDNCP traz apenas f_nomeMunicipio + f_ufSigla, preenchidos pela API de dados
# abertos do COMPRAS.GOV.BR (módulo-fornecedor) no script 03, com ativo=true
# (cadastro do Compras.gov/SICAF, só fornecedores ativos).
# Para casar com a REGIC (que é por código IBGE), normalizo (município, UF) e cruzo
# com a DTB 2024 → código IBGE; depois REGIC e população entram por código IBGE.
# A junção por nome tem perda amostral (medida adiante; ver PONTO DE ATENÇÃO 08).
###########################################################################################################

# ── Mapa fixo das 27 UFs (código ↔ sigla ↔ nome) ─────────────────────────────
# A DTB traz UF como CÓDIGO (11, 35, ...); o BDNCP usa SIGLA (SP, MG, ...).
uf_map <- data.frame(
  uf_cod   = c(11,12,13,14,15,16,17,21,22,23,24,25,26,27,28,29,
               31,32,33,35,41,42,43,50,51,52,53),
  uf_sigla = c("RO","AC","AM","RR","PA","AP","TO","MA","PI","CE","RN","PB","PE","AL","SE","BA",
               "MG","ES","RJ","SP","PR","SC","RS","MS","MT","GO","DF"),
  stringsAsFactors = FALSE
)

# ── DTB 2024 — crosswalk (município, UF) → código IBGE 7 dígitos ──────────────
if (!file_exists(caminho_dtb)) {
  stop(glue("DTB não encontrada: {caminho_dtb}\nColoque RELATORIO_DTB_BRASIL_2024_MUNICIPIOS.xls em tasks/indicadores-encp/inputs/."))
}
dtb_raw <- readxl::read_excel(caminho_dtb)
dtb <- dtb_raw |>
  transmute(
    cod_ibge  = as.character(`Código Município Completo`),
    municipio = as.character(`Nome_Município`),
    uf_cod    = suppressWarnings(as.integer(UF))
  ) |>
  left_join(uf_map, by = "uf_cod") |>
  filter(!is.na(cod_ibge), !is.na(uf_sigla))
dbWriteTable(con, "dtb", dtb, overwrite = TRUE)
# Tabela normalizada (chave de casamento): (mun_norm, uf_sigla) → cod_ibge
dbExecute(con, "
  CREATE OR REPLACE TABLE dtb_n AS
  SELECT cod_ibge, uf_sigla, norm(municipio) AS mun_norm FROM dtb
")
cat(glue("\n[ok] DTB carregada: {nrow(dtb)} municípios\n"))

# ── REGIC 2018 — hierarquia urbana por código IBGE ───────────────────────────
if (!file_exists(regic_cache)) {
  cat("\nBaixando REGIC 2018 (IBGE)...\n")
  ok <- tryCatch({
    download.file(regic_url, regic_cache, mode = "wb", quiet = TRUE); TRUE
  }, error = function(e) FALSE)
  if (!ok || !file_exists(regic_cache)) {
    stop(glue(
      "Falha ao baixar a REGIC 2018.\nBaixe manualmente o arquivo:\n  {regic_url}\n",
      "e salve em:\n  {regic_cache}\ndepois rode o script novamente."))
  }
}
regic_raw <- readxl::read_excel(regic_cache, sheet = "Hierarquia e região")
# A coluna "Hierarquia 3" traz o código do nível (1A/1B/1C, 2A/2B/2C, 3A/3B,
# 4A/4B, 5), possivelmente com sufixo. O 1º caractere (dígito 1-5) define o grupo.
###########################################################################################################
#PONTO DE ATENÇÃO 02: HARMONIZAÇÃO NAS 5 CATEGORIAS PRINCIPAIS DA REGIC
# 1 (1A/1B/1C) → Metrópole; 2 → Capital Regional; 3 → Centro Sub-regional;
# 4 → Centro de Zona; 5 → Centro Local. Subníveis A/B/C são agregados.
###########################################################################################################
lvl <- substr(trimws(as.character(regic_raw[["Hierarquia 3"]])), 1, 1)
cat_map <- c("1" = "Metrópole", "2" = "Capital Regional", "3" = "Centro Sub-regional",
             "4" = "Centro de Zona", "5" = "Centro Local")
regic <- data.frame(
  cod_ibge  = as.character(regic_raw$codmun),
  categoria = unname(cat_map[lvl]),
  stringsAsFactors = FALSE
)
regic <- regic[!is.na(regic$categoria) & !is.na(regic$cod_ibge), ]
dbWriteTable(con, "regic", regic, overwrite = TRUE)
cat(glue("[ok] REGIC carregada: {nrow(regic)} municípios classificados\n"))
cat("Distribuição de municípios por categoria REGIC:\n")
print(table(regic$categoria))

# ── População municipal (SIDRA) por ano ──────────────────────────────────────
# Função genérica: baixa população por município de uma tabela/variável/período do
# SIDRA, com cache local. D1C = código IBGE 7 díg.; V = valor (população).
fetch_pop_sidra <- function(tabela, variavel, periodo) {
  cache <- file.path(dir_aux, glue("pop_sidra_{tabela}_{periodo}.csv"))
  if (file_exists(cache)) {
    return(read.csv(cache, colClasses = c(cod_ibge = "character")))
  }
  url <- glue("https://apisidra.ibge.gov.br/values/t/{tabela}/n6/all/v/{variavel}/p/{periodo}")
  j <- tryCatch(jsonlite::fromJSON(url), error = function(e) NULL)
  if (is.null(j) || nrow(j) < 2) {
    stop(glue("Falha ao baixar população SIDRA (tabela {tabela}, período {periodo}).\n",
              "Verifique a internet ou baixe manualmente e salve em {cache} ",
              "(colunas: cod_ibge, populacao)."))
  }
  j <- j[-1, , drop = FALSE]   # 1ª linha é cabeçalho de rótulos
  d <- data.frame(
    cod_ibge  = as.character(j$D1C),
    populacao = suppressWarnings(as.numeric(j$V)),
    stringsAsFactors = FALSE
  )
  d <- d[!is.na(d$populacao), ]
  write.csv(d, cache, row.names = FALSE)
  d
}

# Fonte de população por ano de compra (ver PONTO DE ATENÇÃO 03):
#   2023 → CENSO 2022 (tab. 4714, var. 93) — não há estimativa municipal de 2023;
#   2024 → Estimativa 2024 (tab. 6579, var. 9324);
#   2025 → Estimativa 2025 (tab. 6579, var. 9324).
pop_fontes <- list(
  "2023" = list(tabela = 4714, variavel = 93,   periodo = 2022, rotulo = "Censo 2022"),
  "2024" = list(tabela = 6579, variavel = 9324, periodo = 2024, rotulo = "Estimativa 2024"),
  "2025" = list(tabela = 6579, variavel = 9324, periodo = 2025, rotulo = "Estimativa 2025")
)

cat("\nObtendo população municipal (SIDRA)...\n")
pop_df <- do.call(rbind, lapply(names(pop_fontes), function(ac) {
  f <- pop_fontes[[ac]]
  d <- fetch_pop_sidra(f$tabela, f$variavel, f$periodo)
  cat(glue("  {ac} ← {f$rotulo} (tab. {f$tabela}, p. {f$periodo}): {nrow(d)} municípios\n"))
  data.frame(ano = as.integer(ac), cod_ibge = d$cod_ibge, populacao = d$populacao,
             stringsAsFactors = FALSE)
}))
dbWriteTable(con, "pop", pop_df, overwrite = TRUE)
cat("[ok] População carregada por ano de compra.\n")

###########################################################################################################
#PONTO DE ATENÇÃO 03: ANO DA POPULAÇÃO
# Uso a população municipal mais próxima e autoritativa de cada ano de compra:
#   • 2023 → CENSO 2022 (contagem real; a estimativa municipal de 2023 NÃO existe —
#            a tab. 6579 pula de 2021 para 2024, pois 2022 é ano de Censo);
#   • 2024 e 2025 → estimativas populacionais do próprio ano (tab. 6579).
# Como E1/E2 são razões de PARTICIPAÇÕES por categoria, a sensibilidade ao ano exato
# da população é baixa; o critério fica explícito aqui.
###########################################################################################################

# ================================================================================
# MAPEAMENTO FORNECEDOR → CATEGORIA REGIC  (+ conferências)
# ================================================================================
#
###########################################################################################################
#PONTO DE ATENÇÃO 04: UM MUNICÍPIO POR FORNECEDOR (MODAL)
# Cada CNPJ deveria ter um município-sede único. Se f_nomeMunicipio variar entre
# linhas do mesmo i_cod_fornecedor, fixo o município MODAL (mais frequente). Assim
# cada fornecedor recebe UMA categoria REGIC e não é contado em duas categorias.
###########################################################################################################

# Município modal por fornecedor
dbExecute(con, "
  CREATE OR REPLACE TABLE forn_muni AS
  WITH r AS (
    SELECT i_cod_fornecedor, f_nomeMunicipio, f_ufSigla,
           ROW_NUMBER() OVER (PARTITION BY i_cod_fornecedor
                              ORDER BY COUNT(*) DESC, f_nomeMunicipio) AS rn
    FROM bdncp
    WHERE i_cod_fornecedor IS NOT NULL
    GROUP BY i_cod_fornecedor, f_nomeMunicipio, f_ufSigla
  )
  SELECT i_cod_fornecedor, f_nomeMunicipio, f_ufSigla
  FROM r WHERE rn = 1
")

###########################################################################################################
#PONTO DE ATENÇÃO 09: CASAMENTO MUNICÍPIO → CÓDIGO IBGE EM 3 CAMADAS
# Para elevar a cobertura sem perder rigor, o casamento (município, UF) → IBGE é
# feito em camadas, da mais segura para a mais frouxa:
#   (0) exato        — nome normalizado = DTB, na mesma UF;
#   (1) sem_prefixo  — remove rótulos que o cadastro do Compras.gov antepõe
#                      ("Estância Turística de…", "Município de…") e re-tenta exato;
#   (2) fuzzy        — melhor candidato na MESMA UF por jaro_winkler_similarity,
#                      aceitando apenas sim >= 0,95 (limiar conservador).
# Salvaguardas do fuzzy: restrito à mesma UF (elimina homônimos entre estados) e
# limiar alto; todos os pares NÃO-exatos vão para a aba de auditoria
# 'Reclassificados_audit' para conferência manual.
###########################################################################################################
limiar_fuzzy <- 0.95
prefixos_re  <- paste0("^(estanciaturisticade|estanciahidromineralde|estanciaclimaticade|",
                       "estanciabalneariade|municipiode|cidadede|vilade|povoadode)")

# Casamento em 3 camadas → tabela forn_match (id, cod_ibge, match_tipo, sim)
dbExecute(con, glue("
  CREATE OR REPLACE TABLE forn_match AS
  WITH fm AS (
    SELECT i_cod_fornecedor AS id,
           f_nomeMunicipio   AS mun,
           upper(f_ufSigla)  AS uf,
           norm(f_nomeMunicipio) AS mn0,
           regexp_replace(norm(f_nomeMunicipio), '{prefixos_re}', '') AS mn1
    FROM forn_muni
  ),
  m0 AS (   -- (0) exato
    SELECT fm.id, MIN(d.cod_ibge) AS cod_ibge, 'exato' AS match_tipo, 1.0 AS sim
    FROM fm JOIN dtb_n d ON d.uf_sigla = fm.uf AND d.mun_norm = fm.mn0
    GROUP BY fm.id
  ),
  m1 AS (   -- (1) sem prefixo (só p/ quem não casou exato e cujo prefixo mudou algo)
    SELECT fm.id, MIN(d.cod_ibge) AS cod_ibge, 'sem_prefixo' AS match_tipo, 1.0 AS sim
    FROM fm JOIN dtb_n d ON d.uf_sigla = fm.uf AND d.mun_norm = fm.mn1
    WHERE fm.mn1 <> fm.mn0 AND fm.id NOT IN (SELECT id FROM m0)
    GROUP BY fm.id
  ),
  rest AS (
    SELECT * FROM fm
    WHERE mun IS NOT NULL AND TRIM(mun) <> ''
      AND id NOT IN (SELECT id FROM m0) AND id NOT IN (SELECT id FROM m1)
  ),
  fz AS (   -- (2) melhor candidato fuzzy na mesma UF
    SELECT r.id, d.cod_ibge,
           jaro_winkler_similarity(r.mn0, d.mun_norm) AS sim,
           ROW_NUMBER() OVER (PARTITION BY r.id
                              ORDER BY jaro_winkler_similarity(r.mn0, d.mun_norm) DESC, d.cod_ibge) AS rn
    FROM rest r JOIN dtb_n d ON d.uf_sigla = r.uf
  ),
  m2 AS (
    SELECT id, cod_ibge, 'fuzzy' AS match_tipo, sim FROM fz WHERE rn = 1
       AND sim >= {format(limiar_fuzzy, decimal.mark = '.', nsmall = 2)}
  )
  SELECT * FROM m0
  UNION ALL SELECT * FROM m1
  UNION ALL SELECT * FROM m2
"))

# Fornecedor → categoria (todos os fornecedores; categoria NULL = não classificado)
dbExecute(con, "
  CREATE OR REPLACE TABLE forn_cat AS
  SELECT fm.i_cod_fornecedor,
         mt.cod_ibge, mt.match_tipo, mt.sim,
         r.categoria
  FROM forn_muni fm
  LEFT JOIN forn_match mt ON mt.id = fm.i_cod_fornecedor
  LEFT JOIN regic r ON r.cod_ibge = mt.cod_ibge
")

# Valor por fornecedor (para diagnósticos de casamento)
dbExecute(con, glue("
  CREATE OR REPLACE TABLE forn_val AS
  SELECT i_cod_fornecedor AS id, SUM(r_valor_total_homologado) AS valor, COUNT(*) AS n_itens
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql}) AND r_valor_total_homologado > 0
  GROUP BY i_cod_fornecedor
"))

# ── Conferência: resumo por tipo de casamento (camada) ───────────────────────
match_resumo <- dbGetQuery(con, "
  SELECT COALESCE(fc.match_tipo, '(nao classificado)') AS match_tipo,
         COUNT(*)        AS fornecedores,
         SUM(fv.valor)   AS valor
  FROM forn_cat fc JOIN forn_val fv ON fv.id = fc.i_cod_fornecedor
  GROUP BY 1 ORDER BY fornecedores DESC
")
cat("\nResumo do casamento por camada (exato / sem_prefixo / fuzzy / nao classificado):\n")
print(match_resumo)

# ── Auditoria: pares reclassificados (sem_prefixo + fuzzy) p/ conferência ────
reclassificados_audit <- dbGetQuery(con, "
  SELECT fm.f_nomeMunicipio AS municipio_bdncp, fm.f_ufSigla AS uf,
         d.municipio        AS municipio_dtb,
         fc.match_tipo, ROUND(fc.sim, 4) AS sim,
         COUNT(*)      AS fornecedores,
         SUM(fv.valor) AS valor
  FROM forn_cat fc
  JOIN forn_muni fm ON fm.i_cod_fornecedor = fc.i_cod_fornecedor
  JOIN forn_val  fv ON fv.id = fc.i_cod_fornecedor
  JOIN dtb d        ON d.cod_ibge = fc.cod_ibge
  WHERE fc.match_tipo IN ('sem_prefixo', 'fuzzy')
  GROUP BY 1,2,3,4,5 ORDER BY valor DESC
")
cat(glue("\nAuditoria — pares reclassificados (sem_prefixo/fuzzy): {nrow(reclassificados_audit)} pares\n"))
print(utils::head(reclassificados_audit, 15))

# ── Conferência 1: classificação dos fornecedores (perda amostral) ───────────
forn_classificacao <- dbGetQuery(con, "
  SELECT
    COUNT(*)                                                       AS n_fornecedores,
    SUM(CASE WHEN cod_ibge  IS NOT NULL THEN 1 ELSE 0 END)         AS com_codigo_ibge,
    SUM(CASE WHEN categoria IS NOT NULL THEN 1 ELSE 0 END)         AS com_categoria_regic,
    ROUND(100.0*SUM(CASE WHEN categoria IS NOT NULL THEN 1 ELSE 0 END)/COUNT(*),2) AS pct_classificados
  FROM forn_cat
")
cat("\nConferência — classificação dos fornecedores (REGIC):\n")
print(forn_classificacao)

# ── Conferência 2: cobertura por ano (fornecedores e valor classificados) ────
cobertura_ano <- dbGetQuery(con, glue("
  SELECT
    YEAR(b.r_data_resultado)                                              AS ano,
    COUNT(DISTINCT b.i_cod_fornecedor)                                    AS forn_total,
    COUNT(DISTINCT CASE WHEN fc.categoria IS NOT NULL THEN b.i_cod_fornecedor END) AS forn_classif,
    ROUND(100.0*COUNT(DISTINCT CASE WHEN fc.categoria IS NOT NULL THEN b.i_cod_fornecedor END)
          / COUNT(DISTINCT b.i_cod_fornecedor),2)                         AS pct_forn_classif,
    SUM(b.r_valor_total_homologado)                                       AS valor_total,
    ROUND(100.0*SUM(CASE WHEN fc.categoria IS NOT NULL THEN b.r_valor_total_homologado ELSE 0 END)
          / SUM(b.r_valor_total_homologado),2)                            AS pct_valor_classif
  FROM bdncp b
  LEFT JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
  WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))
cat("\nConferência — cobertura/classificação por ano (perda amostral):\n")
print(cobertura_ano)

# ── Conferência 3: população por categoria e ano (denominador do E1) ─────────
pop_categoria <- dbGetQuery(con, "
  SELECT p.ano, r.categoria,
         COUNT(*)        AS n_municipios,
         SUM(p.populacao) AS populacao
  FROM pop p JOIN regic r ON r.cod_ibge = p.cod_ibge
  GROUP BY p.ano, r.categoria
  ORDER BY p.ano, r.categoria
")
cat("\nConferência — população por categoria REGIC e ano:\n")
print(pop_categoria)

# Ordenação canônica das categorias para as saídas (qualifica a coluna p/ evitar
# ambiguidade quando há mais de uma tabela com 'categoria' no escopo)
ord_expr <- function(col) glue(
  "CASE {col}
     WHEN 'Metrópole' THEN 1 WHEN 'Capital Regional' THEN 2
     WHEN 'Centro Sub-regional' THEN 3 WHEN 'Centro de Zona' THEN 4
     WHEN 'Centro Local' THEN 5 ELSE 9 END")

# ================================================================================
# E1 — LQ de Fornecedores por Hierarquia Urbana (REGIC)
# LQ_c = (Forn_c / Forn_BR) / (Pop_c / Pop_BR)
# Forn = fornecedores vencedores DISTINTOS (CNPJ completo); base = classificada.
# Pop_c = soma da população de TODOS os municípios da categoria (não só os com
# fornecedor); Pop_BR = soma sobre os municípios classificados.
# ================================================================================

# CTEs reaproveitadas: fornecedores distintos por ano/categoria e população por
# ano/categoria. forn_br = soma de forn_c (categorias são disjuntas por fornecedor).

# cálculo simples
e1_lq_forn_regic <- dbGetQuery(con, glue("
  WITH fa AS (
    SELECT DISTINCT YEAR(b.r_data_resultado) AS ano, b.i_cod_fornecedor, fc.categoria
    FROM bdncp b JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
    WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
      AND b.r_valor_total_homologado > 0 AND fc.categoria IS NOT NULL
  ),
  forn_c  AS (SELECT ano, categoria, COUNT(DISTINCT i_cod_fornecedor) AS forn_c FROM fa GROUP BY ano, categoria),
  forn_br AS (SELECT ano, SUM(forn_c) AS forn_br FROM forn_c GROUP BY ano),
  pop_c   AS (SELECT p.ano, r.categoria, SUM(p.populacao) AS pop_c
              FROM pop p JOIN regic r ON r.cod_ibge = p.cod_ibge GROUP BY p.ano, r.categoria),
  pop_br  AS (SELECT ano, SUM(pop_c) AS pop_br FROM pop_c GROUP BY ano)
  SELECT fc.ano, fc.categoria,
         (fc.forn_c * 1.0 / fb.forn_br) / (pc.pop_c * 1.0 / pb.pop_br) AS e1_lq_forn
  FROM forn_c fc
  JOIN forn_br fb ON fb.ano = fc.ano
  JOIN pop_c  pc ON pc.ano = fc.ano AND pc.categoria = fc.categoria
  JOIN pop_br pb ON pb.ano = fc.ano
  ORDER BY fc.ano, {ord_expr('fc.categoria')}
"))
cat("\nE1 — LQ de Fornecedores por Hierarquia Urbana (REGIC):\n")
print(e1_lq_forn_regic)

# cálculo com colunas
e1_lq_forn_regic_2 <- dbGetQuery(con, glue("
  WITH fa AS (
    SELECT DISTINCT YEAR(b.r_data_resultado) AS ano, b.i_cod_fornecedor, fc.categoria
    FROM bdncp b JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
    WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
      AND b.r_valor_total_homologado > 0 AND fc.categoria IS NOT NULL
  ),
  forn_c  AS (SELECT ano, categoria, COUNT(DISTINCT i_cod_fornecedor) AS forn_c FROM fa GROUP BY ano, categoria),
  forn_br AS (SELECT ano, SUM(forn_c) AS forn_br FROM forn_c GROUP BY ano),
  pop_c   AS (SELECT p.ano, r.categoria, SUM(p.populacao) AS pop_c
              FROM pop p JOIN regic r ON r.cod_ibge = p.cod_ibge GROUP BY p.ano, r.categoria),
  pop_br  AS (SELECT ano, SUM(pop_c) AS pop_br FROM pop_c GROUP BY ano)
  SELECT fc.ano, fc.categoria,
         fc.forn_c, fb.forn_br,
         fc.forn_c * 1.0 / fb.forn_br             AS part_forn,
         pc.pop_c,  pb.pop_br,
         pc.pop_c  * 1.0 / pb.pop_br              AS part_pop,
         (fc.forn_c * 1.0 / fb.forn_br) / (pc.pop_c * 1.0 / pb.pop_br) AS e1_lq_forn
  FROM forn_c fc
  JOIN forn_br fb ON fb.ano = fc.ano
  JOIN pop_c  pc ON pc.ano = fc.ano AND pc.categoria = fc.categoria
  JOIN pop_br pb ON pb.ano = fc.ano
  ORDER BY fc.ano, {ord_expr('fc.categoria')}
"))

# ================================================================================
# E2 — LQ do Valor Homologado Médio dos Fornecedores por Hierarquia Urbana (REGIC)
# LQ_c = (ValorHom_c / Forn_c) / (ValorHom_BR / Forn_BR)
# Não usa população. Cada fornecedor entra com sua categoria (modal).
# ================================================================================

# cálculo simples
e2_lq_valor_regic <- dbGetQuery(con, glue("
  WITH val AS (
    SELECT YEAR(b.r_data_resultado) AS ano, fc.categoria,
           SUM(b.r_valor_total_homologado)   AS valor_c,
           COUNT(DISTINCT b.i_cod_fornecedor) AS forn_c
    FROM bdncp b JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
    WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
      AND b.r_valor_total_homologado > 0 AND fc.categoria IS NOT NULL
    GROUP BY ano, fc.categoria
  ),
  br AS (SELECT ano, SUM(valor_c) AS valor_br, SUM(forn_c) AS forn_br FROM val GROUP BY ano)
  SELECT v.ano, v.categoria,
         (v.valor_c * 1.0 / v.forn_c) / (b.valor_br * 1.0 / b.forn_br) AS e2_lq_valor
  FROM val v JOIN br b ON b.ano = v.ano
  ORDER BY v.ano, {ord_expr('v.categoria')}
"))
cat("\nE2 — LQ do Valor Homologado Médio por Fornecedor (REGIC):\n")
print(e2_lq_valor_regic)

# cálculo com colunas
e2_lq_valor_regic_2 <- dbGetQuery(con, glue("
  WITH val AS (
    SELECT YEAR(b.r_data_resultado) AS ano, fc.categoria,
           SUM(b.r_valor_total_homologado)   AS valor_c,
           COUNT(DISTINCT b.i_cod_fornecedor) AS forn_c
    FROM bdncp b JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
    WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
      AND b.r_valor_total_homologado > 0 AND fc.categoria IS NOT NULL
    GROUP BY ano, fc.categoria
  ),
  br AS (SELECT ano, SUM(valor_c) AS valor_br, SUM(forn_c) AS forn_br FROM val GROUP BY ano)
  SELECT v.ano, v.categoria,
         v.valor_c, v.forn_c,
         v.valor_c * 1.0 / v.forn_c          AS media_c,
         b.valor_br, b.forn_br,
         b.valor_br * 1.0 / b.forn_br         AS media_br,
         (v.valor_c * 1.0 / v.forn_c) / (b.valor_br * 1.0 / b.forn_br) AS e2_lq_valor
  FROM val v JOIN br b ON b.ano = v.ano
  ORDER BY v.ano, {ord_expr('v.categoria')}
"))

###########################################################################################################
#PONTO DE ATENÇÃO 05: BASE CLASSIFICADA vs. NÃO CLASSIFICADO
# Forn_BR, ValorHom_BR e Pop_BR usam apenas a base CLASSIFICADA (fornecedor com
# município casado na REGIC). Fornecedores sem município/sem match ficam de fora
# das 5 categorias e são reportados como perda amostral (cobertura_ano).
###########################################################################################################
#PONTO DE ATENÇÃO 06: COBERTURA DE MUNICÍPIO < 100% → PISO CONSERVADOR
# A cobertura de f_nomeMunicipio (~95% das linhas) e o casamento por nome impõem um
# piso conservador. As maiores perdas por (município, UF) constam em
# 'fornecedores_nao_classificados' (diagnóstico exportado).
###########################################################################################################
#PONTO DE ATENÇÃO 07: E3 DIFERIDO
# O E3 (Índice de Dependência Externa) não é calculado nesta etapa.
###########################################################################################################
#PONTO DE ATENÇÃO 08: COBERTURA DO CASAMENTO MUNICÍPIO → REGIC
# O "não classificado" é dominado pela AUSÊNCIA de município na origem (a API do
# Compras.gov.br só cobre fornecedores ativos no SICAF; estrangeiros e CPFs de pessoa
# física não têm município de PJ) — NÃO é falha do cruzamento e NÃO é recuperável por
# técnica de texto. O resíduo com município preenchido mas grafia divergente da DTB é
# recuperado pelo casamento em 3 camadas (PONTO 09): no match exato a cobertura era
# ~90,3% do valor; com sem_prefixo+fuzzy sobe para ~91,5% (ver 'Match_resumo'). Os
# pares reclassificados ficam em 'Reclassificados_audit' para conferência manual.
# Diagnóstico reprodutível: R/diagnostico_cobertura_regic.R. Detalhes na metodologia
# (metodologia_indicadores_BDNCP.md, seção 3.4).
###########################################################################################################

# ── Diagnóstico: principais (município, UF) NÃO classificados, por valor ─────
fornecedores_nao_classificados <- dbGetQuery(con, glue("
  SELECT b.f_nomeMunicipio, b.f_ufSigla,
         COUNT(DISTINCT b.i_cod_fornecedor) AS n_fornecedores,
         SUM(b.r_valor_total_homologado)    AS valor_total
  FROM bdncp b
  LEFT JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
  WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
    AND fc.categoria IS NULL
  GROUP BY b.f_nomeMunicipio, b.f_ufSigla
  ORDER BY valor_total DESC
  LIMIT 200
"))
cat(glue("\nDiagnóstico — (município,UF) não classificados (top por valor): {nrow(fornecedores_nao_classificados)} linhas\n"))

# ================================================================================
# E4 — Participação das Compras de Defesa nas Contratações Públicas
# (rótulo local E4; código global E14 na planilha/metodologia — status Aprovado)
# Fórmula: Σ(valor homologado de itens de defesa) / Σ(valor homologado total geral).
# Defesa = item cuja descrição casa com um NOME DE PRODUTO do catálogo BID.
# ================================================================================
#
###########################################################################################################
#PONTO DE ATENÇÃO 10: IDENTIFICAÇÃO DE DEFESA POR BUSCA TEXTUAL (FRASE COMPLETA)
# A defesa é identificada casando os nomes de produto da aba 'Produtos' do
# Catalogo_BID_Produtos_Organizado.xlsx contra as descrições do ITEM no BDNCP
# (i_descricao + i_descricao_detalhada). Casamento por FRASE COMPLETA, com fronteira
# de palavra (boundary-safe via espaços) e normalização que cobre acento/pontuação/
# espaço (macro norm_sp). É um PISO CONSERVADOR (recall baixo): os nomes do catálogo
# são frases muito específicas que raramente aparecem literais no BDNCP (estilo
# CATMAT). Uma versão com PALAVRAS-CHAVE (mais recall) fica para etapa futura, com
# curadoria caso a caso a partir da aba 'Defesa_por_produto'.
###########################################################################################################
#PONTO DE ATENÇÃO 11: PRODUTOS AMBÍGUOS
# Parte dos produtos é marcada como ambígua pelo próprio catálogo (aba 'Ambiguidades').
# São INCLUÍDOS no E4 principal, mas SINALIZADOS (coluna 'ambiguo'); calcula-se também
# 'e4_defesa_sem_ambiguos' (sensibilidade). O grão é de ITEM e o denominador é o total
# geral homologado; sem ×100 (proporção), conforme a fórmula da planilha.
###########################################################################################################

caminho_bid <- here("tasks", "indicadores-encp", "inputs", "Catalogo_BID_Produtos_Organizado.xlsx")
if (!file_exists(caminho_bid)) {
  stop(glue("Catálogo de defesa não encontrado: {caminho_bid}"))
}
bid_prod <- readxl::read_excel(caminho_bid, sheet = "Produtos")
bid_amb  <- readxl::read_excel(caminho_bid, sheet = "Ambiguidades")
defesa_prod_df <- data.frame(produto = as.character(bid_prod[["Produto"]]), stringsAsFactors = FALSE)
defesa_prod_df <- defesa_prod_df[!is.na(defesa_prod_df$produto) & trimws(defesa_prod_df$produto) != "", , drop = FALSE]
defesa_amb_df  <- data.frame(item = as.character(bid_amb[["Item"]]), stringsAsFactors = FALSE)
defesa_amb_df  <- defesa_amb_df[!is.na(defesa_amb_df$item) & trimws(defesa_amb_df$item) != "", , drop = FALSE]
dbWriteTable(con, "defesa_prod_raw", defesa_prod_df, overwrite = TRUE)
dbWriteTable(con, "defesa_amb_raw",  defesa_amb_df,  overwrite = TRUE)

# Macro de normalização boundary-safe (preserva fronteira de palavra: colapsa
# acento/pontuação/espaço para UM espaço). Cobre "com/sem acento, com/sem espaço".
dbExecute(con, "
  CREATE OR REPLACE MACRO norm_sp(x) AS
    trim(regexp_replace(strip_accents(lower(CAST(x AS VARCHAR))), '[^a-z0-9]+', ' ', 'g'))
")

# Termos de defesa: produto, nome normalizado (pn) e flag de ambiguidade.
# Descarta termos com < 4 caracteres normalizados (ruído).
dbExecute(con, "
  CREATE OR REPLACE TABLE defesa_termos AS
  WITH amb AS (SELECT DISTINCT norm_sp(item) AS pn FROM defesa_amb_raw)
  SELECT DISTINCT p.produto,
         norm_sp(p.produto)                              AS pn,
         (norm_sp(p.produto) IN (SELECT pn FROM amb))    AS ambiguo
  FROM defesa_prod_raw p
  WHERE LENGTH(norm_sp(p.produto)) >= 4
")
cat("\nDefesa — termos do catálogo carregados:\n")
print(dbGetQuery(con, "SELECT COUNT(*) AS n_termos, SUM(CASE WHEN ambiguo THEN 1 ELSE 0 END) AS n_ambiguos FROM defesa_termos"))

# Itens do BDNCP com o texto normalizado (i_descricao + i_descricao_detalhada),
# materializado uma vez. 'txt' já vem com espaços nas pontas (fronteira de palavra).
dbExecute(con, glue("
  CREATE OR REPLACE TABLE bdncp_def AS
  SELECT ROW_NUMBER() OVER () AS rid,
         YEAR(r_data_resultado)   AS ano,
         r_valor_total_homologado AS v,
         i_descricao, i_descricao_detalhada,
         ' ' || norm_sp(COALESCE(i_descricao,'') || ' ' || COALESCE(i_descricao_detalhada,'')) || ' ' AS txt
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql}) AND r_valor_total_homologado > 0
"))

# Pares item × produto casado (frase completa, boundary-safe).
dbExecute(con, "
  CREATE OR REPLACE TABLE defesa_pares AS
  SELECT d.rid, d.ano, d.v, d.i_descricao, d.i_descricao_detalhada, t.produto, t.ambiguo
  FROM bdncp_def d
  JOIN defesa_termos t ON contains(d.txt, ' ' || t.pn || ' ')
")

# cálculo simples
e4_defesa <- dbGetQuery(con, "
  WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_pares),
       num AS (SELECT ano, SUM(v) AS valor_defesa FROM def GROUP BY ano),
       tot AS (SELECT ano, SUM(v) AS total FROM bdncp_def GROUP BY ano)
  SELECT t.ano, COALESCE(num.valor_defesa, 0) / t.total * 100 AS e4_defesa
  FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano
")
cat("\nE4 — Participação das Compras de Defesa (proporção):\n")
print(e4_defesa)

# cálculo com colunas
e4_defesa_2 <- dbGetQuery(con, "
  WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_pares),
       num AS (SELECT ano, SUM(v) AS valor_defesa, COUNT(*) AS n_itens_defesa FROM def GROUP BY ano),
       tot AS (SELECT ano, SUM(v) AS total, COUNT(*) AS n_itens FROM bdncp_def GROUP BY ano)
  SELECT t.ano,
         COALESCE(num.valor_defesa, 0)   AS valor_defesa,
         COALESCE(num.n_itens_defesa, 0) AS n_itens_defesa,
         t.total, t.n_itens,
         COALESCE(num.valor_defesa, 0) / t.total * 100 AS e4_defesa
  FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano
")

# sensibilidade: E4 sem produtos ambíguos
e4_defesa_sem_ambiguos <- dbGetQuery(con, "
  WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_pares WHERE ambiguo = FALSE),
       num AS (SELECT ano, SUM(v) AS valor_defesa FROM def GROUP BY ano),
       tot AS (SELECT ano, SUM(v) AS total FROM bdncp_def GROUP BY ano)
  SELECT t.ano, COALESCE(num.valor_defesa, 0) / t.total * 100 AS e4_defesa_sem_ambiguos
  FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano
")
cat("\nE4 — sensibilidade (sem produtos ambíguos):\n")
print(e4_defesa_sem_ambiguos)

# ── Auditoria: por produto (curadoria de falso-positivos) ─────────────────────
defesa_por_produto <- dbGetQuery(con, "
  SELECT produto, ambiguo, COUNT(*) AS n_itens, SUM(v) AS valor
  FROM defesa_pares GROUP BY produto, ambiguo ORDER BY valor DESC
")
cat(glue("\nDefesa — produtos do catálogo com correspondência: {nrow(defesa_por_produto)}\n"))
print(utils::head(defesa_por_produto, 15))

# ── Auditoria: TODOS os itens casados (1 linha por item: ano, descrições, valor)
# Dedup por item (rid) — um item pode casar com >1 produto, listados em
# 'produtos_casados'. É a lista completa de i_descricao/i_descricao_detalhada que
# casaram, com ano e valor homologado do item.
defesa_itens_casados <- dbGetQuery(con, "
  WITH it AS (
    SELECT rid, ano, v, i_descricao, i_descricao_detalhada,
           string_agg(DISTINCT produto, ' | ')        AS produtos_casados,
           MAX(CASE WHEN ambiguo THEN 1 ELSE 0 END)   AS tem_produto_ambiguo
    FROM defesa_pares
    GROUP BY rid, ano, v, i_descricao, i_descricao_detalhada
  )
  SELECT ano, i_descricao, i_descricao_detalhada,
         v AS valor_homologado, produtos_casados, tem_produto_ambiguo
  FROM it ORDER BY ano, valor_homologado DESC
")
cat(glue("\nDefesa — itens casados (lista completa): {nrow(defesa_itens_casados)} itens\n"))

# ── Diagnóstico (BASE INTEIRA): cobertura por coluna candidata ────────────────
# Roda sobre toda a base filtrada (não amostra). MATERIALIZED garante normalizar 1x.
defesa_cobertura_coluna <- dbGetQuery(con, glue("
  WITH s AS MATERIALIZED (
    SELECT
      ' ' || norm_sp(COALESCE(i_descricao,'')) || ' '                                          AS c_desc,
      ' ' || norm_sp(COALESCE(i_descricao_detalhada,'')) || ' '                                AS c_det,
      ' ' || norm_sp(COALESCE(i_descricao,'') || ' ' || COALESCE(i_descricao_detalhada,'')) || ' ' AS c_comb,
      ' ' || norm_sp(COALESCE(c_objeto_compra,'')) || ' '                                      AS c_obj
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql}) AND r_valor_total_homologado > 0
  )
  SELECT 'i_descricao' AS coluna,
         COUNT(*) FILTER (WHERE EXISTS(SELECT 1 FROM defesa_termos t WHERE contains(s.c_desc, ' '||t.pn||' '))) AS n_itens_match FROM s
  UNION ALL SELECT 'i_descricao_detalhada',
         COUNT(*) FILTER (WHERE EXISTS(SELECT 1 FROM defesa_termos t WHERE contains(s.c_det,  ' '||t.pn||' '))) FROM s
  UNION ALL SELECT 'combinada (usada no E4)',
         COUNT(*) FILTER (WHERE EXISTS(SELECT 1 FROM defesa_termos t WHERE contains(s.c_comb, ' '||t.pn||' '))) FROM s
  UNION ALL SELECT 'c_objeto_compra (contratacao)',
         COUNT(*) FILTER (WHERE EXISTS(SELECT 1 FROM defesa_termos t WHERE contains(s.c_obj,  ' '||t.pn||' '))) FROM s
"))
cat("\nDiagnóstico — cobertura por coluna (BASE INTEIRA):\n")
print(defesa_cobertura_coluna)

# ================================================================================
# E4 (ALTERNATIVO) — Compras de Defesa por PALAVRAS-CHAVE (maior recall)
# ================================================================================
#
###########################################################################################################
#PONTO DE ATENÇÃO 12: VERSÃO POR PALAVRAS-CHAVE (CURÁVEL, MAIOR RECALL)
# Versão alternativa ao E4 conservador (frase exata). Em vez de exigir o NOME COMPLETO
# do produto, marca como defesa o item cuja descrição (i_descricao + i_descricao_
# detalhada) contém alguma PALAVRA-CHAVE distintiva de defesa. O casamento é por
# INÍCIO DE PALAVRA (prefixo no token), capturando variações (singular/plural/gênero):
# ex.: 'blindad' casa blindado/blindada/blindados.
# A lista 'defesa_kw' é um ponto de partida EDITÁVEL — cure-a caso a caso usando as
# abas 'E4kw_por_termo' (volume por palavra) e 'E4kw_candidatos' (tokens do catálogo
# com volume no BDNCP, para incluir/excluir termos). Termos genéricos (defesa, combate,
# radar, calibre, colete, viatura, propulsao…) foram DEIXADOS DE FORA do seed por
# super-casarem fora de defesa; inclua-os manualmente se desejar.
###########################################################################################################

# Lista curada (EDITÁVEL) de palavras-chave/stems de defesa — prefixo de palavra.
defesa_kw <- c(
  "municao","municoes","municionamento","fuzil","fuzis","metralhadora","pistola",
  "carabina","espingarda","revolver","blindad","blindagem","artilharia","obus",
  "granada","morteiro","missil","misseis","foguete","torpedo","propelente",
  "nitrocelulose","submarino","fragata","corveta","tatic","camufla","belic",
  "balistic","paraqueda","antidrone","armament","militar","vant","letal",
  "detonador","espoleta"
)
dbWriteTable(con, "defesa_kw_tab", data.frame(kw = defesa_kw, stringsAsFactors = FALSE), overwrite = TRUE)

# Pares item × palavra-chave (prefixo de palavra: ' '||kw em txt já com espaços).
dbExecute(con, "
  CREATE OR REPLACE TABLE defesa_kw_pares AS
  SELECT d.rid, d.ano, d.v, d.i_descricao, d.i_descricao_detalhada, k.kw
  FROM bdncp_def d JOIN defesa_kw_tab k ON contains(d.txt, ' ' || k.kw)
")

# E4_kw (simples) e (com colunas)
e4_defesa_kw <- dbGetQuery(con, "
  WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_kw_pares),
       num AS (SELECT ano, SUM(v) AS valor_defesa FROM def GROUP BY ano),
       tot AS (SELECT ano, SUM(v) AS total FROM bdncp_def GROUP BY ano)
  SELECT t.ano, COALESCE(num.valor_defesa,0) / t.total * 100 AS e4_defesa_kw
  FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano
")
cat("\nE4 (alternativo, palavras-chave) — Participação das Compras de Defesa (proporção):\n")
print(e4_defesa_kw)

e4_defesa_kw_2 <- dbGetQuery(con, "
  WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_kw_pares),
       num AS (SELECT ano, SUM(v) AS valor_defesa, COUNT(*) AS n_itens_defesa FROM def GROUP BY ano),
       tot AS (SELECT ano, SUM(v) AS total, COUNT(*) AS n_itens FROM bdncp_def GROUP BY ano)
  SELECT t.ano, COALESCE(num.valor_defesa,0) AS valor_defesa, COALESCE(num.n_itens_defesa,0) AS n_itens_defesa,
         t.total, t.n_itens, COALESCE(num.valor_defesa,0) / t.total * 100 AS e4_defesa_kw
  FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano
")

# Auditoria por palavra-chave (volume e valor; um item conta em cada kw que casou)
e4kw_por_termo <- dbGetQuery(con, "
  SELECT kw, COUNT(*) AS n_itens, SUM(v) AS valor
  FROM defesa_kw_pares GROUP BY kw ORDER BY valor DESC
")
cat(glue("\nE4kw — palavras-chave com correspondência: {nrow(e4kw_por_termo)} de {length(defesa_kw)}\n"))
print(utils::head(e4kw_por_termo, 20))

# Lista completa de itens casados por palavra-chave (1 linha por item)
e4kw_itens <- dbGetQuery(con, "
  WITH it AS (
    SELECT rid, ano, v, i_descricao, i_descricao_detalhada,
           string_agg(DISTINCT kw, ' | ') AS palavras_casadas
    FROM defesa_kw_pares GROUP BY rid, ano, v, i_descricao, i_descricao_detalhada
  )
  SELECT ano, i_descricao, i_descricao_detalhada, v AS valor_homologado, palavras_casadas
  FROM it ORDER BY ano, valor_homologado DESC
")
cat(glue("E4kw — itens casados (lista completa): {nrow(e4kw_itens)} itens\n"))

# Candidatos: tokens do catálogo (freq>=2) com volume no BDNCP — para CURADORIA
norm_r <- function(x) trimws(gsub("[^a-z0-9]+", " ", iconv(tolower(x), to = "ASCII//TRANSLIT", sub = "")))
stop_generic <- c("de","da","do","das","dos","e","a","o","as","os","para","por","com","sem","em","no","na",
  "nos","nas","ao","aos","um","uma","que","ou","the","of","and","to","in","se","sua","seu","tipo","material",
  "modelo","sistema","sistemas","servico","servicos","solucao","solucoes","equipamento","equipamentos","kit",
  "conjunto","unidade","unidades","nao","projeto","projetos","gestao","controle","monitoramento","plataforma",
  "instalacao","operacional","desenvolvimento","integrado","integrada","linha","tecnica","capacitacao","movel",
  "avaliacao","produtos","produto","analise","area","digital","modular","menos","vida","manutencao","seguranca",
  "navegacao","comunicacao","treinamento","vigilancia","transporte","industriais","industrial","estacoes",
  "porta","superficie","inteligencia")
prod_norm <- norm_r(defesa_prod_df$produto)
tk <- unlist(lapply(strsplit(prod_norm, " "), function(v) unique(v[nchar(v) >= 4 & !grepl("^[0-9]+$", v)])))
freq <- table(tk[!(tk %in% stop_generic)])
cand_df <- data.frame(token = names(freq), freq_catalogo = as.integer(freq), stringsAsFactors = FALSE)
cand_df <- cand_df[cand_df$freq_catalogo >= 2, , drop = FALSE]
dbWriteTable(con, "defesa_kw_cand", cand_df, overwrite = TRUE)
e4kw_candidatos <- dbGetQuery(con, "
  SELECT c.token,
         ANY_VALUE(c.freq_catalogo)                       AS freq_catalogo,
         (c.token IN (SELECT kw FROM defesa_kw_tab))       AS em_seed,
         COUNT(d.rid)                                      AS n_itens_bdncp,
         COALESCE(SUM(d.v), 0)                             AS valor_bdncp
  FROM defesa_kw_cand c
  LEFT JOIN bdncp_def d ON contains(d.txt, ' ' || c.token)
  GROUP BY c.token
  ORDER BY valor_bdncp DESC
")
cat(glue("\nE4kw — candidatos a palavra-chave (tokens do catálogo, freq>=2): {nrow(e4kw_candidatos)}\n"))
print(utils::head(e4kw_candidatos, 20))

# ================================================================================
# EXPORTAÇÃO PARA EXCEL
# ================================================================================

# Resumo simples (uma linha por ano × categoria × indicador)
resumo_simples <- rbind(
  data.frame(cod = "E1", indicador = "LQ de Fornecedores por Hierarquia Urbana (REGIC)",
             ano = e1_lq_forn_regic$ano, categoria = e1_lq_forn_regic$categoria,
             valor = e1_lq_forn_regic$e1_lq_forn, stringsAsFactors = FALSE),
  data.frame(cod = "E2", indicador = "LQ do Valor Homologado Médio por Fornecedor (REGIC)",
             ano = e2_lq_valor_regic$ano, categoria = e2_lq_valor_regic$categoria,
             valor = e2_lq_valor_regic$e2_lq_valor, stringsAsFactors = FALSE),
  data.frame(cod = "E4", indicador = "Participação das Compras de Defesa (proporção; frase exata)",
             ano = e4_defesa$ano, categoria = "(geral)",
             valor = e4_defesa$e4_defesa, stringsAsFactors = FALSE),
  data.frame(cod = "E4_kw", indicador = "Participação das Compras de Defesa (proporção; palavras-chave — preliminar/editável)",
             ano = e4_defesa_kw$ano, categoria = "(geral)",
             valor = e4_defesa_kw$e4_defesa_kw, stringsAsFactors = FALSE)
)

xlsx_path <- file.path(dir_ind, "indicadores_eco_faltantes_bdncp.xlsx")
write_xlsx(
  list(
    "Resumo_Simples"        = resumo_simples,
    "E1_LQ_fornecedores"    = e1_lq_forn_regic_2,
    "E2_LQ_valor_medio"     = e2_lq_valor_regic_2,
    # diagnósticos
    "Classificacao_forn"    = forn_classificacao,
    "Cobertura_por_ano"     = cobertura_ano,
    "Pop_por_categoria"     = pop_categoria,
    "Match_resumo"          = match_resumo,
    "Reclassificados_audit" = reclassificados_audit,
    "Nao_classificados"     = fornecedores_nao_classificados,
    # E4 — Compras de Defesa
    "E4_defesa"             = e4_defesa_2,
    "E4_defesa_sem_ambiguos"= e4_defesa_sem_ambiguos,
    "Defesa_por_produto"    = defesa_por_produto,
    "Defesa_itens_casados"  = defesa_itens_casados,
    "Defesa_cobertura_coluna" = defesa_cobertura_coluna,
    # E4 alternativo — palavras-chave (preliminar/editável)
    "E4kw_defesa"           = e4_defesa_kw_2,
    "E4kw_por_termo"        = e4kw_por_termo,
    "E4kw_itens"            = e4kw_itens,
    "E4kw_candidatos"       = e4kw_candidatos
  ),
  path = xlsx_path
)
cat(glue("\n[ok] Excel exportado: {xlsx_path}\n"))
cat("\n==== Fim — E1 e E2 (REGIC) calculados. E3 (Dependência Externa) diferido. ====\n")
