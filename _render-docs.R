# ================================================================================
# _render-docs.R
# Publica a documentação em docs/ (GitHub Pages) e mantém docs/file-structure.json
#
# Uso:
#   Rscript _render-docs.R                 # só atualiza file-structure.json
#   Rscript _render-docs.R <arquivo.md>    # renderiza o .md e atualiza o JSON
#
# Os .md ficam junto da task (ex.: tasks/indicadores-encp/docs/) e o HTML vai
# para o mesmo caminho dentro de docs/. O filtro _links.lua reescreve, só no HTML,
# os links para .md (-> .html) e para código (-> URL do arquivo no GitHub).
#
# Formato de saída por documento (o mesmo dos HTMLs já publicados):
#   - metodologias e nota SQL: rmarkdown::html_document (bootstrap)
#   - guia do pipeline e memória da base: pandoc standalone (memória com sumário)
# ================================================================================

library(fs)
library(jsonlite)

lua <- normalizePath("_links.lua", winslash = "/")

renderiza <- function(md) {
  md <- path_rel(path_abs(md))
  out_dir <- path("docs", path_dir(md))
  dir_create(out_dir)
  out <- path(out_dir, path_ext_set(path_file(md), "html"))
  Sys.setenv(DOC_ORIGEM = path_dir(md))

  if (path_file(md) %in% c("GUIA_PIPELINE_BDNCP.md", "Memória_Base_BDNCP.md")) {
    args <- c("-s", if (grepl("^Memória", path_file(md))) "--toc",
              paste0("--lua-filter=", lua), md, "-o", out)
    stopifnot(system2(rmarkdown::pandoc_exec(), shQuote(args)) == 0)
  } else {
    rmarkdown::render(
      md,
      output_format = rmarkdown::html_document(pandoc_args = paste0("--lua-filter=", lua)),
      output_file = path_file(out), output_dir = out_dir, quiet = TRUE
    )
  }
  cat("[ok]", out, "\n")
}

for (md in commandArgs(TRUE)) renderiza(md)

# --------------------------------------------------------------------------------
# file-structure.json (lido por docs/index.html) — mesma lógica do _post-copy.R do
# remuneracoes-subnacionais: seções, títulos e descrições são editados à mão e
# preservados; relatórios cujo HTML sumiu saem; HTML novos vão para
# "Sem classificação". Links externos (http...) nunca são removidos.
# --------------------------------------------------------------------------------
path_json <- "docs/file-structure.json"
paths <- path_rel(dir_ls("docs", recurse = TRUE, regexp = "[.]html$"), "docs")
paths <- paths[path_dir(paths) != "."]

# HTMLs excluídos do site em docs/_config.yml são de acesso restrito: continuam
# no repositório, mas não entram no índice (nem em "Sem classificação").
excluidos <- yaml::read_yaml("docs/_config.yml")$exclude
publicado <- \(p) !any(startsWith(p, excluidos[endsWith(excluidos, "/")]),
                        vapply(utils::glob2rx(excluidos), grepl, TRUE, x = p))
paths <- Filter(publicado, paths)

estrutura <- if (file_exists(path_json)) {
  fromJSON(path_json, simplifyVector = FALSE)
} else {
  list(secoes = list())
}

estrutura$secoes <- lapply(estrutura$secoes, \(s) {
  s$relatorios <- Filter(\(r) grepl("^https?://", r$path) || r$path %in% paths, s$relatorios)
  s
})

listados <- unlist(lapply(estrutura$secoes, \(s) vapply(s$relatorios, \(r) r$path, "")))
novos <- setdiff(paths, listados)

if (length(novos) > 0) {
  sem_classificacao <- "Sem classificação"
  i <- which(vapply(estrutura$secoes, \(s) s$titulo, "") == sem_classificacao)
  if (length(i) == 0) {
    estrutura$secoes <- c(
      estrutura$secoes,
      list(list(titulo = sem_classificacao, status = "atual", relatorios = list()))
    )
    i <- length(estrutura$secoes)
  }
  estrutura$secoes[[i]]$relatorios <- c(
    estrutura$secoes[[i]]$relatorios,
    lapply(novos, \(p) list(path = p, titulo = path_ext_remove(path_file(p)), descricao = ""))
  )
  cat(
    "\nAVISO: HTML novos em 'Sem classificação' no file-structure.json;",
    "defina seção, título e descrição:\n", paste(novos, collapse = "\n "), "\n"
  )
}

estrutura$secoes <- Filter(\(s) length(s$relatorios) > 0, estrutura$secoes)

write_json(estrutura, path_json, pretty = TRUE, auto_unbox = TRUE)
cat("\n[ok] file-structure.json atualizado\n")
