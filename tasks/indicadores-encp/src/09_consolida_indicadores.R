# ================================================================================
# 09_consolida_indicadores.R
# Consolida, numa única planilha, (1) o STATUS de todos os indicadores aprovados
# (calculados pelos três scripts "08" e os que faltam, com o motivo) e (2) os
# VALORES de todos os indicadores efetivamente calculados, no formato do
# Resumo_Simples do script 08.
#
# Fontes (saídas dos três scripts "08"):
#   - tasks/indicadores-encp/outputs/indicadores_aprovados_bdncp.xlsx        (aba Resumo_Simples)
#   - tasks/indicadores-encp/outputs/indicadores_eco_faltantes_bdncp.xlsx    (aba Resumo_Simples)
#   - tasks/indicadores-encp/outputs/indicadores_sociais_rais_cnpj_comp.xlsx (aba Resumo)
#
# Saída: tasks/indicadores-encp/outputs/lista_indicadores_consolidada.xlsx
# ================================================================================

library(here)
library(fs)
library(readxl)
library(writexl)

dir_ind <- here("tasks", "indicadores-encp", "outputs")

# ── ABA 1 — Catálogo de status (código global da planilha de referência) ──────
# status: Calculado | Diferido (aprovado, aguarda curadoria/fonte) | Faltante (não
# calculável com as fontes atuais). 'fonte' = script que calcula (quando calculado).
cat_txt <- "eixo|codigo|nome|status|fonte|motivo
Econômico|E1|LQ de Fornecedores por Hierarquia Urbana (REGIC)|Calculado|08_indicadores_aprovados_eco_faltantes|Casamento município→REGIC (REGIC 2018 + população IBGE + DTB)
Econômico|E2|Quociente Locacional de Equilíbrio Territorial (LQ do Valor Homologado Médio, REGIC)|Calculado|08_indicadores_aprovados_eco_faltantes|Idem E1 (mesma base REGIC)
Econômico|E3|Participação do Norte e Nordeste no Valor Homologado|Calculado|08_indicadores_aprovados|—
Econômico|E4|Grau de Concentração do Sudeste|Calculado|08_indicadores_aprovados|—
Econômico|E5|Índice de Concentração Regional (HHI por UF)|Calculado|08_indicadores_aprovados|—
Econômico|E6|Participação das MEIs no Valor Homologado|Calculado (com ressalva)|08_indicadores_aprovados|Retorna ~0: Compras.gov não distingue MEI de ME; exigiria a flag de opção MEI da Receita
Econômico|E7|Participação das MEs no Valor Homologado|Calculado|08_indicadores_aprovados|—
Econômico|E8|Participação das EPPs no Valor Homologado|Calculado|08_indicadores_aprovados|—
Econômico|E9|Participação de MPEs em Contratações Não-Exclusivas|Calculado|08_indicadores_aprovados|—
Econômico|E10|Índice de Concentração em Grandes Empresas|Faltante|—|Exige cruzamento BDNCP × RAIS por CNPJ para identificar grandes empresas
Econômico|E11|Participação das Compras com Margem de Preferência|Calculado|08_indicadores_aprovados|—
Econômico|E12|Índice de Dependência Externa|Diferido|—|Exige coeficientes de importação (PIA-IBGE + COMEXSTAT) e CNAE × tipologia OCDE
Econômico|E13|Índice de Intensidade Tecnológica por Região|Faltante|—|Exige tipologia OCDE de intensidade tecnológica vinculada ao CNAE do fornecedor
Econômico|E14|Participação das Compras de Defesa|Calculado|08_indicadores_aprovados_eco_faltantes|Via catálogo BID (busca textual). Rótulo no script: E4. Versões: frase exata (conservadora) + palavras-chave (preliminar/editável)
Econômico|E15|Participação das Compras de Energia|Diferido|—|Viável com lista curada CATMAT/CATSER de energia — curadoria pendente
Social|S1|Participação de OSCs nas Compras Públicas|Calculado|08_indicadores_aprovados|—
Social|S2|Participação de Cooperativas nas Compras Públicas|Calculado|08_indicadores_aprovados|—
Social|S3|Índice relativo de igualdade salarial de gênero (micro)|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS Identificada (CNPJ). Saídas top 10% / top 20%
Social|S4|Índice relativo de participação feminina na força de trabalho|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS
Social|S5|Proporção de Compras junto a Negócios de Impacto|Faltante|—|Requer o cadastro CADIMPACTO (Negócios de Impacto)
Social|S6|Índice relativo de representatividade de gênero na direção|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS
Social|S7|Índice relativo de inclusão racial dos fornecedores|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS
Social|S8|Índice relativo de igualdade salarial racial|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS
Social|S9|Índice relativo de representatividade negra em cargos de chefia|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS
Social|S10|Proporção de Publicações com Menção a Inclusão/Equidade (DOU)|Faltante|—|Requer análise textual do DOU (INLABS)
Social|S11|Participação da Agricultura Familiar nas Compras Públicas|Faltante|—|Identificação do fornecedor como agricultor familiar não disponível no BDNCP
Social|S12|Proporção de Publicações de Contratações de Alimentação c/ Grupos Tradicionais|Faltante|—|Requer análise textual do DOU (INLABS)
Social|S13|Índice de Focalização em Empresas Inclusivas|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS
Social|S14|Índice relativo de formalização ampliada|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|Cruzamento BDNCP × RAIS. Saídas top 10% / top 20%
Social|S15|Participação das Compras da Agricultura Familiar no Total de Alimentos|Faltante|—|Idem S11 (agricultor familiar não identificável)
Ambiental|A1|Participação de Tecnologias Limpas|Calculado|08_indicadores_aprovados|Lista curada CATMAT/CATSER; denominador = total geral
Ambiental|A2|Participação da Economia Circular|Calculado|08_indicadores_aprovados|Denominador = total geral
Ambiental|A3|Monitoramento e Gestão Ambiental e Territorial|Calculado|08_indicadores_aprovados|Denominador = total geral
Ambiental|A4|Contratações Voltadas à Regeneração Ambiental|Calculado|08_indicadores_aprovados|Denominador = total geral
Ambiental|A5|Compras Associadas à Mitigação Climática|Calculado|08_indicadores_aprovados|Denominador = total geral (× 100)
Ambiental|A6|Compras Voltadas à Adaptação Climática|Calculado|08_indicadores_aprovados|Denominador = total geral
Ambiental|A7|Mitigação, Adaptação e Resiliência nas Compras Verdes|Calculado|08_indicadores_aprovados|Denominador = cesta de compras verdes
Ambiental|A8|Compras de Energia Renovável nas Compras Verdes|Calculado|08_indicadores_aprovados|Denominador = cesta verde
Ambiental|A9|HHI — Concentração Regional das Compras Verdes|Calculado|08_indicadores_aprovados|Universo = cesta verde (itens com UF)
Ambiental|A10|Compras com Conteúdo Reciclado|Calculado|08_indicadores_aprovados|Denominador = eixo economia circular
Ambiental|A11|Produtos da Bioeconomia|Calculado|08_indicadores_aprovados|Denominador = total geral (× 100)
Ambiental|A12|Produtos da Bioindústria|Calculado|08_indicadores_aprovados|Denominador = total geral (× 100)
Ambiental|A13|Energia de Alta Emissão – Consumo|Diferido|—|Aguarda curadoria de energia de alta/baixa emissão
Ambiental|A14|Energia de Alta Emissão – Investimento|Diferido|—|Aguarda curadoria de energia de alta/baixa emissão
Ambiental|A15|HHI de Concentração Carbônica (HHI_C)|Diferido|—|Aguarda taxonomia de intensidade carbônica
Ambiental|A16|HHI de Concentração Carbônica – Investimento|Diferido|—|Aguarda taxonomia de intensidade carbônica
Ambiental|A17|Setores de Alta Intensidade Carbônica|Diferido|—|Aguarda taxonomia de intensidade carbônica
Gestão|G1|Tempo Médio de Conclusão das Contratações|Calculado|08_indicadores_aprovados|—
Gestão|G2|Índice de Intensidade Financeira das Contratações de Soluções Inovadoras|Faltante|—|Requer identificação de soluções inovadoras via DOU/INLABS
Gestão|G3|Taxa de Licitações Desertas|Calculado|08_indicadores_aprovados|—
Gestão|G4|Taxa de Licitações Fracassadas|Calculado|08_indicadores_aprovados|—
Gestão|G5|Índice de Adoção da Margem de Preferência em Editais|Calculado|08_indicadores_aprovados|× 100
Gestão|G6|Índice de Sucesso das Licitações|Calculado|08_indicadores_aprovados|× 100; retificado para grain de item — ver Errata E-01
Gestão|G7|Número Médio de Licitantes por Modalidade|Faltante|—|Nº de licitantes/propostas por processo não existe no BDNCP nem na API
Gestão|G8|Número Médio de Licitantes por Tipo de Objeto|Faltante|—|Idem G7
Gestão|G9|Número Médio de Licitantes por Porte da Contratação|Faltante|—|Idem G7
Gestão|G10|Índice de Utilização do Sistema de Registro de Preços|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100
Econômico|E6|Participação das MEIs (proxy Empresário Individual 2135)|Calculado|08_indicadores_aprovados_incluidos_cesta|Proxy por natureza jurídica — ver Errata E-02
Econômico|E10|Índice de Concentração em Demais Empresas|Calculado|08_indicadores_aprovados_incluidos_cesta|Proxy por porte; sem cruzamento com RAIS
Econômico|E13|Índice de Intensidade Tecnológica|Calculado|08_indicadores_aprovados_incluidos_cesta|Índice escala 1–4 (média ponderada por CNAE)
Econômico|E16|Índice de Diferença entre Valor Estimado e Homologado|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; pode ser negativo (baseline)
Econômico|E16_trim_p95|Idem E16 — trimming p95|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; pode ser negativo
Econômico|E16_trim_iqr|Idem E16 — trimming 1.5×IQR|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; pode ser negativo
Econômico|E17|Índice de Intensidade das PDPs (Ministério da Saúde)|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; casamento textual
Econômico|E18|Índice de Internalização Avançada das PDPs (Fase IV)|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; casamento textual
Econômico|E19|Aplicação da Margem de Preferência por NCM Elegível|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; denominador = itens com NCM elegível
Econômico|E21|CR5 — Concentração nos 5 Maiores Fornecedores|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100
Social|S11|Participação da Agricultura Familiar nas Compras Públicas|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; por amparo legal
Social|S15|Participação da AF no Total de Compras de Alimentos|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; denominador = alimentos
Social|P_familiar_indig_quil_ass|Fornecedores AF, Indígenas, Quilombolas e Assentados|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; busca textual
Social|Inclusao_Equidade|Contratos com Menção a Inclusão e Equidade|Calculado|08_indicadores_aprovados_incluidos_cesta|× 100; busca textual
Social|S16|QL Igualdade Salarial de Gênero — Pequenas Empresas (ME/EPP)|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|QL (índice); exige RAIS Identificada
Social|S17|QL Igualdade Salarial de Gênero — Demais Empresas|Calculado|08_indicadores_aprovados_RAIS_CNPJ_COMP|QL (índice); exige RAIS Identificada
Gestão|G11|Participação do Pregão no Valor Homologado|Calculado|08_indicadores_aprovados_propostos_final|× 100
Gestão|G12|Participação da Concorrência no Valor Homologado|Calculado|08_indicadores_aprovados_propostos_final|× 100
Gestão|G13|Participação da Dispensa no Valor Homologado|Calculado|08_indicadores_aprovados_propostos_final|× 100
Gestão|G14|Participação da Inexigibilidade no Valor Homologado|Calculado|08_indicadores_aprovados_propostos_final|× 100
Gestão|G15|Taxa de Licitações Desertas — Pregão|Calculado|08_indicadores_aprovados_propostos_final|× 100; grain de item
Gestão|G16|Taxa de Licitações Desertas — Concorrência|Calculado|08_indicadores_aprovados_propostos_final|× 100; base pequena (442–1.867 itens/ano)
Gestão|G17|Taxa de Licitações Fracassadas — Pregão|Calculado|08_indicadores_aprovados_propostos_final|× 100; grain de item
Gestão|G18|Taxa de Licitações Fracassadas — Concorrência|Calculado|08_indicadores_aprovados_propostos_final|× 100; base pequena
Gestão|G19|Taxa de Sucesso — Pregão|Calculado|08_indicadores_aprovados_propostos_final|× 100; grain de item
Gestão|G20|Taxa de Sucesso — Concorrência|Calculado|08_indicadores_aprovados_propostos_final|× 100; base pequena
Econômico|E22|HHI Geográfico de Fornecedores (por Região)|Calculado|08_indicadores_aprovados_propostos_final|Índice HHI (0–1); SEM_UF como categoria
Econômico|E23|Grau de Concentração do Sul|Calculado|08_indicadores_aprovados_propostos_final|× 100; por sede do fornecedor
Econômico|E24|Grau de Concentração do Centro-Oeste|Calculado|08_indicadores_aprovados_propostos_final|× 100; por sede do fornecedor
Econômico|E25|CR4 Estadual|Calculado|08_indicadores_aprovados_propostos_final|× 100; top-4 UFs sem desempate secundário
Econômico|E26|Participação de Pessoas Físicas nas Contratações|Calculado|08_indicadores_aprovados_propostos_final|× 100; r_tipo_pessoa (f_cpf é nulo na base)
Social|S18|Participação de Cooperativas e OSCs nas Compras Públicas|Calculado|08_indicadores_aprovados_propostos_final|× 100; concentrado em fundações (57% em duas entidades)"

