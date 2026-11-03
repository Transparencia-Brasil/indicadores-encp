# ================================================================================
# 10_exploracao_novos_indicadores.R
# Exploração de NOVOS indicadores para quatro temas do Decreto 12.771/2025, Art. 5º
# (material de apoio ao guia_didatico_indicadores_ENCP.html, seção "Um passo além")
#
# Entrada : dados/bdncp_executivo_federal.parquet (OutMGI = 0)
#           codigos para calculo indicadores ambientais.xlsx (raiz ou
#           Relat_planilhas/Planilhas de apoio_curadoria/)
# Saída   : dados/diagnosticos/novos_indicadores_exploratorio.xlsx
#
# ── Temas ────────────────────────────────────────────────────────────────────
#   III, a  Tecnologias limpas  (hoje medido por A1)
#   III, a  Economia circular   (hoje medido por A2)
#   III, a  Regeneração         (hoje medido por A4)
#   II,  c  Trabalho decente    (hoje medido por S14, via RAIS)
#
#   Para os três temas ambientais, o script monta um "funil" de construção, com
#   camadas CUMULATIVAS de classificação do item:
#     1. código CATMAT/CATSER da lista curada (= indicador oficial A1/A2/A4);
#     2. + descrição do item (i_descricao), por dicionário de termos;
#     3. + objeto da contratação (c_objeto_compra), só para itens de serviço;
#     4. + fornecedor / amparo legal (CNAE do fornecedor, Art. 75, IV, j).
#   A camada 1 tem de reproduzir os valores oficiais — é o teste do script.
#
#   Para trabalho decente, o BDNCP não traz atributos do vínculo de trabalho;
#   o script mede apenas proxies (universo de serviços com dedicação exclusiva
#   de mão de obra, dispensa para catadores, menções no objeto).
#
#   TODOS OS NÚMEROS DESTE SCRIPT SÃO EXPLORATÓRIOS, NÃO OFICIAIS.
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

dir_diag <- here("dados", "diagnosticos")
dir_create(dir_diag)

pqt_trat_path <- here("dados", "bdncp_executivo_federal.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06c_base_executivo_federal.R primeiro."))
}

# A planilha curada fica na raiz para os scripts 08; no repositório ela está em
# Relat_planilhas/. Aceita os dois lugares.
caminho_codigos_amb <- c(
  here("codigos para calculo indicadores ambientais.xlsx"),
  here("Relat_planilhas", "Planilhas de apoio_curadoria",
       "codigos para calculo indicadores ambientais.xlsx")
)
caminho_codigos_amb <- caminho_codigos_amb[file_exists(caminho_codigos_amb)][1]
if (is.na(caminho_codigos_amb)) {
  stop("Planilha 'codigos para calculo indicadores ambientais.xlsx' não encontrada.")
}

ANOS     <- c(2023L, 2024L, 2025L)
anos_sql <- paste(ANOS, collapse = ", ")

arq_saida <- path(dir_diag, "novos_indicadores_exploratorio.xlsx")

# ================================================================================
# DICIONÁRIOS DE TERMOS
# Expressões regulares (RE2) aplicadas a texto minúsculo e sem acento.
###########################################################################################################
#PONTO DE ATENÇÃO 01: DICIONÁRIOS SÃO PRIMEIRA VERSÃO, CALIBRADA NA PRÓPRIA BASE
# Os termos foram escolhidos olhando os casamentos de maior valor e retirando os
# falsos positivos mais evidentes (ex.: "refil" casava insulina; "reciclagem"
# casava cursos de reciclagem de brigadistas; "madeira de reflorestamento"
# casava móveis). Não passaram por curadoria temática. A precisão é estimada
# pelas abas amostra_* e maiores_* da saída.
###########################################################################################################
#PONTO DE ATENÇÃO 02: "DESTINAÇÃO AMBIENTALMENTE ADEQUADA" FICA FORA DA ECONOMIA CIRCULAR
# Coleta e destinação de resíduos (inclusive incineração de resíduo hospitalar)
# é gestão de resíduos, não circularidade. Só entram termos de reciclagem,
# reúso, remanufatura, compostagem e logística reversa.
###########################################################################################################
# ================================================================================

