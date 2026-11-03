# ================================================================================
# 09_indicadores_total.R
# Planilha de entrega dos indicadores, em formato de apresentação: uma aba por
# eixo temático, com os anos em colunas.
#
# Entrada: tasks/indicadores-encp/outputs/lista_indicadores_consolidada.xlsx (aba
#          Indicadores_valores), produzida por 09_consolida_indicadores.R
# Saída:   tasks/indicadores-encp/outputs/indicadores_total.xlsx
#
# Estrutura de cada aba:
#   Código | Indicador | Métrica | Valor 2023 | Valor 2024 | Valor 2025
#          | Fonte principal | Fonte complementar
#
# Os valores são gravados como NÚMERO; a vírgula decimal vem do formato de
# célula ("0.0000"), de modo que permanecem somáveis no Excel.
#
# Indicadores com categoria (E1 e E2, por hierarquia urbana REGIC) geram uma
# linha por categoria, com o nome sufixado — ex.: "... (REGIC) — Metrópole".
# ================================================================================

library(here)
library(fs)
library(readxl)
library(openxlsx)

dir_ind <- here("tasks", "indicadores-encp", "outputs")
ANOS    <- c(2023L, 2024L, 2025L)

FONTE_PRINCIPAL <- "BDNCP (Banco de Dados Nacional de Compras Públicas)"

