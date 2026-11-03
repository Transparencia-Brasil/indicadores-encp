# ================================================================================
# 08_indicadores_aprovados_propostos_final.R
# Cálculo dos indicadores propostos na leva final, sobre o BDNCP (Executivo Federal)
# Fonte: Propostas_Indicadores_Novos.xlsx, aba "Planilha1" (16 indicadores com
# fórmula explícita). A aba "Sheet1" traz um backlog mais amplo, sem fórmula,
# que não é calculado aqui.
#
# ── Eixo Gestão — participação por modalidade no valor homologado ────────────
#   G11 Participação Relativa do Pregão no Valor Homologado
#   G12 Participação Relativa da Concorrência no Valor Homologado
#   G13 Participação Relativa da Dispensa no Valor Homologado
#   G14 Participação Relativa da Inexigibilidade no Valor Homologado
#
# ── Eixo Gestão — desempenho do certame por modalidade ──────────────────────
#   G15 Taxa de Licitações Desertas — Pregão
#   G16 Taxa de Licitações Desertas — Concorrência
#   G17 Taxa de Licitações Fracassadas — Pregão
#   G18 Taxa de Licitações Fracassadas — Concorrência
#   G19 Taxa de Sucesso — Pregão
#   G20 Taxa de Sucesso — Concorrência
#
# ── Eixo Econômico — concentração geográfica pela sede do fornecedor ────────
#   E22 HHI Geográfico de Fornecedores (por Região)
#   E23 Grau de Concentração do Sul
#   E24 Grau de Concentração do Centro-Oeste
#   E25 CR4 Estadual
#
# ── Eixo Econômico / Social — perfil do fornecedor ──────────────────────────
#   E26 Participação de Pessoas Físicas nas Contratações Públicas
#   S18 Participação de Cooperativas e OSCs nas Compras Públicas
#
# Escala: percentual (× 100) em todos, exceto E22 (índice HHI, 0–1).
#
# Saída: tasks/indicadores-encp/outputs/indicadores_propostos_final_bdncp.xlsx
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
library(writexl)

options(OutDec = ",")
options(scipen = 999)

# ================================================================================
# PARÂMETROS E CONFIGURAÇÕES
# ================================================================================

dir_ind  <- here("tasks", "indicadores-encp", "outputs")
dir_create(dir_ind)

pqt_trat_path <- here("dados", "bdncp_executivo_federal.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06c_base_executivo_federal.R primeiro."))
}

# Anos da janela analítica do projeto
ANOS     <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

# ── Modalidades de contratação ───────────────────────────────────────────────
# Verificado na base: "Pregão" e "Concorrência" aparecem desdobrados em
# eletrônico e presencial, com ids distintos. As fórmulas da planilha-fonte
# dizem apenas "Pregão" e "Concorrência", sem qualificar o meio — logo, as duas
# variantes são agregadas. O casamento é feito por id, não pelo nome, porque o
# rótulo textual está sujeito a variação de grafia entre anos.
#   4 = Concorrência - Eletrônica     7 = Pregão - Presencial
#   5 = Concorrência - Presencial     8 = Dispensa
#   6 = Pregão - Eletrônico           9 = Inexigibilidade
MODAL_PREGAO         <- "c_modalidade_id IN (6, 7)"
MODAL_CONCORRENCIA   <- "c_modalidade_id IN (4, 5)"
MODAL_DISPENSA       <- "c_modalidade_id = 8"
MODAL_INEXIGIBILIDADE <- "c_modalidade_id = 9"

# ── Mapeamento UF → macrorregião ─────────────────────────────────────────────
# "Sem UF" entra como categoria própria (ver nota de denominador em E22).
REGIAO_CASE <- "
      CASE
        WHEN f_ufSigla IN ('AC','AM','AP','PA','RO','RR','TO')           THEN 'Norte'
        WHEN f_ufSigla IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
        WHEN f_ufSigla IN ('DF','GO','MT','MS')                          THEN 'Centro-Oeste'
        WHEN f_ufSigla IN ('ES','MG','RJ','SP')                          THEN 'Sudeste'
        WHEN f_ufSigla IN ('PR','RS','SC')                               THEN 'Sul'
        ELSE 'Sem UF'
      END"

# ================================================================================
# CONEXÃO E VIEWS
# ================================================================================

cat("\n==== Conexão ao bdncp_executivo_federal ====\n")

con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

# ── View 1: bdncp — universo analítico padrão ────────────────────────────────
# OutMGI = 0 aplica os sete critérios de qualidade. É a view dos indicadores de
# VALOR (G11–G14, E22–E26, S18), em que só interessam itens efetivamente
# homologados.
dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
  WHERE OutMGI = 0
"))

cat("[ok] View bdncp criada — OutMGI = 0\n")