dic <- list(
  tecnologias_limpas = list(
    inclui = paste(
      "fotovolt|fotovotai|energia solar|usina solar|aquecedor solar|aquecimento solar|coletor solar",
      "veiculos? (automotor(es)? )?(100% )?(eletric|hibrid)",
      "(automove(l|is)|carros?|onibus|caminh(ao|oes)|motocicletas?|vans?) (100% )?(eletric|hibrid)",
      "propulsao eletrica|eletroposto|(estacao|estacoes|carregador(es)?|pontos?) de recarga",
      "carregador(es)? (veicular|para veiculos?)|eficiencia energetica",
      "biodigestor|biogas|turbina eolica|aerogerador|bomba de calor",
      sep = "|"),
    exclui = "remocao dos paineis|curso|treinamento|congresso|inscricao|garantia de fiel"
  ),
  economia_circular = list(
    inclui = paste(
      "reciclad|reciclagem|recicladora|reciclave|coleta seletiva|logistica reversa",
      "compostag|remanufatur|recondicionad|recauchut|recapage",
      sep = "|"),
    exclui = paste(
      "nao[-\\s]+(reciclad|reciclave|remanufatur|recondicionad)",
      "curso|treinamento|capacitacao|aperfeicoamento|brigad|bombeiro|formacao",
      "correspondencia|frete|limpeza,? conservacao",
      sep = "|")
  ),
  regeneracao = list(
    inclui = paste(
      "areas? degradad|\\bprad\\b|reflorestamento",
      "restauracao (ecologica|florestal|de ecossistemas?|da vegetacao)",
      "mudas? (de )?(especies |arvores )?nativ|revegeta",
      "recomposicao (florestal|da vegetacao|vegetal)",
      "recuperacao (ambiental|de nascentes?|de matas? ciliar(es)?)",
      "enriquecimento florestal|sistemas? agroflorest|sementes? (florestal|florestais|nativas?)",
      "hidrossemeadura|plantio compensatorio",
      sep = "|"),
    exclui = paste(
      "madeira[^,;]{0,40}reflorestamento|reflorestamento[^,;]{0,10}(pinus|eucalipto)",
      "curso|planilhas? de custos|congresso|simposio|patrocinio|inscricao",
      sep = "|")
  )
)

# Camada 4 (fornecedor / amparo legal), por tema. f_codigoCnae é a subclasse
# CNAE em inteiro (ex.: 3832700), então f_codigoCnae // 1000 dá a classe.
###########################################################################################################
#PONTO DE ATENÇÃO 03: CAMADA DE FORNECEDOR CLASSIFICA PELO QUE A EMPRESA É, NÃO PELO QUE VENDEU
# Uma recicladora pode vender outra coisa ao governo. A camada 4 é ilustrativa e
# deve ser lida separadamente das camadas de item. Na revisão das amostras ela
# FALHOU: na economia circular quase nenhum item capturado só por ela era
# circular (medalhas, papel higiênico, ferramentas vendidos por recicladoras);
# na regeneração, cerca de metade (insumos de PRAD, mas também frutas e lenha).
# A proposta de indicador fica nas camadas 1–3. Tecnologias limpas não tem
# camada 4: a CNAE não separa o fabricante de painel solar ou de veículo elétrico
# dos demais fabricantes do mesmo ramo.
###########################################################################################################
cam4 <- list(
  tecnologias_limpas = "FALSE",
  # 38.3 recuperação de materiais; 46.87 comércio atacadista de resíduos e sucatas;
  # dispensa para associações/cooperativas de catadores (Lei 14.133, Art. 75, IV, j)
  economia_circular  = "(f_codigoCnae // 1000 IN (3831, 3832, 3839, 4687)
                         OR c_amparo_legal_nome LIKE '%Art. 75, IV, j')",
  # 02.1/02.2/02.3 produção florestal (plantada, nativa) e apoio à produção florestal
  regeneracao        = "(f_codigoCnae // 1000 IN (210, 220, 230))"
)

