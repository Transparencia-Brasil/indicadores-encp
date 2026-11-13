# ================================================================================
# 11_indicadores_editais_TB.R
# Indicadores de editais propostos pela Transparência Brasil para o eixo ambiental
# do Decreto 12.771/2025, Art. 5º, III, alínea a, calculados por PROXY no BDNCP
# (material de apoio ao eixo_ambiental_ENCP.html, bloco "Indicadores da TB")
#
# Entrada : dados/bdncp_executivo_federal.parquet (OutMGI = 0)
#           tasks/indicadores-encp/inputs/codigos para calculo indicadores ambientais.xlsx
# Saída   : tasks/novos-indicadores/outputs/indicadores_editais_TB.xlsx
#
# ── Indicadores ──────────────────────────────────────────────────────────────
#   TB-1  Percentual de editais com critérios de regeneração do meio ambiente
#   TB-2  Percentual de editais com critérios de economia circular
#   TB-3  Percentual de editais com critérios de inovação em tecnologias limpas
#
# ── Método (planilha de viabilidade da TB, abas Proxies (BDNCP) e Decisões) ───
#   Unidade     : contratação (i_id_compra), marcada quando tem ao menos um item
#                 ou menção do tema (sinalizadores agregados com BOOL_OR; decisão 5).
#   Denominador : total de contratações homologadas no ano, incluindo dispensas
#                 e inexigibilidades (decisão 6).
#   TB-1        : código da lista de regeneração (a do A4) OU termo de regeneração
#                 na descrição do item OU no objeto da compra (decisões 3 e 8).
#   TB-2        : código da lista de economia circular (a do A2) OU logística
#                 reversa, reciclado, remanufaturado ou refil no objeto (decisão 8).
#   TB-3        : código da lista de tecnologias limpas (a do A1), sem busca em
#                 texto (decisão 4).
#
#   NÃO SÃO INDICADORES OFICIAIS DO MGI. São proxies: medem contratações que
#   compram itens do tema ou o citam no objeto, e não o critério escrito no
#   edital, que não está no BDNCP (decisão 2). Rótulo de entrega: "critério
#   proposto pela TB, pendente de validação" (decisão 1).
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

options(scipen = 999)

# ================================================================================
# PARÂMETROS E CONFIGURAÇÕES
# ================================================================================

dir_saida <- here("tasks", "novos-indicadores", "outputs")
dir_create(dir_saida)

pqt_trat_path <- here("dados", "bdncp_executivo_federal.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06c_base_executivo_federal.R primeiro."))
}

# Planilha curada compartilhada com os scripts 08 (tasks/indicadores-encp/inputs/)
caminho_codigos_amb <- here("tasks", "indicadores-encp", "inputs",
                            "codigos para calculo indicadores ambientais.xlsx")
if (!file_exists(caminho_codigos_amb)) {
  stop(glue("Planilha não encontrada: {caminho_codigos_amb}"))
}

ANOS     <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

arq_saida <- path(dir_saida, "indicadores_editais_TB.xlsx")

# Recorte da análise de sensibilidade (decisão 6): pregão (6, 7) e concorrência
# (4, 5), os mesmos ids de 08_indicadores_aprovados_propostos_final.R.
MODAL_LICITACAO <- "modalidade_id IN (4, 5, 6, 7)"