# ── Dicionário de apresentação ───────────────────────────────────────────────
# Nome, métrica e fonte complementar de cada indicador. Os 57 primeiros
# reproduzem a nomenclatura da entrega anterior, para que a planilha permaneça
# comparável; os 16 finais são da leva proposta (G11–G20, E22–E26, S18).
dic_txt <- "cod|eixo|nome|metrica|fonte_complementar
E1|Econômico|LQ de Fornecedores por Hierarquia Urbana (REGIC)|Índice / Quociente Locacional (QL)|REGIC 2018 (IBGE) + População municipal (IBGE SIDRA) + DTB 2024
E2|Econômico|LQ do Valor Homologado Médio por Fornecedor (REGIC)|Índice / Quociente Locacional (QL)|REGIC 2018 (IBGE) + DTB 2024
E3|Econômico|Participação do Norte e Nordeste no valor homologado|Percentual (%)|—
E4|Econômico|Grau de concentração do Sudeste|Percentual (%)|—
E5|Econômico|Índice de Concentração Regional (HHI, por UF do fornecedor)|Índice HHI (0,037–1)|—
E6|Econômico|Participação das MEIs (proxy Empresário Individual)|Percentual (%)|—
E7|Econômico|Participação das MEs|Percentual (%)|—
E8|Econômico|Participação das EPPs|Percentual (%)|—
E9|Econômico|Participação de MPEs em contratações não-exclusivas|Percentual (%)|—
E10|Econômico|Concentração em 'Demais' empresas|Percentual (%)|—
E11|Econômico|Participação das compras com margem de preferência (valor)|Percentual (%)|—
E13|Econômico|Índice de Intensidade Tecnológica|Índice (escala 1–4, média ponderada)|Classificação OCDE/CNAE (Classificacao_OCDE_CNAE_Intensidade_Tecnológica.xlsx)
E14|Econômico|Participação das Compras de Defesa (frase exata do catálogo)|Percentual (%)|Catálogo de produtos de defesa (Catalogo_BID_Produtos_Organizado.xlsx)
E14_kw|Econômico|Participação das Compras de Defesa (palavras-chave — preliminar)|Percentual (%)|Catálogo BID — radicais/palavras-chave curados
E16|Econômico|Índice de Diferença entre o Valor Estimado e o Valor Homologado (baseline)|Percentual (%)|(homologado − estimado)/estimado; estimado = i_quantidade × i_valor_unitario_estimado
E16_trim_p95|Econômico|Índice de Diferença entre o Valor Estimado e o Valor Homologado (trimming p95)|Percentual (%)|Exclui itens com razão estimado/homologado > p95
E16_trim_iqr|Econômico|Índice de Diferença entre o Valor Estimado e o Valor Homologado (trimming 1,5×IQR superior)|Percentual (%)|Exclui itens com razão estimado/homologado > Q3 + 1,5·IQR
E17|Econômico|Índice de Intensidade das PDPs (Ministério da Saúde)|Percentual (%)|dados_PDPs.xlsx (PDPs vigentes)
E18|Econômico|Índice de Internalização Avançada das PDPs (Fase IV)|Percentual (%)|dados_PDPs.xlsx (PDPs vigentes/Fase IV)
E19|Econômico|Aplicação da Margem de Preferência por NCM elegível|Percentual (%)|lista_completa_ncm_margens.xlsx
E21|Econômico|CR5 — Concentração nos 5 maiores fornecedores|Percentual (%)|—
E22|Econômico|HHI Geográfico de Fornecedores (por Região)|Índice HHI (0,167–1)|—
E23|Econômico|Grau de Concentração do Sul (sede do fornecedor)|Percentual (%)|—
E24|Econômico|Grau de Concentração do Centro-Oeste (sede do fornecedor)|Percentual (%)|—
E25|Econômico|CR4 Estadual — 4 UFs mais representativas|Percentual (%)|—
E26|Econômico|Participação de Pessoas Físicas nas contratações|Percentual (%)|—
S1|Social|Participação de OSCs|Percentual (%)|—
S2|Social|Participação de Cooperativas|Percentual (%)|—
S3_10pct|Social|QL Igualdade Salarial de Gênero — micro (principais top 10%)|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S3_20pct|Social|QL Igualdade Salarial de Gênero — micro (principais top 20%)|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S4|Social|QL Participação Feminina na força de trabalho|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S6|Social|QL Representatividade de Gênero na direção|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S7|Social|QL Inclusão Racial dos fornecedores|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S8|Social|QL Igualdade Salarial Racial|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S9|Social|QL Representatividade Negra em cargos de chefia|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S11|Social|Participação da Agricultura Familiar / total homologado|Percentual (%)|Amparo legal do próprio BDNCP (Lei 14.628/2023 Art.4º; Lei 11.947/2009 Art.14§1º)
S13|Social|Índice de Focalização em Empresas Inclusivas|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S14_10pct|Social|QL Formalização Ampliada — campeãs (top 10%)|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S14_20pct|Social|QL Formalização Ampliada — campeãs (top 20%)|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S15|Social|Participação da Agricultura Familiar / total de alimentos|Percentual (%)|Amparo legal BDNCP + códigos gêneros alimentícios.xlsx (CATMAT)
S16|Social|QL Igualdade Salarial de Gênero — ME/EPP|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S17|Social|QL Igualdade Salarial de Gênero — Demais|Índice / Quociente Locacional|RAIS Identificada (por CNPJ)
S18|Social|Participação de Cooperativas e OSCs|Percentual (%)|—
P_familiar_indig_quil_ass|Social|Fornecedores AF/indígenas/quilombolas/assentados nas compras de alimentos|Percentual (%) — contratos|BDNCP (razão social) + códigos gêneros alimentícios.xlsx
Inclusao_Equidade|Social|Contratos com menção a inclusão e equidade|Percentual (%) — contratos|BDNCP (texto) + planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx
A1|Ambiental|Participação de Tecnologias Limpas|Percentual (%)|Códigos CATMAT/CATSER curados (códigos para calculo indicadores ambientais.xlsx)
A2|Ambiental|Participação da Economia Circular|Percentual (%)|Códigos ambientais curados (idem)
A3|Ambiental|Monitoramento e Gestão Ambiental e Territorial|Percentual (%)|Códigos ambientais curados (idem)
A4|Ambiental|Contratações voltadas à Regeneração Ambiental|Percentual (%)|Códigos ambientais curados (idem)
A5|Ambiental|Compras associadas à Mitigação Climática|Percentual (%)|Códigos ambientais curados (idem)
A6|Ambiental|Compras voltadas à Adaptação Climática|Percentual (%)|Códigos ambientais curados (idem)
A7|Ambiental|Mitigação/Adaptação/Resiliência nas Compras Verdes|Percentual (%)|Códigos ambientais curados (idem)
A8|Ambiental|Energia Renovável nas Compras Verdes|Percentual (%)|Códigos ambientais curados (idem)
A9|Ambiental|HHI Regional das Compras Verdes|Índice HHI|Códigos ambientais curados (idem)
A10|Ambiental|Conteúdo Reciclado (sobre eixo Economia Circular)|Percentual (%)|Códigos ambientais curados (idem)
A11|Ambiental|Participação de Produtos da Bioeconomia|Percentual (%)|Códigos ambientais curados (idem)
A12|Ambiental|Participação de Produtos da Bioindústria|Percentual (%)|Códigos ambientais curados (idem)
G1|Gestão|Tempo Médio de Conclusão das Contratações|Dias|—
G3|Gestão|Taxa de Licitações Desertas|Percentual (%)|—
G4|Gestão|Taxa de Licitações Fracassadas|Percentual (%)|—
G5|Gestão|Adoção da Margem de Preferência em editais|Percentual (%)|—
G6|Gestão|Índice de Sucesso das Licitações|Percentual (%)|—
G10|Gestão|Índice de Utilização do SRP|Percentual (%)|—
G11|Gestão|Participação do Pregão no valor homologado|Percentual (%)|—
G12|Gestão|Participação da Concorrência no valor homologado|Percentual (%)|—
G13|Gestão|Participação da Dispensa no valor homologado|Percentual (%)|—
G14|Gestão|Participação da Inexigibilidade no valor homologado|Percentual (%)|—
G15|Gestão|Taxa de Licitações Desertas — Pregão|Percentual (%)|—
G16|Gestão|Taxa de Licitações Desertas — Concorrência|Percentual (%)|—
G17|Gestão|Taxa de Licitações Fracassadas — Pregão|Percentual (%)|—
G18|Gestão|Taxa de Licitações Fracassadas — Concorrência|Percentual (%)|—
G19|Gestão|Taxa de Sucesso — Pregão|Percentual (%)|—
G20|Gestão|Taxa de Sucesso — Concorrência|Percentual (%)|—"

