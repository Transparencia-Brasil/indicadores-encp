# ============================================================
# 07 tabulacoes_data_resultado.R
# Tabulações de compras homologadas (valor total homologado por item),
# filtrando por YEAR(r_data_resultado), para os anos de 2023, 2024 e 2025.
#
# Gera DUAS saídas XLSX:
#   (A) GERAL  — todas as tabulações sobre a base completa (todos os poderes/esferas)
#   (B) EXECUTIVO FEDERAL — mesmas tabulações informativas, filtradas a
#       c_orgao_entidade_poder_id = 'E' e c_orgao_entidade_esfera_id = 'F'
#       (omite Poder, Esfera e Poder×Esfera, que ficariam triviais)
#
# Cada tabela traz, por ano, Valor (R$), % sobre o total e % sobre o PIB,
# além de uma linha "Total" e uma linha "PIB (referência)".
#
# Filtro:    OutMGI = 0 AND YEAR(r_data_resultado) IN (2023, 2024, 2025)
# Entrada:   dados/bdncp_tratado.parquet
# Valor:     r_valor_total_homologado (resultado por item; soma direta).
# ============================================================

library(DBI)
library(duckdb)
library(fs)
library(glue)
library(here)
library(openxlsx)

# ---- Configurações ----
ANOS <- c(2023L, 2024L, 2025L)

# PIB por ano — R$ milhões, valores correntes, IBGE Tabela 2072 (SIDRA),
# conforme comunicados oficiais do IBGE:
#   2023 R$ 10,9 tri | 2024 R$ 11,7 tri | 2025 R$ 12,7 tri
PIB_ANO <- c("2023" = 10856100, "2024" = 11744700, "2025" = 12700000)

dir_diag  <- here("tasks", "tabulacoes-preliminares", "outputs")
dir_create(dir_diag)

pqt_trat_path <- here("dados", "bdncp_tratado.parquet")
pqt_trat_sql  <- normalizePath(pqt_trat_path, winslash = "/", mustWork = FALSE)

if (!file_exists(pqt_trat_path)) {
  stop(glue("Arquivo não encontrado: {pqt_trat_path}\nRode o script 06_tratamento_bdncp.R primeiro."))
}

cat("\n==== FASE 1: Conexão ao bdncp_tratado ====\n")