status_indicadores <- read.csv(text = cat_txt, sep = "|", header = TRUE,
                               stringsAsFactors = FALSE, strip.white = TRUE,
                               encoding = "UTF-8", check.names = FALSE)
names(status_indicadores) <- c("Eixo","Código","Nome","Status","Script/Fonte","Motivo/Observação")

cat("Status — contagem por situação:\n"); print(table(status_indicadores$Status))

# ── ABA 2 — Valores de todos os indicadores calculados (formato Resumo_08) ────
ler_resumo <- function(arquivo, aba) {
  cam <- file.path(dir_ind, arquivo)
  if (!file_exists(cam)) stop(paste("Não encontrado:", cam,
                                     "\nRode o script correspondente antes."))
  as.data.frame(readxl::read_excel(cam, sheet = aba))
}

cols <- c("fonte","eixo","cod","indicador","categoria","ano","valor","unidade")

# Deduz o eixo pela inicial do código. Dois indicadores do script da cesta
# incluída têm código textual (P_familiar_indig_quil_ass e Inclusao_Equidade) e
# não seguem a convenção — são mapeados explicitamente para Social, conforme a
# Seção 5 da metodologia, onde estão documentados.
EIXO_EXPLICITO <- c(P_familiar_indig_quil_ass = "Social",
                    Inclusao_Equidade         = "Social")

