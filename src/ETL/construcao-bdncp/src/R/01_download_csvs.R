# ============================================================
# 01_download_csvs.R
# Baixa os 15 CSVs (contratações, itens, resultados de itens)
# dos anos 2021–2025 do repositório do SEGES/ComprasGov.
#
# Aviso: total estimado ~15–20 GB. Conexão estável é importante.
# Se a descarga for interrompida, basta rodar de novo — o
# script pula os arquivos que já estão no disco.
# ============================================================

library(fs)
library(glue)
library(here)

# ---- configuração -------------------------------------------
anos  <- c(2021, 2022, 2023, 2024, 2025)
base  <- "https://repositorio.dados.gov.br/seges/comprasgov/anual"

# Cada "família" tem um padrão de nome de arquivo.
# O {ano} será substituído pelo ano correspondente.
familias <- list(
  contratacoes = "comprasGOV-anual-VW_FT_PNCP_COMPRA-{ano}.csv",
  itens        = "comprasGOV-anual-VW_FT_PNCP_COMPRA_ITEM-{ano}.csv",
  resultados   = "comprasGOV-anual-VW_DM_PNCP_ITEM_RESULTADO-{ano}.csv"
)

destino_dir <- here("dados", "raw_csv")
dir_create(destino_dir)

# timeout generoso: o arquivo maior tem 4 GB
options(timeout = 60 * 60)

# ---- loop de download ---------------------------------------
for (ano in anos) {
  for (familia in names(familias)) {
    nome <- glue(familias[[familia]])
    url  <- glue("{base}/{ano}/{nome}")
    dest <- path(destino_dir, nome)

    if (file_exists(dest) && file_info(dest)$size > 0) {
      message(glue("[skip] já existe: {nome}"))
      next
    }

    message(glue("[down] {url}"))
    tryCatch(
      download.file(url, dest, mode = "wb", method = "libcurl"),
      error = function(e) {
        message(glue("[ERRO] {nome}: {conditionMessage(e)}"))
        if (file_exists(dest)) file_delete(dest)  # remove arquivo parcial
      }
    )
  }
}

cat("\nDownloads concluídos. Pasta:", destino_dir, "\n")
print(dir_info(destino_dir)[, c("path", "size")])
