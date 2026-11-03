# ============================================================
# 02_csv_para_parquet.R
# Converte os 15 CSVs em Parquet particionado por ano, usando
# DuckDB em streaming (não carrega tudo na RAM).
# Resultado final em dados/parquet/{contratacoes,itens,resultados}/ano=YYYY/
#
# DIAGNÓSTICO (bloco final): compara contagem de linhas nos
# CSVs originais com as linhas nos parquets resultantes.
# A diferença = linhas descartadas silenciosamente por
# 'ignore_errors=true'. Tenta também capturar as linhas
# rejeitadas em CSV via rejects_table (DuckDB >= 0.9.0).
# ============================================================

library(DBI)
library(duckdb)
library(fs)
library(glue)
library(here)
library(openxlsx)

anos <- c(2021, 2022, 2023, 2024, 2025)

familias <- list(
  contratacoes = "comprasGOV-anual-VW_FT_PNCP_COMPRA-{ano}.csv",
  itens        = "comprasGOV-anual-VW_FT_PNCP_COMPRA_ITEM-{ano}.csv",
  resultados   = "comprasGOV-anual-VW_DM_PNCP_ITEM_RESULTADO-{ano}.csv"
)

dir_csv     <- here("dados", "raw_csv")
dir_parquet <- here("dados", "parquet")
dir_diag    <- here("src", "ETL", "construcao-bdncp", "outputs", "diagnosticos")
dir_create(dir_parquet)
dir_create(dir_diag)

# Conexão DuckDB em memória. O processamento é streamed,
# então não precisa de arquivo de banco persistente.
con <- dbConnect(duckdb::duckdb(), ":memory:")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

# Se os CSVs vierem em latin-1 em vez de UTF-8, descomente a linha abaixo:
# Encoding do CSV pode ser detectado no cabeçalho. Se caracteres vierem
# embaralhados no Parquet, forçar encoding no SQL: adicionar `encoding='latin-1'`
# dentro de read_csv_auto(...) abaixo.

for (familia in names(familias)) {
  for (ano in anos) {
    nome_csv <- glue(familias[[familia]])
    csv_path <- path(dir_csv, nome_csv)
    pqt_dir  <- path(dir_parquet, familia, glue("ano={ano}"))
    pqt_path <- path(pqt_dir, "dados.parquet")

    if (!file_exists(csv_path)) {
      message(glue("[faltando] {csv_path} — rode 01_download_csvs.R primeiro"))
      next
    }
    if (file_exists(pqt_path)) {
      message(glue("[skip] {pqt_path}"))
      next
    }
    dir_create(pqt_dir)

    t0 <- Sys.time()
    message(glue("[conv] {nome_csv}  ->  {pqt_path}"))

    sql <- glue("
      COPY (
        SELECT *, CAST({ano} AS INTEGER) AS ano
        FROM read_csv_auto(
          '{csv_path}',
          delim=',',
          header=true,
          sample_size=-1,
          ignore_errors=true
        )
      )
      TO '{pqt_path}'
      (FORMAT 'parquet', COMPRESSION 'zstd');
    ")

    dbExecute(con, sql)

    dt <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)
    tam <- round(file_info(pqt_path)$size / 1024^2, 1)
    message(glue("[ok]   {pqt_path}  ({tam} MB em {dt}s)"))
  }
}

# ---- verificação rápida -------------------------------------
cat("\n==== Resumo por família ====\n")
for (familia in names(familias)) {
  pattern <- path(dir_parquet, familia, "ano=*", "dados.parquet")
  arquivos <- Sys.glob(pattern)
  if (!length(arquivos)) next
  q <- glue("SELECT COUNT(*) AS linhas FROM read_parquet([{paste0(\"'\", arquivos, \"'\", collapse=', ')}])")
  res <- dbGetQuery(con, q)
  cat(sprintf("%-15s %10s linhas\n", familia, format(res$linhas, big.mark = ".")))
}