eixo_de <- function(cod) {
  d   <- toupper(substr(cod, 1, 1))
  res <- c(E="Econômico", S="Social", A="Ambiental", G="Gestão")[d]
  ifelse(cod %in% names(EIXO_EXPLICITO), EIXO_EXPLICITO[cod], res)
}

# 1) script 08 (BDNCP): Resumo_Simples = cod, indicador, ano, valor, unidade
r08 <- ler_resumo("indicadores_aprovados_bdncp.xlsx", "Resumo_Simples")
d08 <- data.frame(fonte = "08_indicadores_aprovados", eixo = eixo_de(r08$cod),
                  cod = r08$cod, indicador = r08$indicador, categoria = "(geral)",
                  ano = r08$ano, valor = r08$valor,
                  unidade = if ("unidade" %in% names(r08)) r08$unidade else NA_character_,
                  stringsAsFactors = FALSE)

# 2) eco_faltantes: Resumo_Simples = cod, indicador, ano, categoria, valor
ref <- ler_resumo("indicadores_eco_faltantes_bdncp.xlsx", "Resumo_Simples")
# Defesa tem rótulo LOCAL "E4"/"E4_kw" no script; o código GLOBAL é E14 (evita
# colisão com o E4 = Grau de Concentração do Sudeste do script 08).
ref$cod <- ifelse(ref$cod == "E4", "E14", ifelse(ref$cod == "E4_kw", "E14_kw", ref$cod))
# E1/E2 são quocientes locacionais; E14 e E14_kw já saem em percentual do script.
unid_ef <- ifelse(ref$cod %in% c("E1","E2"), "LQ (índice, ~1)", "% (×100)")
def <- data.frame(fonte = "08_indicadores_aprovados_eco_faltantes", eixo = "Econômico",
                  cod = ref$cod, indicador = ref$indicador, categoria = ref$categoria,
                  ano = ref$ano, valor = ref$valor, unidade = unid_ef,
                  stringsAsFactors = FALSE)

