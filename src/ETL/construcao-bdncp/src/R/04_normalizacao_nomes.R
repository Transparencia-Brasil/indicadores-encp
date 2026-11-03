# ============================================================
# 04_normalizacao_nomes.R
# Diagnóstico e normalização de nomes de colunas dos Parquets.
#
# BLOCO 1 — Diagnóstico de divergência de nomes de colunas
#   Lê apenas os metadados (schema) de cada parquet por família
#   e ano (contratações, itens, resultados), compara os nomes
#   de colunas entre os anos e classifica cada coluna como:
#     "estavel"              — presente em todos os anos disponíveis
#     "candidata_renomeacao" — nome muito similar ao de outra coluna
#                              com padrão complementar de presença
#                              (prováveis renomeações entre anos)
#     "parcial"              — presente em >1 ano, mas não em todos
#     "isolada"              — presente em apenas 1 ano
#   Saída: src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_colunas.xlsx
#
# BLOCO 2 — Normalização de nomes de colunas (alta confiança)
#   Aplica as renomeações identificadas no Bloco 1, criando cópias
#   normalizadas dos parquets em dados/TESTE/parquet_normalizado/.
#   Os arquivos originais em dados/parquet/ são preservados.
#
# Nota: os Blocos 3 (duplicatas) e 4 (OutMGI) foram movidos
# para o script 06_tratamento_bdncp.R, que opera sobre a base
# unificada gerada pelo script 05_construir_bdncp.R.
# ============================================================

# ---- Dependências (instala se ausente) ----------------------
pkgs_necessarios <- c("DBI", "duckdb", "dplyr", "purrr", "fs",
                      "glue", "here", "openxlsx", "stringdist")
ausentes <- pkgs_necessarios[
  !sapply(pkgs_necessarios, requireNamespace, quietly = TRUE)
]
if (length(ausentes)) {
  message("Instalando pacotes ausentes: ", paste(ausentes, collapse = ", "))
  install.packages(ausentes)
}

library(DBI);        library(duckdb)
library(dplyr);      library(purrr)
library(fs);         library(glue)
library(here);       library(openxlsx)
library(stringdist)

# ---- Configurações ------------------------------------------
anos     <- c(2021L, 2022L, 2023L, 2024L, 2025L)
familias <- c("contratacoes", "itens", "resultados")

# Sufixos conhecidos que indicam renomeação (ex.: col_new = col_old + "_pncp")
SUFIXOS_CONHECIDOS <- c("_pncp", "_resumida")

# Limiares Jaro-Winkler por camada de confiança
LIMIAR_JW_MEDIA <- 0.90
LIMIAR_JW_BAIXA <- 0.80

dir_parquet <- here("dados", "parquet")
dir_diag    <- here("src", "ETL", "construcao-bdncp", "outputs", "diagnosticos")
dir_create(dir_diag)