# ================================================================================
# DICIONÁRIOS DE TERMOS
# Expressões regulares (RE2) aplicadas a texto minúsculo e sem acento.
###########################################################################################################
#PONTO DE ATENÇÃO 01: REGENERAÇÃO REAPROVEITA O DICIONÁRIO DO SCRIPT 10
# É a lista de termos do indicador de regeneração da CEPAL (restauração ecológica,
# recuperação de áreas degradadas, reflorestamento, recomposição de vegetação
# nativa), já calibrada na base em 10_exploracao_novos_indicadores.R, com as
# exclusões de falsos positivos encontradas lá (madeira de reflorestamento,
# cursos, congressos). Não passou por curadoria temática nem por alinhamento
# conceitual com o MDIC.
###########################################################################################################
#PONTO DE ATENÇÃO 02: ECONOMIA CIRCULAR USA SÓ OS QUATRO TERMOS DA DECISÃO 8, E SÓ NO OBJETO
# Logística reversa, reciclado, remanufaturado e refil, buscados em
# c_objeto_compra. Não se busca na descrição do item: lá "refil" casa insulina e
# cartuchos de toda ordem (registrado no script 10). As exclusões retiram a
# negação ("não serão aceitos produtos remanufaturados, reciclados"), que é
# exigência CONTRA o produto circular; os cursos de reciclagem profissional; a
# "logística reversa" postal (Correios, frete de retorno); e dois homônimos de
# refil (REFIS, o programa de renegociação de débitos, e refil de simulacro de
# munição). Em regeneração, a exclusão de "pró-reitoria de administração" retira
# a sigla PRAD das universidades, que não é plano de recuperação de áreas
# degradadas.
###########################################################################################################
#PONTO DE ATENÇÃO 07: "REFIL" RESPONDE POR QUASE TODA A CAMADA DE TEXTO DE TB-2 E É SINAL FRACO
# Na revisão das amostras, mais de 90% das contratações marcadas só pelo objeto
# casaram por "refil", quase sempre refil de filtro de purificador de água, de
# tinta de impressora ou de marcador de quadro branco. É reposição de consumível,
# não exigência de circularidade. Os outros três termos são raros (cerca de dez
# contratações por ano), mas trazem o que o indicador procura ("com critérios
# recicláveis e de logística reversa", "logística reversa das embalagens vazias").
# O termo fica no indicador porque está na decisão 8; a aba Sensibilidade traz
# TB-2 sem ele, e a aba Termos, a contagem por termo.
###########################################################################################################
#PONTO DE ATENÇÃO 03: TECNOLOGIAS LIMPAS NÃO TEM BUSCA EM TEXTO
# Pela decisão 4, TB-3 usa só a lista de códigos do A1. Usinas solares contratadas
# como obra ou serviço de engenharia ficam de fora.
###########################################################################################################
# ================================================================================

dic <- list(
  regeneracao = list(
    termos = c(
      areas_degradadas   = "areas? degradad",
      sigla_prad         = "\\bprad\\b",
      reflorestamento    = "reflorestamento",
      restauracao        = "restauracao (ecologica|florestal|de ecossistemas?|da vegetacao)",
      mudas_nativas      = "mudas? (de )?(especies |arvores )?nativ|revegeta",
      recomposicao       = "recomposicao (florestal|da vegetacao|vegetal)",
      recuperacao        = "recuperacao (ambiental|de nascentes?|de matas? ciliar(es)?)",
      agrofloresta       = "enriquecimento florestal|sistemas? agroflorest|sementes? (florestal|florestais|nativas?)",
      hidrossemeadura    = "hidrossemeadura|plantio compensatorio"),
    exclui = paste(
      "madeira[^,;]{0,40}reflorestamento|reflorestamento[^,;]{0,10}(pinus|eucalipto)",
      "curso|planilhas? de custos|congresso|simposio|seminario|estande|patrocinio|inscricao",
      "pro-?reitoria de ?administracao",
      sep = "|")
  ),
  economia_circular = list(
    termos = c(
      logistica_reversa = "logistica reversa",
      reciclado         = "\\breciclad[oa]s?\\b",
      remanufaturado    = "remanufaturad",
      refil             = "\\brefil\\b|\\brefis\\b"),
    exclui = paste(
      "\\bnao\\b[^.;]{0,80}(reciclad|remanufaturad)",
      "curso|treinamento|capacitacao|aperfeicoamento|brigad|bombeiro|formacao",
      "correios|postag|postal|malote|sedex|correspondencia|frete",
      "renegociacao|debitos|simulacro",
      sep = "|")
  )
)
for (tm in names(dic)) dic[[tm]]$inclui <- paste(dic[[tm]]$termos, collapse = "|")

