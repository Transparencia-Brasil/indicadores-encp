# ================================================================================
# 08_indicadores_aprovados_incluidos_cesta.R
# Cálculo dos indicadores aprovados presentes na cesta, ausentes do script 08
# Fonte: indicadores_incluidos_cesta_aprovados.xlsx
#
# ── Eixo Econômico ───────────────────────────────────────────────────────────
#   E6  Participação das MEIs  (* proxy: Empresário Individual, cod 2135)
#   E10 Índice de Concentração em Demais Empresas
#   E13 Índice de Intensidade Tecnológica
#   E16 Índice de Divergência do Valor Estimado
#   E17 Índice de Intensidade das PDPs (Ministério da Saúde)
#   E18 Índice de Internalização Avançada das PDPs (Fase IV)
#   E19 Aplicação da Margem de Preferência por NCM elegível
#   E20 Racionalização de Bens Móveis             ← DIFERIDO
#   E21 CR5 — Concentração nos 5 Maiores Fornecedores + diagnóstico top-5
#
# ── Eixo Gestão ──────────────────────────────────────────────────────────────
#   G10 Índice de Utilização do Sistema de Registro de Preços (SRP)
#
# ── Eixo Social ──────────────────────────────────────────────────────────────
#   S11/S15 (Agricultura Familiar) — numerador via amparo legal (Lei 14.628/2023
#     Art.4º/PAA + Lei 11.947/2009 Art.14§1º/PNAE-AF), nativo do BDNCP
#   P_familiar_indig_quil_ass — Participação de fornecedores agricultura familiar/
#     indígenas/quilombolas/assentados nas compras de alimentos (busca textual)
#   Inclusao_Equidade — Proporção de contratos com menção a inclusão e equidade
#     (busca textual simples, ver planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx)
#
# S16/S17 (dependem da RAIS) → adicionados ao script
#   08_indicadores_aprovados_RAIS_CNPJ_COMP.R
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
library(readxl)

options(OutDec = ",")
options(scipen = 999)

# ================================================================================
# PARÂMETROS E CONFIGURAÇÕES
# ================================================================================

dir_ind  <- path(here("tasks", "indicadores-encp", "outputs"))
dir_diag <- here("tasks", "indicadores-encp", "outputs", "diagnosticos")
dir_create(dir_ind,  recurse = TRUE)
dir_create(dir_diag, recurse = TRUE)

pqt_path <- here("dados", "bdncp_executivo_federal.parquet")
pqt_sql  <- normalizePath(pqt_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_path)) {
  stop(glue("Arquivo não encontrado: {pqt_path}\nRode o script 06_tratamento_bdncp.R primeiro."))
}

ANOS     <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

# ================================================================================
# CONEXÃO E VIEW (filtro OutMGI = 0 aplicado universalmente)
# ================================================================================

cat("\n==== Conexão ao bdncp_executivo_federal ====\n")

con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_sql}', union_by_name=true)
  WHERE OutMGI = 0
"))

cat("[ok] View bdncp criada — OutMGI = 0 aplicado universalmente\n")

total_por_ano <- dbGetQuery(con, "
  SELECT
    YEAR(r_data_resultado)        AS ano,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor_total_ano
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_data_resultado         IS NOT NULL
    AND r_valor_total_homologado IS NOT NULL
    AND r_valor_total_homologado  > 0
  GROUP BY ano
  ORDER BY ano
")

cat("\nDenominador de referência (total homologado por ano):\n")
print(total_por_ano)

schema <- dbGetQuery(con, "DESCRIBE bdncp")
cat("\nEsquema de colunas do bdncp:\n")
print(schema[, c("column_name", "column_type")])

# ================================================================================
# ─── EIXO ECONÔMICO ─────────────────────────────────────────────────────────────
# ================================================================================

# ================================================================================
# E6 — Participação das MEIs (proxy: Empresário Individual)
# Fórmula: Σ(valor com r_natureza_juridica_id = '2135') / Σ(valor total homologado)
# Denominador: valor total homologado geral, sem exclusão de porte (decisão
# revista — antes excluía r_porte_fornecedor_nome = 'Não se aplica').
#
# NOTA METODOLÓGICA: MEI não existe como categoria separada no Compras.gov.
# O sistema registra MEI como ME. Usamos r_natureza_juridica_id = '2135'
# (Empresário Individual — CNPJ CONCLA) como proxy. Todo MEI é Empresário
# Individual, mas nem todo Empresário Individual é MEI — pode superestimar.
# Código idêntico ao calculado no script 08_indicadores_aprovados.R.
# ================================================================================

# Verificação: confirmar presença do código 2135 na base
e6_natureza_distr <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)        AS ano,
    r_natureza_juridica_id,
    r_natureza_juridica_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND r_natureza_juridica_id = '2135'
  GROUP BY r_natureza_juridica_id, r_natureza_juridica_nome, ano
  ORDER BY n_itens DESC
"))

cat("\nE6 — registros com natureza jurídica 2135 (Empresário Individual):\n")
print(e6_natureza_distr)

# Cálculo simples
e6_mei <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN r_natureza_juridica_id = '2135'
             THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS e6_mei_proxy
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE6 (MEI — proxy Empresário Individual cod 2135):\n")
print(e6_mei)

# Cálculo com colunas
e6_mei_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN r_natureza_juridica_id = '2135'
               THEN r_valor_total_homologado ELSE 0.0 END) AS ei_valor,
      SUM(r_valor_total_homologado)                         AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, ei_valor, total, ei_valor / total * 100 AS e6_mei_proxy
  FROM base ORDER BY ano
"))

# ================================================================================
# E10 — Índice de Concentração em Demais Empresas
# Fórmula: Σ(valor com r_porte_fornecedor_nome = 'Demais') / Σ(valor total)
# 'Demais' = fornecedores que não são ME nem EPP.
# Denominador: valor total homologado GERAL, sem exclusões (alinhado a E6/E7/E8
#   após a revisão de decisão — 'Não se aplica' NÃO é mais excluído).
# ================================================================================

# Verificação: confirmar valores distintos de porte (incluindo 'Demais')
e10_porte_distr <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)        AS ano,
    r_porte_fornecedor_id,
    r_porte_fornecedor_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY r_porte_fornecedor_id, r_porte_fornecedor_nome, ano
  ORDER BY valor DESC
"))

cat("\nE10 — distribuição de porte (incluindo 'Demais'):\n")
print(e10_porte_distr)

# Cálculo simples
e10_demais <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN r_porte_fornecedor_nome = 'Demais'
             THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS e10_demais
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE10 — Participação das Demais Empresas no Valor Homologado:\n")
print(e10_demais)

# Cálculo com colunas
e10_demais_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN r_porte_fornecedor_nome = 'Demais'
               THEN r_valor_total_homologado ELSE 0.0 END) AS demais,
      SUM(r_valor_total_homologado)                         AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, demais, total, demais / total * 100 AS e10_demais
  FROM base ORDER BY ano
"))