# ====================================================================
# DIAGNÓSTICO — três métodos consolidados em um único Excel
# Saída: src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_linhas_descartadas.xlsx
#   Aba 01_contagem_binaria  — Método 1: bytes '\n' no CSV vs Parquet
#   Aba 02_linhas_rejeitadas — Método 2: rejects_table (DuckDB >= 0.9)
#   Aba 03_verificacao_duckdb — Método 3: COUNT(*) DuckDB CSV vs Parquet
# ====================================================================

# ---- Método 1: contagem binária ---------------------------------
# Conta bytes '\n' no CSV (sem carregar na RAM) e compara com o
# Parquet. Quebras de linha dentro de campos entre aspas inflam
# artificialmente a contagem binária (ver Método 3 para o valor real).
cat("\n==== Método 1: contagem binária (CSV vs Parquet) ====\n")

contar_linhas_csv <- function(caminho) {
  con_bin <- file(caminho, "rb")
  on.exit(close(con_bin))
  n <- 0L
  repeat {
    bloco <- readBin(con_bin, raw(), n = 262144L)
    if (!length(bloco)) break
    n <- n + sum(bloco == as.raw(0x0a))
  }
  n   # inclui o cabeçalho; subtrair 1 ao usar
}

linhas_diag <- list()

for (familia in names(familias)) {
  for (ano in anos) {
    nome_csv <- glue(familias[[familia]])
    csv_path <- path(dir_csv, nome_csv)
    pqt_path <- path(dir_parquet, familia, glue("ano={ano}"), "dados.parquet")

    if (!file_exists(csv_path) || !file_exists(pqt_path)) next

    cat(glue("  [{familia} {ano}] contando linhas..."), "\n", sep = "")
    n_csv <- contar_linhas_csv(csv_path) - 1L
    n_pqt <- dbGetQuery(
      con, glue("SELECT COUNT(*) AS n FROM read_parquet('{pqt_path}')")
    )$n
    desc <- as.integer(n_csv) - as.integer(n_pqt)
    pct  <- if (n_csv > 0) round(100 * desc / n_csv, 4) else NA_real_

    cat(glue(
      "    CSV (binário) = {format(n_csv, big.mark = '.')}\n",
      "    Parquet       = {format(n_pqt, big.mark = '.')}\n",
      "    Diferença     = {format(desc,  big.mark = '.')} ({pct}%)\n\n"
    ), sep = "")

    linhas_diag[[glue("{familia}_{ano}")]] <- data.frame(
      familia              = familia,
      ano                  = ano,
      linhas_csv_binario   = as.integer(n_csv),
      linhas_parquet       = as.integer(n_pqt),
      diferenca_binaria    = desc,
      pct_diferenca        = pct,
      nota                 = "Diferença pode incluir \\n dentro de campos entre aspas (CSV válido). Ver aba 03 para descarte real.",
      stringsAsFactors     = FALSE
    )
  }
}

diag_m1 <- do.call(rbind, linhas_diag)

# ---- Método 2: rejects_table (DuckDB >= 0.9.0) ------------------
# Captura as linhas que ignore_errors=true descartaria, com motivo.
# Todos os arquivos são consolidados em um único dataframe.
cat("\n==== Método 2: linhas rejeitadas (rejects_table) ====\n")

rejeitos_list <- list()