# Variante de TB-2 sem o termo "refil", para a análise de sensibilidade (PONTO 07)
dic_ec_sem_refil <- dic$economia_circular
dic_ec_sem_refil$inclui <- paste(
  dic$economia_circular$termos[names(dic$economia_circular$termos) != "refil"],
  collapse = "|")

# ================================================================================
# CONEXÃO E VIEW
# ================================================================================

cat("\n==== Conexão ao bdncp_executivo_federal ====\n")

con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
  WHERE OutMGI = 0
"))

# ================================================================================
# LISTA CURADA (mesma leitura de 08_indicadores_aprovados.R e do script 10)
# ================================================================================

norm_txt <- function(x) gsub("[^a-z0-9]", "",
                       iconv(tolower(x), to = "ASCII//TRANSLIT", sub = ""))

tema_de_aba <- function(sheet) {
  n <- norm_txt(sheet)
  if      (grepl("tecnologiaslimpas", n)) "tecnologias_limpas"
  else if (grepl("economiacircular",  n)) "economia_circular"
  else if (grepl("regenera",          n)) "regeneracao"
  else NA_character_
}

ler_aba_codigos <- function(sheet, tema) {
  d <- read.xlsx(caminho_codigos_amb, sheet = sheet)
  col_cod  <- which(grepl("digo\\.do\\.Item$", names(d)))[1]
  col_base <- which(names(d) %in% c("Base", "Origem"))[1]
  if (is.na(col_cod) || is.na(col_base)) return(NULL)
  cod  <- suppressWarnings(as.numeric(d[[col_cod]]))
  base <- toupper(as.character(d[[col_base]]))
  tipo <- ifelse(grepl("CATSER", base), "S",
          ifelse(grepl("CATMAT", base), "M", NA_character_))
  ok <- !is.na(cod) & !is.na(tipo)
  if (!any(ok)) return(NULL)
  unique(data.frame(tema = tema, tipo = tipo[ok], cod = cod[ok],
                    stringsAsFactors = FALSE))
}

lista_codigos <- lapply(getSheetNames(caminho_codigos_amb), function(sh) {
  tema <- tema_de_aba(sh)
  if (is.na(tema)) return(NULL)
  ler_aba_codigos(sh, tema)
})
amb_codigos_df <- unique(do.call(rbind, lista_codigos))
dbWriteTable(con, "amb_codigos", amb_codigos_df, overwrite = TRUE)

cat("\nCódigos curados por tema:\n")
print(table(amb_codigos_df$tema, amb_codigos_df$tipo))

amb_match <- function(tema) {
  glue("EXISTS (SELECT 1 FROM amb_codigos a
                 WHERE a.tema = '{tema}'
                   AND a.tipo = i.i_material_ou_servico
                   AND a.cod  = i.i_cod_item_catalogo)")
}

re_sql <- function(campo, d) {
  glue("(regexp_matches({campo}, '{d$inclui}') AND NOT regexp_matches({campo}, '{d$exclui}'))")
}

# ================================================================================
# ITENS COM OS SINALIZADORES
# cod_*  : código de catálogo na lista curada (o mesmo critério de A1/A2/A4);
# desc_* : termo na descrição do item (só regeneração);
# obj_*  : termo no objeto da contratação (regeneração e economia circular).
# ================================================================================

###########################################################################################################
#PONTO DE ATENÇÃO 04: O OBJETO VALE PARA A CONTRATAÇÃO INTEIRA
# No script 10 o objeto só classificava itens de serviço, porque lá a unidade é o
# item e o valor. Aqui a unidade é a contratação: se o objeto cita o tema, a
# contratação é marcada, qualquer que seja o tipo dos seus itens.
###########################################################################################################

