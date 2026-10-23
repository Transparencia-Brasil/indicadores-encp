# ============================================================
# 03_fornecedores_api.R
# Extrai fornecedores ativos via API e salva em Parquet.
# Estratégia: pagina com tamanhoPagina=500 e grava um Parquet
# a cada N páginas (bloco), para ser resiliente a quedas.
# Se a execução cair no meio, rodar de novo retoma do bloco
# seguinte (blocos já gravados são pulados).
# ============================================================

library(httr2)
library(arrow)
library(dplyr)
library(purrr)
library(fs)
library(glue)
library(here)

# ---- configuração -------------------------------------------
base_url        <- "https://dadosabertos.compras.gov.br/modulo-fornecedor/1_consultarFornecedor"
tamanho_pagina  <- 500      # teto usual da API; validamos abaixo
paginas_por_bloco <- 40     # grava a cada 40 páginas (~20.000 registros)
max_tentativas  <- 5        # por chamada HTTP

dir_out <- here("dados", "parquet", "fornecedores")
dir_create(dir_out)

# ---- função que faz UMA requisição (com retry) --------------
buscar_pagina <- function(pagina, tam = tamanho_pagina) {
  request(base_url) |>
    req_url_query(
      ativo         = "true",
      tamanhoPagina = tam,
      pagina        = pagina
    ) |>
    # Força HTTP/1.1 — o servidor do Compras às vezes fecha de forma
    # irregular em HTTP/2 ("HTTP/2 stream was not closed cleanly").
    # http_version=2 é a constante do libcurl para CURL_HTTP_VERSION_1_1.
    req_options(http_version = 2) |>
    req_retry(
      max_tries        = max_tentativas,
      backoff          = \(i) min(60, 2^i),
      retry_on_failure = TRUE,   # retenta também em erros de rede/curl
      is_transient     = \(resp) resp_status(resp) %in% c(429, 500, 502, 503, 504)
    ) |>
    req_throttle(rate = 120 / 60) |>   # 120 req/min — conservador
    req_perform() |>
    resp_body_json(simplifyVector = TRUE)
}

# ---- sondagem inicial: checa tamanho efetivo da página ------
message("[probe] checando 1ª página para validar paginação...")
resp1 <- buscar_pagina(1)

n_na_primeira <- length(resp1$resultado) %||% nrow(resp1$resultado) %||% 0
# arrumando para data.frame mesmo quando vem como lista:
if (is.data.frame(resp1$resultado)) {
  n_na_primeira <- nrow(resp1$resultado)
} else if (is.list(resp1$resultado)) {
  n_na_primeira <- length(resp1$resultado)
}

if (n_na_primeira < tamanho_pagina && !is.null(resp1$totalPaginas) &&
    resp1$totalPaginas > 1) {
  # API ignorou tamanhoPagina e usou o default (provavelmente 10)
  warning(glue("API retornou {n_na_primeira} registros na 1ª página ",
               "(esperávamos {tamanho_pagina}). Ajustando."))
  tamanho_pagina <- n_na_primeira
}

total_paginas   <- resp1$totalPaginas
total_registros <- resp1$totalRegistros
message(glue("[info] {total_registros} fornecedores em {total_paginas} páginas."))

# ---- loop por blocos ----------------------------------------
paginas <- seq_len(total_paginas)
blocos  <- split(paginas, ceiling(paginas / paginas_por_bloco))

for (i in seq_along(blocos)) {
  arq <- path(dir_out, sprintf("bloco_%04d.parquet", i))
  if (file_exists(arq)) {
    message(glue("[skip] {basename(arq)}"))
    next
  }

  t0 <- Sys.time()
  message(glue("[bloco {i}/{length(blocos)}] páginas ",
               "{min(blocos[[i]])}-{max(blocos[[i]])}"))

  # Reutiliza a resposta 1 se for o 1º bloco (evita chamada dupla)
  buscar_ou_cache <- function(p) {
    if (p == 1 && i == 1) resp1$resultado else buscar_pagina(p)$resultado
  }

  dados <- map_dfr(blocos[[i]], buscar_ou_cache)
  write_parquet(dados, arq, compression = "zstd")

  dt <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)
  message(glue("[ok]   {basename(arq)} ({nrow(dados)} linhas em {dt}s)"))
}

# ---- resumo final -------------------------------------------
ds <- open_dataset(dir_out, format = "parquet")
n  <- ds |> count() |> collect() |> pull(n)
cat(glue("\n[fim] {n} fornecedores salvos em {dir_out}\n"), sep = "")
