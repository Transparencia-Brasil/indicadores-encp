# ================================================================================
# 08_indicadores_aprovados.R
# Cálculo dos indicadores aprovados calculáveis com o BDNCP (Executivo Federal)
# Fonte: Indicadores_Econômico, Social e Ambiental e Gestao 24-04-2026_Produto2.xlsx
#
# ── Eixo Econômico ──────────────────────────────────────────────────────────
#   E3  Participação do Norte e Nordeste no Valor Homologado
#   E4  Grau de Concentração do Sudeste
#   E5  Índice de Concentração Regional (HHI por UF do fornecedor)
#   E6* Participação das MEIs  (* retorna zero — MEI registrado como ME no PNCP)
#   E7  Participação das MEs no Valor Homologado
#   E8  Participação das EPPs no Valor Homologado
#   E9  Participação de MPEs em Contratações Não-Exclusivas
#   E11 Participação das Compras com Margem de Preferência no Valor Homologado
#
# ── Eixo Social ─────────────────────────────────────────────────────────────
#   S1  Participação de OSCs nas Compras Públicas
#   S2  Participação de Cooperativas nas Compras Públicas
#
# ── Eixo Gestão ─────────────────────────────────────────────────────────────
#   G1  Tempo Médio de Conclusão das Contratações
#        (view bdncp, OutMGI = 0; AVG de DATEDIFF por contratação)
#   G3  Taxa de Licitações Desertas
#        (view bdncp_ef_g3g4g6; grain de item; id = 4)
#   G4  Taxa de Licitações Fracassadas
#        (view bdncp_ef_g3g4g6; grain de item; id = 5)
#   G5  Índice de Adoção da Margem de Preferência em Editais
#        (view bdncp, OutMGI = 0; i_margem_preferencia_normal; grain contratação)
#   G6  Índice de Sucesso das Licitações
#        (view bdncp_ef_g3g4g6; grain contratação; id = 2)
#
# ── Eixo Ambiental (calculados neste script) ────────────────────────────────
#   A1  Participação de Tecnologias Limpas nas Compras Públicas
#   A2  Participação da Economia Circular nas Compras Públicas
#   A3  Participação de Monitoramento e Gestão Ambiental e Territorial
#   A4  Participação de Contratações Voltadas à Regeneração Ambiental
#   A5  Participação de Compras Públicas Associadas à Mitigação Climática
#   A6  Participação de Compras Públicas Voltadas à Adaptação Climática
#   A7  Mitigação, Adaptação e Resiliência Climática nas Compras Verdes
#   A8  Participação das Compras de Energia Renovável nas Compras Verdes
#   A9  HHI — Concentração Regional das Compras Verdes
#   A10 Participação das Compras com Conteúdo Reciclado
#   A11 Participação das Compras em Produtos da Bioeconomia
#   A12 Participação das Compras em Produtos da Bioindústria
#
#   Classificação por LISTA CURADA de códigos CATMAT/CATSER (planilha
#   "codigos para calculo indicadores ambientais.xlsx", 11 abas), casada em
#   i_cod_item_catalogo + i_material_ou_servico.
#   Denominadores: A1–A6 e A11/A12 = total geral homologado; A7/A8/A9 = total
#   das compras "verdes" (união das 11 trilhas); A10 = total do eixo economia
#   circular. A "cesta verde" é deduplicada POR CONJUNTO (cada item conta uma
#   vez, sem eixo principal) — ver PONTO DE ATENÇÃO 14 e o documento
#   metodologia_deduplicacao_cesta_verde.md.
#
# ── Eixo Ambiental (aprovados, NÃO calculados aqui — falta curadoria) ────────
#   A13/A14 Energia de Alta Emissão (Consumo / Investimento)
#   A15/A16 HHI_C de Concentração Carbônica (Consumo / Investimento)
#   A17     Setores de Alta Intensidade Carbônica
#   Diferidos até dispor da curadoria de energia de alta/baixa emissão e da
#   taxonomia de intensidade carbônica.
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

options(OutDec = ",")

options(scipen = 999)


# ================================================================================
# PARÂMETROS E CONFIGURAÇÕES
# ================================================================================

dir_diag <- here("tasks", "indicadores-encp", "outputs", "diagnosticos")
dir_create(dir_diag)

pqt_trat_path <- here("dados", "bdncp_executivo_federal.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06_tratamento_bdncp.R primeiro."))
}

# Anos da janela analítica do projeto
ANOS    <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

# ================================================================================
# CONEXÃO E VIEW (filtro OutMGI = 0 aplicado universalmente à maioria das queries)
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

# ================================================================================
# DENOMINADOR DE REFERÊNCIA: total homologado por ano
# Calculado uma única vez e mantido em memória para conferência.
# Filtros: OutMGI=0 (pela view), anos 2023-2025, valor > 0, data não nula.
# ================================================================================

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

# ================================================================================
# VERIFICAÇÃO DO ESQUEMA DE COLUNAS
# ================================================================================

schema <- dbGetQuery(con, "DESCRIBE bdncp")
cat("\nEsquema de colunas do bdncp:\n")
print(schema[, c("column_name", "column_type")])

# ================================================================================
# ─── EIXO ECONÔMICO ─────────────────────────────────────────────────────────────
# ================================================================================

# ================================================================================
# E3 — Participação do Norte e Nordeste no Valor Homologado
# Fórmula: Σ(valor homologado com fornecedores de UFs do Norte e Nordeste)
#          / Σ(valor homologado total)
# Coluna chave: f_ufSigla (UF do fornecedor vencedor, prefixo f_ = tabela fornecedores)
# ================================================================================