dbExecute(con, glue("
  CREATE TEMP TABLE itens AS
  SELECT i.*,
         {amb_match('regeneracao')}        AS cod_reg,
         {amb_match('economia_circular')}  AS cod_ec,
         {amb_match('tecnologias_limpas')} AS cod_tl,
         {re_sql('desc_norm', dic$regeneracao)}       AS desc_reg,
         {re_sql('obj_norm',  dic$regeneracao)}       AS obj_reg,
         {re_sql('obj_norm',  dic$economia_circular)} AS obj_ec,
         {re_sql('obj_norm',  dic_ec_sem_refil)}      AS obj_ec_sr
  FROM (
    SELECT
      YEAR(r_data_resultado)          AS ano,
      i_id_compra_item, i_id_compra,
      i_material_ou_servico, i_cod_item_catalogo,
      i_descricao, c_objeto_compra,
      c_modalidade_id, c_modalidade_nome, c_orgao_entidade_razao_social,
      r_valor_total_homologado        AS valor,
      lower(strip_accents(COALESCE(i_descricao, '')))     AS desc_norm,
      lower(strip_accents(COALESCE(c_objeto_compra, ''))) AS obj_norm
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
  ) i
"))

# ================================================================================
# CONTRATAÇÕES (unidade de análise)
###########################################################################################################
#PONTO DE ATENÇÃO 05: CONTRATAÇÃO COM ITENS HOMOLOGADOS EM ANOS DIFERENTES CONTA EM CADA ANO
# O ano é o de r_data_resultado do item, como nos indicadores oficiais. Uma
# contratação cujos itens foram homologados em dois anos aparece no numerador e
# no denominador dos dois, sempre só com os itens daquele ano.
###########################################################################################################
# ================================================================================

dbExecute(con, "
  CREATE TEMP TABLE contr AS
  SELECT
    ano, i_id_compra,
    ANY_VALUE(c_modalidade_id)               AS modalidade_id,
    ANY_VALUE(c_modalidade_nome)             AS modalidade,
    ANY_VALUE(c_orgao_entidade_razao_social) AS orgao,
    ANY_VALUE(c_objeto_compra)               AS objeto,
    COUNT(*)                                 AS n_itens,
    SUM(valor)                               AS valor,
    BOOL_OR(cod_reg)  AS cod_reg,
    BOOL_OR(desc_reg) AS desc_reg,
    BOOL_OR(obj_reg)  AS obj_reg,
    BOOL_OR(cod_ec)   AS cod_ec,
    BOOL_OR(obj_ec)   AS obj_ec,
    BOOL_OR(obj_ec_sr) AS obj_ec_sr,
    BOOL_OR(cod_tl)   AS cod_tl,
    MAX(CASE WHEN desc_reg THEN substr(i_descricao, 1, 200) END) AS exemplo_item_reg
  FROM itens
  GROUP BY ano, i_id_compra
")

# Regra de cada indicador e suas camadas cumulativas
tb <- list(
  "TB-1" = list(
    nome  = "Percentual de editais com critérios de regeneração do meio ambiente",
    regra = "(cod_reg OR desc_reg OR obj_reg)",
    camadas = c("1_codigo_catalogo"     = "cod_reg",
                "2_mais_descricao_item" = "(cod_reg OR desc_reg)",
                "3_mais_objeto"         = "(cod_reg OR desc_reg OR obj_reg)"),
    oficial = "A4", cod = "cod_reg"),
  "TB-2" = list(
    nome  = "Percentual de editais com critérios de economia circular",
    regra = "(cod_ec OR obj_ec)",
    camadas = c("1_codigo_catalogo" = "cod_ec",
                "2_mais_objeto"     = "(cod_ec OR obj_ec)"),
    oficial = "A2", cod = "cod_ec"),
  "TB-3" = list(
    nome  = "Percentual de editais com critérios de inovação em tecnologias limpas",
    regra = "cod_tl",
    camadas = c("1_codigo_catalogo" = "cod_tl"),
    oficial = "A1", cod = "cod_tl")
)

# ================================================================================
# RESULTADO: TB-1, TB-2 e TB-3
# ================================================================================

calc_tb <- function(filtro = "TRUE") {
  bind_rows(lapply(names(tb), function(k) {
    dbGetQuery(con, glue("
      SELECT '{k}' AS codigo, '{tb[[k]]$nome}' AS indicador, ano,
        COUNT(*) FILTER (WHERE {tb[[k]]$regra})            AS n_marcadas,
        COUNT(*)                                           AS n_contratacoes,
        100.0 * COUNT(*) FILTER (WHERE {tb[[k]]$regra}) / COUNT(*) AS pct_contratacoes,
        SUM(CASE WHEN {tb[[k]]$regra} THEN valor ELSE 0 END) AS valor_marcadas,
        100.0 * SUM(CASE WHEN {tb[[k]]$regra} THEN valor ELSE 0 END) / SUM(valor) AS pct_valor_marcadas
      FROM contr WHERE {filtro}
      GROUP BY ano ORDER BY ano
    "))
  }))
}

resumo <- calc_tb()

cat("\nTB-1, TB-2 e TB-3 — percentual de contratações marcadas:\n")
print(resumo |> select(codigo, ano, n_marcadas, n_contratacoes, pct_contratacoes))

###########################################################################################################
#PONTO DE ATENÇÃO 06: pct_valor_marcadas NÃO É COMPARÁVEL A A1/A2/A4
# É o valor homologado INTEIRO das contratações marcadas (inclusive os itens que
# não são do tema), dividido pelo total. Serve de contexto sobre o porte dessas
# contratações. A1/A2/A4 somam só o valor dos itens da lista.
###########################################################################################################

# ================================================================================
# CAMADAS: quanto cada fonte de marcação acrescenta
# ================================================================================

camadas <- bind_rows(lapply(names(tb), function(k) {
  bind_rows(lapply(names(tb[[k]]$camadas), function(cm) {
    dbGetQuery(con, glue("
      SELECT '{k}' AS codigo, '{cm}' AS camada, ano,
        COUNT(*) FILTER (WHERE {tb[[k]]$camadas[[cm]]})                    AS n_marcadas,
        100.0 * COUNT(*) FILTER (WHERE {tb[[k]]$camadas[[cm]]}) / COUNT(*) AS pct_contratacoes
      FROM contr GROUP BY ano ORDER BY ano
    "))
  }))
}))

cat("\nCamadas cumulativas (percentual de contratações):\n")
print(camadas |> select(codigo, camada, ano, pct_contratacoes) |>
        tidyr::pivot_wider(names_from = ano, values_from = pct_contratacoes))

# ================================================================================
# SENSIBILIDADE: só pregão e concorrência (decisão 6)
# ================================================================================

sensibilidade <- calc_tb(MODAL_LICITACAO) |>
  select(codigo, ano, n_marcadas_lic = n_marcadas, n_contratacoes_lic = n_contratacoes,
         pct_contratacoes_lic = pct_contratacoes) |>
  left_join(resumo |> select(codigo, ano, pct_contratacoes), by = c("codigo", "ano"))

modalidades <- dbGetQuery(con, "
  SELECT ano, modalidade_id, modalidade, COUNT(*) AS n_contratacoes
  FROM contr GROUP BY ano, modalidade_id, modalidade ORDER BY ano, n_contratacoes DESC
")

cat("\nSensibilidade — só pregão e concorrência:\n")
print(sensibilidade)

# TB-2 sem o termo "refil" (PONTO 07)
sens_refil <- dbGetQuery(con, "
  SELECT 'TB-2' AS codigo, ano,
    COUNT(*) FILTER (WHERE cod_ec OR obj_ec)                       AS n_marcadas,
    COUNT(*) FILTER (WHERE cod_ec OR obj_ec_sr)                    AS n_marcadas_sem_refil,
    100.0 * COUNT(*) FILTER (WHERE cod_ec OR obj_ec)    / COUNT(*) AS pct_contratacoes,
    100.0 * COUNT(*) FILTER (WHERE cod_ec OR obj_ec_sr) / COUNT(*) AS pct_contratacoes_sem_refil
  FROM contr GROUP BY ano ORDER BY ano
")
cat("\nSensibilidade — TB-2 sem o termo refil:\n")
print(sens_refil)

# Contagem por termo, entre as contratações marcadas pelo objeto e não pelo código
termos <- bind_rows(lapply(list(c("TB-1", "regeneracao", "obj_reg", "cod_reg"),
                                c("TB-2", "economia_circular", "obj_ec", "cod_ec")),
  function(p) bind_rows(lapply(names(dic[[p[2]]]$termos), function(t) {
    dbGetQuery(con, glue("
      SELECT '{p[1]}' AS codigo, '{t}' AS termo, ano, COUNT(*) AS n_contratacoes
      FROM contr
      WHERE {p[3]} AND NOT {p[4]}
        AND regexp_matches(lower(strip_accents(COALESCE(objeto, ''))), '{dic[[p[2]]]$termos[[t]]}')
      GROUP BY ano ORDER BY ano
    "))
  }))))
cat("\nTermos no objeto (contratações marcadas pelo objeto, fora da lista de códigos):\n")
print(termos |> tidyr::pivot_wider(names_from = ano, values_from = n_contratacoes, values_fill = 0))

# ================================================================================
# CONFERÊNCIA: a camada de código, por VALOR, reproduz A1/A2/A4
# ================================================================================

conferencia <- bind_rows(lapply(names(tb), function(k) {
  dbGetQuery(con, glue("
    SELECT '{k}' AS codigo, '{tb[[k]]$oficial}' AS indicador_oficial, ano,
      100.0 * SUM(CASE WHEN {tb[[k]]$cod} THEN valor ELSE 0 END) / SUM(valor) AS pct_valor_codigo
    FROM itens GROUP BY ano ORDER BY ano
  "))
}))

cat("\nConferência — deve reproduzir A4, A2 e A1 de 08_indicadores_aprovados.R:\n")
print(conferencia)

# ================================================================================
# AMOSTRAS PARA CONTROLE DE QUALIDADE (decisão 12)
# Só as contratações marcadas pelo TEXTO e que o código não pegou (TB-1 e TB-2).
# amostra_*: 30 contratações ao acaso; maiores_*: 20 de maior valor.
# Ficam em outputs/ (fora de docs/, que é público).
# ================================================================================

dbExecute(con, "SELECT setseed(0.2026)")

amostras <- list()
for (k in c("TB-1", "TB-2")) {
  base_txt <- glue("
    SELECT ano, modalidade, n_itens, valor,
           {if (k == 'TB-1') \"CASE WHEN obj_reg THEN 'objeto' ELSE 'descricao' END\" else \"'objeto'\"} AS marcada_por,
           substr(objeto, 1, 400) AS objeto_contratacao,
           {if (k == 'TB-1') 'exemplo_item_reg' else 'NULL'} AS exemplo_item,
           orgao,
           NULL AS classificacao_manual
    FROM contr
    WHERE {tb[[k]]$regra} AND NOT {tb[[k]]$cod}")
  sufixo <- gsub("-", "", k)
  amostras[[paste0("amostra_", sufixo)]] <-
    dbGetQuery(con, glue("{base_txt} ORDER BY random() LIMIT 30"))
  amostras[[paste0("maiores_", sufixo)]] <-
    dbGetQuery(con, glue("{base_txt} ORDER BY valor DESC LIMIT 20"))
}

# ================================================================================
# EXPORTAÇÃO
# ================================================================================

dicionarios_df <- bind_rows(lapply(names(dic), function(tm) data.frame(
  tema = tm, regra = c("inclui", "exclui"),
  expressao = c(dic[[tm]]$inclui, dic[[tm]]$exclui))))

write.xlsx(c(
  list(
    Resumo_Simples      = resumo,
    Camadas             = camadas,
    Sensibilidade       = sensibilidade,
    Sensibilidade_refil = sens_refil,
    Termos              = termos,
    Modalidades         = modalidades,
    Conferencia_oficial = conferencia,
    Dicionarios         = dicionarios_df
  ),
  amostras
), arq_saida, overwrite = TRUE)

cat(glue("\n[ok] Gravado: {arq_saida}\n"))