# ================================================================================
# E13 — Índice de Intensidade Tecnológica
# Fórmula: Σ(r_valor_total_homologado × peso_CNAE) / Σ(r_valor_total_homologado)
# Pesos (classificação OCDE/CNAE, Classificacao_OCDE_CNAE_Intensidade_Tecnológica.xlsx):
#   Alta       = 4  (farmacêutica, eletrônicos, aeronaves, armas)
#   Média-alta = 3  (veículos, máquinas, químicos, elétricos, instr. médicos)
#   Média-baixa= 2  (plásticos, minerais, metalurgia, manutenção M&E, embarcações,
#                    veículos ferroviários/militares, produtos diversos exceto 32.5)
#   Baixa      = 1  (alimentos 10-12, têxteis, vestuário, calçados, madeira, papel,
#                    impressão, refino, móveis, produtos de metal exceto 25.1)
# Denominador: total geral (inclui fornecedores sem CNAE de manufatura → peso=0).
# Cobertura f_codigoCnae: ~90% dos itens por valor.
# Matching: f_codigoCnae (7 dígitos) // 100000 = divisão; // 10000 = grupo.
# ================================================================================

e13_peso_sql <- "
  CASE
    -- Alta (4): farmaceutica (21), eletronicos/opticos (26),
    --           aeronaves (303), armas e municoes (251)
    WHEN f_codigoCnae // 100000 IN (21, 26)                                 THEN 4
    WHEN f_codigoCnae // 10000  IN (303, 251)                               THEN 4
    -- Media-alta (3): veiculos (29), maquinas (28), quimicos (20),
    --                 eletricos (27), instrumentos medicos e odontologicos (325)
    WHEN f_codigoCnae // 100000 IN (29, 28, 20, 27)                         THEN 3
    WHEN f_codigoCnae // 10000  = 325                                       THEN 3
    -- Media-baixa (2): plasticos/borracha (22), minerais nao-metalicos (23),
    --                  metalurgia basica (24), manutencao/reparacao M&E (33),
    --                  div 30 exceto aeronaves 303 (veic. ferrov., embarcacoes, militares),
    --                  div 32 exceto instr. medicos 325 (produtos diversos)
    WHEN f_codigoCnae // 100000 = 30 AND f_codigoCnae // 10000 != 303       THEN 2
    WHEN f_codigoCnae // 100000 = 32 AND f_codigoCnae // 10000 != 325       THEN 2
    WHEN f_codigoCnae // 100000 IN (22, 23, 24, 33)                         THEN 2
    -- Baixa (1): alimentos/bebidas/fumo (10,11,12), texteis (13), vestuario (14),
    --            calcados/couros (15), madeira (16), papel/celulose (17),
    --            impressao (18), refino/biocombustivel (19), moveis (31),
    --            div 25 exceto armas 251 (produtos de metal)
    WHEN f_codigoCnae // 100000 IN (10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 31) THEN 1
    WHEN f_codigoCnae // 100000 = 25 AND f_codigoCnae // 10000 != 251       THEN 1
    ELSE NULL
  END"

e13_intens_tec <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    ROUND(
      SUM(CASE WHEN ({e13_peso_sql}) IS NOT NULL
               THEN r_valor_total_homologado * ({e13_peso_sql})
               ELSE 0 END)
      / SUM(r_valor_total_homologado),
    4) AS e13_indice_intens_tec,
    ROUND(SUM(CASE WHEN ({e13_peso_sql}) IS NOT NULL
                   THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado) * 100, 2) AS pct_manufatura_no_total,
    COUNT(*) AS n_itens_total,
    SUM(CASE WHEN ({e13_peso_sql}) IS NOT NULL THEN 1 ELSE 0 END) AS n_itens_manufatura
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE13 — Índice de Intensidade Tecnológica:\n")
print(e13_intens_tec)

e13_diag_pesos <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    ({e13_peso_sql}) AS peso_tecnologico,
    COUNT(*) AS n_itens,
    ROUND(SUM(r_valor_total_homologado) / 1e9, 3) AS valor_bi,
    ROUND(SUM(r_valor_total_homologado) * 100.0
          / SUM(SUM(r_valor_total_homologado)) OVER (PARTITION BY YEAR(r_data_resultado)), 2) AS pct_do_total
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY 1, 2 ORDER BY 1, 2
"))

# ================================================================================
# E16 — Índice de Diferença entre o Valor Estimado e o Valor Homologado
# Fórmula: (Σ homologado - Σ estimado) / Σ estimado × 100
# Estimado em nível de item: i_quantidade × i_valor_unitario_estimado
# (evita a dupla contagem que ocorreria com c_valor_total_estimado).
# Interpretação:
#   0%       = plena aderência (homologado = estimado)
#   negativo = homologado abaixo do estimado
#   positivo = homologado acima do estimado
# Cobertura: ~96-99% dos itens têm as três colunas preenchidas e > 0.
#
# TRATAMENTO DE OUTLIERS (por EXCLUSÃO). A razão r = estimado/homologado tem uma
# cauda superior muito pesada: poucos itens com valor_unit_estimado implausível
# (r na casa de centenas/milhares) concentram somas de estimado na ordem de
# trilhões de reais e dominam o índice. O tratamento remove esses itens (não os
# substitui), sempre na cauda superior de r. Três subindicadores:
#   (1) E16          — baseline, sem corte (todos os itens com as 3 colunas > 0).
#   (2) E16_trim_p95 — exclui itens com r > p95 (percentil 95 de r, por ano).
#   (3) E16_trim_iqr — exclui itens com r > Q3 + 1,5·IQR (cerca de Tukey, por ano).
# ================================================================================