# ── View 2: bdncp_status — universo dos indicadores de desfecho do certame ───
# Os indicadores G15–G20 medem o que aconteceu com o item ao final do certame:
# se foi adjudicado, se ficou deserto ou se fracassou. O filtro OutMGI = 0 não
# serve a esse propósito, porque dois de seus critérios — o status do resultado
# e o status do item — descartam justamente os itens desertos e fracassados, que
# são o objeto da medição. Usá-lo zeraria os numeradores.
#
# Esta view aplica os demais critérios de qualidade, preservando a limpeza da
# base sem interferir na variável analisada:
#   • contratação não excluída;
#   • contratação divulgada no PNCP;
#   • valor total homologado plausível (≤ R$ 8 bi);
#   • sem linhas marcadas como duplicata descartada;
#   • sem versões antigas de contratação.
dbExecute(con, glue("
  CREATE VIEW bdncp_status AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
  WHERE c_contratacao_excluida IS NOT DISTINCT FROM FALSE
    AND c_situacao_compra_nome  = 'Divulgada no PNCP'
    AND (c_valor_total_homologado IS NULL
         OR c_valor_total_homologado <= 8000000000)
    AND (ObsMGI IS NULL OR ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%')
    AND (c_obs_versao_cont IS NULL
         OR c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]')
"))

cat("[ok] View bdncp_status criada — critérios de qualidade sem os de status\n")

# ================================================================================
# NOTA DE GRAIN
# Todos os indicadores deste script são calculados no GRAIN DE ITEM
# (i_id_compra_item), que é o nível nativo do BDNCP.
#
# As fórmulas da planilha-fonte falam em "licitações", mas o desfecho do certame
# — adjudicado, deserto, fracassado — é registrado no PNCP por item, não por
# processo: uma mesma contratação pode ter itens adjudicados e itens desertos ao
# mesmo tempo. Medido na base, essa combinação é frequente, não excepcional: em
# 2024, 9.306 contratações têm item adjudicado convivendo com item deserto e
# 8.374 com item fracassado, e apenas ~58% das contratações têm item único.
#
# Subir para o grain de processo exigiria uma regra de agregação arbitrária
# ("todos os itens desertos" ou "ao menos um item deserto") que a fórmula não
# especifica, e as duas regras produzem resultados muito distintos — no caso das
# fracassadas, diferem por um fator de 4 a 9. O grain de item dispensa essa
# arbitragem e traz uma propriedade verificável: dentro de cada modalidade,
# sucesso + deserta + fracassada + anulada = 100%.
# ================================================================================

# ================================================================================
# VERIFICAÇÕES PRÉVIAS
# ================================================================================

cat("\n==== Verificações prévias ====\n")

# V1 — modalidades presentes na base, para confirmar os ids agregados acima
v1_modalidades <- dbGetQuery(con, glue("
  SELECT
    c_modalidade_id,
    c_modalidade_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY c_modalidade_id, c_modalidade_nome
  ORDER BY valor DESC
"))

cat("\nV1 — modalidades de contratação na base:\n")
print(v1_modalidades)

# V2 — tipo de pessoa do fornecedor (base do E26)
# f_cpf está integralmente nulo na base: a extração do SICAF (script 03) usa
# ativo=true e só devolve fornecedores com CNPJ, então esse campo nunca é
# preenchido. O campo utilizável é r_tipo_pessoa, vindo do resultado do item.
v2_tipo_pessoa <- dbGetQuery(con, glue("
  SELECT
    r_tipo_pessoa,
    COUNT(*)                                          AS n_itens,
    SUM(CASE WHEN f_cpf IS NOT NULL THEN 1 ELSE 0 END) AS n_com_f_cpf,
    SUM(r_valor_total_homologado)                     AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY r_tipo_pessoa
  ORDER BY n_itens DESC
"))

cat("\nV2 — tipo de pessoa do fornecedor (PF/PJ/PE) e cobertura de f_cpf:\n")
print(v2_tipo_pessoa)

# V3 — naturezas jurídicas de cooperativas e OSCs (base do S18)
v3_natureza <- dbGetQuery(con, glue("
  SELECT
    r_natureza_juridica_id,
    r_natureza_juridica_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND r_natureza_juridica_id IN ('2143','3069','3220','3301','3999','3077','3239')
  GROUP BY r_natureza_juridica_id, r_natureza_juridica_nome
  ORDER BY valor DESC
"))

cat("\nV3 — naturezas jurídicas de cooperativas e OSCs:\n")
print(v3_natureza)

# V4 — cobertura geográfica (base do E22–E25)
v4_cobertura_uf <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)        AS ano,
    COUNT(DISTINCT f_ufSigla)     AS n_ufs,
    SUM(r_valor_total_homologado) AS valor_total,
    ROUND(100.0 * SUM(CASE WHEN f_ufSigla IS NOT NULL
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2) AS pct_valor_com_uf,
    ROUND(100.0 * SUM(CASE WHEN f_ufSigla IS NULL
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2) AS pct_valor_sem_uf
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nV4 — cobertura de f_ufSigla (UF da sede do fornecedor):\n")
print(v4_cobertura_uf)

# V5 — distribuição de status do item por modalidade, com teste de partição.
# A coluna soma_pct precisa dar 100 em toda linha: os quatro status finais são
# mutuamente exclusivos e exaustivos dentro do denominador adotado.
v5_particao <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(c_data_publicacao_pncp) AS ano,
      CASE WHEN {MODAL_PREGAO}       THEN 'Pregão'
           WHEN {MODAL_CONCORRENCIA} THEN 'Concorrência' END AS modalidade,
      i_situacao_compra_item AS st
    FROM bdncp_status
    WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
      AND c_data_publicacao_pncp IS NOT NULL
      AND ({MODAL_PREGAO} OR {MODAL_CONCORRENCIA})
      AND i_situacao_compra_item IN (2, 3, 4, 5)
  )
  SELECT
    ano, modalidade,
    COUNT(*)                                                    AS n_itens,
    ROUND(100.0 * SUM(CASE WHEN st = 2 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_sucesso,
    ROUND(100.0 * SUM(CASE WHEN st = 4 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_deserta,
    ROUND(100.0 * SUM(CASE WHEN st = 5 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_fracassada,
    ROUND(100.0 * SUM(CASE WHEN st = 3 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_anulada,
    ROUND(100.0 * SUM(CASE WHEN st IN (2,3,4,5) THEN 1 ELSE 0 END) / COUNT(*), 2) AS soma_pct
  FROM base
  GROUP BY ano, modalidade
  ORDER BY ano, modalidade
"))

cat("\nV5 — partição dos status por modalidade (soma_pct deve ser 100):\n")
print(v5_particao)

# ================================================================================
# ─── EIXO GESTÃO — PARTICIPAÇÃO POR MODALIDADE ─────────────────────────────────
# ================================================================================

# Gerador das quatro participações por modalidade: mesma fórmula, muda o filtro.
# Fórmula: Σ(valor homologado da modalidade) / Σ(valor homologado total) × 100
# View: bdncp (OutMGI = 0) — só itens efetivamente homologados têm valor.
# Ano de referência: YEAR(r_data_resultado).
# Denominador: valor homologado total do ano, sem exclusão de modalidade.
participacao_modalidade <- function(filtro_sql, alias) {
  dbGetQuery(con, glue("
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {filtro_sql}
               THEN r_valor_total_homologado ELSE 0.0 END)
      / SUM(r_valor_total_homologado) * 100 AS {alias}
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano ORDER BY ano
  "))
}

participacao_modalidade_2 <- function(filtro_sql, alias) {
  dbGetQuery(con, glue("
    WITH base AS (
      SELECT
        YEAR(r_data_resultado) AS ano,
        SUM(CASE WHEN {filtro_sql}
                 THEN r_valor_total_homologado ELSE 0.0 END) AS valor_modalidade,
        SUM(CASE WHEN {filtro_sql} THEN 1 ELSE 0 END)        AS n_itens_modalidade,
        SUM(r_valor_total_homologado)                        AS total,
        COUNT(*)                                             AS n_itens_total
      FROM bdncp
      WHERE YEAR(r_data_resultado) IN ({anos_sql})
        AND r_valor_total_homologado > 0
      GROUP BY ano
    )
    SELECT ano, valor_modalidade, n_itens_modalidade, total, n_itens_total,
           valor_modalidade / total * 100 AS {alias}
    FROM base ORDER BY ano
  "))
}

# ── G11 — Participação Relativa do Pregão no Valor Homologado ────────────────
g11_pregao   <- participacao_modalidade(MODAL_PREGAO, "g11_pregao")
g11_pregao_2 <- participacao_modalidade_2(MODAL_PREGAO, "g11_pregao")

cat("\nG11 — Participação do Pregão no Valor Homologado:\n")
print(g11_pregao)

# ── G12 — Participação Relativa da Concorrência no Valor Homologado ──────────
g12_concorrencia   <- participacao_modalidade(MODAL_CONCORRENCIA, "g12_concorrencia")
g12_concorrencia_2 <- participacao_modalidade_2(MODAL_CONCORRENCIA, "g12_concorrencia")

cat("\nG12 — Participação da Concorrência no Valor Homologado:\n")
print(g12_concorrencia)

# ── G13 — Participação Relativa da Dispensa no Valor Homologado ──────────────
g13_dispensa   <- participacao_modalidade(MODAL_DISPENSA, "g13_dispensa")
g13_dispensa_2 <- participacao_modalidade_2(MODAL_DISPENSA, "g13_dispensa")

cat("\nG13 — Participação da Dispensa no Valor Homologado:\n")
print(g13_dispensa)

# ── G14 — Participação Relativa da Inexigibilidade no Valor Homologado ───────
g14_inexigibilidade   <- participacao_modalidade(MODAL_INEXIGIBILIDADE, "g14_inexigibilidade")
g14_inexigibilidade_2 <- participacao_modalidade_2(MODAL_INEXIGIBILIDADE, "g14_inexigibilidade")

cat("\nG14 — Participação da Inexigibilidade no Valor Homologado:\n")
print(g14_inexigibilidade)

# Conferência: as quatro modalidades cobrem quase a totalidade do valor
# homologado (o resíduo é Concurso e modalidades residuais).
g11a14_cobertura <- data.frame(
  ano   = g11_pregao$ano,
  g11   = g11_pregao$g11_pregao,
  g12   = g12_concorrencia$g12_concorrencia,
  g13   = g13_dispensa$g13_dispensa,
  g14   = g14_inexigibilidade$g14_inexigibilidade
)
g11a14_cobertura$soma_4_modalidades <- with(g11a14_cobertura, g11 + g12 + g13 + g14)

cat("\nG11–G14 — soma das quatro modalidades (deve aproximar 100):\n")
print(g11a14_cobertura)

# ================================================================================
# ─── EIXO GESTÃO — DESEMPENHO DO CERTAME POR MODALIDADE ────────────────────────
# ================================================================================
#
# Coluna-chave: i_situacao_compra_item (inteiro)
#   1 = Em andamento               2 = Homologado/Adjudicado
#   3 = Anulado/Revogado/Cancelado 4 = Deserto            5 = Fracassado
#
# Numerador e denominador são restritos à MESMA modalidade: a taxa mede o
# desempenho dentro do Pregão (ou da Concorrência), não a participação da
# modalidade no total. Uma taxa cujo denominador fosse o universo inteiro
# confundiria desempenho com volume.
#
# View: bdncp_status. Ano de referência: YEAR(c_data_publicacao_pncp), a data
# de publicação do edital — um certame deserto nunca chega a ter data de
# resultado, então o ano do resultado não serviria para datá-lo.
# ================================================================================

taxa_status_modalidade <- function(filtro_sql, status_alvo, alias) {
  dbGetQuery(con, glue("
    SELECT
      YEAR(c_data_publicacao_pncp) AS ano,
      100.0 * SUM(CASE WHEN i_situacao_compra_item = {status_alvo} THEN 1 ELSE 0 END)
      / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
        AS {alias}
    FROM bdncp_status
    WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
      AND c_data_publicacao_pncp IS NOT NULL
      AND {filtro_sql}
    GROUP BY ano ORDER BY ano
  "))
}

taxa_status_modalidade_2 <- function(filtro_sql, status_alvo, alias) {
  dbGetQuery(con, glue("
    SELECT
      YEAR(c_data_publicacao_pncp)                                          AS ano,
      SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)  AS total_itens_concluidos,
      SUM(CASE WHEN i_situacao_compra_item = 1 THEN 1 ELSE 0 END)           AS n_em_andamento,
      SUM(CASE WHEN i_situacao_compra_item = {status_alvo} THEN 1 ELSE 0 END) AS n_no_status,
      COUNT(DISTINCT i_id_compra)                                           AS n_contratacoes,
      100.0 * SUM(CASE WHEN i_situacao_compra_item = {status_alvo} THEN 1 ELSE 0 END)
      / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)
        AS {alias}
    FROM bdncp_status
    WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
      AND c_data_publicacao_pncp IS NOT NULL
      AND {filtro_sql}
    GROUP BY ano ORDER BY ano
  "))
}

# ── G15 / G16 — Taxa de Licitações Desertas (status 4) ───────────────────────
g15_desertas_pregao   <- taxa_status_modalidade(MODAL_PREGAO, 4, "g15_desertas_pregao")
g15_desertas_pregao_2 <- taxa_status_modalidade_2(MODAL_PREGAO, 4, "g15_desertas_pregao")

g16_desertas_concorrencia   <- taxa_status_modalidade(MODAL_CONCORRENCIA, 4, "g16_desertas_concorrencia")
g16_desertas_concorrencia_2 <- taxa_status_modalidade_2(MODAL_CONCORRENCIA, 4, "g16_desertas_concorrencia")

cat("\nG15 — Taxa de Desertas (Pregão):\n");       print(g15_desertas_pregao)
cat("\nG16 — Taxa de Desertas (Concorrência):\n"); print(g16_desertas_concorrencia)

# ── G17 / G18 — Taxa de Licitações Fracassadas (status 5) ────────────────────
g17_fracassadas_pregao   <- taxa_status_modalidade(MODAL_PREGAO, 5, "g17_fracassadas_pregao")
g17_fracassadas_pregao_2 <- taxa_status_modalidade_2(MODAL_PREGAO, 5, "g17_fracassadas_pregao")

g18_fracassadas_concorrencia   <- taxa_status_modalidade(MODAL_CONCORRENCIA, 5, "g18_fracassadas_concorrencia")
g18_fracassadas_concorrencia_2 <- taxa_status_modalidade_2(MODAL_CONCORRENCIA, 5, "g18_fracassadas_concorrencia")

cat("\nG17 — Taxa de Fracassadas (Pregão):\n");       print(g17_fracassadas_pregao)
cat("\nG18 — Taxa de Fracassadas (Concorrência):\n"); print(g18_fracassadas_concorrencia)

# ── G19 / G20 — Taxa de Sucesso (status 2) ───────────────────────────────────
# "Bem-sucedido, excluídas desertas e fracassadas" equivale ao item adjudicado:
# os quatro status finais são exaustivos, então excluir desertos e fracassados
# do numerador é o mesmo que contar os adjudicados (mais os anulados, que a
# fórmula não considera sucesso).
g19_sucesso_pregao   <- taxa_status_modalidade(MODAL_PREGAO, 2, "g19_sucesso_pregao")
g19_sucesso_pregao_2 <- taxa_status_modalidade_2(MODAL_PREGAO, 2, "g19_sucesso_pregao")

g20_sucesso_concorrencia   <- taxa_status_modalidade(MODAL_CONCORRENCIA, 2, "g20_sucesso_concorrencia")
g20_sucesso_concorrencia_2 <- taxa_status_modalidade_2(MODAL_CONCORRENCIA, 2, "g20_sucesso_concorrencia")

cat("\nG19 — Taxa de Sucesso (Pregão):\n");       print(g19_sucesso_pregao)
cat("\nG20 — Taxa de Sucesso (Concorrência):\n"); print(g20_sucesso_concorrencia)

# ================================================================================
# ─── EIXO ECONÔMICO — CONCENTRAÇÃO GEOGRÁFICA ─────────────────────────────────
# ================================================================================
#
# Os quatro indicadores localizam a compra pela SEDE DO FORNECEDOR (f_ufSigla,
# vinda do cadastro SICAF), não pelo órgão comprador. Medem, portanto, para onde
# vai o recurso, não de onde parte a demanda.
#
# Denominador: valor homologado TOTAL, sem excluir os itens cuja UF é
# desconhecida. Itens sem UF são agrupados na categoria "Sem UF", que participa
# do somatório como qualquer outra — é o que mantém as parcelas do HHI somando
# 1, propriedade matemática do índice.
#
# ⚠️ O cadastro do SICAF cobre apenas fornecedores ativos, então parte do valor
# fica sem UF: entre 6,7% e 11,1% conforme o ano. A categoria "Sem UF" carrega
# essa lacuna para dentro do índice, e o efeito é reportado nas colunas
# pct_valor_sem_uf e contribuicao_sem_uf das abas de auditoria.
# ================================================================================

# ── E22 — HHI Geográfico de Fornecedores (por Região) ────────────────────────
# Fórmula: Σ[(valor da região i / valor total homologado)²]
# Escala: índice de 0 a 1. Com 5 regiões + "Sem UF", o piso teórico de dispersão
# perfeita é ~0,167; 1,0 seria concentração total numa única região.
e22_hhi_regional <- dbGetQuery(con, glue("
  WITH por_regiao AS (
    SELECT
      YEAR(r_data_resultado)        AS ano,
      {REGIAO_CASE}                 AS regiao,
      SUM(r_valor_total_homologado) AS val_regiao
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano, regiao
  ),
  total_ano AS (
    SELECT ano, SUM(val_regiao) AS total FROM por_regiao GROUP BY ano
  )
  SELECT
    p.ano,
    SUM(POWER(p.val_regiao / t.total, 2)) AS e22_hhi_regional
  FROM por_regiao p
  JOIN total_ano t ON p.ano = t.ano
  GROUP BY p.ano ORDER BY p.ano
"))

e22_hhi_regional_2 <- dbGetQuery(con, glue("
  WITH por_regiao AS (
    SELECT
      YEAR(r_data_resultado)        AS ano,
      {REGIAO_CASE}                 AS regiao,
      SUM(r_valor_total_homologado) AS val_regiao
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano, regiao
  ),
  total_ano AS (
    SELECT
      ano,
      SUM(val_regiao)                                                AS total,
      COUNT(DISTINCT regiao)                                         AS n_categorias,
      SUM(CASE WHEN regiao = 'Sem UF' THEN val_regiao ELSE 0 END)    AS valor_sem_uf
    FROM por_regiao GROUP BY ano
  )
  SELECT
    p.ano, t.total, t.n_categorias, t.valor_sem_uf,
    ROUND(100.0 * t.valor_sem_uf / t.total, 2)                       AS pct_valor_sem_uf,
    SUM(POWER(p.val_regiao / t.total, 2))                            AS e22_hhi_regional,
    SUM(CASE WHEN p.regiao = 'Sem UF'
             THEN POWER(p.val_regiao / t.total, 2) ELSE 0 END)       AS contribuicao_sem_uf
  FROM por_regiao p
  JOIN total_ano t ON p.ano = t.ano
  GROUP BY p.ano, t.total, t.n_categorias, t.valor_sem_uf
  ORDER BY p.ano
"))

cat("\nE22 — HHI Geográfico de Fornecedores (por Região):\n")
print(e22_hhi_regional)

# Distribuição por região, para leitura do HHI
e22_por_regiao <- dbGetQuery(con, glue("
  WITH por_regiao AS (
    SELECT
      YEAR(r_data_resultado)        AS ano,
      {REGIAO_CASE}                 AS regiao,
      SUM(r_valor_total_homologado) AS val_regiao
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano, regiao
  )
  SELECT
    ano, regiao, val_regiao,
    ROUND(100.0 * val_regiao / SUM(val_regiao) OVER (PARTITION BY ano), 2) AS pct_valor
  FROM por_regiao ORDER BY ano, pct_valor DESC
"))

cat("\nE22 — distribuição do valor por região:\n")
print(e22_por_regiao)

# ── E23 / E24 — Grau de Concentração do Sul e do Centro-Oeste ────────────────
# Fórmula: Σ(valor com fornecedores sediados na região) / Σ(valor total) × 100
concentracao_regiao <- function(ufs_sql, alias) {
  dbGetQuery(con, glue("
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN f_ufSigla IN ({ufs_sql})
               THEN r_valor_total_homologado ELSE 0.0 END)
      / SUM(r_valor_total_homologado) * 100 AS {alias}
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano ORDER BY ano
  "))
}

concentracao_regiao_2 <- function(ufs_sql, alias) {
  dbGetQuery(con, glue("
    WITH base AS (
      SELECT
        YEAR(r_data_resultado) AS ano,
        SUM(CASE WHEN f_ufSigla IN ({ufs_sql})
                 THEN r_valor_total_homologado ELSE 0.0 END) AS valor_regiao,
        SUM(CASE WHEN f_ufSigla IN ({ufs_sql}) THEN 1 ELSE 0 END) AS n_itens_regiao,
        SUM(CASE WHEN f_ufSigla IS NULL
                 THEN r_valor_total_homologado ELSE 0.0 END) AS valor_sem_uf,
        SUM(r_valor_total_homologado)                        AS total
      FROM bdncp
      WHERE YEAR(r_data_resultado) IN ({anos_sql})
        AND r_valor_total_homologado > 0
      GROUP BY ano
    )
    SELECT ano, valor_regiao, n_itens_regiao, valor_sem_uf, total,
           ROUND(100.0 * valor_sem_uf / total, 2) AS pct_valor_sem_uf,
           valor_regiao / total * 100 AS {alias}
    FROM base ORDER BY ano
  "))
}

e23_sul   <- concentracao_regiao("'PR','RS','SC'", "e23_sul")
e23_sul_2 <- concentracao_regiao_2("'PR','RS','SC'", "e23_sul")

e24_centro_oeste   <- concentracao_regiao("'DF','GO','MT','MS'", "e24_centro_oeste")
e24_centro_oeste_2 <- concentracao_regiao_2("'DF','GO','MT','MS'", "e24_centro_oeste")

cat("\nE23 — Grau de Concentração do Sul:\n");          print(e23_sul)
cat("\nE24 — Grau de Concentração do Centro-Oeste:\n"); print(e24_centro_oeste)

# ── E25 — CR4 Estadual ──────────────────────────────────────────────────────
# Fórmula: Σ(valor das 4 UFs mais representativas) / Σ(valor total) × 100
#
# O ranking usa ROW_NUMBER() sem critério secundário de desempate, fixando
# quatro UFs no numerador. Empates exatos de valor entre UFs são praticamente
# impossíveis nessa escala de grandeza, e a escolha privilegia a comparabilidade
# da série sobre a resolução formal de empates.
#
# "Sem UF" fica fora do ranking — não é uma unidade federativa —, mas permanece
# no denominador, coerente com a regra dos demais indicadores geográficos.
e25_cr4 <- dbGetQuery(con, glue("
  WITH por_uf AS (
    SELECT
      YEAR(r_data_resultado)        AS ano,
      f_ufSigla,
      SUM(r_valor_total_homologado) AS val_uf
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
      AND f_ufSigla IS NOT NULL
    GROUP BY ano, f_ufSigla
  ),
  ranqueado AS (
    SELECT ano, f_ufSigla, val_uf,
           ROW_NUMBER() OVER (PARTITION BY ano ORDER BY val_uf DESC) AS posicao
    FROM por_uf
  ),
  total_geral AS (
    SELECT YEAR(r_data_resultado) AS ano, SUM(r_valor_total_homologado) AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT
    t.ano,
    SUM(CASE WHEN r.posicao <= 4 THEN r.val_uf ELSE 0 END) / t.total * 100 AS e25_cr4
  FROM ranqueado r
  JOIN total_geral t ON r.ano = t.ano
  GROUP BY t.ano, t.total ORDER BY t.ano
"))

e25_cr4_2 <- dbGetQuery(con, glue("
  WITH por_uf AS (
    SELECT
      YEAR(r_data_resultado)        AS ano,
      f_ufSigla,
      SUM(r_valor_total_homologado) AS val_uf
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
      AND f_ufSigla IS NOT NULL
    GROUP BY ano, f_ufSigla
  ),
  ranqueado AS (
    SELECT ano, f_ufSigla, val_uf,
           ROW_NUMBER() OVER (PARTITION BY ano ORDER BY val_uf DESC) AS posicao
    FROM por_uf
  ),
  total_geral AS (
    SELECT YEAR(r_data_resultado) AS ano, SUM(r_valor_total_homologado) AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT
    t.ano,
    STRING_AGG(CASE WHEN r.posicao <= 4 THEN r.f_ufSigla END, ', '
               ORDER BY r.posicao)                                  AS top4_ufs,
    SUM(CASE WHEN r.posicao <= 4 THEN r.val_uf ELSE 0 END)          AS valor_top4,
    t.total,
    SUM(CASE WHEN r.posicao <= 4 THEN r.val_uf ELSE 0 END) / t.total * 100 AS e25_cr4
  FROM ranqueado r
  JOIN total_geral t ON r.ano = t.ano
  GROUP BY t.ano, t.total ORDER BY t.ano
"))

cat("\nE25 — CR4 Estadual:\n")
print(e25_cr4_2)

# ================================================================================
# ─── PERFIL DO FORNECEDOR ─────────────────────────────────────────────────────
# ================================================================================

# ── E26 — Participação de Pessoas Físicas nas Contratações Públicas ──────────
# Fórmula: Σ(valor homologado com pessoas físicas) / Σ(valor total) × 100
# Coluna-chave: r_tipo_pessoa = 'PF'
#
# ⚠️ Não usar f_cpf: o campo existe no schema mas está integralmente nulo, porque
# a extração de fornecedores (script 03) consulta a API com ativo=true e devolve
# apenas cadastros com CNPJ.
#
# A base tem uma terceira categoria além de PF e PJ: 'PE' (pessoa estrangeira),
# que não entra no numerador — o indicador mede pessoas físicas, não a
# nacionalidade do fornecedor.
e26_pessoas_fisicas <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN r_tipo_pessoa = 'PF'
             THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS e26_pessoas_fisicas
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

e26_pessoas_fisicas_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN r_tipo_pessoa = 'PF'
               THEN r_valor_total_homologado ELSE 0.0 END) AS valor_pf,
      SUM(CASE WHEN r_tipo_pessoa = 'PF' THEN 1 ELSE 0 END) AS n_itens_pf,
      SUM(CASE WHEN r_tipo_pessoa = 'PE'
               THEN r_valor_total_homologado ELSE 0.0 END) AS valor_pe_estrangeira,
      SUM(r_valor_total_homologado)                        AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_pf, n_itens_pf, valor_pe_estrangeira, total,
         valor_pf / total * 100 AS e26_pessoas_fisicas
  FROM base ORDER BY ano
"))

cat("\nE26 — Participação de Pessoas Físicas:\n")
print(e26_pessoas_fisicas)

# ── S18 — Participação de Cooperativas e OSCs nas Compras Públicas ───────────
# Fórmula: Σ(valor com cooperativas e OSCs) / Σ(valor total homologado) × 100
#
# Indicador unificado: soma, num único numerador, os dois conjuntos de natureza
# jurídica já usados separadamente no eixo social.
#   Cooperativas — 2143
#   OSCs         — 3999 (Associação Privada), 3069 (Fundação Privada),
#                  3220 (Organização Religiosa), 3301 (Organização Social)
#
# ⚠️ Composição desequilibrada: Fundação Privada responde por cerca de 87% do
# numerador (R$ 31,0 bi dos R$ 35,4 bi no triênio), enquanto as cooperativas
# somam R$ 2,8 bi e as associações privadas R$ 1,6 bi. O indicador é, na
# prática, dominado por fundações — a aba de auditoria abre o valor por natureza
# jurídica para tornar isso visível.
#
# ⚠️ Em aberto: 3077 (Serviço Social Autônomo — SESC, SENAI, SEBRAE, R$ 823 mi)
# e 3239 (Comunidade Indígena, R$ 0,1 mi) NÃO estão incluídos, seguindo o
# recorte já adotado no eixo social. Se a definição de OSC vier a abranger
# serviços sociais autônomos, o indicador precisa ser recalculado.
NATJUR_COOP_OSC <- "'2143','3999','3069','3220','3301'"

s18_coop_oscs <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN r_natureza_juridica_id IN ({NATJUR_COOP_OSC})
             THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS s18_coop_oscs
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

s18_coop_oscs_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN r_natureza_juridica_id = '2143'
               THEN r_valor_total_homologado ELSE 0.0 END) AS valor_cooperativas,
      SUM(CASE WHEN r_natureza_juridica_id IN ('3999','3069','3220','3301')
               THEN r_valor_total_homologado ELSE 0.0 END) AS valor_oscs,
      SUM(CASE WHEN r_natureza_juridica_id = '3069'
               THEN r_valor_total_homologado ELSE 0.0 END) AS valor_fundacao_privada,
      SUM(CASE WHEN r_natureza_juridica_id IN ({NATJUR_COOP_OSC})
               THEN r_valor_total_homologado ELSE 0.0 END) AS valor_coop_osc,
      SUM(r_valor_total_homologado)                        AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_cooperativas, valor_oscs, valor_fundacao_privada,
         valor_coop_osc, total,
         valor_coop_osc / total * 100 AS s18_coop_oscs
  FROM base ORDER BY ano
"))

cat("\nS18 — Participação de Cooperativas e OSCs:\n")
print(s18_coop_oscs)

# ================================================================================
# EXPORTAÇÃO PARA EXCEL
# Aba "Resumo_Simples" com os escalares + uma aba de auditoria por indicador.
# O schema do resumo (cod, indicador, ano, valor, unidade) é o mesmo dos demais
# scripts 08, para que 09_consolida_indicadores.R o leia sem adaptação.
# ================================================================================

padronizar <- function(df, cod, nome, col_valor) {
  data.frame(
    cod       = cod,
    indicador = nome,
    ano       = df$ano,
    valor     = df[[col_valor]],
    stringsAsFactors = FALSE
  )
}

resumo_simples <- rbind(
  # ── Eixo Gestão — participação por modalidade ────────────────────────────────
  padronizar(g11_pregao,          "G11", "Participação do Pregão no Valor Homologado",          "g11_pregao"),
  padronizar(g12_concorrencia,    "G12", "Participação da Concorrência no Valor Homologado",    "g12_concorrencia"),
  padronizar(g13_dispensa,        "G13", "Participação da Dispensa no Valor Homologado",        "g13_dispensa"),
  padronizar(g14_inexigibilidade, "G14", "Participação da Inexigibilidade no Valor Homologado", "g14_inexigibilidade"),
  # ── Eixo Gestão — desempenho do certame por modalidade ───────────────────────
  padronizar(g15_desertas_pregao,          "G15", "Taxa de Licitações Desertas — Pregão",          "g15_desertas_pregao"),
  padronizar(g16_desertas_concorrencia,    "G16", "Taxa de Licitações Desertas — Concorrência",    "g16_desertas_concorrencia"),
  padronizar(g17_fracassadas_pregao,       "G17", "Taxa de Licitações Fracassadas — Pregão",       "g17_fracassadas_pregao"),
  padronizar(g18_fracassadas_concorrencia, "G18", "Taxa de Licitações Fracassadas — Concorrência", "g18_fracassadas_concorrencia"),
  padronizar(g19_sucesso_pregao,           "G19", "Taxa de Sucesso — Pregão",                      "g19_sucesso_pregao"),
  padronizar(g20_sucesso_concorrencia,     "G20", "Taxa de Sucesso — Concorrência",                "g20_sucesso_concorrencia"),
  # ── Eixo Econômico — concentração geográfica ────────────────────────────────
  padronizar(e22_hhi_regional,   "E22", "HHI Geográfico de Fornecedores (por Região)", "e22_hhi_regional"),
  padronizar(e23_sul,            "E23", "Grau de Concentração do Sul",                 "e23_sul"),
  padronizar(e24_centro_oeste,   "E24", "Grau de Concentração do Centro-Oeste",        "e24_centro_oeste"),
  padronizar(e25_cr4,            "E25", "CR4 Estadual",                                "e25_cr4"),
  # ── Perfil do fornecedor ────────────────────────────────────────────────────
  padronizar(e26_pessoas_fisicas, "E26", "Participação de Pessoas Físicas",            "e26_pessoas_fisicas"),
  padronizar(s18_coop_oscs,       "S18", "Participação de Cooperativas e OSCs",        "s18_coop_oscs")
)

# Unidade de cada indicador, para deixar EXPLÍCITA a escala do 'valor'.
# Todos são percentuais (0–100), exceto o E22, que é índice HHI (0–1) — nele a
# multiplicação por 100 destruiria a interpretação da escala.
resumo_simples$unidade <- ifelse(
  resumo_simples$cod == "E22", "índice HHI (0–1)", "% (×100)"
)

xlsx_path <- here("tasks", "indicadores-encp", "outputs", "indicadores_propostos_final_bdncp.xlsx")

write_xlsx(
  list(
    "Resumo_Simples"        = resumo_simples,
    # verificações
    "V1_modalidades"        = v1_modalidades,
    "V2_tipo_pessoa"        = v2_tipo_pessoa,
    "V3_natureza_juridica"  = v3_natureza,
    "V4_cobertura_uf"       = v4_cobertura_uf,
    "V5_particao_status"    = v5_particao,
    # Eixo Gestão — participação por modalidade
    "G11_pregao"            = g11_pregao_2,
    "G12_concorrencia"      = g12_concorrencia_2,
    "G13_dispensa"          = g13_dispensa_2,
    "G14_inexigibilidade"   = g14_inexigibilidade_2,
    "G11a14_soma"           = g11a14_cobertura,
    # Eixo Gestão — desempenho por modalidade
    "G15_desertas_preg"     = g15_desertas_pregao_2,
    "G16_desertas_conc"     = g16_desertas_concorrencia_2,
    "G17_fracass_preg"      = g17_fracassadas_pregao_2,
    "G18_fracass_conc"      = g18_fracassadas_concorrencia_2,
    "G19_sucesso_preg"      = g19_sucesso_pregao_2,
    "G20_sucesso_conc"      = g20_sucesso_concorrencia_2,
    # Eixo Econômico — geografia
    "E22_HHI_regional"      = e22_hhi_regional_2,
    "E22_por_regiao"        = e22_por_regiao,
    "E23_sul"               = e23_sul_2,
    "E24_centro_oeste"      = e24_centro_oeste_2,
    "E25_CR4"               = e25_cr4_2,
    # Perfil do fornecedor
    "E26_pessoas_fisicas"   = e26_pessoas_fisicas_2,
    "S18_coop_oscs"         = s18_coop_oscs_2
  ),
  path = xlsx_path
)

cat(glue("\n[ok] Excel exportado: {xlsx_path}\n"))

# ================================================================================
# CONFERÊNCIAS FINAIS
# ================================================================================

cat("\n==== Conferências finais ====\n")

# C1 — faixa de valores: percentuais entre 0 e 100; HHI entre 0 e 1
fora_da_faixa <- rbind(
  subset(resumo_simples, unidade == "% (×100)"        & (valor < 0 | valor > 100)),
  subset(resumo_simples, unidade == "índice HHI (0–1)" & (valor < 0 | valor > 1))
)

if (nrow(fora_da_faixa) == 0) {
  cat("[ok] C1 — todos os valores dentro da faixa esperada.\n")
} else {
  cat("[ATENÇÃO] C1 — valores fora da faixa esperada:\n")
  print(fora_da_faixa)
}

# C2 — partição por modalidade: sucesso + deserta + fracassada + anulada = 100
particao <- merge(
  merge(g19_sucesso_pregao, g15_desertas_pregao, by = "ano"),
  g17_fracassadas_pregao, by = "ano"
)
particao$soma_sem_anuladas <- with(particao,
  g19_sucesso_pregao + g15_desertas_pregao + g17_fracassadas_pregao)

cat("\nC2 — Pregão: sucesso + desertas + fracassadas (o complemento até 100 são as anuladas):\n")
print(particao)

cat("\n[fim] Script concluído.\n")