con <- dbConnect(duckdb::duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

# ================================================================
# BLOCO 1 — Diagnóstico de divergência de nomes de colunas
# ================================================================
sep <- strrep("=", 60)
cat(glue("\n{sep}\nBLOCO 1: Diagnóstico de colunas por família e ano\n{sep}\n\n"))

# ---- 1.1 Coletar schema sem carregar dados na RAM --------------
coletar_schema <- function(familia) {
  cat(glue("  [{familia}] lendo schemas...\n"))

  map_dfr(anos, function(ano) {
    pqt_path <- path(dir_parquet, familia, glue("ano={ano}"), "dados.parquet")
    pqt_sql  <- normalizePath(pqt_path, winslash = "/", mustWork = FALSE)

    if (!file_exists(pqt_path)) {
      message(glue("    [faltando] {pqt_path}"))
      return(NULL)
    }

    df <- dbGetQuery(con, glue("DESCRIBE SELECT * FROM read_parquet('{pqt_sql}')"))
    df <- df[df$column_name != "ano", ]

    data.frame(
      familia   = familia,
      ano       = ano,
      coluna    = df$column_name,
      tipo_dado = df$column_type,
      stringsAsFactors = FALSE
    )
  })
}

schemas <- map_dfr(familias, coletar_schema)

cat(glue(
  "\n  Total coletado: {nrow(schemas)} registros ",
  "(família × ano × coluna).\n\n"
))

# ---- 1.2 Matriz de presença por família ------------------------
construir_matriz <- function(familia) {
  df       <- schemas[schemas$familia == familia, ]
  anos_fam <- sort(unique(df$ano))
  n_total  <- length(anos_fam)
  all_cols <- sort(unique(df$coluna))

  tipo_freq <- sapply(all_cols, function(col) {
    x <- df$tipo_dado[df$coluna == col]
    names(sort(table(x), decreasing = TRUE))[1]
  })

  mat <- data.frame(
    coluna    = all_cols,
    tipo_dado = unname(tipo_freq),
    stringsAsFactors = FALSE
  )

  for (a in anos_fam) {
    mat[[as.character(a)]] <- mat$coluna %in% df$coluna[df$ano == a]
  }

  ano_cols   <- as.character(anos_fam)
  mat$n_anos <- rowSums(mat[, ano_cols, drop = FALSE])
  mat$status <- ifelse(mat$n_anos == n_total, "estavel",
                ifelse(mat$n_anos == 1,        "isolada", "parcial"))

  mat$confianca      <- NA_character_
  mat$par_candidato  <- NA_character_
  mat$similaridade   <- NA_real_
  mat$forma_sugerida <- NA_character_

  mat[order(-mat$n_anos, mat$coluna), ]
}

matrizes <- setNames(lapply(familias, construir_matriz), familias)

# ---- 1.3 Detectar candidatos a renomeação ----------------------
detectar_pares <- function(familia) {
  mat      <- matrizes[[familia]]
  df_fam   <- schemas[schemas$familia == familia, ]
  anos_fam <- sort(unique(df_fam$ano))
  n_total  <- length(anos_fam)
  ano_cols <- as.character(anos_fam)

  nao_est <- mat[mat$n_anos < n_total, , drop = FALSE]
  if (nrow(nao_est) < 2) return(NULL)

  pares <- list()

  for (i in seq_len(nrow(nao_est) - 1)) {
    for (j in seq(i + 1, nrow(nao_est))) {
      col_a <- nao_est$coluna[i]
      col_b <- nao_est$coluna[j]

      anos_a <- anos_fam[as.logical(nao_est[i, ano_cols])]
      anos_b <- anos_fam[as.logical(nao_est[j, ano_cols])]

      if (length(intersect(anos_a, anos_b)) > 0) next

      sim <- 1 - stringdist::stringdist(col_a, col_b, method = "jw")

      confianca <- NA_character_
      motivo    <- NA_character_

      for (suf in SUFIXOS_CONHECIDOS) {
        if (col_b == paste0(col_a, suf) || col_a == paste0(col_b, suf)) {
          confianca <- "alta"
          motivo <- glue("Sufixo confirmado: {suf}")
          break
        }
      }

      if (is.na(confianca) && sim >= LIMIAR_JW_MEDIA) {
        eh_prefixo <- startsWith(col_b, col_a) || startsWith(col_a, col_b)
        separacao_temporal <- max(anos_a) < min(anos_b) || max(anos_b) < min(anos_a)
        if (eh_prefixo && separacao_temporal) {
          confianca <- "media"
          motivo <- glue("Prefixo + separação temporal (JW={round(sim,3)})")
        }
      }

      if (is.na(confianca) && sim >= LIMIAR_JW_BAIXA) {
        confianca <- "baixa"
        motivo <- glue("Apenas similaridade alta (JW={round(sim,3)})")
      }

      if (is.na(confianca)) next

      if (nchar(col_a) < nchar(col_b)) {
        forma <- col_a
      } else if (nchar(col_b) < nchar(col_a)) {
        forma <- col_b
      } else {
        entrada_a <- if (length(anos_a)) min(anos_a) else Inf
        entrada_b <- if (length(anos_b)) min(anos_b) else Inf
        forma <- if (entrada_a <= entrada_b) col_a else col_b
      }

      pares[[length(pares) + 1]] <- data.frame(
        familia           = familia,
        coluna_a          = col_a,
        anos_a            = paste(anos_a, collapse = ", "),
        coluna_b          = col_b,
        anos_b            = paste(anos_b, collapse = ", "),
        similaridade_jw   = round(sim,  4),
        confianca         = confianca,
        motivo            = motivo,
        forma_sugerida    = forma,
        decisao           = "",
        stringsAsFactors  = FALSE
      )
    }
  }

  if (!length(pares)) return(NULL)
  res <- do.call(rbind, pares)
  ordem_conf <- c("alta" = 3, "media" = 2, "baixa" = 1)
  res$conf_num <- ordem_conf[res$confianca]
  res[order(-res$conf_num, -res$similaridade_jw),
      setdiff(names(res), "conf_num")]
}

cat("Detectando candidatos a renomeação...\n")
cands_list <- lapply(familias, detectar_pares)
cands_all  <- do.call(rbind, Filter(Negate(is.null), cands_list))

if (!is.null(cands_all) && nrow(cands_all) > 0) {
  cat(glue(
    "  Total encontrado: {nrow(cands_all)} par(es)\n",
    "  - Alta confiança:    {sum(cands_all$confianca == 'alta')}\n",
    "  - Média confiança:   {sum(cands_all$confianca == 'media')}\n",
    "  - Baixa confiança:   {sum(cands_all$confianca == 'baixa')}\n\n"
  ))

  for (fam in familias) {
    cands_fam <- cands_all[cands_all$familia == fam &
                           cands_all$confianca %in% c("alta", "media"), ]
    if (!nrow(cands_fam)) next

    for (k in seq_len(nrow(cands_fam))) {
      ca <- cands_fam$coluna_a[k]
      cb <- cands_fam$coluna_b[k]
      fs <- cands_fam$forma_sugerida[k]
      si <- cands_fam$similaridade_jw[k]
      conf <- cands_fam$confianca[k]

      atualizar_linha <- function(col, par) {
        idx <- matrizes[[fam]]$coluna == col
        if (!any(idx) || matrizes[[fam]]$status[idx] == "estavel") return()
        matrizes[[fam]]$status[idx]         <<- "candidata_renomeacao"
        matrizes[[fam]]$confianca[idx]      <<- conf
        matrizes[[fam]]$par_candidato[idx]  <<- par
        matrizes[[fam]]$similaridade[idx]   <<- si
        matrizes[[fam]]$forma_sugerida[idx] <<- fs
      }

      atualizar_linha(ca, cb)
      atualizar_linha(cb, ca)
    }
  }
} else {
  cat("  Nenhum par detectado com confiança alta ou média.\n\n")
  cands_all <- data.frame(
    familia = character(), coluna_a = character(), anos_a = character(),
    coluna_b = character(), anos_b = character(),
    similaridade_jw = numeric(), confianca = character(),
    motivo = character(), forma_sugerida = character(),
    decisao = character(),
    stringsAsFactors = FALSE
  )
}

# ---- 1.4 Resumo geral ------------------------------------------
resumo <- do.call(rbind, lapply(familias, function(fam) {
  mat <- matrizes[[fam]]
  df  <- schemas[schemas$familia == fam, ]
  cand_alta <- sum(mat$status == "candidata_renomeacao" & mat$confianca == "alta", na.rm = TRUE)
  cand_media <- sum(mat$status == "candidata_renomeacao" & mat$confianca == "media", na.rm = TRUE)
  data.frame(
    familia                      = fam,
    anos_com_dados               = paste(sort(unique(df$ano)), collapse = ", "),
    total_colunas_unicas         = nrow(mat),
    estaveis                     = sum(mat$status == "estavel"),
    candidatos_renomeacao_alta   = cand_alta,
    candidatos_renomeacao_media  = cand_media,
    parciais                     = sum(mat$status == "parcial"),
    isoladas                     = sum(mat$status == "isolada"),
    stringsAsFactors             = FALSE
  )
}))

cat("Resumo por família:\n")
print(resumo, row.names = FALSE)
cat("\n")

# ---- 1.5 Exportar Excel ----------------------------------------
arq_saida <- path(dir_diag, "diagnostico_colunas.xlsx")
cat(glue("Exportando: {arq_saida}\n"))

tryCatch({
  wb <- createWorkbook()

  addWorksheet(wb, "00_resumo")
  writeData(wb, "00_resumo", resumo)

  for (i in seq_along(familias)) {
    fam  <- familias[i]
    nome <- sprintf("%02d_%s", i, fam)
    addWorksheet(wb, nome)
    writeData(wb, nome, matrizes[[fam]])
  }

  addWorksheet(wb, "04_candidatos_rename")
  writeData(wb, "04_candidatos_rename", cands_all)

  saveWorkbook(wb, arq_saida, overwrite = TRUE)
  cat(glue("[ok] Excel salvo: {arq_saida}\n\n"))
}, error = function(e) {
  cat(glue(
    "[erro] Falha ao salvar Excel: {conditionMessage(e)}\n",
    "       Feche o arquivo no Excel se estiver aberto e rode novamente.\n\n"
  ))
})

cat("[fim] Bloco 1 concluído.\n\n")

# ================================================================
# BLOCO 2 — Normalização de nomes de colunas (alta confiança)
# ================================================================
sep <- strrep("=", 60)
cat(glue("\n{sep}\nBLOCO 2: Normalização de nomes de colunas\n{sep}\n\n"))

CONFIANCAS_PARA_NORM <- c("alta")
dir_orig <- here("dados", "parquet")
dir_norm <- here("dados", "parquet_normalizado")
dir_create(dir_norm)

pares_norm <- cands_all[cands_all$confianca %in% CONFIANCAS_PARA_NORM, ]

if (nrow(pares_norm) == 0) {
  cat(glue(
    "  Nenhum par com confiança {paste(CONFIANCAS_PARA_NORM, collapse='/')} ",
    "encontrado. Bloco 2 encerrado sem alterações.\n\n"
  ))
  log_norm_b2 <- data.frame(stringsAsFactors = FALSE)
} else {
  cat(glue("  {nrow(pares_norm)} par(es) de alta confiança a normalizar.\n\n"))

  log_norm_b2 <- list()

  for (fam in familias) {
    pares_fam <- pares_norm[pares_norm$familia == fam, ]
    anos_fam  <- sort(unique(schemas$ano[schemas$familia == fam]))

    cat(glue("  [{fam}] processando {length(anos_fam)} ano(s)...\n"))

    for (ano in anos_fam) {
      cols_ano    <- schemas$coluna[schemas$familia == fam & schemas$ano == ano]
      input_path  <- path(dir_orig,  fam, glue("ano={ano}"), "dados.parquet")
      output_dir  <- path(dir_norm,  fam, glue("ano={ano}"))
      output_path <- path(output_dir, "dados.parquet")
      input_sql   <- normalizePath(input_path,  winslash = "/", mustWork = FALSE)
      output_sql  <- normalizePath(output_path, winslash = "/", mustWork = FALSE)

      dir_create(output_dir)

      renames <- list()
      for (k in seq_len(nrow(pares_fam))) {
        col_a <- pares_fam$coluna_a[k]
        col_b <- pares_fam$coluna_b[k]
        forma <- pares_fam$forma_sugerida[k]
        conf  <- pares_fam$confianca[k]

        if (col_a %in% cols_ano && col_a != forma)
          renames[[length(renames) + 1]] <- list(de = col_a, para = forma, conf = conf)
        if (col_b %in% cols_ano && col_b != forma)
          renames[[length(renames) + 1]] <- list(de = col_b, para = forma, conf = conf)
      }

      if (length(renames) == 0) {
        tryCatch({
          file_copy(input_path, output_path, overwrite = TRUE)
          log_norm_b2[[length(log_norm_b2) + 1]] <- data.frame(
            familia       = fam, ano = ano,
            coluna_antiga = NA_character_, coluna_nova = NA_character_,
            confianca     = NA_character_, acao = "copiada_sem_alteracao",
            stringsAsFactors = FALSE
          )
        }, error = function(e) {
          cat(glue("    [erro ao copiar {fam} {ano}] {conditionMessage(e)}\n"))
        })
        next
      }

      rename_clause <- paste(
        sapply(renames, function(r) glue("{r$de} AS {r$para}")),
        collapse = ", "
      )
      cat(glue("    {ano}: renomeando {length(renames)} coluna(s)\n"))

      tryCatch({
        dbExecute(con, glue(
          "COPY (",
          "  SELECT * RENAME ({rename_clause})",
          "  FROM read_parquet('{input_sql}')",
          ") TO '{output_sql}' (FORMAT 'parquet', COMPRESSION 'zstd')"
        ))

        for (r in renames) {
          log_norm_b2[[length(log_norm_b2) + 1]] <- data.frame(
            familia       = fam, ano = ano,
            coluna_antiga = r$de, coluna_nova = r$para,
            confianca     = r$conf, acao = "renomeada",
            stringsAsFactors = FALSE
          )
        }
      }, error = function(e) {
        cat(glue("    [erro DuckDB {fam} {ano}] {conditionMessage(e)}\n"))
        if (file_exists(output_path)) file_delete(output_path)
      })
    }
    cat("\n")
  }

  log_df_b2 <- do.call(rbind, Filter(Negate(is.null), log_norm_b2))
  n_ren  <- sum(log_df_b2$acao == "renomeada",             na.rm = TRUE)
  n_cop  <- sum(log_df_b2$acao == "copiada_sem_alteracao", na.rm = TRUE)
  cat(glue(
    "  Concluído: {n_ren} coluna(s) renomeada(s), ",
    "{n_cop} arquivo(s) copiado(s).\n\n"
  ))

  tryCatch({
    wb <- loadWorkbook(arq_saida)
    if ("05_log_normalizacao" %in% names(wb))
      removeWorksheet(wb, "05_log_normalizacao")
    addWorksheet(wb, "05_log_normalizacao")
    writeData(wb, "05_log_normalizacao", log_df_b2)
    saveWorkbook(wb, arq_saida, overwrite = TRUE)
    cat(glue("[ok] Log de normalização adicionado ao Excel.\n\n"))
  }, error = function(e) {
    cat(glue("[aviso] Não foi possível atualizar Excel: {conditionMessage(e)}\n\n"))
  })
}

cat("[fim] Bloco 2 concluído.\n\n")
cat("Pipeline de normalização concluído. Arquivos finais em: dados/parquet_normalizado/\n")