# Verificação: cobertura das três colunas usadas no cálculo
e16_cobertura <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    COUNT(*)               AS n_total,
    SUM(CASE WHEN i_quantidade > 0
              AND i_valor_unitario_estimado > 0
              AND r_valor_total_homologado  > 0
             THEN 1 ELSE 0 END) AS n_tres_ok,
    ROUND(100.0 * SUM(CASE WHEN i_quantidade > 0
                             AND i_valor_unitario_estimado > 0
                             AND r_valor_total_homologado  > 0
                           THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_tres_ok
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

cat("\nE16 — cobertura (quantidade × valor unit estimado × valor homologado):\n")
print(e16_cobertura)

# Cálculo dos três subindicadores em uma única query. A CTE `base` monta o
# estimado, o homologado e a razão r = estimado/homologado por item; `lim` calcula
# por ano o percentil 95 de r e os quartis (para a cerca de Tukey). A agregação
# final aplica a fórmula (homologado - estimado)/estimado × 100 sobre os itens
# RETIDOS em cada método (exclusão da cauda superior de r):
#   - e16_var_baseline  (1) sem corte
#   - e16_var_trim_p95  (2) excluindo r > p95
#   - e16_var_trim_iqr  (3) excluindo r > Q3 + 1,5·IQR
e16_variacao <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado)                              AS ano,
      i_quantidade * i_valor_unitario_estimado            AS estimado,
      r_valor_total_homologado                            AS homologado,
      (i_quantidade * i_valor_unitario_estimado)
        / r_valor_total_homologado                        AS razao
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND i_quantidade              > 0
      AND i_valor_unitario_estimado > 0
      AND r_valor_total_homologado  > 0
  ),
  lim AS (
    SELECT ano,
      quantile_cont(razao, 0.95) AS p95,
      quantile_cont(razao, 0.25) AS q1,
      quantile_cont(razao, 0.75) AS q3
    FROM base GROUP BY ano
  )
  SELECT
    b.ano,
    -- (1) baseline, sem corte
    SUM(b.homologado - b.estimado) / SUM(b.estimado) * 100        AS e16_var_baseline,
    -- (2) trimming: exclui r > p95
    SUM(CASE WHEN b.razao <= l.p95 THEN b.homologado - b.estimado ELSE 0 END)
      / NULLIF(SUM(CASE WHEN b.razao <= l.p95 THEN b.estimado ELSE 0 END), 0) * 100
                                                                  AS e16_var_trim_p95,
    -- (3) trimming: exclui r > Q3 + 1,5·IQR (cerca de Tukey)
    SUM(CASE WHEN b.razao <= l.q3 + 1.5*(l.q3-l.q1) THEN b.homologado - b.estimado ELSE 0 END)
      / NULLIF(SUM(CASE WHEN b.razao <= l.q3 + 1.5*(l.q3-l.q1) THEN b.estimado ELSE 0 END), 0) * 100
                                                                  AS e16_var_trim_iqr,
    COUNT(*)                                                      AS n_itens,
    SUM(CASE WHEN b.razao > l.p95 THEN 1 ELSE 0 END)              AS n_rem_p95,
    SUM(CASE WHEN b.razao > l.q3 + 1.5*(l.q3-l.q1) THEN 1 ELSE 0 END) AS n_rem_iqr,
    ROUND(MAX(l.p95), 3)                                          AS razao_p95,
    ROUND(MAX(l.q3 + 1.5*(l.q3-l.q1)), 3)                         AS cerca_sup_iqr
  FROM base b JOIN lim l ON l.ano = b.ano
  GROUP BY b.ano ORDER BY b.ano
"))

cat("\nE16 — Diferença entre Valor Estimado e Homologado (%) — 3 variantes:\n")
print(e16_variacao[, c("ano", "e16_var_baseline", "e16_var_trim_p95",
                       "e16_var_trim_iqr", "n_rem_p95", "n_rem_iqr")])

# ================================================================================
# E17 — Índice de Intensidade das PDPs (Ministério da Saúde)
# E18 — Índice de Internalização Avançada das PDPs (Fase IV)
#
# E17: Σ(valor MS em itens casando com produto PDP vigente) / Σ(total MS)
# E18: Σ(valor MS em itens casando com PDP Fase IV) / Σ(total PDP vigente MS)
#
# Identificação MS: c_orgao_entidade_cnpj = '00394544000185'
# (verificado: equivalente ao filtro ILIKE '%MINISTERIO DA SAUDE%')
#
# Linking PDP: text matching de i_descricao OU i_descricao_detalhada contra
# coluna "Produto" (dados_PDPs.xlsx), filtrado por Status da PDP = "Vigente".
# Normalização: tolower() ANTES do iconv (evita perda do 1º char no Windows).
# ================================================================================

caminho_pdps <- here("tasks", "indicadores-encp", "inputs", "dados_PDPs.xlsx")
if (!file_exists(caminho_pdps)) stop(glue("Arquivo não encontrado: {caminho_pdps}"))

pdps_raw <- read_xlsx(caminho_pdps)

cat("\nE17/E18 — estrutura de dados_PDPs.xlsx:\n")
cat("Colunas:", paste(names(pdps_raw), collapse = " | "), "\n")
cat("Linhas totais:", nrow(pdps_raw), "\n")
cat("Status da PDP:\n"); print(table(pdps_raw[["Status da PDP"]]))
cat("Fase:\n");          print(table(pdps_raw[["Fase"]]))

pdps_vigentes <- pdps_raw |>
  filter(`Status da PDP` == "Vigente") |>
  mutate(produto_norm = trimws(toupper(iconv(tolower(Produto), to = "ASCII//TRANSLIT"))))

pdps_fase_iv <- pdps_vigentes |> filter(Fase == "IV")

cat("\nE17/E18 — PDPs vigentes:", nrow(pdps_vigentes), "| Fase IV:", nrow(pdps_fase_iv), "\n")

dbWriteTable(con, "pdp_vigentes", pdps_vigentes[, "produto_norm", drop = FALSE], overwrite = TRUE)
dbWriteTable(con, "pdp_fase_iv",  pdps_fase_iv[,  "produto_norm", drop = FALSE], overwrite = TRUE)
cat("[ok] Tabelas pdp_vigentes e pdp_fase_iv registradas no DuckDB\n")