con <- dbConnect(duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

dbExecute(con, glue("
  CREATE VIEW bdncp AS
  SELECT * FROM read_parquet('{pqt_trat_sql}', union_by_name=true)
"))

n_check <- dbGetQuery(con, "SELECT COUNT(*) AS n FROM bdncp")$n
cat(glue("[ok] bdncp_tratado carregado: {format(n_check, big.mark='.')} registros\n\n"))

colunas_disponiveis <- dbGetQuery(con, "DESCRIBE bdncp")$column_name
req_cols <- c("r_data_resultado", "r_valor_total_homologado",
              "r_porte_fornecedor_nome", "r_natureza_juridica_nome")
faltantes <- setdiff(req_cols, colunas_disponiveis)
if (length(faltantes) > 0) {
  stop(paste("Colunas ausentes no bdncp_tratado:", paste(faltantes, collapse = ", ")))
}
cat("[ok] Colunas necessárias encontradas\n\n")

# ---- Fase 2: Configuração de colunas ----
cat("==== FASE 2: Configuração de colunas ====\n")

col_poder_id   <- "c_orgao_entidade_poder_id"
col_esfera_id  <- "c_orgao_entidade_esfera_id"
col_uf         <- "c_unidade_orgao_uf_sigla"
col_modalidade <- "c_modalidade_nome"
col_natureza   <- "i_material_ou_servico_nome"
col_porte      <- "r_porte_fornecedor_nome"
col_natjur     <- "COALESCE(r_natureza_juridica_nome, 'Não informado (nulo)')"

cat("  [ok] colunas de dimensão definidas\n\n")

# ---- Fase 3: Funções auxiliares ----
cat("==== FASE 3: Funções auxiliares ====\n")

# Agregado (dimensão × valor) para UM ano, com filtro extra opcional.
agregar_dim_ano <- function(col_dim, ano, filtro_extra = "", mapear_func = NULL) {
  sql <- glue(
    "SELECT {col_dim} AS dimensao,",
    "       SUM(r_valor_total_homologado) AS total",
    "  FROM bdncp",
    "  WHERE OutMGI = 0 AND YEAR(r_data_resultado) = {ano} {filtro_extra}",
    "  GROUP BY {col_dim}"
  )
  res <- dbGetQuery(con, sql)
  res$dimensao <- as.character(res$dimensao)
  if (!is.null(mapear_func)) res$dimensao <- mapear_func(res$dimensao)
  # se o mapeamento colapsar categorias (ex.: NAs -> "Não informado"), reagrega
  res <- aggregate(total ~ dimensao, data = res, FUN = function(x) sum(x, na.rm = TRUE))
  res
}

# Monta a tabela multi-ano (anos lado a lado) para uma dimensão simples.
# Colunas de saída: Categoria | Valor {ano} | Pct_Total {ano} | Pct_PIB {ano} | ...
# + linha Total e linha PIB (referência) por bloco de ano.
tabela_multi_ano <- function(col_dim, filtro_extra = "", mapear_func = NULL,
                             ordenar_por = "2024") {
  aggs <- lapply(ANOS, function(a)
    agregar_dim_ano(col_dim, a, filtro_extra, mapear_func))
  names(aggs) <- as.character(ANOS)

  # union de categorias
  cats <- unique(unlist(lapply(aggs, function(d) d$dimensao)))
  cats <- cats[!is.na(cats)]

  base <- data.frame(Categoria = cats, stringsAsFactors = FALSE)
  totais_ano <- setNames(numeric(length(ANOS)), as.character(ANOS))

  for (a in as.character(ANOS)) {
    d <- aggs[[a]]
    v <- d$total[match(base$Categoria, d$dimensao)]
    v[is.na(v)] <- 0
    total_ano <- sum(v, na.rm = TRUE)
    totais_ano[a] <- total_ano
    base[[glue("Valor_{a}")]]      <- v
    base[[glue("Pct_Total_{a}")]]  <- if (total_ano > 0) v / total_ano * 100 else rep(NA_real_, length(v))
    base[[glue("Pct_PIB_{a}")]]    <- (v / 1e6 / PIB_ANO[a]) * 100
  }

  # ordenação por valor do ano de referência (desc)
  ord_col <- glue("Valor_{ordenar_por}")
  if (ord_col %in% names(base)) base <- base[order(-base[[ord_col]]), ]

  # linha Total
  lin_total <- data.frame(Categoria = "Total", stringsAsFactors = FALSE)
  for (a in as.character(ANOS)) {
    lin_total[[glue("Valor_{a}")]]     <- totais_ano[a]
    lin_total[[glue("Pct_Total_{a}")]] <- 100.0
    lin_total[[glue("Pct_PIB_{a}")]]   <- (totais_ano[a] / 1e6 / PIB_ANO[a]) * 100
  }

  # linha PIB (referência) — Valor = PIB do ano (R$ milhões); %PIB = 100
  lin_pib <- data.frame(Categoria = "PIB (referência)", stringsAsFactors = FALSE)
  for (a in as.character(ANOS)) {
    lin_pib[[glue("Valor_{a}")]]     <- PIB_ANO[a]
    lin_pib[[glue("Pct_Total_{a}")]] <- NA_real_
    lin_pib[[glue("Pct_PIB_{a}")]]   <- 100.0
  }

  rbind(base, lin_total, lin_pib)
}

# Poder × Esfera (hierárquico) multi-ano.
tabela_poder_esfera <- function(filtro_extra = "") {
  # agregados por ano
  aggs <- lapply(ANOS, function(a) {
    sql <- glue(
      "SELECT {col_poder_id} AS poder, {col_esfera_id} AS esfera,",
      "       SUM(r_valor_total_homologado) AS total",
      "  FROM bdncp",
      "  WHERE OutMGI = 0 AND YEAR(r_data_resultado) = {a} {filtro_extra}",
      "  GROUP BY {col_poder_id}, {col_esfera_id}"
    )
    d <- dbGetQuery(con, sql)
    # valores BRUTOS da base (E/J/L/N e F/E/M/D/N), sem mapeamento
    d$poder  <- as.character(d$poder)
    d$esfera <- as.character(d$esfera)
    d
  })
  names(aggs) <- as.character(ANOS)

  # ordem dos poderes (códigos brutos)
  ordem_poder <- c("E", "J", "L", "N")
  todos_poderes <- unique(unlist(lapply(aggs, function(d) d$poder)))
  poderes <- c(intersect(ordem_poder, todos_poderes), setdiff(todos_poderes, ordem_poder))

  totais_ano <- setNames(sapply(as.character(ANOS), function(a) sum(aggs[[a]]$total, na.rm = TRUE)),
                         as.character(ANOS))

  val_ano <- function(a, poder, esfera = NULL) {
    d <- aggs[[a]]
    if (is.null(esfera)) v <- sum(d$total[d$poder == poder], na.rm = TRUE)
    else                 v <- sum(d$total[d$poder == poder & d$esfera == esfera], na.rm = TRUE)
    if (length(v) == 0) 0 else v
  }

  linha <- function(cat, getter) {
    row <- data.frame(Categoria = cat, stringsAsFactors = FALSE)
    for (a in as.character(ANOS)) {
      v <- getter(a)
      row[[glue("Valor_{a}")]]     <- v
      row[[glue("Pct_Total_{a}")]] <- ifelse(totais_ano[a] > 0, v / totais_ano[a] * 100, NA_real_)
      row[[glue("Pct_PIB_{a}")]]   <- (v / 1e6 / PIB_ANO[a]) * 100
    }
    row
  }

  linhas <- list()
  for (pod in poderes) {
    linhas[[length(linhas) + 1]] <- linha(pod, function(a) val_ano(a, pod))
    # esferas ordenadas pelo valor do ano de referência (2024)
    esf_pod <- unique(unlist(lapply(aggs, function(d) d$esfera[d$poder == pod])))
    esf_val <- sapply(esf_pod, function(e) val_ano("2024", pod, e))
    esf_pod <- esf_pod[order(-esf_val)]
    for (esf in esf_pod) {
      local({
        p <- pod; e <- esf
        linhas[[length(linhas) + 1]] <<- linha(paste0("   ", e), function(a) val_ano(a, p, e))
      })
    }
  }
  corpo <- do.call(rbind, linhas)

  lin_total <- data.frame(Categoria = "Total", stringsAsFactors = FALSE)
  lin_pib   <- data.frame(Categoria = "PIB (referência)", stringsAsFactors = FALSE)
  for (a in as.character(ANOS)) {
    lin_total[[glue("Valor_{a}")]]     <- totais_ano[a]
    lin_total[[glue("Pct_Total_{a}")]] <- 100.0
    lin_total[[glue("Pct_PIB_{a}")]]   <- (totais_ano[a] / 1e6 / PIB_ANO[a]) * 100
    lin_pib[[glue("Valor_{a}")]]       <- PIB_ANO[a]
    lin_pib[[glue("Pct_Total_{a}")]]   <- NA_real_
    lin_pib[[glue("Pct_PIB_{a}")]]     <- 100.0
  }
  rbind(corpo, lin_total, lin_pib)
}

cat("[ok] Funções definidas\n\n")

# ---- Fase 4: Gerar as tabelas ----
cat("==== FASE 4: Tabulações (2023-2025) ====\n")

# Filtro extra do Executivo Federal
EF <- glue("AND {col_poder_id} = 'E' AND {col_esfera_id} = 'F'")

# Poder e Esfera: valores BRUTOS da base (códigos E/J/L/N e F/E/M/D/N),
# exatamente como gravados no BDNCP — sem mapeamento para nomes.
cat("  [Geral] Poder... ");            g_poder     <- tabela_multi_ano(col_poder_id);                               cat("ok\n")
cat("  [Geral] Esfera... ");           g_esfera    <- tabela_multi_ano(col_esfera_id);                              cat("ok\n")
cat("  [Geral] Natureza da compra... "); g_natureza <- tabela_multi_ano(col_natureza);                              cat("ok\n")
cat("  [Geral] Porte... ");            g_porte     <- tabela_multi_ano(col_porte);                                  cat("ok\n")
cat("  [Geral] Natureza Jurídica... "); g_natjur   <- tabela_multi_ano(col_natjur);                                 cat("ok\n")
cat("  [Geral] UF... ");               g_uf        <- tabela_multi_ano(col_uf);                                     cat("ok\n")
cat("  [Geral] Modalidade... ");       g_modal     <- tabela_multi_ano(col_modalidade);                             cat("ok\n")
cat("  [Geral] Poder × Esfera... ");   g_pod_esf   <- tabela_poder_esfera();                                        cat("ok\n")

cat("  [EF] Natureza da compra... ");  e_natureza  <- tabela_multi_ano(col_natureza,   filtro_extra = EF);          cat("ok\n")
cat("  [EF] Porte... ");               e_porte     <- tabela_multi_ano(col_porte,      filtro_extra = EF);          cat("ok\n")
cat("  [EF] Natureza Jurídica... ");   e_natjur    <- tabela_multi_ano(col_natjur,     filtro_extra = EF);          cat("ok\n")
cat("  [EF] UF... ");                  e_uf        <- tabela_multi_ano(col_uf,         filtro_extra = EF);          cat("ok\n")
cat("  [EF] Modalidade... ");          e_modal     <- tabela_multi_ano(col_modalidade, filtro_extra = EF);          cat("ok\n\n")

# ---- Fase 5: Estatísticas de cobertura ----
cat("==== FASE 5: Estatísticas de cobertura ====\n")
for (a in ANOS) {
  n_contr <- dbGetQuery(con, glue(
    "SELECT COUNT(DISTINCT i_id_compra) AS n FROM bdncp",
    " WHERE OutMGI = 0 AND YEAR(r_data_resultado) = {a}"))$n
  vtot <- dbGetQuery(con, glue(
    "SELECT SUM(r_valor_total_homologado) AS total FROM bdncp",
    " WHERE OutMGI = 0 AND YEAR(r_data_resultado) = {a}"))$total
  cat(glue("{a}: {format(n_contr, big.mark='.')} contratações | ",
           "R$ {format(round(vtot/1e6, 0), big.mark='.', decimal.mark=',')} mi | ",
           "{format(round(100*vtot/(PIB_ANO[as.character(a)]*1e6), 2), decimal.mark=',')}% do PIB\n"))
}
cat("\n")

# ---- Fase 6: Exportar Excel ----
cat("==== FASE 6: Exportação para Excel ====\n")

n_anos <- length(ANOS)

add_table_sheet <- function(wb, sheet_name, df) {
  addWorksheet(wb, sheet_name)
  writeData(wb, sheet_name, df)

  # colunas: 1 = Categoria; depois blocos de 3 por ano (Valor, Pct_Total, Pct_PIB)
  col_valor <- 1 + seq(1, by = 3, length.out = n_anos)   # 2, 5, 8, ...
  col_pct   <- sort(c(col_valor + 1, col_valor + 2))       # 3,4, 6,7, ...

  if (nrow(df) > 2) {
    linhas_dados <- 2:(nrow(df))   # inclui Total e PIB (formatação numérica ok)
    for (cv in col_valor)
      addStyle(wb, sheet_name, createStyle(numFmt = "#,##0.00"),
               rows = linhas_dados, cols = cv, gridExpand = TRUE)
    for (cp in col_pct)
      addStyle(wb, sheet_name, createStyle(numFmt = "0.0"),
               rows = linhas_dados, cols = cp, gridExpand = TRUE)
  }

  setColWidths(wb, sheet_name, cols = 1, widths = 40)
  setColWidths(wb, sheet_name, cols = 2:(1 + 3 * n_anos), widths = 16)
}

# (A) Arquivo GERAL
arq_geral <- path(dir_diag, "tabulacoes_preliminares_data_resultado_2023_2025.xlsx")
wb <- createWorkbook()
add_table_sheet(wb, "01_Poder",           g_poder)
add_table_sheet(wb, "02_Esfera",          g_esfera)
add_table_sheet(wb, "03_Natureza",        g_natureza)
add_table_sheet(wb, "04_Porte",           g_porte)
add_table_sheet(wb, "05_Natureza_Jurid",  g_natjur)
add_table_sheet(wb, "06_UF",              g_uf)
add_table_sheet(wb, "07_Modalidade",      g_modal)
add_table_sheet(wb, "08_Poder_Esfera",    g_pod_esf)
saveWorkbook(wb, arq_geral, overwrite = TRUE)
cat(glue("[ok] Excel GERAL salvo: {arq_geral}\n"))

# (B) Arquivo EXECUTIVO FEDERAL
# 1ª aba = cruzamento Poder × Esfera GERAL (todos os poderes/esferas), como
# contexto — mostra onde o recorte Executivo/Federal (E–F) se situa no todo.
# As demais abas são as tabulações informativas filtradas ao Executivo Federal.
arq_ef <- path(dir_diag, "tabulacoes_preliminares_data_resultado_2023_2025_executivo_federal.xlsx")
wb_ef <- createWorkbook()
add_table_sheet(wb_ef, "01_Poder_Esfera",   g_pod_esf)
add_table_sheet(wb_ef, "02_Natureza",       e_natureza)
add_table_sheet(wb_ef, "03_Porte",          e_porte)
add_table_sheet(wb_ef, "04_Natureza_Jurid", e_natjur)
add_table_sheet(wb_ef, "05_UF",             e_uf)
add_table_sheet(wb_ef, "06_Modalidade",     e_modal)
saveWorkbook(wb_ef, arq_ef, overwrite = TRUE)
cat(glue("[ok] Excel EXEC. FEDERAL salvo: {arq_ef}\n\n"))

cat("==== RESUMO ====\n")
cat(glue("Anos: {paste(ANOS, collapse=', ')}\n"))
cat("PIB de referência (R$ milhões, IBGE Tabela 2072):\n")
for (a in as.character(ANOS)) cat(glue("  {a}: {format(PIB_ANO[a], big.mark='.', decimal.mark=',')}\n"))
cat(glue("Geral: 8 tabulações (Poder, Esfera, Natureza, Porte, Nat.Jurídica, UF, Modalidade, Poder×Esfera)\n"))
cat(glue("Exec. Federal: 5 tabulações (Natureza, Porte, Nat.Jurídica, UF, Modalidade)\n"))
cat(glue("Arquivos: {arq_geral}\n          {arq_ef}\n"))

# ---- Fase 7: Exportar amostra da base ----
cat("\n==== FASE 7: Exportação das 1000 primeiras linhas do BDNCP ====\n")

arq_amostra <- path(dir_diag, "bdncp_amostra_1000_data_resultado.xlsx")
tryCatch({
  anos_sql <- paste(ANOS, collapse = ", ")
  amostra <- dbGetQuery(con, glue(
    "SELECT * FROM bdncp WHERE YEAR(r_data_resultado) IN ({anos_sql}) LIMIT 1000"))
  wb_am <- createWorkbook()
  addWorksheet(wb_am, "bdncp_1000")
  writeData(wb_am, "bdncp_1000", amostra)
  setColWidths(wb_am, "bdncp_1000", cols = seq_len(ncol(amostra)), widths = "auto")
  saveWorkbook(wb_am, arq_amostra, overwrite = TRUE)
  cat(glue("[ok] Amostra salva: {arq_amostra} ({nrow(amostra)} linhas × {ncol(amostra)} colunas)\n\n"))
}, error = function(e) {
  cat(glue("[erro] Falha ao salvar amostra: {conditionMessage(e)}\n"))
})

cat("\n[fim] Script 07 (tabulações data_resultado, 2023-2025) concluído.\n")