# 3) RAIS: Resumo = cod, indicador, ano, valor_ql
rra <- ler_resumo("indicadores_sociais_rais_cnpj_comp.xlsx", "Resumo")
dra <- data.frame(fonte = "08_indicadores_aprovados_RAIS_CNPJ_COMP", eixo = "Social",
                  cod = rra$cod, indicador = rra$indicador, categoria = "(geral)",
                  ano = rra$ano, valor = rra$valor_ql, unidade = "QL (índice)",
                  stringsAsFactors = FALSE)

# 4) cesta incluída: Resumo_Simples = cod, indicador, metrica, ano, valor
#    A coluna de escala chama-se 'metrica' aqui (e não 'unidade'); E13 é índice
#    de escala 1–4, os demais são percentuais.
rci <- ler_resumo("indicadores_incluidos_cesta_bdncp.xlsx", "Resumo_Simples")
# O E6 deste script é o canônico (proxy por natureza jurídica). O E6 de valor
# zero do script 08 principal já não é exportado — ver Errata E-02.
dci <- data.frame(fonte = "08_indicadores_aprovados_incluidos_cesta",
                  eixo = eixo_de(rci$cod),
                  cod = rci$cod, indicador = rci$indicador, categoria = "(geral)",
                  ano = rci$ano, valor = rci$valor,
                  unidade = ifelse(rci$cod == "E13", "índice (escala 1–4)", "% (×100)"),
                  stringsAsFactors = FALSE)

