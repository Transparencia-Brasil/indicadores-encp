# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Contexto

Projeto MGI/CEPAL: indicadores de monitoramento da ENCP (Estratégia Nacional de Compras Públicas) calculados sobre o **BDNCP**, uma base construída a partir dos dados abertos do SEGES/ComprasGov (Lei 14.133/2021). Universo analítico: **Poder Executivo Federal, 2023–2025** (o recorte não é nacional porque parte dos municípios não declara no sistema). Código, comentários, nomes de colunas e documentação estão em português — mantenha o idioma.

Não há build, lint nem testes automatizados. O "teste" de cada etapa são as contagens impressas no console e as planilhas de diagnóstico em `outputs/` de cada etapa (ex.: `src/ETL/construcao-bdncp/outputs/diagnosticos/`).

## Rodando

Scripts R autônomos, executados em ordem numérica; cada um lê a saída do anterior e para com `stop()` se ela não existir. Os caminhos usam `here::here()`, ancorado no `projeto mgi cepal.Rproj` da raiz.

```sh
Rscript tasks/indicadores-encp/src/08_indicadores_aprovados.R
Rscript -e "rmarkdown::render('tasks/indicadores-encp/docs/09_dashboard.Rmd', output_dir = 'docs/tasks/indicadores-encp/docs')"   # flexdashboard
Rscript _render-docs.R <arquivo.md>   # publica um .md em docs/ e atualiza docs/file-structure.json
```

Pacotes: `DBI duckdb arrow dplyr purrr httr2 fs glue here openxlsx writexl readxl stringdist` (+ `flexdashboard plotly tidyr jsonlite` para o dashboard/E1–E2). DuckDB ≥ 0.9, R ≥ 4.1 (pipe nativo `|>`).

Os parquets (~2,6 GB) estão configurados para **Git LFS** (`.gitattributes`), mas hoje ficam no `.gitignore` e são distribuídos fora do GitHub (veja `dados/README.md`). Para versioná-los, basta tirá-los do `.gitignore`. Não altere a regra de LFS do `.gitattributes`.

## Estrutura

```text
src/ETL/construcao-bdncp/   01–06c  (src/R/, docs/, outputs/diagnosticos/)
tasks/tabulacoes-preliminares/  07
tasks/indicadores-encp/     08–09  (src/, inputs/ = curadoria e base dos 67, outputs/, docs/)
tasks/novos-indicadores/    10
docs/                       GitHub Pages (PÚBLICO): HTMLs espelhando o caminho do .md, index.html, file-structure.json — só eixo_ambiental_ENCP.html é publicado; os demais HTMLs são excluídos por docs/_config.yml (acesso restrito)
docs/referencias/           PDFs de acesso restrito, excluídos do site por docs/_config.yml
dados/                      parquets, fora do Git
```

## Pipeline

```text
01 download CSVs → 02 CSV→parquet (dados/parquet/<familia>/ano=YYYY/) ┐
03 fornecedores via API (dados/parquet/fornecedores/bloco_*.parquet) ──┤
04 normaliza nomes de colunas entre anos (dados/parquet_normalizado/)  │
05 LEFT JOIN contratações×itens×resultados×fornecedores → bdncp_raw.parquet
06 / 06b marca duplicatas e qualidade → bdncp_tratado.parquet
06c filtra poder='E', esfera='F' → dados/bdncp_executivo_federal.parquet
07 tabulações preliminares (leem bdncp_tratado, recorte EF dentro das queries)
08_* cálculo dos indicadores (5 scripts) → tasks/indicadores-encp/outputs/*.xlsx
09_consolida_indicadores → lista_indicadores_consolidada.xlsx
09_indicadores_total     → indicadores_total.xlsx (entrega, uma aba por eixo)
```

Nenhum parquet está no repositório. Com `dados/bdncp_executivo_federal.parquet` obtido à parte, as séries 08/09 rodam direto; 01–07 exigem reconstruir tudo (~20 GB de CSV, ~2 GB extras de temporários nos scripts 06/06b).

## Regras da base que afetam qualquer consulta