indicador_oficial <- c(tecnologias_limpas = "A1", economia_circular = "A2",
                       regeneracao = "A4")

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
# LISTA CURADA (mesma leitura de 08_indicadores_aprovados.R)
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

# ================================================================================
# TABELA DE ITENS COM AS CAMADAS DE CLASSIFICAÇÃO
# ================================================================================

re_sql <- function(campo, d) {
  glue("(regexp_matches({campo}, '{d$inclui}') AND NOT regexp_matches({campo}, '{d$exclui}'))")
}

flags_sql <- unlist(lapply(names(dic), function(tm) c(
  glue("{amb_match(tm)} AS c1_{tm}"),
  glue("{re_sql('desc_norm', dic[[tm]])} AS c2_{tm}"),
  glue("(i_material_ou_servico = 'S' AND {re_sql('obj_norm', dic[[tm]])}) AS c3_{tm}"),
  glue("COALESCE({cam4[[tm]]}, FALSE) AS c4_{tm}")
)))

dbExecute(con, glue("
  CREATE TEMP TABLE itens AS
  SELECT i.*, {paste(flags_sql, collapse = ',\n         ')}
  FROM (
    SELECT
      YEAR(r_data_resultado)          AS ano,
      i_id_compra_item, i_id_compra,
      i_material_ou_servico, i_cod_item_catalogo,
      i_descricao, c_objeto_compra, f_codigoCnae, f_nomeCnae,
      c_amparo_legal_nome, c_orgao_entidade_razao_social,
      r_valor_total_homologado        AS valor,
      lower(strip_accents(COALESCE(i_descricao, '')))     AS desc_norm,
      lower(strip_accents(COALESCE(c_objeto_compra, ''))) AS obj_norm,
      lower(strip_accents(COALESCE(c_objeto_compra, '') || ' ' ||
                          COALESCE(c_informacao_complementar, ''))) AS objinf_norm
    FROM bdncp
    WHERE YEAR(r_data_resultado) IN ({anos_sql})
      AND r_valor_total_homologado > 0
  ) i
"))

total_por_ano <- dbGetQuery(con, "
  SELECT ano, COUNT(*) AS n_itens, SUM(valor) AS valor_total
  FROM itens GROUP BY ano ORDER BY ano
")
cat("\nDenominador (total homologado por ano):\n")
print(total_por_ano)

# ================================================================================
# FUNIL POR TEMA AMBIENTAL
# Camadas cumulativas: 1; 1+2; 1+2+3; 1+2+3+4.
# ================================================================================

camadas <- c(
  "1_codigo_catalogo"     = "c1_{tm}",
  "2_mais_descricao_item" = "(c1_{tm} OR c2_{tm})",
  "3_mais_objeto_servico" = "(c1_{tm} OR c2_{tm} OR c3_{tm})",
  "4_mais_fornecedor"     = "(c1_{tm} OR c2_{tm} OR c3_{tm} OR c4_{tm})"
)

funil <- bind_rows(lapply(names(dic), function(tm) {
  cols <- vapply(names(camadas), function(cm) glue(
    "SUM(CASE WHEN {glue(camadas[[cm]])} THEN valor ELSE 0 END) AS \"v_{cm}\",
     COUNT(*) FILTER (WHERE {glue(camadas[[cm]])})           AS \"n_{cm}\""),
    character(1))
  r <- dbGetQuery(con, glue("
    SELECT ano, SUM(valor) AS valor_total, {paste(cols, collapse = ', ')}
    FROM itens GROUP BY ano ORDER BY ano
  "))
  bind_rows(lapply(names(camadas), function(cm) data.frame(
    tema       = tm,
    indicador_oficial = indicador_oficial[[tm]],
    camada     = cm,
    ano        = r$ano,
    n_itens    = r[[paste0("n_", cm)]],
    valor      = r[[paste0("v_", cm)]],
    pct_total  = 100 * r[[paste0("v_", cm)]] / r$valor_total
  )))
}))

cat("\nFunil (percentual do valor homologado total):\n")
print(funil |> select(tema, camada, ano, pct_total) |>
        tidyr::pivot_wider(names_from = ano, values_from = pct_total))

# Contribuição isolada de cada camada (não cumulativa), para leitura do funil
contrib <- bind_rows(lapply(names(dic), function(tm) {
  dbGetQuery(con, glue("
    SELECT '{tm}' AS tema, ano,
      SUM(CASE WHEN c1_{tm} THEN valor ELSE 0 END) AS v_c1,
      SUM(CASE WHEN c2_{tm} THEN valor ELSE 0 END) AS v_c2,
      SUM(CASE WHEN c3_{tm} THEN valor ELSE 0 END) AS v_c3,
      SUM(CASE WHEN c4_{tm} THEN valor ELSE 0 END) AS v_c4,
      SUM(CASE WHEN c2_{tm} AND NOT c1_{tm} THEN valor ELSE 0 END) AS v_c2_novo
    FROM itens GROUP BY ano ORDER BY ano
  "))
}))

###########################################################################################################
#PONTO DE ATENÇÃO 04: SOBREPOSIÇÃO ENTRE TEMAS
# Painel solar casa em tecnologias limpas e, na lista oficial, também em energia
# renovável (A8). Como em A1–A12, cada tema é medido de forma independente e os
# temas não somam.
###########################################################################################################

# ================================================================================
# AMOSTRAS PARA CHECAGEM DE PRECISÃO
# Só os itens CAPTURADOS PELAS CAMADAS NOVAS (2 a 4) e que a camada 1 não pegou.
# amostra_*: 30 itens ao acaso (precisão por item);
# maiores_*: 20 itens de maior valor (precisão ponderada por valor).
# ================================================================================

dbExecute(con, "SELECT setseed(0.2026)")

amostras <- list()
for (tm in names(dic)) {
  base_novos <- glue("
    SELECT ano, i_material_ou_servico AS tipo, valor,
           CASE WHEN c2_{tm} THEN 'descricao'
                WHEN c3_{tm} THEN 'objeto'
                ELSE 'fornecedor' END       AS camada_que_capturou,
           substr(i_descricao, 1, 200)     AS descricao_item,
           substr(c_objeto_compra, 1, 300) AS objeto_contratacao,
           f_nomeCnae                      AS cnae_fornecedor,
           c_orgao_entidade_razao_social   AS orgao,
           NULL                            AS classificacao_manual
    FROM itens
    WHERE NOT c1_{tm} AND (c2_{tm} OR c3_{tm} OR c4_{tm})")
  amostras[[paste0("amostra_", tm)]] <-
    dbGetQuery(con, glue("{base_novos} ORDER BY random() LIMIT 30"))
  amostras[[paste0("maiores_", tm)]] <-
    dbGetQuery(con, glue("{base_novos} ORDER BY valor DESC LIMIT 20"))
}

# ================================================================================
# TRABALHO DECENTE — PROXIES DISPONÍVEIS NO BDNCP
###########################################################################################################
#PONTO DE ATENÇÃO 05: O BDNCP NÃO OBSERVA O TRABALHO
# Salário, formalidade, jornada, rotatividade e acidentes estão na RAIS/eSocial,
# não no PNCP. As cláusulas trabalhistas (Art. 25, §9º; Art. 63, IV; Art. 92,
# XVII da Lei 14.133) vivem no edital e no termo de referência, que não estão no
# BDNCP. Por isso aqui só se mede (a) o UNIVERSO onde o risco trabalhista é maior
# — serviços com dedicação exclusiva de mão de obra —, (b) a dispensa para
# cooperativas de catadores e (c) menções explícitas no objeto, que são raras.
###########################################################################################################
# ================================================================================

td_mencoes <- c(
  egressos_prisional    = "egress[oa]s? do sistema prisional|egress[oa]s? prisiona|privad[oa]s? de liberdade",
  vitimas_violencia     = "vitimas? de violencia",
  trabalho_escravo_inf  = "trabalho (escravo|infantil|forcado|degradante)|analog[oa] (a|ao) (de )?escrav"
)

td_universo <- dbGetQuery(con, "
  SELECT ano,
    COUNT(DISTINCT i_id_compra) FILTER (WHERE mo)        AS n_contratacoes_mao_obra,
    SUM(CASE WHEN mo THEN valor ELSE 0 END)              AS valor_mao_obra,
    100 * SUM(CASE WHEN mo THEN valor ELSE 0 END) / SUM(valor) AS pct_valor_mao_obra
  FROM (
    SELECT *, (i_material_ou_servico = 'S'
               AND regexp_matches(obj_norm, 'dedicacao exclusiva (de|da) mao')
               AND NOT regexp_matches(obj_norm, 'sem (regime de )?dedicacao exclusiva')) AS mo
    FROM itens
  ) GROUP BY ano ORDER BY ano
")

td_catadores <- dbGetQuery(con, "
  SELECT ano, COUNT(*) AS n_itens, SUM(valor) AS valor
  FROM itens WHERE c_amparo_legal_nome LIKE '%Art. 75, IV, j'
  GROUP BY ano ORDER BY ano
")

td_mencoes_res <- bind_rows(lapply(names(td_mencoes), function(nm) {
  dbGetQuery(con, glue("
    SELECT '{nm}' AS mencao, ano,
           COUNT(DISTINCT i_id_compra) AS n_contratacoes,
           SUM(valor)                  AS valor
    FROM itens WHERE regexp_matches(objinf_norm, '{td_mencoes[[nm]]}')
    GROUP BY ano ORDER BY ano
  "))
}))

cat("\nTrabalho decente — universo de serviços com dedicação exclusiva de mão de obra:\n")
print(td_universo)
cat("\nTrabalho decente — dispensa para catadores (Art. 75, IV, j):\n")
print(td_catadores)
cat("\nTrabalho decente — menções no objeto/informação complementar:\n")
print(td_mencoes_res)

# ================================================================================
# CONFERÊNCIA: camada 1 = indicador oficial
# ================================================================================

conferencia <- funil |>
  filter(camada == "1_codigo_catalogo") |>
  select(indicador_oficial, ano, pct_camada1 = pct_total)
cat("\nConferência — camada 1 deve reproduzir A1/A2/A4 de 08_indicadores_aprovados.R:\n")
print(conferencia)

# ================================================================================
# EXPORTAÇÃO
# ================================================================================

dicionarios_df <- bind_rows(
  bind_rows(lapply(names(dic), function(tm) data.frame(
    tema = tm, camada = c("2/3 inclui", "2/3 exclui", "4 fornecedor"),
    regra = c(dic[[tm]]$inclui, dic[[tm]]$exclui, gsub("\\s+", " ", cam4[[tm]]))))),
  data.frame(tema = "trabalho_decente", camada = names(td_mencoes),
             regra = unname(td_mencoes))
)

write.xlsx(c(
  list(
    Resumo_funil        = funil,
    Contribuicao_camada = contrib,
    Conferencia_oficial = conferencia,
    TD_universo_mao_obra = td_universo,
    TD_catadores        = td_catadores,
    TD_mencoes          = td_mencoes_res,
    Dicionarios         = dicionarios_df
  ),
  amostras
), arq_saida, overwrite = TRUE)

cat(glue("\n[ok] Gravado: {arq_saida}\n"))