# Verificação 1: cobertura geográfica (% do valor com f_ufSigla preenchido)
# Itens sem UF não entram no numerador mas entram no denominador — o pct_coberto
# indica quão representativo é o indicador.
e3e4_cobertura_uf <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)        AS ano,
    COUNT(*)                      AS n_itens_total,
    SUM(r_valor_total_homologado) AS valor_total,
    ROUND(100.0 * SUM(CASE WHEN f_ufSigla IS NOT NULL
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2)  AS pct_valor_com_uf,
    ROUND(100.0 * SUM(CASE WHEN f_ufSigla IS NULL
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2)  AS pct_valor_sem_uf
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE3/E4 — cobertura geográfica (f_ufSigla):\n")
print(e3e4_cobertura_uf)

# Verificação 2: UFs presentes na base (confirma siglas disponíveis)
e3e4_ufs_presentes <- dbGetQuery(con, glue("
  SELECT
    f_ufSigla,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND f_ufSigla IS NOT NULL
  GROUP BY f_ufSigla
  ORDER BY f_ufSigla
"))

cat("\nE3/E4 — UFs presentes na base:\n")
print(e3e4_ufs_presentes)

###########################################################################################################
#PONTO DE ATENÇÃO 01: NOTYA DE DENOMINADOR: inclui itens sem UF (NULL não excluído do denominador) no cálculo
#dos indicadores de participação das regiões, mas não no HHI (HHI ficaria enviesado)
###########################################################################################################

#calculo simples
e3_norte_nordeste <- dbGetQuery(con, glue("
                     SELECT
                     YEAR(r_data_resultado) AS ano,
                     SUM(CASE WHEN f_ufSigla IN (
                               'AC','AM','AP','PA','RO','RR','TO',
                               'AL','BA','CE','MA','PB','PE','PI','RN','SE')
                     THEN r_valor_total_homologado ELSE 0.0 END)
                     / SUM(r_valor_total_homologado) * 100 AS e3_norte_nordeste
                     FROM bdncp
                     WHERE YEAR(r_data_resultado) IN ({anos_sql})
                       AND r_valor_total_homologado > 0
                     GROUP BY ano ORDER BY ano
                     "))

#calculo com colunas
e3_norte_nordeste_2 <- dbGetQuery(con, glue("
                       WITH base AS (
                       SELECT
                       YEAR(r_data_resultado) AS ano,
                       SUM(CASE WHEN f_ufSigla IN (
                                 'AC','AM','AP','PA','RO','RR','TO',
                                 'AL','BA','CE','MA','PB','PE','PI','RN','SE')
                       THEN r_valor_total_homologado ELSE 0.0 END) AS norte_nordeste,
                       SUM(r_valor_total_homologado)               AS total
                       FROM bdncp
                       WHERE YEAR(r_data_resultado) IN ({anos_sql})
                         AND r_valor_total_homologado > 0
                       GROUP BY ano
                       )
                       SELECT ano, norte_nordeste, total, norte_nordeste / total * 100 AS e3_norte_nordeste
                       FROM base ORDER BY ano
                       "))

# ================================================================================
# E4 — Grau de Concentração do Sudeste
# Fórmula: Σ(valor homologado com fornecedores de UFs do Sudeste)
#          / Σ(valor homologado total)
# Coluna chave: f_ufSigla (mesma da E3 — verificações acima reutilizadas)
# ================================================================================

#calculo simples
e4_sudeste <- dbGetQuery(con, glue("
             SELECT
             YEAR(r_data_resultado) AS ano,
             SUM(CASE WHEN f_ufSigla IN ('ES','MG','RJ','SP')
             THEN r_valor_total_homologado ELSE 0.0 END)
             / SUM(r_valor_total_homologado) * 100 AS e4_sudeste
             FROM bdncp
             WHERE YEAR(r_data_resultado) IN ({anos_sql})
               AND r_valor_total_homologado > 0
             GROUP BY ano ORDER BY ano
             "))

#calculo com colunas
e4_sudeste_2 <- dbGetQuery(con, glue("
               WITH base AS (
               SELECT
               YEAR(r_data_resultado) AS ano,
               SUM(CASE WHEN f_ufSigla IN ('ES','MG','RJ','SP')
               THEN r_valor_total_homologado ELSE 0.0 END) AS sudeste,
               SUM(r_valor_total_homologado)               AS total
               FROM bdncp
               WHERE YEAR(r_data_resultado) IN ({anos_sql})
                 AND r_valor_total_homologado > 0
               GROUP BY ano
               )
               SELECT ano, sudeste, total, sudeste / total * 100 AS e4_sudeste
               FROM base ORDER BY ano
               "))

# ================================================================================
# E5 — Índice de Concentração Regional (HHI por UF do fornecedor)
# Fórmula (literal da ficha aprovada): Σ[(valor_UF_i / valor total homologado
# de TODAS as contratações)²]. Denominador = total geral, sem exclusão.
#
# NOTA METODOLÓGICA — "SEM_UF" como 28ª categoria: para que as parcelas do HHI
# somem exatamente 1 (propriedade matemática do índice), itens com
# f_ufSigla IS NULL são agrupados em uma categoria própria ("SEM_UF") que
# entra no somatório como mais uma parcela ao quadrado — não são excluídos
# do numerador nem do denominador. Isso segue literalmente a ficha aprovada
# (denominador = valor total de todas as contratações), ao custo de o índice
# incorporar uma parcela de "concentração" que na verdade reflete cobertura
# de dado (SEM_UF variou entre ~6,7% e ~11,1% do valor por ano — 2024 tem a
# pior cobertura), não concentração geográfica real. Ver metodologia_indicadores
# _BDNCP.md para a comparação com a versão anterior (que excluía os SEM_UF).
# ================================================================================

#calculo simples
e5_hhi_regional <- dbGetQuery(con, glue("
                  WITH por_uf AS (
                    SELECT YEAR(r_data_resultado) AS ano,
                      COALESCE(f_ufSigla, 'SEM_UF') AS uf_cat,
                      SUM(r_valor_total_homologado) AS val_uf
                    FROM bdncp
                    WHERE YEAR(r_data_resultado) IN ({anos_sql})
                      AND r_valor_total_homologado > 0
                    GROUP BY ano, uf_cat
                  ),
                  total_ano AS (
                    SELECT ano, SUM(val_uf) AS total FROM por_uf GROUP BY ano
                  )
                  SELECT p.ano,
                    SUM(POWER(p.val_uf / t.total, 2)) AS e5_hhi_regional
                  FROM por_uf p
                  JOIN total_ano t ON p.ano = t.ano
                  GROUP BY p.ano ORDER BY p.ano
                  "))

#calculo com colunas
e5_hhi_regional_2 <- dbGetQuery(con, glue("
                    WITH por_uf AS (
                      SELECT YEAR(r_data_resultado) AS ano,
                        COALESCE(f_ufSigla, 'SEM_UF') AS uf_cat,
                        SUM(r_valor_total_homologado) AS val_uf
                      FROM bdncp
                      WHERE YEAR(r_data_resultado) IN ({anos_sql})
                        AND r_valor_total_homologado > 0
                      GROUP BY ano, uf_cat
                    ),
                    total_ano AS (
                      SELECT ano,
                        SUM(val_uf)                                          AS total,
                        COUNT(DISTINCT uf_cat)                               AS n_categorias,
                        SUM(CASE WHEN uf_cat != 'SEM_UF' THEN val_uf ELSE 0 END)
                          AS valor_uf_conhecida,
                        SUM(CASE WHEN uf_cat = 'SEM_UF' THEN val_uf ELSE 0 END)
                          AS valor_sem_uf
                      FROM por_uf GROUP BY ano
                    )
                    SELECT p.ano, t.total, t.n_categorias,
                      t.valor_uf_conhecida, t.valor_sem_uf,
                      ROUND(100.0 * t.valor_sem_uf / t.total, 2) AS pct_valor_sem_uf,
                      SUM(POWER(p.val_uf / t.total, 2)) AS e5_hhi_regional,
                      SUM(CASE WHEN p.uf_cat = 'SEM_UF'
                               THEN POWER(p.val_uf / t.total, 2) ELSE 0 END)
                        AS contribuicao_sem_uf
                    FROM por_uf p
                    JOIN total_ano t ON p.ano = t.ano
                    GROUP BY p.ano, t.total, t.n_categorias, t.valor_uf_conhecida,
                             t.valor_sem_uf
                    ORDER BY p.ano
                    "))


# ================================================================================
# E6 — Participação das MEIs no Valor Homologado
# E7 — Participação das MEs no Valor Homologado
# E8 — Participação das EPPs no Valor Homologado
# Colunas chave: r_porte_fornecedor_id (preferencial) e r_porte_fornecedor_nome e r_natureza_juridica_id
# ================================================================================

# Verificação: valores e IDs distintos de porte na base
# ATENÇÃO: confirmar aqui os IDs de ME, EPP, "Não se aplica" e "Não informado"
#          antes de prosseguir com os cálculos.
porte_valores <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)         AS anos,
    r_porte_fornecedor_id,
    r_porte_fornecedor_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY r_porte_fornecedor_id, r_porte_fornecedor_nome, anos
  ORDER BY n_itens DESC
"))

cat("\nE6/E7/E8 — valores distintos de porte (IDs e nomes):\n")
print(porte_valores)

###########################################################################################################
#PONTO DE ATENÇÃO 02: # Denominador dos indicadores E6/E7/E8: exclui "Não se aplica" (estrutural),
# mantém "Não informado" (missing genuíno — abordagem conservadora).
###########################################################################################################

# Análise do denominador — impacto de excluir "Não se aplica"
# "Não se aplica" = zero estrutural (fornecedores onde porte é inaplicável:
#  entes públicos, CPF, estrangeiros, etc.) → excluir do denominador.
# "Não informado" = dado faltante → manter no denominador (análise conservadora).
porte_analise_denominador <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)        AS ano,
    SUM(r_valor_total_homologado) AS valor_total,
    SUM(CASE WHEN r_porte_fornecedor_nome = 'Não se aplica'
             THEN r_valor_total_homologado ELSE 0 END) AS valor_nao_aplica,
    SUM(CASE WHEN r_porte_fornecedor_nome = 'Não Informado'
             THEN r_valor_total_homologado ELSE 0 END) AS valor_nao_informado,
    ROUND(100.0 * SUM(CASE WHEN r_porte_fornecedor_nome = 'Não se aplica'
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2)          AS pct_nao_aplica,
    ROUND(100.0 * SUM(CASE WHEN r_porte_fornecedor_nome = 'Não Informado'
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2)          AS pct_nao_informado
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nE6/E7/E8 — análise do denominador (Não se aplica / Não Informado):\n")
print(porte_analise_denominador)


###########################################################################################################
#PONTO DE ATENÇÃO 03: NÃO HÁ SEPARAÇÃO ENTRE MEI E ME NA BASE.Cálculo do MEI foi, então, realizado por meio
#de uma aproximação. Usamos como proxy a natureza jurídica do estabelecimento (r_natureza_juridica_id), código
#2135 que corresponde ao de empresario individual. Sabemos da limitação metodológica uma vez que, embora todo
#MEI seja um empresário individual, o contrário não é válido. MEI é um subconjunto de empresário individual,
# mas acreditamos que boa parte dos empresários individuais optam pelo regime de tributação do MEI
###########################################################################################################

# ────────────────────────────────────────────────────────────────────────────────
# E6 — MEIs
# ATENÇÃO METODOLÓGICA: MEI não existe como categoria separada no Compras.gov.
# O sistema registra MEI como ME (r_porte_fornecedor_id = '1' ou equivalente).
# Outra alternativa seria o cruzamento do CNPJ com a Receita para achar MEI
# ────────────────────────────────────────────────────────────────────────────────

Natureza_juridica <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)         AS anos,
    r_natureza_juridica_id,
    r_natureza_juridica_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY r_natureza_juridica_id,r_natureza_juridica_nome, anos
  ORDER BY n_itens DESC
"))

#calculo simples
e6_mei <- dbGetQuery(con, glue("
          SELECT
          YEAR(r_data_resultado) AS ano,
          SUM(CASE WHEN r_natureza_juridica_id = '2135'
          THEN r_valor_total_homologado ELSE 0.0 END)
          / SUM(r_valor_total_homologado) * 100 AS e6_mei
          FROM bdncp
          WHERE YEAR(r_data_resultado) IN ({anos_sql})
            AND r_valor_total_homologado > 0
          GROUP BY ano ORDER BY ano
          "))

cat("\nE6 (MEI) — esperado retornar zero (MEI registrado como ME na base):\n")
print(e6_mei)

#calculo com colunas
e6_mei_2 <- dbGetQuery(con, glue("
            WITH base AS (
            SELECT
            YEAR(r_data_resultado) AS ano,
            SUM(CASE WHEN r_natureza_juridica_id = '2135'
            THEN r_valor_total_homologado ELSE 0.0 END) AS mei,
            SUM(r_valor_total_homologado)               AS total
            FROM bdncp
            WHERE YEAR(r_data_resultado) IN ({anos_sql})
              AND r_valor_total_homologado > 0
            GROUP BY ano
            )
            SELECT ano, mei, total, mei / total * 100 AS e6_mei
            FROM base ORDER BY ano
            "))

# ────────────────────────────────────────────────────────────────────────────────
# E7 — MEs
# Nota: r_porte_fornecedor_id = '1' corresponde a ME (inclui implicitamente MEI).
# ────────────────────────────────────────────────────────────────────────────────

#calculo simples
e7_me <- dbGetQuery(con, glue("
         SELECT
         YEAR(r_data_resultado) AS ano,
         SUM(CASE WHEN r_porte_fornecedor_id = '1'
         THEN r_valor_total_homologado ELSE 0.0 END)
         / SUM(r_valor_total_homologado) * 100 AS e7_me
         FROM bdncp
         WHERE YEAR(r_data_resultado) IN ({anos_sql})
           AND r_valor_total_homologado > 0
         GROUP BY ano ORDER BY ano
         "))

#calculo com colunas
e7_me_2 <- dbGetQuery(con, glue("
           WITH base AS (
           SELECT
           YEAR(r_data_resultado) AS ano,
           SUM(CASE WHEN r_porte_fornecedor_id = '1'
           THEN r_valor_total_homologado ELSE 0.0 END) AS me,
           SUM(r_valor_total_homologado)               AS total
           FROM bdncp
           WHERE YEAR(r_data_resultado) IN ({anos_sql})
             AND r_valor_total_homologado > 0
           GROUP BY ano
           )
           SELECT ano, me, total, me / total * 100 AS e7_me
           FROM base ORDER BY ano
           "))

# Análise de sensibilidade E7: comparar com e sem "Não informado" no denominador
e7_me_sensibilidade <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN r_porte_fornecedor_id = '1' THEN r_valor_total_homologado ELSE 0.0 END)
      / SUM(r_valor_total_homologado)                                          AS e7_denom_completo,
    SUM(CASE WHEN r_porte_fornecedor_id = '1' THEN r_valor_total_homologado ELSE 0.0 END)
      / SUM(CASE WHEN r_porte_fornecedor_nome NOT IN ('Não se aplica','Não Informado')
                 THEN r_valor_total_homologado ELSE 0.0 END)                   AS e7_denom_apenas_informados
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND r_porte_fornecedor_nome != 'Não se aplica'
  GROUP BY ano ORDER BY ano
"))

cat("\nE7 — sensibilidade do denominador (com vs. sem Não Informado):\n")
print(e7_me_sensibilidade)

# ────────────────────────────────────────────────────────────────────────────────
# E8 — EPPs
# r_porte_fornecedor_id = '2' corresponde a EPP. Confirmar na saída de porte_valores.
# ────────────────────────────────────────────────────────────────────────────────

#calculo simples
e8_epp <- dbGetQuery(con, glue("
          SELECT
          YEAR(r_data_resultado) AS ano,
          SUM(CASE WHEN r_porte_fornecedor_id = '2'
          THEN r_valor_total_homologado ELSE 0.0 END)
          / SUM(r_valor_total_homologado) * 100 AS e8_epp
          FROM bdncp
          WHERE YEAR(r_data_resultado) IN ({anos_sql})
            AND r_valor_total_homologado > 0
          GROUP BY ano ORDER BY ano
          "))

#calculo com colunas
e8_epp_2 <- dbGetQuery(con, glue("
            WITH base AS (
            SELECT
            YEAR(r_data_resultado) AS ano,
            SUM(CASE WHEN r_porte_fornecedor_id = '2'
            THEN r_valor_total_homologado ELSE 0.0 END) AS epp,
            SUM(r_valor_total_homologado)               AS total
            FROM bdncp
            WHERE YEAR(r_data_resultado) IN ({anos_sql})
              AND r_valor_total_homologado > 0
            GROUP BY ano
            )
            SELECT ano, epp, total, epp / total * 100 AS e8_epp
            FROM base ORDER BY ano
            "))

# ================================================================================
# E9 — Participação de MPEs em Contratações Não-Exclusivas
# Fórmula: Σ(valor MPE em itens abertos à concorrência)
#          / Σ(valor total em itens abertos à concorrência)
#
# "Não-exclusiva" = item onde a cota exclusiva para MPE NÃO está ativa:
#   i_tipo_beneficio = 'Sem benefício' OU 'Não se aplica'
# Coluna chave: i_tipo_beneficio_id (preferencial) e r_porte_fornecedor_id
# ================================================================================

# Verificação 1: valores distintos de tipo de benefício
e9_tipo_beneficio <- dbGetQuery(con, glue("
  SELECT
    i_tipo_beneficio,
    i_tipo_beneficio_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY i_tipo_beneficio, i_tipo_beneficio_nome
  ORDER BY n_itens DESC
"))

cat("\nE9 — valores distintos de tipo de benefício (IDs e nomes):\n")
print(e9_tipo_beneficio)

# Confirmar na saída acima quais IDs correspondem a 'Sem benefício' e 'Não se aplica'
# e substituir os filtros por i_tipo_beneficio nas queries abaixo.

# Verificação 2: composição de porte dentro de itens não-exclusivos
e9_porte_nao_exclusivos <- dbGetQuery(con, glue("
  SELECT
    r_porte_fornecedor_id,
    r_porte_fornecedor_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND i_tipo_beneficio IN ('4', '5')
  GROUP BY r_porte_fornecedor_id, r_porte_fornecedor_nome
  ORDER BY n_itens DESC
"))

cat("\nE9 — porte dos fornecedores em itens não-exclusivos:\n")
print(e9_porte_nao_exclusivos)

# Nota de denominador: o denominador de E9 é o total de itens não-exclusivos
# (i_tipo_beneficio IN 'Sem benefício'/'Não se aplica') — não o total geral.
# "Não se aplica" em porte NÃO é excluído aqui porque o E9 mede a presença
# de MPE no ambiente de concorrência aberta; o total desse ambiente inclui
# todos os vencedores independente de porte.

#calculo simples
e9_mpe_nao_exclusivas <- dbGetQuery(con, glue("
                          SELECT
                          YEAR(r_data_resultado) AS ano,
                          SUM(CASE WHEN r_porte_fornecedor_id IN ('1','2')
                          THEN r_valor_total_homologado ELSE 0.0 END)
                          / SUM(r_valor_total_homologado) * 100 AS e9_mpe_nao_exclusivas
                          FROM bdncp
                          WHERE YEAR(r_data_resultado) IN ({anos_sql})
                            AND r_valor_total_homologado > 0
                            AND i_tipo_beneficio_nome IN ('Sem benefício', 'Não se aplica')
                          GROUP BY ano ORDER BY ano
                          "))

#calculo com colunas
e9_mpe_nao_exclusivas_2 <- dbGetQuery(con, glue("
                            WITH base AS (
                            SELECT
                            YEAR(r_data_resultado) AS ano,
                            SUM(CASE WHEN r_porte_fornecedor_id IN ('1','2')
                            THEN r_valor_total_homologado ELSE 0.0 END) AS mpe,
                            SUM(r_valor_total_homologado)               AS total_nao_exclusivo
                            FROM bdncp
                            WHERE YEAR(r_data_resultado) IN ({anos_sql})
                              AND r_valor_total_homologado > 0
                              AND i_tipo_beneficio_nome IN ('Sem benefício', 'Não se aplica')
                            GROUP BY ano
                            )
                            SELECT ano, mpe, total_nao_exclusivo, mpe / total_nao_exclusivo * 100 AS e9_mpe_nao_exclusivas
                            FROM base ORDER BY ano
                            "))

# ================================================================================
# E11 — Participação das Compras com Margem de Preferência no Valor Homologado
# Fórmula: Σ(valor homologado com aplicação efetiva de margem de preferência)
#          / Σ(valor homologado total)
# Coluna chave: r_aplicacao_margem_preferencia (booleano — prefixo r_ = resultados)
#
# Nota: a coluna registra a aplicação efetiva na contratação, não apenas a
# previsão editalícia. 
# ================================================================================

# Verificação: valores distintos de r_aplicacao_margem_preferencia na base
e11_margem_valores <- dbGetQuery(con, glue("
  SELECT
    YEAR (r_data_resultado)       AS anos,
    r_aplicacao_margem_preferencia,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY r_aplicacao_margem_preferencia, anos
  ORDER BY n_itens DESC
"))

cat("\nE11 — valores distintos de r_aplicacao_margem_preferencia:\n")
print(e11_margem_valores)

# Nota de denominador: nenhuma exclusão necessária — a flag é estruturalmente
# completa (TRUE = com margem, FALSE/NULL = sem margem). O denominador é o total
# geral, incluindo itens sem margem aplicada.

#calculo simples
e11_margem_preferencia <- dbGetQuery(con, glue("
                           SELECT
                           YEAR(r_data_resultado) AS ano,
                           SUM(CASE WHEN r_aplicacao_margem_preferencia = true
                           THEN r_valor_total_homologado ELSE 0.0 END)
                           / SUM(r_valor_total_homologado) * 100 AS e11_margem_preferencia
                           FROM bdncp
                           WHERE YEAR(r_data_resultado) IN ({anos_sql})
                             AND r_valor_total_homologado > 0
                           GROUP BY ano ORDER BY ano
                           "))

#calculo com colunas
e11_margem_preferencia_2 <- dbGetQuery(con, glue("
                            WITH base AS (
                            SELECT
                            YEAR(r_data_resultado) AS ano,
                            SUM(CASE WHEN r_aplicacao_margem_preferencia = true
                            THEN r_valor_total_homologado ELSE 0.0 END) AS com_margem,
                            SUM(r_valor_total_homologado)               AS total
                            FROM bdncp
                            WHERE YEAR(r_data_resultado) IN ({anos_sql})
                              AND r_valor_total_homologado > 0
                            GROUP BY ano
                            )
                            SELECT ano, com_margem, total, com_margem / total * 100 AS e11_margem_preferencia
                            FROM base ORDER BY ano
                            "))

# ================================================================================
# ─── EIXO SOCIAL ─────────────────────────────────────────────────────────────────
# ================================================================================

# ================================================================================
# S1 — Participação de OSCs nas Compras Públicas
# Fórmula: Σ(valor homologado com OSCs) / Σ(valor homologado total)
## OSCs inequívocas: Associação Privada,  Fundação Privada, OPrganização Religiosa, e Serviço Social Autônomo.
# Confirmar IDs na saída de verificação abaixo.
# ================================================================================

# Tabela completa de naturezas para referência
s1_todas_naturezas <- dbGetQuery(con, glue("
  SELECT
    r_natureza_juridica_id,
    r_natureza_juridica_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY r_natureza_juridica_id, r_natureza_juridica_nome
  ORDER BY r_natureza_juridica_id
"))

cat("\nS1 — todas as naturezas jurídicas na base (para referência):\n")
print(s1_todas_naturezas)

###########################################################################################################
#PONTO DE ATENÇÃO 04: CONSIDERAMOS OSCs: 3999 (associação privada), 3069 (fundação privada), 3220 (Orgnização
#religiosa) e 3301 (Organização social). Confirmar se  3077 (serviço social autônomo, como SESC, SENAI, SEBRAE), 
#e 3239 (comunidade indígena) seriam consideradas também 
###########################################################################################################


# Nota de denominador: nenhuma categoria de natureza jurídica é excluída do
# denominador — OSC é uma subcategoria do universo de fornecedores, e o
# indicador mede sua participação no total geral. Não há "Não se aplica"
# estrutural neste caso.

#calculo simples — usa IDs CONCLA confirmados na verificação acima
e_s1_oscs <- dbGetQuery(con, glue("
             SELECT
             YEAR(r_data_resultado) AS ano,
             SUM(CASE WHEN r_natureza_juridica_id IN ('3999','3069','3220','3301')
             THEN r_valor_total_homologado ELSE 0.0 END)
             / SUM(r_valor_total_homologado) * 100 AS s1_oscs
             FROM bdncp
             WHERE YEAR(r_data_resultado) IN ({anos_sql})
               AND r_valor_total_homologado > 0
             GROUP BY ano ORDER BY ano
             "))

#calculo com colunas
e_s1_oscs_2 <- dbGetQuery(con, glue("
               WITH base AS (
               SELECT
               YEAR(r_data_resultado) AS ano,
               SUM(CASE WHEN r_natureza_juridica_id IN ('3999','3069','3220','3301')
               THEN r_valor_total_homologado ELSE 0.0 END) AS oscs,
               SUM(r_valor_total_homologado)               AS total
               FROM bdncp
               WHERE YEAR(r_data_resultado) IN ({anos_sql})
                 AND r_valor_total_homologado > 0
               GROUP BY ano
               )
               SELECT ano, oscs, total, oscs / total * 100 AS s1_oscs
               FROM base ORDER BY ano
               "))

# ================================================================================
# S2 — Participação de Cooperativas nas Compras Públicas
# Fórmula: Σ(valor homologado com cooperativas) / Σ(valor homologado total)
#
# Confirmar id na verificação de natureza jurídica
# ================================================================================

# Verificação: naturezas jurídicas de cooperativas
s2_natureza_coop <- dbGetQuery(con, glue("
  SELECT
    r_natureza_juridica_id,
    r_natureza_juridica_nome,
    COUNT(*)                      AS n_itens,
    SUM(r_valor_total_homologado) AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND r_natureza_juridica_nome ILIKE '%cooperativa%'
  GROUP BY r_natureza_juridica_id, r_natureza_juridica_nome
  ORDER BY r_natureza_juridica_id
"))

cat("\nS2 — naturezas jurídicas de cooperativas (IDs confirmados):\n")
print(s2_natureza_coop)

#calculo simples — usa ID CONCLA confirmado na verificação acima
e_s2_cooperativas <- dbGetQuery(con, glue("
                    SELECT
                    YEAR(r_data_resultado) AS ano,
                    SUM(CASE WHEN r_natureza_juridica_id = '2143'
                    THEN r_valor_total_homologado ELSE 0.0 END)
                    / SUM(r_valor_total_homologado) * 100 AS s2_cooperativas
                    FROM bdncp
                    WHERE YEAR(r_data_resultado) IN ({anos_sql})
                      AND r_valor_total_homologado > 0
                    GROUP BY ano ORDER BY ano
                    "))

#calculo com colunas
e_s2_cooperativas_2 <- dbGetQuery(con, glue("
                       WITH base AS (
                       SELECT
                       YEAR(r_data_resultado) AS ano,
                       SUM(CASE WHEN r_natureza_juridica_id = '2143'
                       THEN r_valor_total_homologado ELSE 0.0 END) AS cooperativas,
                       SUM(r_valor_total_homologado)               AS total
                       FROM bdncp
                       WHERE YEAR(r_data_resultado) IN ({anos_sql})
                         AND r_valor_total_homologado > 0
                       GROUP BY ano
                       )
                       SELECT ano, cooperativas, total, cooperativas / total * 100 AS s2_cooperativas
                       FROM base ORDER BY ano
                       "))

# ================================================================================
# ─── EIXO GESTÃO ─────────────────────────────────────────────────────────────
# ================================================================================

# ── Views auxiliares para G3, G4 e G6 ─────────────────────────────────────
#
# Problema: G3 (desertas), G4 (fracassadas) e G6 (sucesso) precisam de itens
# com i_situacao_compra_item != 2, que são excluídos pelo OutMGI (critério v).
# Não podemos usar bdncp_ef_completo (sem filtro algum) porque ela contém
# duplicatas de itens (critério vi) e de contratos (critério vii), além de
# contratos excluídos (i), com status indevido (ii) e com valores implausíveis
# (iii) — que distorceriam as contagens.
#
# Solução: view bdncp_ef_g3g4g6 aplica todos os critérios de qualidade do
# OutMGI EXCETO os critérios iv (status do resultado) e v (status do item),
# que são exatamente o que queremos analisar nesses indicadores.
#
# Critérios aplicados:
#   i   — c_contratacao_excluida IS NOT DISTINCT FROM FALSE (não excluídos)
#   ii  — c_situacao_compra_nome = 'Divulgada no PNCP'
#          (verificado: 99,8% dos desertos/fracassados têm esse status)
#   iii — c_valor_total_homologado <= 8 bi (valores implausíveis)
#   vi  — ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%' (evita dupla contagem de itens)
#   vii — c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]' (evita versões antigas)
#
# Critérios omitidos:
#   iv  — r_situacao_compra_item_resultado_id: itens desertos/fracassados não
#          têm resultado (NULL) — o critério os excluiria indevidamente
#   v   — i_situacao_compra_item != 2: é o que queremos analisar
# ───────────────────────────────────────────────────────────────────────────

# bdncp_ef_completo: sem qualquer filtro — usada apenas em verificações/diagnósticos
dbExecute(con, glue("
  CREATE OR REPLACE VIEW bdncp_ef_completo AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
"))

# bdncp_ef_g3g4g6: filtros de qualidade sem critérios iv e v — usada nos cálculos
dbExecute(con, glue("
  CREATE OR REPLACE VIEW bdncp_ef_g3g4g6 AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
  WHERE c_contratacao_excluida IS NOT DISTINCT FROM FALSE
    AND c_situacao_compra_nome  = 'Divulgada no PNCP'
    AND (c_valor_total_homologado IS NULL
         OR c_valor_total_homologado <= 8000000000)
    AND (ObsMGI IS NULL OR ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%')
    AND (c_obs_versao_cont IS NULL
         OR c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]')
"))

cat("\n[ok] View bdncp_ef_completo criada (sem filtros — só para diagnósticos)\n")
cat("[ok] View bdncp_ef_g3g4g6 criada (filtros i, ii, iii, vi, vii — sem iv e v)\n")

# ================================================================================
# G1 — Tempo Médio de Conclusão das Contratações
# Fórmula: AVG(MAX(r_data_resultado) - c_data_publicacao_pncp) por contratação
# Grain de cálculo: contratação (i_id_compra); usa MAX(r_data_resultado) como
# data de homologação final (último item adjudicado dentro do processo).
# Filtro: OutMGI = 0 (view bdncp), datas não nulas.
# ================================================================================

# Verificação 1: cobertura de datas necessárias para o cálculo
g1_cobertura_datas <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)                            AS ano,
    COUNT(*)                                          AS n_itens,
    SUM(CASE WHEN c_data_publicacao_pncp IS NOT NULL
             THEN 1 ELSE 0 END)                       AS n_com_publicacao,
    SUM(CASE WHEN r_data_resultado IS NOT NULL
             THEN 1 ELSE 0 END)                       AS n_com_resultado,
    ROUND(100.0 * SUM(CASE WHEN c_data_publicacao_pncp IS NOT NULL
                            THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_com_publicacao,
    ROUND(100.0 * SUM(CASE WHEN r_data_resultado IS NOT NULL
                            THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_com_resultado
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nG1 — cobertura de datas (c_data_publicacao_pncp e r_data_resultado):\n")
print(g1_cobertura_datas)

# Verificação 2: distribuição de dias (detecta outliers antes do AVG)
g1_dist_dias <- dbGetQuery(con, glue("
  WITH por_contratacao AS (
    SELECT
      YEAR(MAX(r_data_resultado))                            AS ano,
      i_id_compra,
      DATEDIFF('day',
               CAST(c_data_publicacao_pncp AS DATE),
               CAST(MAX(r_data_resultado)  AS DATE))        AS dias
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_data_resultado       IS NOT NULL
      AND c_data_publicacao_pncp IS NOT NULL
      AND r_valor_total_homologado > 0
    GROUP BY i_id_compra, c_data_publicacao_pncp
  )
  SELECT
    ano,
    COUNT(*)               AS n_contratos,
    MIN(dias)              AS min_dias,
    ROUND(AVG(dias), 1)    AS media_dias,
    MEDIAN(dias)           AS mediana_dias,
    MAX(dias)              AS max_dias,
    SUM(CASE WHEN dias < 0  THEN 1 ELSE 0 END) AS n_negativos,
    SUM(CASE WHEN dias > 365 THEN 1 ELSE 0 END) AS n_acima_1ano
  FROM por_contratacao
  GROUP BY ano ORDER BY ano
"))

cat("\nG1 — distribuição de dias por contratação (incluindo outliers):\n")
print(g1_dist_dias)


###########################################################################################################
#PONTO DE ATENÇÃO 05: 

# Nota: observamos dias negativos, que indicam data_resultado anterior à publicação — provável
# inconsistência cadastral. Excluir dias <= 0 no cálculo principal.

# ── Nota metodológica sobre o uso de MAX(r_data_resultado) ──────────────────
# O BDNCP está no grain de item: uma contratação com N itens aparece em N linhas.
# Para medir o tempo de conclusão do processo, agrupamos por i_id_compra e usamos
# MAX(r_data_resultado) — a data em que o último item foi homologado — como proxy
# da data de encerramento do processo.
#
# Essa escolha foi validada empiricamente: ao estratificar por número de itens
# adjudicados, a coluna media_datas_distintas ficou entre 1,0 e 1,4 em toda a
# distribuição. Isso significa que os itens de um mesmo processo são homologados
# quase sempre na mesma data, tornando MAX ≈ MIN ≈ data real de conclusão.
# O leve gradiente de media_dias conforme aumenta o número de itens reflete um
# efeito genuíno (processos maiores levam mais tempo), não um artefato do MAX.

##########################################################################################################
# Cálculo simples
g1_tempo_medio <- dbGetQuery(con, glue("
  WITH por_contratacao AS (
    SELECT
      YEAR(MAX(r_data_resultado)) AS ano,
      i_id_compra,
      DATEDIFF('day',
               CAST(c_data_publicacao_pncp AS DATE),
               CAST(MAX(r_data_resultado)  AS DATE)) AS dias
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_data_resultado       IS NOT NULL
      AND c_data_publicacao_pncp IS NOT NULL
      AND r_valor_total_homologado > 0
    GROUP BY i_id_compra, c_data_publicacao_pncp
  )
  SELECT
    ano,
    ROUND(AVG(dias), 1) AS g1_tempo_medio_dias
  FROM por_contratacao
  WHERE dias > 0
  GROUP BY ano ORDER BY ano
"))

# Cálculo com colunas (n_contratos, media, mediana, exclusão outliers)
g1_tempo_medio_2 <- dbGetQuery(con, glue("
  WITH por_contratacao AS (
    SELECT
      YEAR(MAX(r_data_resultado)) AS ano,
      i_id_compra,
      DATEDIFF('day',
               CAST(c_data_publicacao_pncp AS DATE),
               CAST(MAX(r_data_resultado)  AS DATE)) AS dias
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_data_resultado       IS NOT NULL
      AND c_data_publicacao_pncp IS NOT NULL
      AND r_valor_total_homologado > 0
    GROUP BY i_id_compra, c_data_publicacao_pncp
  )
  SELECT
    ano,
    COUNT(*)                AS n_contratos,
    ROUND(AVG(dias),    1)  AS media_dias,
    MEDIAN(dias)            AS mediana_dias,
    MIN(dias)               AS min_dias,
    MAX(dias)               AS max_dias,
    SUM(CASE WHEN dias > 365 THEN 1 ELSE 0 END) AS n_acima_1ano,
    ROUND(AVG(dias), 1)     AS g1_tempo_medio_dias
  FROM por_contratacao
  WHERE dias > 0
  GROUP BY ano ORDER BY ano
"))

cat("\nG1 — Tempo Médio de Conclusão das Contratações:\n")
print(g1_tempo_medio)

# ================================================================================
# G3 — Taxa de Licitações Desertas
# G4 — Taxa de Licitações Fracassadas
# Fórmula: n_itens com status X / n_itens com status final  (grain de item)
#
# Coluna-chave: i_situacao_compra_item (inteiro):
#   1 = Em andamento              — excluído do denominador (status não concluído)
#   2 = Homologado
#   3 = Anulado / Revogado / Cancelado
#   4 = Deserto                   ← G3
#   5 = Fracassado                ← G4
#
# Denominador: itens com status final (ids 2, 3, 4, 5).
# Itens "Em andamento" (id = 1) são excluídos porque ainda não têm resultado
# definido — incluí-los diluiria artificialmente as taxas.

###########################################################################################################
#PONTO DE ATENÇÃO 06: 
# Decisão de grain: a fórmula original menciona "licitações" (processos), mas
# o status deserto/fracassado é registrado ao nível do item no PNCP — um mesmo
# processo pode ter itens adjudicados e itens desertos simultaneamente.

# Optamos pelo grain de item (nível nativo do BDNCP) para não perder essa
# granularidade. Uma taxa no grain de processo exigiria uma regra de agregação
# adicional (ex.: "todos os itens desertos" vs "ao menos um item deserto").
#
# Usa bdncp_ef_g3g4g6: aplica os critérios de qualidade i, ii, iii, vi e vii
# do OutMGI, mas omite iv e v para incluir os itens desertos/fracassados.
# Ver bloco de criação da view para detalhes de cada critério.
# Ano de referência: YEAR(c_data_publicacao_pncp) — data de publicação do edital.
###########################################################################################################

# Verificação: distribuição de i_situacao_compra_item após aplicar filtros de qualidade
g3g4_situacoes <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp) AS ano,
    i_situacao_compra_item,
    i_situacao_compra_item_nome,
    COUNT(*)                     AS n_itens,
    COUNT(DISTINCT i_id_compra)  AS n_processos
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano, i_situacao_compra_item, i_situacao_compra_item_nome
  ORDER BY ano, i_situacao_compra_item
"))

cat("\nG3/G4 — distribuição de i_situacao_compra_item (base completa EF):\n")
print(g3g4_situacoes)

# Cálculo simples G3
g3_taxa_desertas <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp) AS ano,
    100.0 * SUM(CASE WHEN i_situacao_compra_item = 4 THEN 1 ELSE 0 END)
    / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
      AS g3_taxa_desertas
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano ORDER BY ano
"))

# Cálculo com colunas G3
g3_taxa_desertas_2 <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp)                                    AS ano,
    SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END) AS total_itens_concluidos,
    SUM(CASE WHEN i_situacao_compra_item = 1           THEN 1 ELSE 0 END) AS n_em_andamento,
    SUM(CASE WHEN i_situacao_compra_item = 4           THEN 1 ELSE 0 END) AS n_desertos,
    100.0 * SUM(CASE WHEN i_situacao_compra_item = 4 THEN 1 ELSE 0 END)
    / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)
      AS g3_taxa_desertas
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano ORDER BY ano
"))

cat("\nG3 — Taxa de Licitações Desertas (grain de item):\n")
print(g3_taxa_desertas)

# Cálculo simples G4
g4_taxa_fracassadas <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp) AS ano,
    100.0 * SUM(CASE WHEN i_situacao_compra_item = 5 THEN 1 ELSE 0 END)
    / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
      AS g4_taxa_fracassadas
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano ORDER BY ano
"))

# Cálculo com colunas G4
g4_taxa_fracassadas_2 <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp)                                    AS ano,
    SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END) AS total_itens_concluidos,
    SUM(CASE WHEN i_situacao_compra_item = 1           THEN 1 ELSE 0 END) AS n_em_andamento,
    SUM(CASE WHEN i_situacao_compra_item = 5           THEN 1 ELSE 0 END) AS n_fracassados,
    100.0 * SUM(CASE WHEN i_situacao_compra_item = 5 THEN 1 ELSE 0 END)
    / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)
      AS g4_taxa_fracassadas
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano ORDER BY ano
"))

cat("\nG4 — Taxa de Licitações Fracassadas (grain de item):\n")
print(g4_taxa_fracassadas)


###########################################################################################################
#PONTO DE ATENÇÃO 07: 

# G5 — Índice de Adoção da Margem de Preferência em Editais
# Fórmula: n_contratos cujo edital previu margem de preferência / n_contratos total
# Grain: contratação (i_id_compra). Usa view bdncp (OutMGI = 0).
#
# ── Nota metodológica ────────────────────────────────────────────────────────
# Colunas utilizadas: i_margem_preferencia_normal e i_margem_preferencia_adicional
# (prefixo i_ = campo do item, preenchido na fase de publicação do edital).
#
# As duas modalidades são combinadas com OR porque ambas representam a decisão
# do comprador de adotar o instrumento no edital:
#   • Normal    — beneficia produtos fabricados no Brasil frente a equivalentes
#                 estrangeiros (Art. 26, Lei 14.133/2021). Margem básica.
#   • Adicional — sobrepõe à normal para produtos com maior conteúdo nacional
#                 (aferido pelo PPB) ou que atendam a critérios de inovação
#                 tecnológica. Pode ser usada isoladamente ou somada à normal.
# Um edital que usa apenas a adicional também está adotando o instrumento;
# excluí-lo subestimaria o indicador.
#
# Distinção em relação a E11:
#   G5 mede ADOÇÃO no edital — o comprador previu a margem antes da licitação.
#        Fonte: colunas i_ (itens), preenchidas na abertura do processo.
#   E11 mede APLICAÇÃO EFETIVA no resultado — a margem foi de fato acionada
#        e um fornecedor nacional venceu por causa dela.
#        Fonte: coluna r_aplicacao_margem_preferencia (resultados).
#   G5 e E11 são complementares: um edital pode prever a margem (G5 = sim) mas
#   ela não ser acionada se não houver concorrência estrangeira (E11 = não).
#
#########################################################################################################

# Verificação: cobertura das duas colunas de margem no edital
g5_margem_valores <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado)            AS ano,
    i_margem_preferencia_normal,
    i_margem_preferencia_adicional,
    COUNT(*)                          AS n_itens,
    SUM(r_valor_total_homologado)     AS valor
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano, i_margem_preferencia_normal, i_margem_preferencia_adicional
  ORDER BY ano, i_margem_preferencia_normal, i_margem_preferencia_adicional
"))

cat("\nG5 — combinações de i_margem_preferencia_normal x i_margem_preferencia_adicional:\n")
print(g5_margem_valores)

# Cálculo simples — contratação adotou margem se ao menos 1 item tem normal = TRUE
# OU adicional = TRUE (OR: qualquer modalidade de margem no edital conta)
g5_adocao_margem <- dbGetQuery(con, glue("
  WITH por_compra AS (
    SELECT
      YEAR(MAX(r_data_resultado)) AS ano,
      i_id_compra,
      MAX(CASE WHEN i_margem_preferencia_normal    = TRUE
                 OR i_margem_preferencia_adicional = TRUE
               THEN 1 ELSE 0 END) AS tem_margem
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY i_id_compra
  )
  SELECT
    ano,
    100.0 * SUM(tem_margem) / COUNT(*) AS g5_adocao_margem_preferencia
  FROM por_compra
  WHERE ano IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

# Cálculo com colunas — discrimina contratos com cada tipo de margem
g5_adocao_margem_2 <- dbGetQuery(con, glue("
  WITH por_compra AS (
    SELECT
      YEAR(MAX(r_data_resultado)) AS ano,
      i_id_compra,
      MAX(CASE WHEN i_margem_preferencia_normal    = TRUE
               THEN 1 ELSE 0 END) AS tem_margem_normal,
      MAX(CASE WHEN i_margem_preferencia_adicional = TRUE
               THEN 1 ELSE 0 END) AS tem_margem_adicional,
      MAX(CASE WHEN i_margem_preferencia_normal    = TRUE
                 OR i_margem_preferencia_adicional = TRUE
               THEN 1 ELSE 0 END) AS tem_qualquer_margem
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY i_id_compra
  )
  SELECT
    ano,
    COUNT(*)                   AS total_contratos,
    SUM(tem_margem_normal)     AS n_com_margem_normal,
    SUM(tem_margem_adicional)  AS n_com_margem_adicional,
    SUM(CASE WHEN tem_margem_normal = 1
              AND tem_margem_adicional = 1 THEN 1 ELSE 0 END) AS n_com_ambas,
    SUM(tem_qualquer_margem)   AS n_com_qualquer_margem,
    100.0 * SUM(tem_qualquer_margem) / COUNT(*) AS g5_adocao_margem_preferencia
  FROM por_compra
  WHERE ano IN ({anos_sql})
  GROUP BY ano ORDER BY ano
"))

cat("\nG5 — Índice de Adoção da Margem de Preferência em Editais:\n")
print(g5_adocao_margem)

# ================================================================================
# G6 — Índice de Sucesso das Licitações   *** RETIFICADO — ver Errata E-01 ***
# Fórmula: n_itens adjudicados / n_itens com status final
# Grain: item (i_id_compra_item). Usa bdncp_ef_g3g4g6.
# Coluna chave: i_situacao_compra_item (2 = Homologado/Adjudicado).
# Denominador: itens com status final (2, 3, 4, 5) — idêntico ao de G3 e G4.
# Ano de referência: YEAR(c_data_publicacao_pncp).
# Nota: fonte original listada como DOU, mas BDNCP contém o dado direto.
#
# ── Nota de retificação (Errata E-01) ────────────────────────────────────────
# A versão anterior calculava G6 no grain de CONTRATAÇÃO, marcando como
# bem-sucedido todo processo com ao menos um item adjudicado, e mantinha no
# denominador as contratações cujos itens estavam todos "em andamento".
#
# Duas consequências levaram à retificação:
#   1. G6 não era comparável com G3 e G4, que sempre estiveram no grain de item.
#      Somá-los ou confrontá-los era inválido, por serem unidades diferentes.
#   2. A regra "ao menos um" classificava como sucesso pleno a contratação que
#      adjudicou 1 item e deixou 9 desertos, inflando o índice em cerca de
#      10 pontos percentuais.
#
# No grain de item os quatro status finais particionam o universo, de modo que
#   G6 + G3 + G4 + taxa de anulados = 100%
# passa a valer exatamente — propriedade que serve de teste de consistência e
# que o desenho anterior não permitia.
#
# Efeito sobre a série (2023 / 2024 / 2025):
#   antes  84,99 / 88,19 / 88,60
#   depois 78,29 / 81,51 / 83,51
# ================================================================================

# Verificação: distribuição de i_situacao_compra_item após filtros de qualidade
g6_situacao_item <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp) AS ano,
    i_situacao_compra_item,
    i_situacao_compra_item_nome,
    COUNT(*)                     AS n_itens,
    COUNT(DISTINCT i_id_compra)  AS n_contratos
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano, i_situacao_compra_item, i_situacao_compra_item_nome
  ORDER BY ano, n_itens DESC
"))

cat("\nG6 — distribuição de i_situacao_compra_item (bdncp_ef_g3g4g6):\n")
print(g6_situacao_item)

# Cálculo simples — grain de item, mesmo denominador de G3 e G4
g6_indice_sucesso <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp) AS ano,
    100.0 * SUM(CASE WHEN i_situacao_compra_item = 2 THEN 1 ELSE 0 END)
    / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
      AS g6_indice_sucesso
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano ORDER BY ano
"))

# Cálculo com colunas
g6_indice_sucesso_2 <- dbGetQuery(con, glue("
  SELECT
    YEAR(c_data_publicacao_pncp)                                        AS ano,
    SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END) AS total_itens_concluidos,
    SUM(CASE WHEN i_situacao_compra_item = 1 THEN 1 ELSE 0 END)          AS n_em_andamento,
    SUM(CASE WHEN i_situacao_compra_item = 2 THEN 1 ELSE 0 END)          AS n_adjudicados,
    COUNT(DISTINCT i_id_compra)                                         AS n_contratacoes,
    100.0 * SUM(CASE WHEN i_situacao_compra_item = 2 THEN 1 ELSE 0 END)
    / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)
      AS g6_indice_sucesso
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN ({anos_sql})
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano ORDER BY ano
"))

cat("\nG6 — Índice de Sucesso das Licitações:\n")
print(g6_indice_sucesso)


###########################################################################################################
#PONTO DE ATENÇÃO 08: COMO IDENTIFICAR LICITANTES? PARTICIPANTES DO PROCESSO? Não identiquei nas colunas de 
# contratação, itens, ou resultados (ou fornecedores). Seria outra endpoint?

# ================================================================================
# ─── EIXO AMBIENTAL ──────────────────────────────────────────────────────────
# ================================================================================
#
# Os indicadores ambientais classificam cada item de compra a partir de uma
# LISTA CURADA de códigos CATMAT/CATSER, fornecida na planilha
# "codigos para calculo indicadores ambientais.xlsx" (uma aba por tema).
#
# ── Coluna-chave no BDNCP (verificada antes de escrever este bloco) ───────────
#   i_cod_item_catalogo   (DOUBLE)  → código do item no catálogo (CATMAT/CATSER)
#   i_material_ou_servico (VARCHAR) → 'M' = Material (código é CATMAT)
#                                     'S' = Serviço  (código é CATSER)
# O mesmo número pode existir nos dois catálogos, então o casamento é feito
# sempre pelo PAR (tipo, código), nunca só pelo número.
#
# ── Mapeamento aba da planilha → indicador ────────────────────────────────────
#   tecnologias limpas              → A1
#   Economia circular               → A2
#   monitoramento gestao ambiental  → A3
#   regeneração                     → A4
#   mitigação climatica             → A5
#   adaptação climática             → A6
#
# ── Escopo deste bloco ────────────────────────────────────────────────────────
# Calculo aqui A1–A12. Os denominadores variam conforme a fórmula aprovada:
#   • A1–A6 e A11/A12 → denominador = TOTAL GERAL homologado;
#   • A7/A8/A9        → universo = CESTA VERDE (união das 11 trilhas);
#   • A10             → denominador = total do eixo ECONOMIA CIRCULAR.
# As 11 abas da planilha de códigos (incluindo bioeconomia e bioindústria, agora
# curadas) são todas lidas para a tabela amb_codigos. Ficam DE FORA apenas os
# aprovados que ainda dependem de curadoria que não tenho: A13/A14 (energia de
# alta emissão), A15/A16 (HHI_C carbônico) e A17 (intensidade carbônica).
#
###########################################################################################################
#PONTO DE ATENÇÃO 09: COLUNA CATMAT/CATSER NO BDNCP
# A coluna que carrega o código CATMAT/CATSER é i_cod_item_catalogo. O catálogo
# (material vs serviço) é dado por i_material_ou_servico ('M'/'S'). O join com a
# lista curada usa o par (tipo, código) — ver tabela amb_codigos abaixo.
###########################################################################################################
#PONTO DE ATENÇÃO 10: COBERTURA DE CÓDIGO BAIXA EM SERVIÇOS
# Materiais têm ~91% de itens com i_cod_item_catalogo preenchido; serviços têm
# apenas ~6%. Como a maioria dos itens é serviço, indicadores cujo conteúdo verde
# está em serviços ficam SUBESTIMADOS — vale para A1–A12. O casamento por código
# é, portanto, um piso conservador; complementá-lo por descrição (i_descricao)
# fica como evolução. A verificação amb_cobertura_catalogo abaixo mede a cobertura.
###########################################################################################################
#PONTO DE ATENÇÃO 11: INDICADORES AMBIENTAIS APROVADOS AINDA SEM CURADORIA
# A13/A14 (Energia de Alta Emissão – Consumo/Investimento), A15/A16 (HHI_C de
# Concentração Carbônica) e A17 (Setores de Alta Intensidade Carbônica) constam
# como APROVADOS na planilha de indicadores, mas dependem da curadoria de energia
# de alta/baixa emissão e da taxonomia de intensidade carbônica, que ainda não
# tenho. Cálculo diferido até essas listas serem disponibilizadas.
###########################################################################################################
#PONTO DE ATENÇÃO 12: DENOMINADORES E ESCOPO (conforme fórmulas aprovadas)
#   A1–A6, A11, A12 → denominador = valor total homologado GERAL.
#   A7, A8          → denominador = valor total das compras VERDES (cesta).
#   A9              → HHI regional sobre o universo VERDE.
#   A10             → denominador = valor total do eixo ECONOMIA CIRCULAR.
###########################################################################################################
#PONTO DE ATENÇÃO 13: NÍVEL DA LISTA CURADA USADA
# Uso a lista curada COMPLETA de cada aba (equivale ao recorte "Ampliado").
# As colunas Indicador Restrito/Intermediário/Ampliado e Green Core/Peripheral da
# planilha permitem recortes de sensibilidade mais estritos, se desejado.
###########################################################################################################
#PONTO DE ATENÇÃO 14: DEDUPLICAÇÃO DA CESTA VERDE (POR CONJUNTO, SEM EIXO PRINCIPAL)
# Um mesmo código pode estar em várias das 11 trilhas (638 de 1766 pares estão em
# 2+ trilhas). Optei por deduplicar POR CONJUNTO: a cesta verde é a UNIÃO das 11
# trilhas e cada item é contado UMA vez (predicado EXISTS), sem atribuir um "eixo
# principal". Cada indicador usa set membership, fiel à sua fórmula; a sobreposição
# residual entre indicadores distintos (ex.: A7∩A8 ≈ R$ 2,5 mi) é desprezível e
# aceita. Em vez de decompor a cesta por eixo, exporto a tabela sobreposicao_trilhas
# (transparência). Detalhes em metodologia_deduplicacao_cesta_verde.md.
###########################################################################################################

# ── 1. Leitura e consolidação da lista curada de códigos ─────────────────────
caminho_codigos_amb <- here("tasks", "indicadores-encp", "inputs", "codigos para calculo indicadores ambientais.xlsx")

if (!file_exists(caminho_codigos_amb)) {
  stop(glue("Arquivo de códigos ambientais não encontrado: {caminho_codigos_amb}"))
}

# Normaliza texto (minúsculas, sem acento/espaço) para casar nomes de aba.
# tolower() ANTES do iconv: o //TRANSLIT do Windows descarta a 1ª letra quando
# ela é maiúscula (ex.: "Economia" -> "conomia"), então minusculiza-se primeiro.
norm_txt <- function(x) gsub("[^a-z0-9]", "",
                       iconv(tolower(x), to = "ASCII//TRANSLIT", sub = ""))

# Resolve o tema (chave curta) a partir do nome real da aba
tema_de_aba <- function(sheet) {
  n <- norm_txt(sheet)
  if      (grepl("tecnologiaslimpas", n)) "tecnologias_limpas"
  else if (grepl("economiacircular",  n)) "economia_circular"
  else if (grepl("monitoramento",     n)) "monitoramento"
  else if (grepl("regenera",          n)) "regeneracao"
  else if (grepl("mitiga",            n)) "mitigacao"
  else if (grepl("adapta",            n)) "adaptacao"
  else if (grepl("resilien",          n)) "resiliencia"
  else if (grepl("energiarenova",     n)) "energia_renovavel"
  else if (grepl("conteudoreciclado", n)) "conteudo_reciclado"
  else if (grepl("bioeconomia",       n)) "bioeconomia"
  else if (grepl("bioindustria",      n)) "bioindustria"
  else NA_character_
}

# Lê uma aba e devolve data.frame (tema, tipo, cod). A posição das colunas varia
# entre abas, então detecta-se "Código do Item" e "Base"/"Origem" pelo nome.
ler_aba_codigos <- function(sheet, tema) {
  d <- read.xlsx(caminho_codigos_amb, sheet = sheet)
  col_cod  <- which(grepl("digo\\.do\\.Item$", names(d)))[1]   # evita o "ó" acentuado
  col_base <- which(names(d) %in% c("Base", "Origem"))[1]
  if (is.na(col_cod) || is.na(col_base)) {
    warning(glue("Aba '{sheet}': colunas de código/base não localizadas — ignorada."))
    return(NULL)
  }
  cod  <- suppressWarnings(as.numeric(d[[col_cod]]))
  base <- toupper(as.character(d[[col_base]]))
  tipo <- ifelse(grepl("CATSER", base), "S",
          ifelse(grepl("CATMAT", base), "M", NA_character_))
  ok <- !is.na(cod) & !is.na(tipo)
  if (!any(ok)) return(NULL)
  unique(data.frame(tema = tema, tipo = tipo[ok], cod = cod[ok],
                    stringsAsFactors = FALSE))
}

abas_planilha <- getSheetNames(caminho_codigos_amb)
lista_codigos <- lapply(abas_planilha, function(sh) {
  tema <- tema_de_aba(sh)
  if (is.na(tema)) return(NULL)
  ler_aba_codigos(sh, tema)
})
amb_codigos_df <- unique(do.call(rbind, lista_codigos))

cat("\nEixo Ambiental — códigos curados carregados por tema:\n")
print(table(amb_codigos_df$tema, amb_codigos_df$tipo))

# Registra a lista no DuckDB para casar com o BDNCP via (tipo, código).
# As 11 abas reconhecidas são todas carregadas e usadas: A1–A6 (temas próprios),
# A7 (mitigação+adaptação+resiliência), A8 (energia renovável), A10 (conteúdo
# reciclado / economia circular) e A11/A12 (bioeconomia/bioindústria).
dbWriteTable(con, "amb_codigos", amb_codigos_df, overwrite = TRUE)
cat("[ok] Tabela amb_codigos registrada no DuckDB\n")

# Predicado SQL: o item da view {tbl} casa com algum código curado dos {temas}.
# Casa SEMPRE pelo par (tipo, código) — ver PONTO DE ATENÇÃO 09.
amb_match <- function(temas, tbl = "bdncp") {
  lst <- paste(sprintf("'%s'", temas), collapse = ", ")
  glue("EXISTS (SELECT 1 FROM amb_codigos a
                 WHERE a.tema IN ({lst})
                   AND a.tipo = {tbl}.i_material_ou_servico
                   AND a.cod  = {tbl}.i_cod_item_catalogo)")
}

# As 11 trilhas que compõem a CESTA VERDE. amb_match(temas_verde) define o universo
# verde por UNIÃO (cada item conta uma vez no SUM) — ver PONTO DE ATENÇÃO 14.
temas_verde <- c("tecnologias_limpas", "economia_circular", "regeneracao",
                 "energia_renovavel", "conteudo_reciclado", "monitoramento",
                 "mitigacao", "adaptacao", "resiliencia",
                 "bioeconomia", "bioindustria")

# ── 2. Verificações de cobertura ─────────────────────────────────────────────

# Cobertura do código de catálogo por tipo (material x serviço) — PONTO 10
amb_cobertura_catalogo <- dbGetQuery(con, glue("
  SELECT
    i_material_ou_servico,
    i_material_ou_servico_nome,
    COUNT(*)                        AS n_itens,
    COUNT(i_cod_item_catalogo)      AS n_com_codigo,
    ROUND(100.0 * COUNT(i_cod_item_catalogo) / COUNT(*), 2) AS pct_itens_com_codigo,
    SUM(r_valor_total_homologado)   AS valor_total,
    ROUND(100.0 * SUM(CASE WHEN i_cod_item_catalogo IS NOT NULL
                           THEN r_valor_total_homologado ELSE 0 END)
          / SUM(r_valor_total_homologado), 2)               AS pct_valor_com_codigo
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY i_material_ou_servico, i_material_ou_servico_nome
  ORDER BY i_material_ou_servico
"))

cat("\nAmbiental — cobertura de i_cod_item_catalogo por tipo:\n")
print(amb_cobertura_catalogo)

# Quantos códigos curados de cada tema aparecem na base e quanto valor capturam
amb_diag_temas <- dbGetQuery(con, glue("
  SELECT
    a.tema,
    COUNT(DISTINCT a.cod)                                          AS n_codigos_curados,
    COUNT(DISTINCT CASE WHEN b.i_cod_item_catalogo IS NOT NULL
                        THEN a.cod END)                            AS n_codigos_presentes,
    SUM(b.r_valor_total_homologado)                               AS valor_capturado
  FROM amb_codigos a
  LEFT JOIN bdncp b
    ON b.i_material_ou_servico = a.tipo
   AND b.i_cod_item_catalogo  = a.cod
   AND YEAR(b.r_data_resultado) IN ({anos_sql})
   AND b.r_valor_total_homologado > 0
  GROUP BY a.tema
  ORDER BY a.tema
"))

cat("\nAmbiental — códigos curados presentes na base e valor capturado por tema:\n")
print(amb_diag_temas)

# ================================================================================
# A1 — Participação de Tecnologias Limpas nas Compras Públicas
# Fórmula: Σ(valor homologado de itens de tecnologia limpa) / Σ(valor total)
# Numerador: códigos curados da aba "tecnologias limpas". Denominador: total geral.
# ================================================================================

#calculo simples
a1_tecnologias_limpas <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('tecnologias_limpas')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a1_tecnologias_limpas
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a1_tecnologias_limpas_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('tecnologias_limpas')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a1_tecnologias_limpas
  FROM base ORDER BY ano
"))

cat("\nA1 — Participação de Tecnologias Limpas:\n")
print(a1_tecnologias_limpas)

# ================================================================================
# A2 — Participação da Economia Circular nas Compras Públicas
# Numerador: aba "Economia circular". Denominador: total geral.
# ================================================================================

#calculo simples
a2_economia_circular <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('economia_circular')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a2_economia_circular
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a2_economia_circular_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('economia_circular')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a2_economia_circular
  FROM base ORDER BY ano
"))

cat("\nA2 — Participação da Economia Circular:\n")
print(a2_economia_circular)

# ================================================================================
# A3 — Participação de Monitoramento e Gestão Ambiental e Territorial
# Numerador: aba "monitoramento gestao ambiental". Denominador: total geral.
# ================================================================================

#calculo simples
a3_monitoramento <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('monitoramento')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a3_monitoramento
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a3_monitoramento_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('monitoramento')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a3_monitoramento
  FROM base ORDER BY ano
"))

cat("\nA3 — Participação de Monitoramento e Gestão Ambiental e Territorial:\n")
print(a3_monitoramento)

# ================================================================================
# A4 — Participação de Contratações Voltadas à Regeneração Ambiental
# Numerador: aba "regeneração" (lista curta, predominantemente CATSER).
# Denominador: total geral.
# ================================================================================

#calculo simples
a4_regeneracao <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('regeneracao')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a4_regeneracao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a4_regeneracao_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('regeneracao')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a4_regeneracao
  FROM base ORDER BY ano
"))

cat("\nA4 — Participação de Contratações Voltadas à Regeneração Ambiental:\n")
print(a4_regeneracao)

# ================================================================================
# A5 — Participação de Compras Públicas Associadas à Mitigação Climática
# Numerador: aba "mitigação climatica". Denominador: total geral.
# ================================================================================

#calculo simples
a5_mitigacao <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('mitigacao')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a5_mitigacao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a5_mitigacao_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('mitigacao')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a5_mitigacao
  FROM base ORDER BY ano
"))

cat("\nA5 — Participação de Compras Associadas à Mitigação Climática:\n")
print(a5_mitigacao)

# ================================================================================
# A6 — Participação de Compras Públicas Voltadas à Adaptação Climática
# Numerador: aba "adaptação climática". Denominador: total geral.
# ================================================================================

#calculo simples
a6_adaptacao <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('adaptacao')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a6_adaptacao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a6_adaptacao_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('adaptacao')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a6_adaptacao
  FROM base ORDER BY ano
"))

cat("\nA6 — Participação de Compras Voltadas à Adaptação Climática:\n")
print(a6_adaptacao)

# ================================================================================
# ─── CESTA VERDE (denominador de A7/A8/A9) ───────────────────────────────────
# A cesta verde é a UNIÃO das 11 trilhas (temas_verde), contada POR CONJUNTO: cada
# item entra uma única vez no SUM (predicado EXISTS), sem eixo principal. É essa a
# deduplicação adotada — ver PONTO DE ATENÇÃO 14 e metodologia_deduplicacao_cesta_verde.md.
# ================================================================================

verde_total <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match(temas_verde)}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_verde,
      SUM(r_valor_total_homologado)                   AS total_geral
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_verde, total_geral,
         valor_verde / total_geral AS pct_verde_no_geral
  FROM base ORDER BY ano
"))

cat("\nCesta verde — valor e participação no total geral (por ano):\n")
print(verde_total)

# ================================================================================
# A7 — Participação da Mitigação, Adaptação e Resiliência Climática nas Compras Verdes
# Numerador: união das abas mitigação + adaptação + resiliência (cada item 1x).
# Denominador: total das compras verdes (cesta). Set membership — PONTO 14.
# ================================================================================

#calculo simples
a7_clima_verde <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match(c('mitigacao','adaptacao','resiliencia'))}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(CASE WHEN {amb_match(temas_verde)}
        THEN r_valor_total_homologado ELSE 0.0 END) * 100 AS a7_clima_verde
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a7_clima_verde_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match(c('mitigacao','adaptacao','resiliencia'))}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_clima,
      SUM(CASE WHEN {amb_match(temas_verde)}
          THEN r_valor_total_homologado ELSE 0.0 END) AS total_verde
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_clima, total_verde, valor_clima / total_verde * 100 AS a7_clima_verde
  FROM base ORDER BY ano
"))

cat("\nA7 — Mitigação, Adaptação e Resiliência Climática nas Compras Verdes:\n")
print(a7_clima_verde)

# ================================================================================
# A8 — Participação das Compras de Energia Renovável nas Compras Verdes
# Numerador: aba energia renovável. Denominador: total das compras verdes (cesta).
# ================================================================================

#calculo simples
a8_energia_renovavel <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('energia_renovavel')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(CASE WHEN {amb_match(temas_verde)}
        THEN r_valor_total_homologado ELSE 0.0 END) * 100 AS a8_energia_renovavel
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a8_energia_renovavel_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('energia_renovavel')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_energia,
      SUM(CASE WHEN {amb_match(temas_verde)}
          THEN r_valor_total_homologado ELSE 0.0 END) AS total_verde
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_energia, total_verde, valor_energia / total_verde * 100 AS a8_energia_renovavel
  FROM base ORDER BY ano
"))

cat("\nA8 — Participação das Compras de Energia Renovável nas Compras Verdes:\n")
print(a8_energia_renovavel)

# ================================================================================
# A9 — HHI — Concentração Regional das Compras Verdes
# Fórmula (literal da ficha aprovada): Σ[(valor_região / valor_verde_total)²]
# sobre as 5 macrorregiões + "Sem UF" como 6ª categoria (ver nota de E5 acima —
# mesma decisão, aplicada aqui dentro do universo da cesta verde). Universo:
# cesta verde (amb_match(temas_verde)); essa restrição NÃO muda — só deixou
# de excluir f_ufSigla nulo do numerador/denominador dentro desse universo.
# ================================================================================

#calculo simples
a9_hhi_verde <- dbGetQuery(con, glue("
  WITH por_regiao AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      CASE
        WHEN f_ufSigla IN ('AC','AM','AP','PA','RO','RR','TO')           THEN 'Norte'
        WHEN f_ufSigla IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
        WHEN f_ufSigla IN ('DF','GO','MT','MS')                         THEN 'Centro-Oeste'
        WHEN f_ufSigla IN ('ES','MG','RJ','SP')                         THEN 'Sudeste'
        WHEN f_ufSigla IN ('PR','RS','SC')                              THEN 'Sul'
        ELSE 'Sem UF'
      END                              AS regiao,
      SUM(r_valor_total_homologado)    AS val_regiao
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
      AND {amb_match(temas_verde)}
    GROUP BY ano, regiao
  ),
  total_ano AS (
    SELECT ano, SUM(val_regiao) AS total FROM por_regiao GROUP BY ano
  )
  SELECT p.ano,
    SUM(POWER(p.val_regiao / t.total, 2)) AS a9_hhi_verde
  FROM por_regiao p
  JOIN total_ano t ON p.ano = t.ano
  GROUP BY p.ano ORDER BY p.ano
"))

#calculo com colunas
a9_hhi_verde_2 <- dbGetQuery(con, glue("
  WITH por_regiao AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      CASE
        WHEN f_ufSigla IN ('AC','AM','AP','PA','RO','RR','TO')           THEN 'Norte'
        WHEN f_ufSigla IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
        WHEN f_ufSigla IN ('DF','GO','MT','MS')                         THEN 'Centro-Oeste'
        WHEN f_ufSigla IN ('ES','MG','RJ','SP')                         THEN 'Sudeste'
        WHEN f_ufSigla IN ('PR','RS','SC')                              THEN 'Sul'
        ELSE 'Sem UF'
      END                              AS regiao,
      SUM(r_valor_total_homologado)    AS val_regiao
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
      AND {amb_match(temas_verde)}
    GROUP BY ano, regiao
  ),
  total_ano AS (
    SELECT ano,
      SUM(val_regiao)            AS total,
      COUNT(DISTINCT regiao)     AS n_regioes_cobertas,
      SUM(CASE WHEN regiao = 'Sem UF' THEN val_regiao ELSE 0 END) AS valor_sem_uf
    FROM por_regiao GROUP BY ano
  )
  SELECT p.ano, t.total, t.n_regioes_cobertas, t.valor_sem_uf,
    ROUND(100.0 * t.valor_sem_uf / t.total, 2) AS pct_valor_sem_uf,
    SUM(POWER(p.val_regiao / t.total, 2)) AS a9_hhi_verde,
    SUM(CASE WHEN p.regiao = 'Sem UF'
             THEN POWER(p.val_regiao / t.total, 2) ELSE 0 END) AS contribuicao_sem_uf
  FROM por_regiao p
  JOIN total_ano t ON p.ano = t.ano
  GROUP BY p.ano, t.total, t.n_regioes_cobertas, t.valor_sem_uf
  ORDER BY p.ano
"))

cat("\nA9 — HHI Concentração Regional das Compras Verdes:\n")
print(a9_hhi_verde)

# ================================================================================
# A10 — Participação das Compras com Conteúdo Reciclado
# Numerador: aba conteúdo reciclado. Denominador: total do eixo ECONOMIA CIRCULAR
# (e não o total geral) — conforme a fórmula aprovada.
# ================================================================================

#calculo simples
a10_conteudo_reciclado <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('conteudo_reciclado')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(CASE WHEN {amb_match('economia_circular')}
        THEN r_valor_total_homologado ELSE 0.0 END) * 100 AS a10_conteudo_reciclado
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a10_conteudo_reciclado_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('conteudo_reciclado')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_reciclado,
      SUM(CASE WHEN {amb_match('economia_circular')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS total_econ_circular
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_reciclado, total_econ_circular,
         valor_reciclado / total_econ_circular * 100 AS a10_conteudo_reciclado
  FROM base ORDER BY ano
"))

cat("\nA10 — Participação das Compras com Conteúdo Reciclado:\n")
print(a10_conteudo_reciclado)

# ================================================================================
# A11 — Participação das Compras em Produtos da Bioeconomia
# Numerador: aba bioeconomia. Denominador: total geral homologado.
# ================================================================================

#calculo simples
a11_bioeconomia <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('bioeconomia')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a11_bioeconomia
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a11_bioeconomia_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('bioeconomia')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a11_bioeconomia
  FROM base ORDER BY ano
"))

cat("\nA11 — Participação das Compras em Produtos da Bioeconomia:\n")
print(a11_bioeconomia)

# ================================================================================
# A12 — Participação das Compras em Produtos da Bioindústria
# Numerador: aba bioindústria. Denominador: total geral homologado.
# ================================================================================

#calculo simples
a12_bioindustria <- dbGetQuery(con, glue("
  SELECT
    YEAR(r_data_resultado) AS ano,
    SUM(CASE WHEN {amb_match('bioindustria')}
        THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS a12_bioindustria
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
  GROUP BY ano ORDER BY ano
"))

#calculo com colunas
a12_bioindustria_2 <- dbGetQuery(con, glue("
  WITH base AS (
    SELECT
      YEAR(r_data_resultado) AS ano,
      SUM(CASE WHEN {amb_match('bioindustria')}
          THEN r_valor_total_homologado ELSE 0.0 END) AS valor_tema,
      SUM(r_valor_total_homologado)                   AS total
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
    GROUP BY ano
  )
  SELECT ano, valor_tema, total, valor_tema / total * 100 AS a12_bioindustria
  FROM base ORDER BY ano
"))

cat("\nA12 — Participação das Compras em Produtos da Bioindústria:\n")
print(a12_bioindustria)

# ================================================================================
# EXPORTAÇÃO PARA EXCEL
# Estrutura: aba "Resumo_Simples" com escalares + uma aba por indicador com colunas
# ================================================================================

dir_create(here("tasks", "indicadores-encp", "outputs"))

padronizar <- function(df, cod, nome) {
  data.frame(
    cod       = cod,
    indicador = nome,
    ano       = df$ano,
    valor     = df[[names(df)[ncol(df)]]],
    stringsAsFactors = FALSE
  )
}

# Função auxiliar para indicadores sem razão (ex.: G1 dias, A9/A15/A16 HHI)
padronizar_raw <- function(df, cod, nome, col_valor) {
  data.frame(
    cod       = cod,
    indicador = nome,
    ano       = df$ano,
    valor     = df[[col_valor]],
    stringsAsFactors = FALSE
  )
}

resumo_simples <- rbind(
  # ── Eixo Econômico ──────────────────────────────────────────────────────────
  padronizar(e3_norte_nordeste,     "E3",  "Participação Norte e Nordeste"),
  padronizar(e4_sudeste,            "E4",  "Grau de Concentração do Sudeste"),
  padronizar(e5_hhi_regional,       "E5",  "HHI Regional"),
  # E6 não entra no resumo: o campo de porte do PNCP não distingue MEI de ME e o
  # cálculo por essa via retorna zero. O E6 canônico é a proxy por natureza
  # jurídica (Empresário Individual, 2135), calculada em
  # 08_indicadores_aprovados_incluidos_cesta.R e documentada na metodologia.
  # A aba de diagnóstico E6_MEI_limitacao permanece, por registrar a limitação.
  padronizar(e7_me,                 "E7",  "Participação de MEs"),
  padronizar(e8_epp,                "E8",  "Participação de EPPs"),
  padronizar(e9_mpe_nao_exclusivas, "E9",  "MPEs em Contratações Não-Exclusivas"),
  padronizar(e11_margem_preferencia,"E11", "Compras com Margem de Preferência"),
  # ── Eixo Social ─────────────────────────────────────────────────────────────
  padronizar(e_s1_oscs,            "S1",  "Participação de OSCs"),
  padronizar(e_s2_cooperativas,    "S2",  "Participação de Cooperativas"),
  # ── Eixo Gestão ─────────────────────────────────────────────────────────────
  padronizar_raw(g1_tempo_medio,       "G1", "Tempo Médio de Conclusão (dias)",         "g1_tempo_medio_dias"),
  padronizar_raw(g3_taxa_desertas,     "G3", "Taxa de Licitações Desertas",             "g3_taxa_desertas"),
  padronizar_raw(g4_taxa_fracassadas,  "G4", "Taxa de Licitações Fracassadas",          "g4_taxa_fracassadas"),
  padronizar_raw(g5_adocao_margem,     "G5", "Adoção da Margem de Preferência",        "g5_adocao_margem_preferencia"),
  padronizar_raw(g6_indice_sucesso,    "G6", "Índice de Sucesso das Licitações",        "g6_indice_sucesso"),
  # ── Eixo Ambiental ──────────────────────────────────────────────────────────
  padronizar(a1_tecnologias_limpas,  "A1",  "Participação de Tecnologias Limpas"),
  padronizar(a2_economia_circular,   "A2",  "Participação da Economia Circular"),
  padronizar(a3_monitoramento,       "A3",  "Monitoramento e Gestão Ambiental e Territorial"),
  padronizar(a4_regeneracao,         "A4",  "Contratações Voltadas à Regeneração Ambiental"),
  padronizar(a5_mitigacao,           "A5",  "Compras Associadas à Mitigação Climática"),
  padronizar(a6_adaptacao,           "A6",  "Compras Voltadas à Adaptação Climática"),
  padronizar(a7_clima_verde,         "A7",  "Mitigação, Adaptação e Resiliência nas Compras Verdes"),
  padronizar(a8_energia_renovavel,   "A8",  "Energia Renovável nas Compras Verdes"),
  padronizar_raw(a9_hhi_verde,       "A9",  "HHI Regional das Compras Verdes",        "a9_hhi_verde"),
  padronizar(a10_conteudo_reciclado, "A10", "Conteúdo Reciclado (sobre eixo Economia Circular)"),
  padronizar(a11_bioeconomia,        "A11", "Participação de Produtos da Bioeconomia"),
  padronizar(a12_bioindustria,       "A12", "Participação de Produtos da Bioindústria")
)

# Unidade de cada indicador, para deixar EXPLÍCITA a escala do 'valor'.
# Todos os indicadores de razão multiplicam por 100 no próprio SQL e saem em
# PERCENTUAL (0–100). As duas exceções têm escala própria por definição:
#   • E5 e A9 são índices HHI, que vivem entre 0 e 1 — levá-los a 0–100
#     destruiria a interpretação (0,037 é dispersão perfeita entre 27 UFs);
#   • G1 é tempo médio, medido em dias.
resumo_simples$unidade <- ifelse(
  resumo_simples$cod %in% c("E5","A9"), "índice HHI (0–1)",
  ifelse(resumo_simples$cod == "G1", "dias", "% (×100)"))

xlsx_path <- here("tasks", "indicadores-encp", "outputs", "indicadores_aprovados_bdncp.xlsx")

write_xlsx(
  list(
    # resumo geral
    "Resumo_Simples"          = resumo_simples,
    # Eixo Econômico
    "E3_norte_nordeste"       = e3_norte_nordeste_2,
    "E4_sudeste"              = e4_sudeste_2,
    "E5_HHI_regional"         = e5_hhi_regional_2,
    "E6_MEI_limitacao"        = e6_mei_2,
    "E7_ME"                   = e7_me_2,
    "E8_EPP"                  = e8_epp_2,
    "E9_MPE_nao_exclusivas"   = e9_mpe_nao_exclusivas_2,
    "E11_margem_preferencia"  = e11_margem_preferencia_2,
    # Eixo Social
    "S1_OSCs"                 = e_s1_oscs_2,
    "S2_cooperativas"         = e_s2_cooperativas_2,
    # Eixo Gestão
    "G1_tempo_medio"          = g1_tempo_medio_2,
    "G3_desertas"             = g3_taxa_desertas_2,
    "G4_fracassadas"          = g4_taxa_fracassadas_2,
    "G5_margem_preferencia"   = g5_adocao_margem_2,
    "G6_sucesso"              = g6_indice_sucesso_2,
    # Eixo Ambiental
    "A1_tecnologias_limpas"   = a1_tecnologias_limpas_2,
    "A2_economia_circular"    = a2_economia_circular_2,
    "A3_monitoramento"        = a3_monitoramento_2,
    "A4_regeneracao"          = a4_regeneracao_2,
    "A5_mitigacao"            = a5_mitigacao_2,
    "A6_adaptacao"            = a6_adaptacao_2,
    "A7_clima_verde"          = a7_clima_verde_2,
    "A8_energia_renovavel"    = a8_energia_renovavel_2,
    "A9_HHI_verde"            = a9_hhi_verde_2,
    "A10_conteudo_reciclado"  = a10_conteudo_reciclado_2,
    "A11_bioeconomia"         = a11_bioeconomia_2,
    "A12_bioindustria"        = a12_bioindustria_2,
    "Verde_resumo"            = verde_total
  ),
  path = xlsx_path
)

cat(glue("\n[ok] Excel exportado: {xlsx_path}\n"))

# ================================================================================
# EXPLORAÇÃO AMBIENTAL (conferência — não é indicador)
# Consultas auxiliares sobre a CESTA VERDE (as 11 trilhas), na mesma view bdncp
# (OutMGI = 0) e usando a tabela amb_codigos (par tipo + código):
#   1) valor homologado por trilha (eixo) e ano;
#   2) itens detalhados que casaram com a lista curada;
#   3) cobertura — códigos curados x encontrados por trilha;
#   4) TRANSPARÊNCIA DA DEDUPLICAÇÃO — sobreposição entre trilhas (PONTO 14):
#      valor por trilha (set) vs cesta (união) e sobreposição par a par.
# Colunas-chave: valor = r_valor_total_homologado; código de catálogo CATMAT/CATSER
# = i_cod_item_catalogo (é o usado na classificação); i_cod_item_compra é apenas o
# ID do item dentro da contratação (NÃO é o código de catálogo).
# ================================================================================

# A exploração cobre a CESTA VERDE completa (as 11 trilhas). Lista SQL reutilizável:
temas_verde_sql <- paste(sprintf("'%s'", temas_verde), collapse = ", ")

# ── Consulta 1: valor homologado por tema (eixo) e por ano ───────────────────
# Junta o BDNCP à lista curada pelo par (tipo, código). Um item que casa com mais
# de um tema é contado em cada tema (visão por eixo, não soma única).
amb_valor_por_tema <- dbGetQuery(con, glue("
  SELECT
    a.tema,
    YEAR(b.r_data_resultado)        AS ano,
    COUNT(*)                        AS n_itens,
    SUM(b.r_valor_total_homologado) AS valor_homologado
  FROM bdncp b
  JOIN amb_codigos a
    ON a.tipo = b.i_material_ou_servico
   AND a.cod  = b.i_cod_item_catalogo
  WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
    AND a.tema IN ({temas_verde_sql})
  GROUP BY a.tema, ano
  ORDER BY a.tema, ano
"))

cat("\nExploração — valor homologado por tema (eixo) e ano:\n")
print(amb_valor_por_tema)

# ── Consulta 2: itens "verdes" detalhados (descrição, código, valor, ano) ─────
# Um registro por item da view bdncp que casa com algum dos temas A1–A6. A coluna
# 'temas' lista quais eixos o item compõe (um mesmo item pode cair em mais de um).
amb_itens_detalhe <- dbGetQuery(con, glue("
  SELECT
    YEAR(bdncp.r_data_resultado)    AS ano,
    bdncp.i_cod_item_compra,
    bdncp.i_cod_item_catalogo,
    bdncp.i_material_ou_servico,
    bdncp.i_material_ou_servico_nome,
    bdncp.i_descricao,
    bdncp.r_valor_total_homologado,
    (SELECT string_agg(DISTINCT a.tema, ', ' ORDER BY a.tema)
       FROM amb_codigos a
      WHERE a.tipo = bdncp.i_material_ou_servico
        AND a.cod  = bdncp.i_cod_item_catalogo
        AND a.tema IN ({temas_verde_sql})) AS temas
  FROM bdncp
  WHERE YEAR(bdncp.r_data_resultado) IN ({anos_sql})
    AND bdncp.r_valor_total_homologado > 0
    AND {amb_match(temas_verde)}
  ORDER BY ano, temas, bdncp.r_valor_total_homologado DESC
"))

cat(glue("\nExploração — itens verdes detalhados: {nrow(amb_itens_detalhe)} linhas\n"))

# ── Consulta 3: cobertura — códigos curados x encontrados, por tema ───────────
# Para cada código curado (par tipo+código), marca se houve ao menos 1 item na
# view analítica (OutMGI=0, 2023-2025, valor>0). "Ausente" = código curado sem
# nenhuma compra correspondente no recorte (não é erro — apenas não foi comprado).
amb_cobertura_codigos <- dbGetQuery(con, glue("
  WITH cob AS (
    SELECT
      a.tema, a.tipo, a.cod,
      MAX(CASE WHEN b.i_cod_item_catalogo IS NOT NULL THEN 1 ELSE 0 END) AS encontrado
    FROM amb_codigos a
    LEFT JOIN bdncp b
      ON b.i_material_ou_servico = a.tipo
     AND b.i_cod_item_catalogo  = a.cod
     AND YEAR(b.r_data_resultado) IN ({anos_sql})
     AND b.r_valor_total_homologado > 0
    WHERE a.tema IN ({temas_verde_sql})
    GROUP BY a.tema, a.tipo, a.cod
  )
  SELECT
    tema,
    COUNT(*)                                  AS codigos_curados,
    SUM(encontrado)                           AS codigos_encontrados,
    COUNT(*) - SUM(encontrado)                AS codigos_ausentes,
    ROUND(100.0 * SUM(encontrado) / COUNT(*), 1) AS pct_encontrados
  FROM cob
  GROUP BY tema
  ORDER BY tema
"))

cat("\nExploração — cobertura de códigos curados (encontrados x ausentes) por tema:\n")
print(amb_cobertura_codigos)

# ── Consulta 4: TRANSPARÊNCIA DA DEDUPLICAÇÃO (PONTO DE ATENÇÃO 14) ───────────
# A cesta verde é a UNIÃO das 11 trilhas (cada item 1x). Aqui torno explícita a
# dupla contagem que existiria se somássemos as trilhas: comparo a soma dos
# conjuntos por trilha (que infla por sobreposição) com o total da cesta (união),
# e detalho a sobreposição par a par entre trilhas.

# 4a) valor por trilha em SET membership (somar todas as linhas = soma dos sets)
verde_por_trilha <- dbGetQuery(con, glue("
  SELECT a.tema,
         COUNT(*)                        AS n_itens_set,
         SUM(b.r_valor_total_homologado) AS valor_set
  FROM bdncp b
  JOIN amb_codigos a
    ON a.tipo = b.i_material_ou_servico
   AND a.cod  = b.i_cod_item_catalogo
  WHERE YEAR(b.r_data_resultado) IN ({anos_sql})
    AND b.r_valor_total_homologado > 0
    AND a.tema IN ({temas_verde_sql})
  GROUP BY a.tema
  ORDER BY valor_set DESC
"))

# Total da cesta (união, cada item 1x) — referência para medir a inflação
verde_cesta_total <- dbGetQuery(con, glue("
  SELECT COUNT(*)                        AS n_itens_cesta,
         SUM(r_valor_total_homologado)   AS valor_cesta
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN ({anos_sql})
    AND r_valor_total_homologado > 0
    AND {amb_match(temas_verde)}
"))

# Resumo: soma dos sets vs cesta (união) e % de inflação por sobreposição
sobreposicao_resumo <- data.frame(
  metrica = c("soma_dos_sets (com dupla contagem)",
              "cesta_uniao (cada item 1x)",
              "inflacao_pct (soma_sets / cesta - 1)"),
  valor   = c(sum(verde_por_trilha$valor_set),
              verde_cesta_total$valor_cesta,
              100 * (sum(verde_por_trilha$valor_set) / verde_cesta_total$valor_cesta - 1)),
  stringsAsFactors = FALSE
)

cat("\nExploração — deduplicação: soma dos sets vs cesta (união):\n")
print(sobreposicao_resumo)

# 4b) sobreposição PAR A PAR entre trilhas (itens que caem em duas trilhas)
sobreposicao_pares <- dbGetQuery(con, glue("
  SELECT a.tema AS tema_a, b2.tema AS tema_b,
         COUNT(*)                        AS n_itens,
         SUM(x.r_valor_total_homologado) AS valor
  FROM bdncp x
  JOIN amb_codigos a
    ON a.tipo = x.i_material_ou_servico AND a.cod = x.i_cod_item_catalogo
  JOIN amb_codigos b2
    ON b2.tipo = x.i_material_ou_servico AND b2.cod = x.i_cod_item_catalogo
   AND a.tema < b2.tema
  WHERE YEAR(x.r_data_resultado) IN ({anos_sql})
    AND x.r_valor_total_homologado > 0
    AND a.tema  IN ({temas_verde_sql})
    AND b2.tema IN ({temas_verde_sql})
  GROUP BY a.tema, b2.tema
  ORDER BY valor DESC
"))

cat(glue("\nExploração — sobreposição par a par entre trilhas: {nrow(sobreposicao_pares)} pares\n"))
print(utils::head(sobreposicao_pares, 10))

# ── Exportação da exploração (arquivo próprio, separado dos indicadores) ──────
xlsx_amb_path <- here("tasks", "indicadores-encp", "outputs", "diagnosticos", "exploracao_ambiental_itens.xlsx")

write_xlsx(
  list(
    "valor_por_tema"      = amb_valor_por_tema,
    "cobertura_codigos"   = amb_cobertura_codigos,
    "verde_resumo"        = verde_total,
    "sobreposicao_trilhas"= verde_por_trilha,
    "sobreposicao_resumo" = sobreposicao_resumo,
    "sobreposicao_pares"  = sobreposicao_pares,
    "itens_detalhe"       = amb_itens_detalhe
  ),
  path = xlsx_amb_path
)

cat(glue("\n[ok] Excel da exploração ambiental exportado: {xlsx_amb_path}\n"))