dic <- read.csv(text = dic_txt, sep = "|", header = TRUE, stringsAsFactors = FALSE,
                strip.white = TRUE, encoding = "UTF-8", check.names = FALSE)

cat(sprintf("Dicionário de apresentação: %d indicadores\n", nrow(dic)))

# ── Leitura dos valores consolidados ─────────────────────────────────────────
cam <- file.path(dir_ind, "lista_indicadores_consolidada.xlsx")
if (!file_exists(cam))
  stop(paste("Não encontrado:", cam, "\nRode 09_consolida_indicadores.R antes."))

val <- as.data.frame(read_excel(cam, sheet = "Indicadores_valores"))
names(val) <- c("script", "eixo", "cod", "indicador", "categoria", "ano", "valor", "unidade")
val$ano <- as.integer(val$ano)

# Código sem entrada no dicionário indica catálogo desatualizado — avisa e segue.
faltando <- setdiff(unique(val$cod), dic$cod)
if (length(faltando))
  warning("Sem entrada no dicionário (não entram na planilha): ",
          paste(faltando, collapse = ", "))

# ── Montagem: uma linha por indicador × categoria, anos em colunas ───────────
val$chave <- ifelse(val$categoria == "(geral)", val$cod,
                    paste(val$cod, val$categoria, sep = " @ "))

linhas <- lapply(unique(val$chave), function(k) {
  bloco <- val[val$chave == k, ]
  cod   <- bloco$cod[1]
  d     <- dic[dic$cod == cod, ]
  if (!nrow(d)) return(NULL)
  categoria <- bloco$categoria[1]
  nome <- if (categoria == "(geral)") d$nome else paste(d$nome, categoria, sep = " — ")
  v <- sapply(ANOS, function(a) {
    x <- bloco$valor[bloco$ano == a]
    if (length(x)) as.numeric(x[1]) else NA_real_
  })
  data.frame(
    ordem_eixo           = d$eixo,
    "Código"             = cod,
    "Indicador"          = nome,
    "Métrica"            = d$metrica,
    "Valor 2023"         = v[1],
    "Valor 2024"         = v[2],
    "Valor 2025"         = v[3],
    "Fonte principal"    = FONTE_PRINCIPAL,
    "Fonte complementar" = d$fonte_complementar,
    stringsAsFactors = FALSE, check.names = FALSE
  )
})
tab <- do.call(rbind, Filter(Negate(is.null), linhas))

# Ordena dentro de cada eixo: primeiro os códigos canônicos (letra + número),
# na ordem numérica — E3 antes de E10 —, e depois os códigos textuais
# (P_familiar_indig_quil_ass, Inclusao_Equidade), ao final, como na entrega
# anterior. Indicadores com categoria mantêm-se agrupados sob o mesmo código.
codigos  <- tab[["Código"]]
canonico <- grepl("^[A-Za-z]+[0-9]+", codigos)
prefixo  <- ifelse(canonico, sub("^([A-Za-z]+).*", "\\1", codigos), codigos)
numero   <- suppressWarnings(as.numeric(sub("^[A-Za-z]+([0-9]+).*", "\\1", codigos)))
numero[is.na(numero)] <- 0

tab <- tab[order(tab$ordem_eixo,
                 !canonico,          # canônicos primeiro, textuais depois
                 prefixo, numero, codigos, tab[["Indicador"]]), ]

# ── Exportação: uma aba por eixo, valores numéricos com 4 casas ──────────────
EIXOS <- c("Econômico", "Social", "Ambiental", "Gestão")

wb <- createWorkbook()
est_cab <- createStyle(textDecoration = "bold", halign = "center", valign = "center",
                       fgFill = "#D9E1F2", border = "TopBottomLeftRight", wrapText = TRUE)
est_num <- createStyle(numFmt = "0.0000", halign = "right")
est_txt <- createStyle(valign = "top", wrapText = TRUE)

for (e in EIXOS) {
  df <- tab[tab$ordem_eixo == e, setdiff(names(tab), "ordem_eixo"), drop = FALSE]
  addWorksheet(wb, e)
  writeData(wb, e, df, headerStyle = est_cab)
  n <- nrow(df)
  addStyle(wb, e, est_txt, rows = 2:(n + 1), cols = c(1:3, 7:8), gridExpand = TRUE, stack = TRUE)
  addStyle(wb, e, est_num, rows = 2:(n + 1), cols = 4:6,         gridExpand = TRUE, stack = TRUE)
  setColWidths(wb, e, cols = 1:8, widths = c(14, 62, 34, 13, 13, 13, 48, 48))
  freezePane(wb, e, firstActiveRow = 2)
  cat(sprintf("  %-12s %2d linhas\n", e, n))
}

xlsx_out <- file.path(dir_ind, "indicadores_total.xlsx")
saveWorkbook(wb, xlsx_out, overwrite = TRUE)

cat(sprintf("\n[ok] Planilha de entrega: %s (%d linhas)\n", xlsx_out, nrow(tab)))