# Verificação: cobertura das colunas de descrição no recorte do MS
e17_cobertura_desc <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    COUNT(*) AS n_total,
    SUM(CASE WHEN i_descricao IS NOT NULL AND i_descricao != ''
             THEN 1 ELSE 0 END) AS n_descricao,
    SUM(CASE WHEN i_descricao_detalhada IS NOT NULL AND i_descricao_detalhada != ''
             THEN 1 ELSE 0 END) AS n_descricao_detalhada,
    ROUND(100.0 * SUM(CASE WHEN i_descricao IS NOT NULL AND i_descricao != ''
                           THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_descricao,
    ROUND(100.0 * SUM(CASE WHEN i_descricao_detalhada IS NOT NULL AND i_descricao_detalhada != ''
                           THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_desc_detalhada
  FROM bdncp
  WHERE c_orgao_entidade_cnpj = '00394544000185'
    AND YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE17 — cobertura das colunas de descrição (Ministério da Saúde):\n")
print(e17_cobertura_desc)

###########################################################################################################
# PONTO DE ATENÇÃO: MATCHING TEXTUAL DE PRODUTOS PDP
# O linking entre itens do BDNCP e produtos PDP é feito por busca textual
# (LIKE '%produto%') em i_descricao e i_descricao_detalhada. Falsos positivos
# (ex.: "INSULINA" casa com qualquer item com essa palavra) e falsos negativos
# (nomes muito abreviados) são esperados. A coluna n_itens_pdp_casados reporta
# a cobertura para avaliação. Refinamentos futuros podem usar CATMAT/NCM se
# disponíveis na planilha PDP.
###########################################################################################################

# E17 — Cálculo
e17_pdps <- dbGetQuery(con, glue("
  SELECT
    YEAR(b.r_data_resultado) AS ano,
    SUM(CASE WHEN EXISTS (
          SELECT 1 FROM pdp_vigentes p
          WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
             OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
        ) THEN b.r_valor_total_homologado ELSE 0.0 END)
      / SUM(b.r_valor_total_homologado) * 100        AS e17_intensidade_pdp_pct,
    SUM(CASE WHEN EXISTS (
          SELECT 1 FROM pdp_vigentes p
          WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
             OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
        ) THEN 1 ELSE 0 END)                         AS n_itens_pdp_casados,
    COUNT(*) AS n_itens_ms,
    ROUND(SUM(b.r_valor_total_homologado) / 1e9, 3)  AS total_ms_bi
  FROM bdncp b
  WHERE b.c_orgao_entidade_cnpj = '00394544000185'
    AND YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE17 — Intensidade das PDPs (Ministério da Saúde):\n")
print(e17_pdps)

# E18 — Cálculo (Fase IV / total Vigentes, ambos no recorte MS)
e18_pdps_iv <- dbGetQuery(con, glue("
  SELECT
    YEAR(b.r_data_resultado) AS ano,
    SUM(CASE WHEN EXISTS (
          SELECT 1 FROM pdp_fase_iv p
          WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
             OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
        ) THEN b.r_valor_total_homologado ELSE 0.0 END)
      / NULLIF(SUM(CASE WHEN EXISTS (
          SELECT 1 FROM pdp_vigentes p
          WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
             OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
        ) THEN b.r_valor_total_homologado ELSE 0.0 END), 0) * 100
        AS e18_internalizacao_pdp_pct,
    SUM(CASE WHEN EXISTS (
          SELECT 1 FROM pdp_fase_iv p
          WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
             OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
        ) THEN 1 ELSE 0 END) AS n_itens_fase_iv,
    SUM(CASE WHEN EXISTS (
          SELECT 1 FROM pdp_vigentes p
          WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
             OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
        ) THEN 1 ELSE 0 END) AS n_itens_vigentes
  FROM bdncp b
  WHERE b.c_orgao_entidade_cnpj = '00394544000185'
    AND YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE18 — Internalização Avançada PDPs Fase IV / Vigentes (MS):\n")
print(e18_pdps_iv)

# ================================================================================
# E19 — Aplicação da Margem de Preferência por NCM Elegível
# Fórmula: Σ(valor com r_aplicacao_margem_preferencia = TRUE)
#          / Σ(valor total) × 100
#          restrito a itens cujo i_codigo_NCM está na lista de NCMs elegíveis
# Fonte: tasks/indicadores-encp/inputs/lista_completa_ncm_margens.xlsx
# ================================================================================

caminho_ncm <- here("tasks", "indicadores-encp", "inputs", "lista_completa_ncm_margens.xlsx")
if (!file_exists(caminho_ncm)) stop(glue("Arquivo não encontrado: {caminho_ncm}"))

# Verificação da estrutura
ncm_check <- read_xlsx(caminho_ncm, n_max = 10)
cat("\nE19 — primeiras linhas de lista_completa_ncm_margens.xlsx:\n")
print(ncm_check)
cat("Colunas:", paste(names(ncm_check), collapse = " | "), "\n")

# Leitura dos NCMs elegíveis: remove todos os caracteres não-dígito (inclui
# espaços inseparáveis que trimws() não remove) e filtra por comprimento 6-8.
ncm_raw      <- read_xlsx(caminho_ncm, col_names = FALSE)
ncm_elig_raw <- gsub("[^0-9]", "", as.character(ncm_raw[[2]]))
ncm_elig     <- unique(ncm_elig_raw[!is.na(ncm_elig_raw) & nchar(ncm_elig_raw) >= 6 & nchar(ncm_elig_raw) <= 8])
ncm_elig     <- unique(sprintf("%08d", as.integer(ncm_elig)))

cat(glue("\nE19 — {length(ncm_elig)} NCMs elegíveis carregados.\n"))
cat("Primeiros NCMs:", paste(head(ncm_elig), collapse = ", "), "\n")

dbWriteTable(con, "ncm_margens",
             data.frame(ncm = ncm_elig, stringsAsFactors = FALSE),
             overwrite = TRUE)
cat("[ok] Tabela ncm_margens registrada no DuckDB\n")

# Verificação: itens BDNCP com NCM coberto pela lista
e19_cobertura_ncm <- dbGetQuery(con, glue("
  SELECT
    YEAR(b.r_data_resultado) AS ano,
    COUNT(*) AS n_total,
    SUM(CASE WHEN nm.ncm IS NOT NULL THEN 1 ELSE 0 END) AS n_ncm_coberto,
    ROUND(100.0 * SUM(CASE WHEN nm.ncm IS NOT NULL THEN 1 ELSE 0 END)
          / COUNT(*), 2) AS pct_coberto
  FROM bdncp b
  LEFT JOIN ncm_margens nm
    ON LPAD(CAST(TRY_CAST(b.i_codigo_NCM AS BIGINT) AS VARCHAR), 8, '0') = nm.ncm
  WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE19 — cobertura de NCMs na lista de elegíveis:\n")
print(e19_cobertura_ncm)

# Cálculo
e19_margem_ncm <- dbGetQuery(con, glue("
  SELECT
    YEAR(b.r_data_resultado) AS ano,
    SUM(CASE WHEN b.r_aplicacao_margem_preferencia = TRUE
             THEN b.r_valor_total_homologado ELSE 0.0 END)
      / SUM(b.r_valor_total_homologado) * 100 AS e19_margem_ncm_pct,
    COUNT(DISTINCT LPAD(CAST(TRY_CAST(b.i_codigo_NCM AS BIGINT) AS VARCHAR), 8, '0'))
      AS n_ncm_distintos,
    SUM(CASE WHEN b.r_aplicacao_margem_preferencia = TRUE THEN 1 ELSE 0 END)
      AS n_itens_com_margem,
    COUNT(*) AS n_itens_total
  FROM bdncp b
  JOIN ncm_margens nm
    ON LPAD(CAST(TRY_CAST(b.i_codigo_NCM AS BIGINT) AS VARCHAR), 8, '0') = nm.ncm
  WHERE b.r_valor_total_homologado > 0
    AND YEAR(b.r_data_resultado) IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

cat("\nE19 — Aplicação da Margem de Preferência (NCMs elegíveis):\n")
print(e19_margem_ncm)

# ================================================================================
# E20 — Racionalização de Bens Móveis   [DIFERIDO]
# O BDNCP não contém campo para identificar aquisições por cessão ou
# transferência de bens móveis. Diferido até disponibilidade do dado.
# ================================================================================

e20_nota <- data.frame(
  indicador = "E20",
  status    = "Diferido",
  motivo    = "BDNCP nao contem campo para identificar bens moveis adquiridos por cessao ou transferencia",
  stringsAsFactors = FALSE
)

cat("\nE20 — diferido (ver coluna motivo):\n")
print(e20_nota)

# ================================================================================
# E21 — CR5 — Concentração nos 5 Maiores Fornecedores
# Fórmula: Σ(valor dos 5 maiores fornecedores por ano) / Σ(valor total)
# Grain: fornecedor (i_cod_fornecedor) × ano.
# ROW_NUMBER() sem desempate secundário (consistente com metodologia seção 3.3).
# Executa ANTES um diagnóstico top-5 com razão social e CNPJ.
# ================================================================================

# Diagnóstico: top-5 por ano com nome e CNPJ
e21_top5_diag <- dbGetQuery(con, glue("
  WITH por_forn AS (
    SELECT
      YEAR(r_data_resultado)          AS ano,
      i_cod_fornecedor                AS cnpj,
      f_nomeRazaoSocialFornecedor     AS razao_social,
      SUM(r_valor_total_homologado)   AS valor
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano, i_cod_fornecedor, f_nomeRazaoSocialFornecedor
  ),
  ranked AS (
    SELECT *,
      ROW_NUMBER() OVER (PARTITION BY ano ORDER BY valor DESC) AS rank
    FROM por_forn
  )
  SELECT ano, rank, cnpj, razao_social,
    ROUND(valor / 1e9, 3) AS valor_bi
  FROM ranked
  WHERE rank <= 5
  ORDER BY ano, rank
"))

cat("\nE21 — Diagnóstico: 5 Maiores Fornecedores por ano:\n")
print(e21_top5_diag)

# CR5 — Cálculo simples
e21_cr5 <- dbGetQuery(con, glue("
  WITH por_forn AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      i_cod_fornecedor,
      SUM(r_valor_total_homologado) AS valor_forn
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano, i_cod_fornecedor
  ),
  ranked AS (
    SELECT *,
      ROW_NUMBER() OVER (PARTITION BY ano ORDER BY valor_forn DESC) AS rn
    FROM por_forn
  ),
  total_ano AS (
    SELECT YEAR(r_data_resultado) AS ano,
      SUM(r_valor_total_homologado) AS valor_total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT r.ano,
    SUM(r.valor_forn) / t.valor_total       AS e21_cr5,
    SUM(r.valor_forn) / t.valor_total * 100 AS e21_cr5_pct
  FROM ranked r
  JOIN total_ano t ON r.ano = t.ano
  WHERE r.rn <= 5
  GROUP BY r.ano, t.valor_total
  ORDER BY r.ano
"))

cat("\nE21 — CR5 (proporção do valor total nos 5 maiores):\n")
print(e21_cr5)

# CR5 — Cálculo com colunas
e21_cr5_2 <- dbGetQuery(con, glue("
  WITH por_forn AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      i_cod_fornecedor,
      SUM(r_valor_total_homologado) AS valor_forn
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano, i_cod_fornecedor
  ),
  ranked AS (
    SELECT *,
      ROW_NUMBER() OVER (PARTITION BY ano ORDER BY valor_forn DESC) AS rn,
      COUNT(*) OVER (PARTITION BY ano)                               AS n_forn_total
    FROM por_forn
  ),
  total_ano AS (
    SELECT YEAR(r_data_resultado) AS ano,
      SUM(r_valor_total_homologado) AS valor_total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT r.ano,
    MAX(r.n_forn_total)                     AS n_fornecedores_total,
    ROUND(SUM(r.valor_forn) / 1e9, 3)       AS valor_top5_bi,
    ROUND(t.valor_total / 1e9, 3)           AS valor_total_bi,
    SUM(r.valor_forn) / t.valor_total       AS e21_cr5,
    SUM(r.valor_forn) / t.valor_total * 100 AS e21_cr5_pct
  FROM ranked r
  JOIN total_ano t ON r.ano = t.ano
  WHERE r.rn <= 5
  GROUP BY r.ano, t.valor_total
  ORDER BY r.ano
"))

# ================================================================================
# G10 — Índice de Utilização do Sistema de Registro de Preços (SRP)
# Fórmula: Σ(valor homologado com c_srp = TRUE) / Σ(valor total) × 100
# Coluna-chave: c_srp (BOOLEAN) — confirmada via DESCRIBE bdncp; cobertura 100%
# (sem NULL) nos itens com valor homologado > 0.
# View: bdncp (OutMGI = 0) — padrão, sem necessidade de view especial (G10 não
# depende de status de resultado, ao contrário de G3/G4/G6).
# ================================================================================

# Verificação: distribuição de c_srp por ano
g10_srp_distr <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    c_srp,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano, c_srp ORDER BY ano, c_srp
"))

cat("\nG10 — distribuição de c_srp por ano:\n")
print(g10_srp_distr)

# Cálculo
g10_srp <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN c_srp = TRUE THEN r_valor_total_homologado ELSE 0.0 END)
      / SUM(r_valor_total_homologado) * 100 AS g10_srp_pct
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nG10 — Índice de Utilização do SRP:\n")
print(g10_srp)

# ================================================================================
# S11 e S15 — Agricultura Familiar (numerador nativo do BDNCP via amparo legal)
#
# HISTÓRICO: a primeira tentativa usava um numerador EXTERNO (PAA.xlsx + PNAE.xlsx,
# valores empenhados) contra o denominador do BDNCP (valores homologados) — fontes
# de naturezas distintas, que produziram S15/2023 > 100% (numerador maior que o
# denominador). Essa versão foi descartada.
#
# VERSÃO ATUAL: numerador calculado inteiramente dentro do BDNCP, via amparo
# legal (coluna `c_amparo_legal_nome`, valor canônico "Lei X/AAAA, Art. Y" —
# confirmado que é a coluna correta: contém lei E artigo, sem variantes de
# formatação "Lei nº"):
#   - "Lei 14.628/2023, Art. 4º"      — PAA (Programa de Aquisição de Alimentos):
#       "O Poder Executivo... poderá adquirir, dispensada a licitação, os
#       alimentos produzidos pelos beneficiários fornecedores..." Confirmado
#       na descrição (c_amparo_legal_descricao). NOTA: existe também
#       "Lei 14.628/2023, Art. 12" no mesmo diploma, mas trata do MECANISMO DE
#       PAGAMENTO (não da autorização de compra em si) — excluído do filtro.
#   - "Lei 11.947/2009, Art. 14, 1º"  — PNAE (cota de agricultura familiar):
#       "aquisição de gêneros alimentícios diretamente da agricultura familiar
#       e do empreendedor familiar rural..., priorizando-se os assentamentos da
#       reforma agrária, as comunidades tradicionais indígenas, as comunidades
#       quilombolas e os grupos formais e informais de mulheres." Confirmado
#       na descrição. NOTA: só aparece em 2025 na base (zero em 2023/2024) —
#       ver limitação abaixo.
#
# ⚠ LIMITAÇÃO — escala muito menor que a versão anterior: o numerador agora
# soma ~R$0,9M (2023) / R$87M (2024) / R$143M (2025), ordens de grandeza menor
# que os valores empenhados nacionais de PAA+PNAE (R$2,6bi/2,1bi/3,7bi) usados
# na tentativa anterior. Isso porque `bdncp_executivo_federal.parquet` cobre
# apenas o Executivo Federal, e a esmagadora maioria da execução de PAA/PNAE
# ocorre via transferências a estados e municípios (fora do escopo desta base).
# S11/S15 aqui medem, portanto, apenas a fatia de compras de AF homologadas
# DIRETAMENTE pelo Executivo Federal sob esses amparos legais específicos —
# não o programa nacional PAA/PNAE como um todo.
#
# ⚠ LIMITAÇÃO — Lei 11.947/2009 Art. 14 §1º ausente em 2023-2024: pode refletir
# mudança na prática de citação do amparo legal ao longo do tempo (não
# necessariamente ausência real de compras PNAE-AF pelo Executivo Federal
# nesses anos). Não investigado a fundo; sinalizado para revisão futura.
#
# Numerador validado contra a lista CATMAT de alimentos (mesma de S15/A1-A12):
# ~96-100% do valor sob esses amparos já é classificado como gênero alimentício
# (i_material_ou_servico = 'M' + i_cod_item_catalogo na lista), confirmando
# que os amparos identificam corretamente compras de alimentos da AF.
# ================================================================================

# Lista de códigos CATMAT de gêneros alimentícios (usada em S15 e, mais
# adiante, em P_familiar_indig_quil_ass — carregada uma única vez aqui).
alimentos_df_pfiqa  <- read_xlsx(here("tasks", "indicadores-encp", "inputs", "códigos gêneros alimentícios.xlsx"), sheet = "Alimentos_humanos")
codigos_alim_pfiqa   <- unique(suppressWarnings(as.numeric(alimentos_df_pfiqa[[7]])))
codigos_alim_pfiqa   <- codigos_alim_pfiqa[!is.na(codigos_alim_pfiqa)]
codigos_sql_pfiqa    <- paste(codigos_alim_pfiqa, collapse = ", ")

amparos_af_sql <- "('Lei 14.628/2023, Art. 4º', 'Lei 11.947/2009, Art. 14, 1º')"

s11_s15_diag <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN c_amparo_legal_nome IN {amparos_af_sql}
             THEN r_valor_total_homologado ELSE 0 END) AS valor_af_bdncp,
    SUM(CASE WHEN c_amparo_legal_nome IN {amparos_af_sql}
             AND i_material_ou_servico = 'M' AND i_cod_item_catalogo IN ({codigos_sql_pfiqa})
             THEN r_valor_total_homologado ELSE 0 END) AS valor_af_alimento
  FROM bdncp
  WHERE r_valor_total_homologado > 0
    AND YEAR(r_data_resultado) IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

cat("\nS11/S15 — diagnóstico (valor AF total sob amparo legal / valor AF ∩ alimento):\n")
print(s11_s15_diag)

# S11 — Participação da AF nas Compras Públicas (denominador: total BDNCP)
s11 <- merge(s11_s15_diag[, c("ano", "valor_af_bdncp")],
             total_por_ano[, c("ano", "valor_total_ano")], by = "ano") |>
  transform(
    s11_af_prop    = valor_af_bdncp / valor_total_ano * 100,
    valor_af_bi    = round(valor_af_bdncp   / 1e9, 4),
    valor_total_bi = round(valor_total_ano  / 1e9, 4)
  )

cat("\nS11 — Agricultura Familiar (amparo legal) / Total BDNCP:\n")
print(s11)

# S15 — Participação da AF no Total de Alimentos (numerador e denominador
# restritos a itens de alimento via CATMAT — mesma lista de códigos usada
# no denominador de P_familiar_indig_quil_ass, carregada anteriormente)
s15_denom <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(r_valor_total_homologado) AS valor_alimentos_ano
  FROM bdncp
  WHERE r_valor_total_homologado > 0
    AND i_material_ou_servico = 'M'
    AND i_cod_item_catalogo IN ({codigos_sql_pfiqa})
    AND YEAR(r_data_resultado) IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

s15 <- merge(s11_s15_diag[, c("ano", "valor_af_alimento")], s15_denom, by = "ano") |>
  transform(
    s15_af_alim_prop   = valor_af_alimento / valor_alimentos_ano * 100,
    valor_af_bi        = round(valor_af_alimento   / 1e9, 4),
    valor_alimentos_bi = round(valor_alimentos_ano / 1e9, 4)
  )

cat("\nS15 — Agricultura Familiar (amparo legal) / Total Alimentos BDNCP:\n")
print(s15)
# ================================================================================

# ================================================================================
# P_familiar_indig_quil_ass — Participação de Fornecedores da Agricultura Familiar,
# Indígenas, Quilombolas e Assentados nas Compras de Alimentos
#
# Fórmula: Nº contratos com fornecedor mencionando esses grupos (E vinculados a
#          gêneros alimentícios) / Nº contratos vinculados a gêneros alimentícios × 100
#
# Coluna-chave (numerador): r_nome_razao_social_fornecedor — busca textual ILIKE.
# Termos: QUILOMBOLA, QUILOMBO, INDIGENA, ASSENTAD (assentado/assentamento),
#         AGRICULTURA FAMILIAR, AGRICULTOR FAMILIAR, AGRICULTORES FAMILIARES.
# Termos confirmados via amostragem de nomes distintos que casam com os padrões
# (cooperativas/associações de agricultores familiares, quilombolas, indígenas
# e assentamentos — sem falsos positivos aparentes na amostra revisada).
#
# Denominador: mesma lista de códigos CATMAT de "códigos gêneros alimentícios.xlsx"
# (aba Alimentos_humanos, coluna "Código do Item"), filtro i_material_ou_servico = 'M'
# — padrão idêntico ao usado nos indicadores ambientais A1-A12.
#
# Numerador restrito à INTERSEÇÃO com o denominador (contratos que são de
# fornecedor do grupo E vinculados a alimentos) — decisão confirmada com a
# usuária para não contar contratos não-alimentares desses fornecedores.
# ================================================================================

cat(glue("\n[P_familiar_indig_quil_ass] {length(codigos_alim_pfiqa)} códigos CATMAT de alimentos carregados.\n"))

termo_grupo_sql <- "
  (r_nome_razao_social_fornecedor ILIKE '%QUILOMBOLA%'
    OR r_nome_razao_social_fornecedor ILIKE '%QUILOMBO%'
    OR r_nome_razao_social_fornecedor ILIKE '%INDIGENA%'
    OR r_nome_razao_social_fornecedor ILIKE '%ASSENTAD%'
    OR r_nome_razao_social_fornecedor ILIKE '%AGRICULTURA FAMILIAR%'
    OR r_nome_razao_social_fornecedor ILIKE '%AGRICULTOR FAMILIAR%'
    OR r_nome_razao_social_fornecedor ILIKE '%AGRICULTORES FAMILIARES%')
"

# Verificação: contratos do grupo (total, sem filtro de item) x contratos de
# alimento (denominador) x interseção (numerador)
p_fiqa_diag <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    COUNT(DISTINCT CASE WHEN {termo_grupo_sql} THEN i_id_compra END) AS n_contratos_grupo_total,
    COUNT(DISTINCT CASE WHEN i_material_ou_servico = 'M'
                         AND i_cod_item_catalogo IN ({codigos_sql_pfiqa})
                    THEN i_id_compra END)                             AS n_contratos_alimento,
    COUNT(DISTINCT CASE WHEN {termo_grupo_sql}
                         AND i_material_ou_servico = 'M'
                         AND i_cod_item_catalogo IN ({codigos_sql_pfiqa})
                    THEN i_id_compra END)                             AS n_contratos_grupo_e_alimento
  FROM bdncp
  WHERE r_valor_total_homologado > 0
    AND YEAR(r_data_resultado) IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

cat("\nP_familiar_indig_quil_ass — diagnóstico (grupo total / alimento / interseção):\n")
print(p_fiqa_diag)

# Cálculo (numerador = interseção grupo ∩ alimento; denominador = total alimento)
p_fiqa <- transform(p_fiqa_diag,
  p_familiar_indig_quil_ass_pct = n_contratos_grupo_e_alimento / n_contratos_alimento * 100
)

cat("\nP_familiar_indig_quil_ass — Participação de Fornecedores AF/Indígenas/Quilombolas/Assentados nas Compras de Alimentos:\n")
print(p_fiqa)

# ================================================================================
# Inclusao_Equidade — Proporção de Contratos com Menção a Inclusão e Equidade
#
# Fórmula: Nº contratos homologados com menção a inclusão/equidade
#          / Nº total de contratos homologados × 100
#
# Colunas-chave: c_objeto_compra, i_descricao_detalhada — busca textual via
# expressão regular (regexp_matches, com fronteira de palavra \b) sobre o
# texto concatenado dos dois campos.
#
# VERSÃO 2 — pipeline fiel à planilha de apoio (substitui a versão simples
# inicial, que usava ILIKE '%termo%' sem fronteira de palavra nem contexto):
#
# 1) BUG CORRIGIDO: a versão simples usava ILIKE '%PCD%', que colide com
#    substrings de siglas não relacionadas — "CPCD" (código de modelo de
#    empilhadeira) e "PCDL" (sigla de manutenção predial). 32 dos 169
#    contratos capturados por "PCD" eram desse tipo de falso positivo.
#    Correção: regexp_matches(..., '\bTERMO\b', 'i') — fronteira de palavra
#    (\b) impede que o termo case como substring de outra palavra/sigla.
#
# 2) FILTRO DE CONTEXTO (aba Termos_Contextuais): termos com "Uso no
#    numerador" = "Sim, com revisão de contexto" na aba Dicionario_Termos
#    (PcD/PCD, mulheres, quilombola, povos indígenas, LGBT, pessoa com
#    deficiência, pessoa privada de liberdade, catadores, grupos vulneráveis,
#    inclusão social) só contam quando aparecem no mesmo contrato junto com
#    um termo contextual (cláusula, critério, condição, contratação de,
#    inserção, reserva de vagas, cota, prioridade, preferencialmente, não
#    discriminação, diversidade, equidade, vulnerabilidade social). Os
#    demais termos ("Sim" direto) contam isoladamente.
#    Simplificação assumida: usa-se a lista completa de termos contextuais
#    para todos os termos "com revisão", em vez de subconjuntos específicos
#    por termo mencionados em alguns comentários da planilha (ex.: só
#    cláusula/critério/condição/contratação/inserção para "pessoa com
#    deficiência") — trade-off para manter a lógica auditável em SQL.
#
# 3) EXCLUSÕES (aba Exclusoes_Cuidados): contratos são descartados do
#    numerador se mencionarem apenas produtos/obras de acessibilidade sem
#    cláusula de inclusão de fato:
#    - Exclusão dura ("Excluir do P_incl"): piso tátil, rampa, cadeira de
#      rodas, software leitor de tela — vetam o contrato sempre que
#      presentes, independente de qualquer outro termo.
#    - Exclusão condicional ("Não usar isoladamente"): acessibilidade,
#      tecnologia assistiva, Libras, braille — vetam o contrato A MENOS
#      QUE também haja um termo de "contratação de" ou "inserção" (per
#      "Entrar se associado a contratação/inserção de pessoas com
#      deficiência" na planilha).
#
# Grain: contratação (i_id_compra). Os indicadores de item (i_descricao_
# detalhada) são agregados por contrato via BOOL_OR antes da classificação
# final, para capturar combinações de termo+contexto presentes em itens
# diferentes do mesmo contrato (ex.: termo de grupo no objeto da compra,
# termo contextual na descrição de um item específico).
#
# Denominador: todos os contratos homologados (mesma view bdncp, OutMGI = 0).
# ================================================================================

expandir_termo <- function(x) trimws(unlist(strsplit(x, " / ", fixed = TRUE)))

build_regex_incl <- function(termos) paste0("\\b(", paste(termos, collapse = "|"), ")\\b")

d_dic_incl <- read_xlsx(here("tasks", "indicadores-encp", "inputs", "planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx"),
                         sheet = "Dicionario_Termos", skip = 2)
names(d_dic_incl) <- c("grupo", "termo", "tipo_corresp", "uso_numerador", "confianca", "comentario")
d_dic_incl <- d_dic_incl[!is.na(d_dic_incl$termo), ]

# Termos cujo "Uso no numerador" (aba Dicionario_Termos) exige revisão de
# contexto — confirmados manualmente contra a coluna correspondente da planilha.
termos_ctx_req_raw <- c("pessoa com deficiência", "PcD / PCD", "mulheres", "quilombola",
                         "povos indígenas", "LGBT", "pessoa privada de liberdade",
                         "catadores", "grupos vulneráveis", "inclusão social")

termos_ctx_req <- unique(unlist(sapply(termos_ctx_req_raw, expandir_termo)))
termos_todos_incl <- unique(unlist(sapply(d_dic_incl$termo, expandir_termo)))
termos_diretos_incl <- setdiff(termos_todos_incl, termos_ctx_req)

d_ctx_incl <- read_xlsx(here("tasks", "indicadores-encp", "inputs", "planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx"),
                         sheet = "Termos_Contextuais", skip = 2)
names(d_ctx_incl) <- c("categoria", "termo_gatilho", "funcao", "combinar", "exemplo")
termos_contextuais_incl <- trimws(d_ctx_incl$termo_gatilho[!is.na(d_ctx_incl$termo_gatilho)])

# Exclusões (aba Exclusoes_Cuidados): dura vs. condicional (hardcoded a
# partir da coluna "Tratamento recomendado" da planilha).
termos_excl_hard_incl <- c("piso tátil", "rampa", "cadeira de rodas", "software leitor de tela")
termos_excl_soft_incl <- c("acessibilidade", "tecnologia assistiva", "Libras", "braille")
termos_ctx_forte_incl <- c("contratação de", "inserção")

cat(glue("\n[Inclusao_Equidade] {length(termos_diretos_incl)} termos diretos, ",
         "{length(termos_ctx_req)} termos com revisão de contexto, ",
         "{length(termos_contextuais_incl)} termos contextuais carregados.\n"))

re_direto_incl     <- build_regex_incl(termos_diretos_incl)
re_ctx_req_incl     <- build_regex_incl(termos_ctx_req)
re_contextual_incl <- build_regex_incl(termos_contextuais_incl)
re_excl_hard_incl  <- build_regex_incl(termos_excl_hard_incl)
re_excl_soft_incl  <- build_regex_incl(termos_excl_soft_incl)
re_ctx_forte_incl  <- build_regex_incl(termos_ctx_forte_incl)

pincl_diag <- dbGetQuery(con, glue("
  WITH item_flags AS (
    SELECT
      i_id_compra,
      YEAR(r_data_resultado) AS ano,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '{re_direto_incl}', 'i')     AS f_direto,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '{re_ctx_req_incl}', 'i')    AS f_ctx_req,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '{re_contextual_incl}', 'i') AS f_contextual,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '{re_excl_hard_incl}', 'i')  AS f_excl_hard,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '{re_excl_soft_incl}', 'i')  AS f_excl_soft,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '{re_ctx_forte_incl}', 'i')  AS f_ctx_forte
    FROM bdncp
    WHERE r_valor_total_homologado > 0
      AND YEAR(r_data_resultado) IN ({anos_sql})
  ),
  contrato_flags AS (
    SELECT
      i_id_compra,
      MAX(ano) AS ano,
      BOOL_OR(f_direto)     AS f_direto,
      BOOL_OR(f_ctx_req)    AS f_ctx_req,
      BOOL_OR(f_contextual) AS f_contextual,
      BOOL_OR(f_excl_hard)  AS f_excl_hard,
      BOOL_OR(f_excl_soft)  AS f_excl_soft,
      BOOL_OR(f_ctx_forte)  AS f_ctx_forte
    FROM item_flags
    GROUP BY i_id_compra
  )
  SELECT
    ano,
    COUNT(*) AS n_contratos_total,
    SUM(CASE WHEN
        (f_direto OR (f_ctx_req AND f_contextual))
        AND NOT f_excl_hard
        AND NOT (f_excl_soft AND NOT f_ctx_forte)
      THEN 1 ELSE 0 END) AS n_contratos_incl
  FROM contrato_flags
  GROUP BY ano ORDER BY ano
"))

cat("\nInclusao_Equidade — diagnóstico (total de contratos / contratos com menção):\n")
print(pincl_diag)

# Cálculo
pincl <- transform(pincl_diag,
  inclusao_equidade_pct = n_contratos_incl / n_contratos_total * 100
)

cat("\nInclusao_Equidade — Proporção de Contratos com Menção a Inclusão e Equidade:\n")
print(pincl)

# ================================================================================
# RESUMO SIMPLES
# ================================================================================

pad_ind <- function(df, cod, nome, col_val) {
  if (nrow(df) == 0)
    return(data.frame(cod = cod, indicador = nome, ano = integer(0),
                      valor = numeric(0), stringsAsFactors = FALSE))
  data.frame(cod = cod, indicador = nome, ano = df$ano,
             valor = df[[col_val]], stringsAsFactors = FALSE)
}

resumo <- rbind(
  pad_ind(e6_mei,          "E6",           "MEI proxy (Empresario Individual cod 2135)",                       "e6_mei_proxy"),
  pad_ind(e10_demais,      "E10",          "Demais empresas no valor homologado",                             "e10_demais"),
  pad_ind(e13_intens_tec,  "E13",          "Indice de intensidade tecnologica (media ponderada peso CNAE)",    "e13_indice_intens_tec"),
  pad_ind(e16_variacao,    "E16",          "Diferenca entre Valor Estimado e Homologado (VH-VE)/VE — baseline",           "e16_var_baseline"),
  pad_ind(e16_variacao,    "E16_trim_p95", "Diferenca entre Valor Estimado e Homologado (VH-VE)/VE — trimming p95",       "e16_var_trim_p95"),
  pad_ind(e16_variacao,    "E16_trim_iqr", "Diferenca entre Valor Estimado e Homologado (VH-VE)/VE — trimming 1.5xIQR",   "e16_var_trim_iqr"),
  pad_ind(e17_pdps,        "E17",          "Intensidade PDPs MS (sobre total MS)",                            "e17_intensidade_pdp_pct"),
  pad_ind(e18_pdps_iv,     "E18",          "Internalizacao avancada PDPs Fase IV (sobre vigentes MS)",        "e18_internalizacao_pdp_pct"),
  pad_ind(e19_margem_ncm,  "E19",          "Margem de preferencia por NCM elegivel",                          "e19_margem_ncm_pct"),
  pad_ind(e21_cr5,         "E21",          "CR5 — concentracao 5 maiores fornecedores",                        "e21_cr5_pct"),
  pad_ind(g10_srp,         "G10",          "Indice de utilizacao do SRP (valor homologado)",                   "g10_srp_pct"),
  pad_ind(s11,             "S11",          "Agricultura Familiar (amparo legal) / total homologado BDNCP",     "s11_af_prop"),
  pad_ind(s15,             "S15",          "Agricultura Familiar (amparo legal) / total alimentos BDNCP",      "s15_af_alim_prop"),
  pad_ind(p_fiqa,          "P_familiar_indig_quil_ass", "Fornecedores AF/indigenas/quilombolas/assentados no total de alimentos (contratos)", "p_familiar_indig_quil_ass_pct"),
  pad_ind(pincl,           "Inclusao_Equidade", "Contratos com mencao a inclusao/equidade (sobre contratos totais)", "inclusao_equidade_pct")
)

# Métrica de cada indicador: todos são percentuais (x100), exceto E13 (indice 1-4).
resumo$metrica <- ifelse(resumo$cod == "E13", "indice (escala 1-4)", "percentual (%)")
resumo <- resumo[, c("cod", "indicador", "metrica", "ano", "valor")]

cat("\n====== RESUMO DOS INDICADORES ======\n")
print(resumo)

# ================================================================================
# EXPORTAÇÃO
# ================================================================================

xlsx_out <- path(dir_ind, "indicadores_incluidos_cesta_bdncp.xlsx")

write_xlsx(
  list(
    "Resumo_Simples"       = resumo,
    "E6_MEI_proxy_EI"      = e6_mei_2,
    "E10_demais"           = e10_demais_2,
    "E13_intens_tec"       = e13_intens_tec,
    "E13_diag_pesos"       = e13_diag_pesos,
    "E16_variacao"         = e16_variacao,
    "E17_PDPs_intens"      = e17_pdps,
    "E18_PDPs_faseIV"      = e18_pdps_iv,
    "E19_NCM_margem"       = e19_margem_ncm,
    "E20_diferido"         = e20_nota,
    "E21_top5_diag"        = e21_top5_diag,
    "E21_CR5"              = e21_cr5_2,
    "G10_SRP"              = g10_srp,
    "S11_AF_compras"       = s11,
    "S15_AF_alimentos"     = s15,
    "P_fam_indig_quil_ass" = p_fiqa,
    "Inclusao_Equidade"    = pincl
  ),
  path = xlsx_out
)

cat(glue("\n[ok] Excel exportado: {xlsx_out}\n"))