# 5) leva final proposta: Resumo_Simples = cod, indicador, ano, valor, unidade
#    Mesmo schema do script 08 principal — não exige adaptação.
rpf <- ler_resumo("indicadores_propostos_final_bdncp.xlsx", "Resumo_Simples")
dpf <- data.frame(fonte = "08_indicadores_aprovados_propostos_final",
                  eixo = eixo_de(rpf$cod),
                  cod = rpf$cod, indicador = rpf$indicador, categoria = "(geral)",
                  ano = rpf$ano, valor = rpf$valor, unidade = rpf$unidade,
                  stringsAsFactors = FALSE)

indicadores_valores <- rbind(d08[cols], def[cols], dra[cols], dci[cols], dpf[cols])
names(indicadores_valores) <- c("Script","Eixo","Código","Indicador","Categoria","Ano","Valor","Unidade")

cat(glue::glue("\nValores consolidados: {nrow(indicadores_valores)} linhas de {length(unique(indicadores_valores[['Código']]))} indicadores.\n"))

# ── Exportação ────────────────────────────────────────────────────────────────
xlsx_out <- file.path(dir_ind, "lista_indicadores_consolidada.xlsx")
write_xlsx(list("Status_indicadores"   = status_indicadores,
                "Indicadores_valores"  = indicadores_valores),
           path = xlsx_out)
cat(glue::glue("\n[ok] Planilha consolidada: {xlsx_out}\n"))