- **Sempre filtrar `OutMGI = 0`.** A base tem ~13,6 M linhas, mas só 2,23 M itens distintos: duplicatas da origem foram multiplicadas pelos joins feitos antes da deduplicação. Nada é apagado — linhas problemáticas são marcadas em `ObsMGI`/`OutMGI`/`c_obs_versao_cont` e o filtro recupera o grain `id_compra_item`. Os scripts 08 criam `CREATE VIEW bdncp AS ... WHERE OutMGI = 0`; quando o indicador depende da situação do item (G3/G4/G6, indicadores de status), há views (`bdncp_ef_g3g4g6`, `bdncp_status`) que reaplicam os critérios do `OutMGI` **exceto iv e v** (situação do resultado/item), para não descartar itens desertos, fracassados ou sem resultado. Os sete critérios estão no cabeçalho de `src/ETL/construcao-bdncp/src/R/06_tratamento_bdncp.R`.
- **Prefixos de coluna** indicam a tabela de origem: `c_` contratações, `i_` itens, `r_` resultados, `f_` fornecedores (API). `NULL` em `f_` significa ausência de match na API, não dado faltante.
- **Valor e ano padrão**: `SUM(r_valor_total_homologado)` agregado por `YEAR(r_data_resultado) IN ({anos_sql})`, com `r_valor_total_homologado > 0`.
- **Escala**: indicadores de razão são percentuais (× 100), exceto HHI (E5, A9, E22), quocientes locacionais (E1, E2, QLs sociais), E13 (índice 1–4) e G1 (dias). E16 e variantes podem ser negativos.
- Os valores de 2025 são provisórios (~11% dos itens ainda "Em andamento").

## Convenções dos scripts

- DuckDB em memória (`dbConnect(duckdb(), ":memory:")` + `on.exit(dbDisconnect(...))`), SQL lendo parquet com `read_parquet('<caminho>', union_by_name=true)`. Caminhos passados ao SQL passam por `normalizePath(..., winslash = "/")` e são interpolados com `glue()`.
- Cabeçalho de comentário em bloco `# ====` com entrada, saída e lista de indicadores do script; decisões metodológicas registradas inline como `#PONTO DE ATENÇÃO NN: ...` — preserve e numere ao adicionar novas.
- Cada script 08 grava um xlsx em `tasks/indicadores-encp/outputs/` com aba `Resumo_Simples` (o RAIS usa `Resumo`); é o que o `09_consolida_indicadores.R` lê. Ao criar um novo script 08, adicione-o lá. Os catálogos de status/nomes dos indicadores estão como texto `|`-delimitado dentro dos próprios scripts 09.
- Os **códigos nos scripts nem sempre batem com o código oficial** (ex.: E14 aparece como "E4" no script de faltantes). A tabela De-Para fica em `tasks/indicadores-encp/inputs/Base_Final_67_Indicadores_ENCP.xlsx`.
- O E13 tem os pesos OCDE transcritos como `CASE WHEN` sobre `f_codigoCnae`; a planilha de classificação é só fonte documental.

## Caminhos externos/quebrados a conhecer

- As planilhas de curadoria (CATMAT ambientais, alimentos, PDPs, NCM, catálogo BID, DTB, inclusão/equidade) são lidas de `tasks/indicadores-encp/inputs/`; a REGIC é baixada e cacheada em `dados/auxiliares/`.
- `08_indicadores_aprovados_RAIS_CNPJ_COMP.R` lê `dir_rais` da variável de ambiente `DIR_RAIS` (o padrão é um caminho absoluto de outra máquina); a RAIS identificada não está no repositório.
- `08_indicadores_aprovados_eco_faltantes.R` baixa população do SIDRA/IBGE com cache em `dados/auxiliares/`.
- `09_dashboard.Rmd` lê `dados/assets/brazil-states.geojson`, que não está versionado.

## Documentação

Os `.md` (em `docs/` de cada etapa/task) são a fonte; os `.html` ficam no caminho espelhado sob `docs/` — ao editar um `.md`, regenere o `.html` com `Rscript _render-docs.R <arquivo.md>`, que também reescreve links (`_links.lua`) e atualiza `docs/file-structure.json`. O site é público: nada com CPF ou nome de pessoa física entra em `docs/`. Só o eixo ambiental é publicado; os outros HTMLs ficam no `exclude` de `docs/_config.yml`, que o `_render-docs.R` lê para não recolocá-los no índice (no índice, eles aparecem como links restritos para o `.md` no GitHub). O índice e o eixo ambiental devem deixar claro que este repositório é uma replicação dos resultados do repositório original do MGI. Mudanças em indicadores devem refletir em `metodologia_indicadores_BDNCP.md` e `nota_sql_indicadores.md` (que traz a SQL de cada indicador e uma seção **Errata**, ex.: E-01, G6 retificado para grain de item em ago/2026). `GUIA_PIPELINE_BDNCP.md` e `Memória_Base_BDNCP.md` documentam as etapas 01–06c.