for (familia in names(familias)) {
  for (ano in anos) {
    nome_csv <- glue(familias[[familia]])
    csv_path <- path(dir_csv, nome_csv)
    if (!file_exists(csv_path)) next

    tbl_rej <- paste0("rej_", familia, "_", ano)
    cat(glue("  [{familia} {ano}] tentando rejects_table..."), "\n", sep = "")

    tryCatch({
      dbExecute(con, glue('DROP TABLE IF EXISTS "{tbl_rej}"'))
      tryCatch(dbExecute(con, 'DROP TABLE IF EXISTS "reject_scans"'),  error = function(e) NULL)
      tryCatch(dbExecute(con, 'DROP TABLE IF EXISTS "reject_errors"'), error = function(e) NULL)

      dbGetQuery(con, glue("
        SELECT COUNT(*) AS n
        FROM read_csv(
          '{csv_path}',
          delim         = ',',
          header        = true,
          sample_size   = -1,
          ignore_errors = true,
          rejects_table = '{tbl_rej}',
          rejects_limit = 0
        )
      "))

      rej_df <- dbGetQuery(con, glue('SELECT * FROM "{tbl_rej}"'))
      dbExecute(con, glue('DROP TABLE IF EXISTS "{tbl_rej}"'))

      cat(glue("    {nrow(rej_df)} linha(s) rejeitada(s)\n"), sep = "")

      if (nrow(rej_df) > 0) {
        rej_df <- cbind(data.frame(familia = familia, ano = ano,
                                   stringsAsFactors = FALSE), rej_df)
        rejeitos_list[[glue("{familia}_{ano}")]] <- rej_df
      }
    }, error = function(e) {
      cat(glue("    [aviso] rejects_table indisponível: {conditionMessage(e)}\n"),
          sep = "")
    })
  }
}

diag_m2 <- if (length(rejeitos_list) > 0) {
  do.call(rbind, rejeitos_list)
} else {
  data.frame(familia  = NA_character_,
             ano      = NA_integer_,
             mensagem = "Nenhuma linha rejeitada detectada em nenhum arquivo.",
             stringsAsFactors = FALSE)
}

# ---- Método 3: COUNT(*) DuckDB no CSV vs Parquet ----------------
# DuckDB respeita campos entre aspas (CSV válido com \n interno).
# Diff = 0 → nenhuma linha foi realmente descartada.
# Diff > 0 → há linhas perdidas que precisam ser investigadas.
cat("\n==== Método 3: verificação DuckDB (CSV vs Parquet) ====\n")

verif_list <- list()

for (familia in names(familias)) {
  for (ano in anos) {
    nome_csv <- glue(familias[[familia]])
    csv_path <- path(dir_csv, nome_csv)
    pqt_path <- path(dir_parquet, familia, glue("ano={ano}"), "dados.parquet")
    if (!file_exists(csv_path) || !file_exists(pqt_path)) next

    n_duck <- dbGetQuery(con, glue(
      "SELECT COUNT(*) AS n FROM read_csv('{csv_path}',
       delim=',', header=true, sample_size=-1, ignore_errors=true)"
    ))$n
    n_pqt <- dbGetQuery(con, glue(
      "SELECT COUNT(*) AS n FROM read_parquet('{pqt_path}')"
    ))$n
    disc   <- as.integer(n_duck) - as.integer(n_pqt)
    status <- if (disc == 0L) "OK — sem descarte real" else
              glue("ATENÇÃO — {format(disc, big.mark = '.')} linhas perdidas")

    cat(glue(
      "  [{familia} {ano}]  DuckDB_CSV={format(n_duck, big.mark='.')}",
      "  Parquet={format(n_pqt, big.mark='.')}",
      "  Diff={format(disc, big.mark='.')}  [{status}]\n"
    ), sep = "")

    verif_list[[glue("{familia}_{ano}")]] <- data.frame(
      familia         = familia,
      ano             = ano,
      linhas_duckdb   = as.integer(n_duck),
      linhas_parquet  = as.integer(n_pqt),
      descartadas     = disc,
      status          = status,
      stringsAsFactors = FALSE
    )
  }
}

diag_m3 <- do.call(rbind, verif_list)

# ---- Exporta Excel com três abas --------------------------------
arq_diag <- path(dir_diag, "diagnostico_linhas_descartadas.xlsx")

tryCatch({
  wb <- createWorkbook()

  addWorksheet(wb, "01_contagem_binaria")
  writeData(wb, "01_contagem_binaria", diag_m1)

  addWorksheet(wb, "02_linhas_rejeitadas")
  writeData(wb, "02_linhas_rejeitadas", diag_m2)

  addWorksheet(wb, "03_verificacao_duckdb")
  writeData(wb, "03_verificacao_duckdb", diag_m3)

  saveWorkbook(wb, arq_diag, overwrite = TRUE)
  cat(glue("\n[diag] Excel salvo em: {arq_diag}\n"))
}, error = function(e)
  cat(glue("[aviso] não foi possível salvar {arq_diag}: {conditionMessage(e)}\n",
           "        Feche o arquivo no Excel e rode novamente.\n"))
)

cat("\n[fim] diagnóstico de descarte concluído.\n")
