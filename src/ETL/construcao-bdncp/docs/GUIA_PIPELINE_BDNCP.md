---
output:
  pdf_document: default
  html_document: default
---
# Guia do Pipeline BDNCP — MGI/CEPAL
**Projeto:** Análise de Compras Públicas (Lei 14.133/2021)  
**Scripts:** `src/ETL/construcao-bdncp/src/R/` (01–06c) e `tasks/*/src/` (07–10)  
**Última atualização:** agosto de 2026

---

## Sumário

1. [Visão geral](#1-visão-geral)
2. [Pré-requisitos](#2-pré-requisitos)
3. [Estrutura de pastas](#3-estrutura-de-pastas)
4. [Script 01 — Download dos CSVs](#4-script-01--download-dos-csvs)
5. [Script 02 — Conversão CSV → Parquet](#5-script-02--conversão-csv--parquet)
6. [Script 03 — Fornecedores via API](#6-script-03--fornecedores-via-api)
7. [Script 04 — Normalização de colunas](#7-script-04--normalização-de-colunas)
8. [Script 05 — Construção do BDNCP](#8-script-05--construção-do-bdncp)
9. [Script 06 — Tratamento de qualidade](#9-script-06--tratamento-de-qualidade)
10. [Script 06b — Reclassificação de duplicatas](#10-script-06b--reclassificação-de-duplicatas)
11. [Script 06c — Base Executivo Federal](#11-script-06c--base-executivo-federal)
12. [Script 07 — Tabulações preliminares simples](#12-script-07--tabulações-preliminares-simples)
13. [Problemas encontrados e soluções](#13-problemas-encontrados-e-soluções)
14. [Reprodutibilidade](#14-reprodutibilidade)

---

## 1. Visão geral

Este pipeline constrói o **BDNCP** (Base de Dados de Contratações do PNCP) a partir dos dados abertos do ComprasGov/SEGES, referentes à **Lei 14.133/2021** (Nova Lei de Licitações). O objetivo é produzir uma base analítica unificada e limpa, a partir da qual são geradas tabulações preliminares para o relatório MGI/CEPAL.

### Fontes de dados

| Fonte | Tipo | Descrição |
|---|---|---|
| repositorio.dados.gov.br/seges/comprasgov | CSV (bulk) | Contratações, itens e resultados por ano (2021–2025) |
| dadosabertos.compras.gov.br (API REST) | JSON paginado | Cadastro de fornecedores ativos |

### Fluxo resumido

```
01_download_csvs.R
      ↓
02_csv_para_parquet.R    03_fornecedores_api.R
      ↓                           ↓
04_normalizacao_nomes.R           |
      ↓                           |
05_construir_bdncp.R  ←-----------+
      ↓
06_tratamento_bdncp.R
      ↓
06b_reclassificacao_duplicatas.R
      ↓
      ├─→ 07_tabulacoes_preliminares_simples.R  ← lê bdncp_tratado.parquet
      ↓
06c_base_executivo_federal.R   → bdncp_executivo_federal.parquet
      ↓
(série 08 — indicadores)       ← lê bdncp_executivo_federal.parquet
```

> O script 06c **não é opcional** no pipeline como um todo: é ele que produz a base sobre a qual roda toda a série 08 de indicadores. Ele é dispensável apenas para o script 07, que lê o `bdncp_tratado.parquet` (universo nacional) e aplica o recorte Executivo Federal dentro das próprias queries.

---

## 2. Pré-requisitos

### Pacotes R necessários

```r
install.packages(c(
  "DBI", "duckdb", "arrow", "dplyr", "purrr",
  "httr2", "fs", "glue", "here", "openxlsx", "writexl", "readxl", "stringdist"
))
```

### Versões relevantes
- **DuckDB ≥ 0.9.0** — necessário para `rejects_table` (script 02). Os scripts 05/06/06b usam `ROW_NUMBER()`, `COUNT(*) OVER`, `SELECT * EXCLUDE` e `SELECT * RENAME`, também disponíveis a partir dessa faixa de versão.
- **R ≥ 4.1** — para uso do pipe nativo `|>`.

### Espaço em disco (valores medidos nesta execução)
- CSVs brutos: ~15–20 GB
- Parquets por ano (zstd): ~3–5 GB
- `bdncp_raw.parquet`: **1,42 GB** · `bdncp_tratado.parquet`: **1,84 GB** · `bdncp_executivo_federal.parquet`: **0,84 GB**
- `dados/parquet_familia/`: ~0,5 GB
- Durante os scripts 06 e 06b existe um intermediário adicional (`bdncp_tmp.parquet` / `bdncp_tmp2.parquet`) do mesmo porte do `bdncp_tratado.parquet`, apagado ao final — reserve ~2 GB extras.

---

## 3. Estrutura de pastas

```
projeto mgi cepal/
├── dados/
│   ├── raw_csv/                   ← CSVs originais (script 01)
│   ├── parquet/
│   │   ├── contratacoes/ano=YYYY/dados.parquet
│   │   ├── itens/ano=YYYY/dados.parquet
│   │   ├── resultados/ano=YYYY/dados.parquet
│   │   └── fornecedores/bloco_NNNN.parquet
│   ├── parquet_normalizado/       ← Parquets com colunas renomeadas (script 04)
│   │   ├── contratacoes/ano=YYYY/dados.parquet
│   │   ├── itens/ano=YYYY/dados.parquet
│   │   └── resultados/ano=YYYY/dados.parquet
│   ├── parquet_familia/           ← Parquets consolidados por família (script 05)
│   │   ├── contratacoes.parquet
│   │   ├── itens.parquet
│   │   ├── resultados.parquet
│   │   └── fornecedores.parquet
│   ├── bdncp_executivo_federal.parquet  ← Subconjunto EF (script 06c) — entrada da série 08
│   ├── bdncp_raw.parquet          ← Base unificada bruta (script 05)
│   ├── bdncp_tratado.parquet      ← Base com ObsMGI e OutMGI (scripts 06/06b)
│   ├── bdncp.duckdb               ← Views DuckDB para consultas interativas (script 05)
│   └── diagnosticos/
│       ├── ...                    ← Diagnósticos dos scripts 02–06c
│       └── tabulacoes_preliminares_simples_2025.xlsx  ← Tabulações (script 07)
└── R/
    ├── 01_download_csvs.R
    ├── 02_csv_para_parquet.R
    ├── 03_fornecedores_api.R
    ├── 04_normalizacao_nomes.R
    ├── 05_construir_bdncp.R
    ├── 06_tratamento_bdncp.R
    ├── 06b_reclassificacao_duplicatas.R
    ├── 06c_base_executivo_federal.R
    ├── 07_tabulacoes_preliminares_simples.R
```

> **Atenção:** o projeto usa `here::here()` para caminhos relativos. Abra sempre a partir do arquivo `.Rproj` na raiz do projeto.

---

## 4. Script 01 — Download dos CSVs

**Arquivo:** `01_download_csvs.R`  
**Entrada:** nenhuma  
**Saída:** `dados/raw_csv/*.csv` (15 arquivos, ~15–20 GB)

### O que faz

Baixa as três famílias de arquivos CSV do repositório de dados abertos do SEGES/ComprasGov para os anos 2021 a 2025:

| Família | Arquivo | Conteúdo |
|---|---|---|
| `contratacoes` | `comprasGOV-anual-VW_FT_PNCP_COMPRA-{ano}.csv` | Cabeçalho da contratação |
| `itens` | `comprasGOV-anual-VW_FT_PNCP_COMPRA_ITEM-{ano}.csv` | Itens (grain do BDNCP) |
| `resultados` | `comprasGOV-anual-VW_DM_PNCP_ITEM_RESULTADO-{ano}.csv` | Resultado por item |

### Comportamento de retomada

O script verifica se o arquivo já existe no disco e tem tamanho > 0. Se sim, pula o download. Isso permite retomar execuções interrompidas sem reprocessar arquivos já baixados.

### Parâmetros configuráveis

```r
anos  <- c(2021, 2022, 2023, 2024, 2025)  # anos a baixar
options(timeout = 60 * 60)                 # timeout de 1 hora por arquivo
```

---

## 5. Script 02 — Conversão CSV → Parquet

**Arquivo:** `02_csv_para_parquet.R`  
**Entrada:** `dados/raw_csv/*.csv`  
**Saída:** `dados/parquet/{familia}/ano={ano}/dados.parquet`  
**Diagnóstico:** `src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_linhas_descartadas.xlsx`

### O que faz

Converte cada CSV em Parquet particionado por ano usando DuckDB em modo streaming (sem carregar tudo na RAM). Adiciona uma coluna `ano` inteira como partição.

A compressão utilizada é **zstd**, que oferece boa taxa de compressão com descompressão rápida.

### Tratamento de erros de parsing

O DuckDB lê os CSVs com `ignore_errors=true`: linhas malformadas são descartadas silenciosamente em vez de interromper a conversão. Para rastrear o descarte real, o script gera um diagnóstico com três métodos:

| Aba Excel | Método | Observação |
|---|---|---|
| `01_contagem_binaria` | Conta bytes `\n` no CSV | Pode superestimar por `\n` dentro de campos entre aspas |
| `02_linhas_rejeitadas` | `rejects_table` (DuckDB ≥ 0.9) | Captura linhas rejeitadas com motivo |
| `03_verificacao_duckdb` | `COUNT(*)` DuckDB no CSV vs Parquet | Método mais confiável; diff = 0 significa sem descarte real |

> **Regra prática:** confiar no Método 3 (`03_verificacao_duckdb`). Se diff = 0, nenhuma linha foi perdida.

---

## 6. Script 03 — Fornecedores via API

**Arquivo:** `03_fornecedores_api.R`  
**Entrada:** API REST `dadosabertos.compras.gov.br`  
**Saída:** `dados/parquet/fornecedores/bloco_NNNN.parquet`

### O que faz

Extrai o cadastro de fornecedores ativos via API paginada (até 500 registros por página). Os dados são salvos em blocos de 40 páginas (~20.000 registros por arquivo Parquet), garantindo resiliência: se a execução cair, blocos já gravados são pulados na retomada.

### Detalhes técnicos

- **Throttle:** 120 requisições/minuto (conservador, evita bloqueio da API).
- **Retry automático:** até 5 tentativas por página, com backoff exponencial, em erros HTTP 429/500/502/503/504 e falhas de rede.
- **HTTP/1.1 forçado:** o servidor do ComprasGov fecha conexões HTTP/2 de forma irregular; forçar HTTP/1.1 evita erros de stream.
- **Chave de join:** coluna `cnpj`, usada para vincular fornecedores aos itens no script 05.

---

## 7. Script 04 — Normalização de colunas

**Arquivo:** `04_normalizacao_nomes.R`  
**Entrada:** `dados/parquet/{familia}/ano=*/dados.parquet`  
**Saída:** `dados/parquet_normalizado/{familia}/ano=*/dados.parquet`  
**Diagnóstico:** `src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_colunas.xlsx`

### Problema que resolve

O SEGES renomeou colunas entre anos (ex.: `coluna` em anos anteriores passou a se chamar `coluna_pncp` em anos posteriores). Sem normalização, o `union_by_name` do DuckDB criaria colunas duplicadas com NAs nos anos errados.

### Bloco 1 — Diagnóstico

Lê apenas o schema (metadados) de cada Parquet e classifica cada coluna:

| Status | Definição |
|---|---|
| `estavel` | Presente em todos os anos disponíveis |
| `candidata_renomeacao` | Provavelmente a mesma coluna com nome diferente entre anos |
| `parcial` | Presente em mais de um ano, mas não em todos |
| `isolada` | Presente em apenas um ano |

A detecção de candidatos usa similaridade **Jaro-Winkler** e verificação de sufixos conhecidos (`_pncp`, `_resumida`), com três níveis de confiança (alta, média, baixa). Os sufixos conhecidos podem ser alterados manualmente a qualquer momento, caso se verifique, em anos posteriores a 2025, novos nomes de colunas.

### Bloco 2 — Normalização

Aplica apenas as renomeações de **alta confiança** (sufixos confirmados). A forma canônica escolhida é o **nome mais curto** do par (em caso de empate de comprimento, o que apareceu primeiro no tempo). Os arquivos originais em `dados/parquet/` são preservados; os normalizados ficam em `dados/parquet_normalizado/`.

> **O que foi efetivamente renomeado nesta execução.** Comparando `dados/parquet/` com `dados/parquet_normalizado/`, **apenas os arquivos de `ano=2025` sofreram alteração** — 24 colunas ao todo:
>
> | Família | Nº de colunas renomeadas | Exemplos |
> |---|---:|---|
> | contratacoes | 13 | `data_inclusao_pncp` → `data_inclusao`; `situacao_compra_nome_pncp` → `situacao_compra_nome`; `modalidade_id_pncp` → `modalidade_id` |
> | itens | 6 | `data_atualizacao_pncp` → `data_atualizacao`; `descricao_resumida` → `descricao`; `numero_item_pncp` → `numero_item` |
> | resultados | 5 | `data_resultado_pncp` → `data_resultado`; `data_cancelamento_pncp` → `data_cancelamento` |
>
> Os arquivos de 2021–2024 foram apenas **copiados sem alteração**.

> **Atenção — o sufixo `_pncp` NÃO é removido de forma geral.** A remoção só ocorre quando o Bloco 1 detecta um *par* (a mesma coluna com e sem sufixo, em anos que não se sobrepõem). Colunas com `_pncp`/`_PNCP` que **não têm gêmea** em outro ano permanecem intactas e chegam assim ao BDNCP. Na base final elas são seis:
> `i_srk_pncp_item_compra`, `i_ID_contratacao_PNCP`, `c_data_publicacao_pncp`, `c_numero_controle_PNCP`, `r_id_contratacao_pncp`, `r_numero_controle_PNCP_compra`.
> Ao escrever uma query, portanto, não presuma nem que o sufixo existe nem que foi removido — consulte o schema.

---

## 8. Script 05 — Construção do BDNCP

**Arquivo:** `05_construir_bdncp.R`  
**Entrada:** `dados/parquet_normalizado/` + `dados/parquet/fornecedores/`  
**Saída:** `dados/bdncp_raw.parquet` + `dados/bdncp.duckdb` + `dados/parquet_familia/`  
**Diagnóstico:** `src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_bdncp_raw.xlsx`

### Estratégia de JOIN

A tabela de **itens** é a tabela principal (fato). Contratações, resultados e fornecedores são dimensões que se juntam a ela:

```
v_itens                    (tabela de fatos)
  LEFT JOIN v_contratacoes ON id_compra
  LEFT JOIN v_resultados   ON id_compra_item
  LEFT JOIN v_fornecedores ON cod_fornecedor = cnpj
```

### 8.1 O grain da base construída — leia antes de somar qualquer coisa

**O `bdncp_raw.parquet` e o `bdncp_tratado.parquet` NÃO estão no grain `id_compra_item`.** A repetição de `id_compra_item` tem duas origens que se somam:

1. **Os arquivos brutos já trazem repetições.** Tanto `itens` quanto `resultados` contêm mais de uma linha para o mesmo `id_compra_item` — a repetição, portanto, é **anterior ao JOIN**, não criada por ele.
2. **Os `LEFT JOIN` multiplicam ainda mais.** Como a chave se repete nos dois lados, o join entre itens e resultados é muitos-para-muitos: um item com *k* linhas de cada lado gera *k²* linhas. Some-se a isso o efeito, bem menor, das versões duplicadas de `id_compra` em contratações.

> **Consequência prática.** O grain `id_compra_item` só vale **depois** do filtro `OutMGI = 0` — é o critério vi do OutMGI (§9) que reduz cada grupo a uma única linha. Qualquer `SUM`, `COUNT` ou `COUNT(DISTINCT)` feito sobre a base **sem** esse filtro conta a mesma compra várias vezes. É por isso que **todas** as queries dos scripts 07 e 08 filtram `WHERE OutMGI = 0`.

### Referência: estrutura das tabelas na API

Conforme o Manual da API de Dados Abertos do Compras.gov.br (v2.0, fev/2026, seções 10.5–10.7):

| Tabela | Chave própria | Chave para JOIN |
|---|---|---|
| Contratações | — | `idCompra` |
| Itens | `idCompraItem` | `idCompra` (→ Contratações) |
| Resultados | — | `idCompraItem` (→ Itens), `niFornecedor` (→ Fornecedores) |
| Fornecedores | `cnpj` | — |

### Esquema de prefixos de colunas

Para evitar colisão de nomes após o JOIN, todas as colunas recebem prefixos conforme sua origem:

| Prefixo | Origem | Exemplo |
|---|---|---|
| `i_` | Itens | `i_id_compra_item`, `i_valor_total`, `i_material_ou_servico_nome` |
| `c_` | Contratações | `c_orgao_entidade_razao_social`, `c_valor_total_homologado` |
| `r_` | Resultados | `r_situacao_compra_item_resultado_id` |
| `f_` | Fornecedores | `f_razao_social`, `f_porte` |

As colunas-chave de JOIN são excluídas das tabelas secundárias:

| Tabela secundária | Colunas-chave excluídas | Onde a informação permanece |
|---|---|---|
| Contratações | `id_compra`, `ano` | em itens, como `i_id_compra` e `i_ano` |
| Resultados | `id_compra_item`, `ano`, `ni_fornecedor` | em itens, como `i_id_compra_item`, `i_ano` e `i_cod_fornecedor` |
| Fornecedores | `cnpj` | em itens, como `i_cod_fornecedor` |

### Detecção dinâmica das colunas de join de fornecedor

As colunas que ligam itens e resultados à tabela de fornecedores são detectadas dinamicamente por `grepl` sobre o schema:

```r
col_forn_iten <- sc_iten$column_name[grepl("^cod_forn", sc_iten$column_name, ignore.case=TRUE)][1]
col_forn_res  <- sc_res$column_name[ grepl("^ni_forn",  sc_res$column_name,  ignore.case=TRUE)][1]
```

O padrão `^cod_forn` (início do nome) é mais específico que `forn` genérico, evitando capturar `nome_fornecedor` ou outros campos que contenham "forn" mas não sejam a chave de CNPJ. Na execução atual resolveu-se para `cod_fornecedor` (itens) e `ni_fornecedor` (resultados).

### Marcação de versões de contratação (repetições de `id_compra`)

O parquet de contratações traz mais de uma linha para o mesmo `id_compra`: são **versões sucessivas da mesma contratação**, geradas pelas atualizações do processo no sistema de origem — cada revisão acrescenta um novo registro, e o arquivo anual acumula todos eles. **Nenhuma linha é removida antes do JOIN.** Em vez disso, a view `v_contratacoes` marca cada linha com `ROW_NUMBER()` e adiciona a coluna `obs_versao_cont`:

```sql
SELECT * EXCLUDE (rn_cont),
  CASE WHEN rn_cont = 1 THEN '[VERSAO_MANTIDA_CONT]'
       ELSE                  '[VERSAO_EXCLUIDA_CONT]'
  END AS obs_versao_cont
FROM (
  SELECT *,
    ROW_NUMBER() OVER (
      PARTITION BY id_compra
      ORDER BY contratacao_excluida ASC  NULLS LAST,
               data_atualizacao    DESC NULLS LAST,
               data_inclusao       DESC NULLS LAST
    ) AS rn_cont
  FROM read_parquet('{pqt_cont}', union_by_name=true)
)
```

O critério triplo garante que a linha com `rn_cont = 1` seja a versão ativa mais recente (`contratacao_excluida ASC` prioriza `FALSE` sobre `TRUE`; o desempate usa timestamps). Todas as linhas entram no JOIN; a coluna `c_obs_versao_cont` é herdada pelo `bdncp_raw` e usada como critério vii do OutMGI no script 06.

**Escala medida.** A duplicação de contratações é pequena: em `dados/parquet_familia/contratacoes.parquet` (775.854 linhas, 772.680 `id_compra` distintos), apenas **3.174 linhas** — distribuídas por **2.214** `id_compra` — receberam `[VERSAO_EXCLUIDA_CONT]` (0,41% das linhas). Depois do fan-out dos resultados, essas linhas correspondem a **236.744 linhas** do `bdncp_tratado.parquet`.

| Marca em `v_contratacoes` | Linhas | `id_compra` distintos |
|---|---:|---:|
| `[VERSAO_MANTIDA_CONT]` | 772.680 | 772.680 |
| `[VERSAO_EXCLUIDA_CONT]` | 3.174 | 2.214 |

### Banco DuckDB persistente

Além do Parquet, o script cria `bdncp.duckdb` com 5 views para consultas interativas:
`v_contratacoes`, `v_itens`, `v_resultados`, `v_fornecedores`, `bdncp_raw`.

### Parquets intermediários por família (Fase 3c)

Após exportar o `bdncp_raw.parquet`, o script exporta cada família em um único Parquet consolidado para `dados/parquet_familia/`:

| Arquivo | Origem | Conteúdo |
|---|---|---|
| `contratacoes.parquet` | `v_contratacoes` | Todas as contratações com `obs_versao_cont` já calculada |
| `itens.parquet` | `v_itens` | Todos os itens de todos os anos (union) |
| `resultados.parquet` | `v_resultados` | Todos os resultados de todos os anos (union) |
| `fornecedores.parquet` | `v_fornecedores` | Cadastro de fornecedores consolidado |

Esses arquivos são partições por família sem o JOIN — úteis para inspecionar cada tabela individualmente ou fazer consultas que não precisam das demais famílias (ex.: explorar apenas contratações). São arquivos planos (sem particionamento por ano), comprimidos com zstd. Dimensões medidas:

| Arquivo | Linhas | Colunas | Chave | Valores distintos da chave |
|---|---:|---:|---|---:|
| `contratacoes.parquet` | 775.854 | 61 | `id_compra` | 772.680 |
| `itens.parquet` | 6.855.011 | 57 | `id_compra_item` | 6.576.765 |
| `resultados.parquet` | 5.025.991 | 48 | `id_compra_item` | 4.880.780 |
| `fornecedores.parquet` | 801.913 | 13 | `cnpj` | 622.390 (+179.523 linhas sem CNPJ) |

> **Distinção em relação ao `parquet_normalizado/`:** os arquivos em `parquet_familia/` já passaram pela view (`v_contratacoes` inclui `obs_versao_cont`; as demais são union de todos os anos). Já `parquet_normalizado/` contém os parquets originais particionados por ano, apenas com colunas renomeadas.

---

## 9. Script 06 — Tratamento de qualidade

**Arquivo:** `06_tratamento_bdncp.R`  
**Entrada:** `dados/bdncp_raw.parquet`  
**Saída:** `dados/bdncp_tratado.parquet`  
**Diagnóstico:** `src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_duplicatas.xlsx`

### Configurações de memória do DuckDB

Para bases grandes (> 10 GB), a operação de janela (`ROW_NUMBER`) pode esgotar a RAM disponível. O script configura o DuckDB logo após a conexão:

```r
dbExecute(con, "SET threads = 2")
dbExecute(con, "SET memory_limit = '10GB'")
dbExecute(con, "SET preserve_insertion_order = false")
dbExecute(con, glue("SET temp_directory = '{dir_dados}'"))
```

- `threads = 2` — reduz o paralelismo e o consumo de memória por thread.
- `memory_limit = '10GB'` — teto explícito de RAM; força o spill to disk antes de lançar OOM.
- `preserve_insertion_order = false` — permite ao DuckDB reordenar linhas internamente durante operações de sort/window, reduzindo memória intermediária. Não afeta a correção dos resultados — a ordem física de linhas em Parquet é irrelevante para análise.
- `temp_directory` — permite ao DuckDB despejar dados no disco (spill to disk) quando a RAM esgota, tornando a operação mais lenta mas garantindo que termine.

### Bloco 3 — Duplicatas e coluna ObsMGI

Verifica repetições no nível de item (`id_compra_item`). Repetições no nível de contratação (`id_compra`) são **marcadas no script 05** via `c_obs_versao_cont` — **nenhuma linha é removida em nenhum ponto do pipeline**, nem antes nem depois do JOIN. Isso é verificável nos arquivos: `bdncp_raw.parquet` e `bdncp_tratado.parquet` têm exatamente as **mesmas 19.220.175 linhas**; o `bdncp_tratado` apenas ganha duas colunas (167 → 169: `ObsMGI` e `OutMGI`).

> **O que `[DUPLICATA_EXCLUIDA]` marca.** Essas linhas têm duas origens. A primeira são as **atualizações registradas no sistema de origem**: cada revisão de uma contratação ou de um resultado gera um novo registro, duplicando os itens e os resultados correspondentes. A segunda, e principal, é a multiplicação provocada pelo próprio `LEFT JOIN` com `v_resultados` (§8.1). O `ROW_NUMBER()` deste bloco, portanto, **seleciona o registro mais atual e desfaz a multiplicação do JOIN**.

**Check 1 — nível item (`id_compra_item`):**  
Detecta `id_compra_item` que aparece mais de uma vez no BDNCP unificado. A marcação usa **dois window functions combinados em uma única query**: `COUNT(*) OVER` (`n_dup`) e `ROW_NUMBER()` (`rn_dup`):

```sql
SELECT *,
  COUNT(*) OVER (PARTITION BY i_id_compra_item) AS n_dup,
  ROW_NUMBER() OVER (
    PARTITION BY i_id_compra_item
    ORDER BY r_data_atualizacao DESC NULLS LAST,
             r_data_inclusao    DESC NULLS LAST,
             i_data_atualizacao DESC NULLS LAST,
             i_data_inclusao    DESC NULLS LAST
  ) AS rn_dup
FROM read_parquet(...)
```

O valor de `ObsMGI` é atribuído por um `CASE` de três condições, nesta ordem:

```sql
CASE
  WHEN n_dup = 1   THEN ''
  WHEN rn_dup = 1  THEN '[DUPLICATA_MANTIDA] id_compra_item=X; id_compra=Y'
  ELSE                  '[DUPLICATA_EXCLUIDA] id_compra_item=X; id_compra=Y'
END
```

**Distribuição medida no `bdncp_tratado.parquet` (após o 06b):**

| Categoria de `ObsMGI` | Linhas | % do total |
|---|---:|---:|
| `''` (item único) | 6.397.563 | 33,3% |
| `[DUPLICATA_MANTIDA]` | 179.202 | 0,9% |
| `[DUPLICATA_EXCLUIDA]` | **12.643.410** | **65,8%** |
| **Total** | **19.220.175** | 100% |

Conferência: `6.397.563 + 179.202 = 6.576.765` = exatamente o número de `id_compra_item` distintos da base. Ou seja, a marcação reduz a base a **uma linha por item**, como pretendido. Mas note a assimetria: apenas **179.202 itens** (2,7% dos 6,58 milhões) têm mais de uma linha, e eles sozinhos respondem por **12.822.612 linhas** — média de 71,6 linhas por item. A explicação está na próxima seção.

#### Por que 66% da base é marcada: o produto cartesiano itens × resultados

O `LEFT JOIN v_resultados ON i.id_compra_item = r.id_compra_item` é **muitos-para-muitos**, porque `id_compra_item` se repete nos **dois** lados. A tabela de itens do PNCP já traz os campos de resultado consolidados (§8, "Referência: estrutura das tabelas na API"): um item com *k* resultados aparece *k* vezes em `itens` **e** *k* vezes em `resultados`. O join produz **k² linhas**.

Distribuição de repetições de `id_compra_item` (medida nos parquets de família):

| Repetições | em `itens.parquet` | em `resultados.parquet` |
|---:|---:|---:|
| 1 | 6.398.830 | 4.810.664 |
| 2 | 154.688 | 54.043 |
| 3 | 9.472 | 7.816 |
| 4 | 6.541 | 2.582 |
| … | … | … |
| **máximo** | **1.982** | **1.982** |

Os quatro itens mais repetidos produzem, sozinhos, **6.895.824 linhas — 36% de toda a base**:

| `i_id_compra_item` | Repetições na origem | Linhas no `bdncp_tratado` |
|---|---:|---:|
| `1605520000009202400001` | 1.982 | 1.982² = **3.928.324** |
| `1605520000115202500001` | 1.198 | 1.198² = **1.435.204** |
| `1605570000030202500001` | 1.014 | 1.014² = **1.028.196** |
| `3801090000002202400012` | 710 | 710² = **504.100** |

> **Isso não enviesa os resultados** — o filtro `OutMGI = 0` mantém exatamente uma linha por item, e a linha eleita é uma linha válida. Mas explica o tamanho da base (19,2 milhões de linhas para 6,6 milhões de itens), explica por que os scripts 06/06b precisam de `spill to disk`, e situa a origem desses 12,6 milhões de registros: **decorrem das atualizações feitas no sistema, que geram novos registros para o mesmo item, e principalmente do fan-out do join**.
>
> **Melhoria possível (não implementada).** Deduplicar `v_itens` e `v_resultados` por `id_compra_item` *antes* do join — ou juntar por uma chave composta que inclua o identificador de resultado — reduziria a base de 19,2 para ~6,9 milhões de linhas sem alterar o conjunto de linhas com `OutMGI = 0`. Enquanto isso não for feito, mantém-se o comportamento aqui descrito, que é o que efetivamente gerou os arquivos em uso.


> **Por que ROW_NUMBER em vez de MAX(data)?** A abordagem anterior comparava timestamps via CAST para VARCHAR, sujeita a divergências de formato entre o valor calculado por `MAX()` em R e o valor lido do Parquet pelo DuckDB. O `ROW_NUMBER()` opera inteiramente dentro do DuckDB sobre os tipos temporais nativos, eliminando esse risco. Além disso, garante exatamente um vencedor por grupo mesmo quando dois registros têm timestamps idênticos.

### Exportação em duas etapas

O Bloco 3 e o Bloco 4 são aplicados em etapas separadas para evitar uma query monolítica sobre o `bdncp_raw.parquet` multi-GB:

1. **Bloco 3** → grava `bdncp_tmp.parquet` com a coluna `ObsMGI` já calculada.
2. **Bloco 4** → lê `bdncp_tmp.parquet`, adiciona `OutMGI`, grava `bdncp_tratado.parquet`.
3. **Limpeza** → `bdncp_tmp.parquet` é deletado ao final.

O `bdncp_tmp.parquet` é um arquivo intermediário temporário — não deve ser referenciado por scripts downstream.

O diagnóstico Excel (`diagnostico_duplicatas.xlsx`) gerado por este bloco contém duas abas: `01_resumo` (contagens totais) e `02_duplicatas_item` (detalhe dos `id_compra_item` duplicados).

### Bloco 4 — Campo OutMGI

Cria a coluna binária `OutMGI` (0 = na análise, 1 = fora da análise) com base em sete critérios:

| Critério | Coluna | Descrição |
|---|---|---|
| i | `c_contratacao_excluida IS DISTINCT FROM FALSE` | Contratação marcada como excluída |
| ii | `c_situacao_compra_nome IS DISTINCT FROM 'Divulgada no PNCP'` | Situação diferente de publicada |
| iii | `c_valor_total_homologado > 8.000.000.000` | Valor implausível (> R$ 8 bilhões) |
| iv | `r_situacao_compra_item_resultado_id IS DISTINCT FROM 1` | Exclui resultado cancelado (id=2) **e** resultados NULL |
| v | `i_situacao_compra_item IS DISTINCT FROM 2` | Situação do item diferente de "adjudicado" |
| vi | `ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%'` | Linha duplicada mais antiga (nível item) |
| vii | `c_obs_versao_cont = '[VERSAO_EXCLUIDA_CONT]'` | Versão mais antiga de contratação duplicada |

**Distribuição medida no `bdncp_tratado.parquet` (após o 06b):**

| `OutMGI` | Linhas | % |
|---|---:|---:|
| 0 (na análise) | 4.810.783 | 25,0% |
| 1 (fora da análise) | 14.409.392 | 75,0% |
| **Total** | **19.220.175** | 100% |

Os 75% de exclusão parecem drásticos, mas 65,8 pontos percentuais vêm do critério vi (o produto cartesiano descrito acima). Os demais critérios, aplicados sobre as 6.576.765 linhas que restariam, derrubam a base para 4.810.783 itens efetivamente analisáveis — 73% dos itens únicos.

> **Uso nas tabulações:** todas as queries dos scripts 07 e 08 filtram `WHERE OutMGI = 0`. **Sem esse filtro a base não está no grain de item** e qualquer agregação é inválida (§8.1).

---

## 10. Script 06b — Reclassificação de duplicatas

**Arquivo:** `06b_reclassificacao_duplicatas.R`  
**Entrada:** `dados/bdncp_tratado.parquet`  
**Saída:** `dados/bdncp_tratado.parquet` (sobrescreve) + `src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_duplicatas_v2.xlsx`

### O que faz

Recalcula as colunas `ObsMGI` e `OutMGI` sobre o `bdncp_tratado.parquet` com critérios de desempate estendidos para duplicatas de `id_compra_item`. Toda a estrutura da base (colunas, linhas) é mantida — apenas os valores dessas duas colunas computadas são atualizados.

### Por que um script separado do 06

Reprocessar o script 06 exige releitura do `bdncp_raw.parquet` (multi-GB) e nova execução do `ROW_NUMBER()` com spill to disk. O 06b opera sobre o `bdncp_tratado.parquet` já filtrado, sendo significativamente mais rápido para iterações nos critérios.

### Critérios de desempate (ORDER BY do ROW_NUMBER)

| Ordem | Critério | Lógica |
|---|---|---|
| 1 | `r_data_atualizacao DESC NULLS LAST` | Prefere resultado mais recentemente atualizado |
| 2 | `r_data_inclusao DESC NULLS LAST` | Desempate por data de inclusão do resultado |
| 3 | `i_data_atualizacao DESC NULLS LAST` | Prefere item mais recentemente atualizado |
| 4 | `i_data_inclusao DESC NULLS LAST` | Desempate por data de inclusão do item |
| 5 | `c_valor_total_homologado DESC NULLS LAST` | Prefere o maior valor homologado |
| 6 | contagem de não-nulos em c\_/i\_/r\_ DESC | Prefere a linha com mais campos preenchidos |

> Colunas `f_` (fornecedores) são excluídas da contagem do critério 6 — NULL nelas indica ausência de match de CNPJ, não dado incompleto. A expressão de contagem é gerada dinamicamente a partir do schema, sendo robusta a mudanças futuras de colunas.

### Configurações DuckDB

Mesmas do script 06: `threads=2`, `memory_limit='10GB'`, `preserve_insertion_order=false`, `temp_directory`.

### Diagnóstico

`diagnostico_duplicatas_v2.xlsx` contém quatro abas:
- `01_resumo` — contagens totais antes e depois
- `02_comparacao_obmgi` — distribuição de ObsMGI antes × depois
- `03_duplicatas_item` — detalhe dos `id_compra_item` com duplicata remanescente
- `04_criterios_desempate` — registro dos 6 critérios aplicados

---

## 11. Script 06c — Base Executivo Federal

**Arquivo:** `06c_base_executivo_federal.R`  
**Entrada:** `dados/bdncp_tratado.parquet`  
**Saída:** `dados/bdncp_executivo_federal.parquet` + `src/ETL/construcao-bdncp/outputs/diagnosticos/diagnostico_exec_federal.xlsx`

### O que faz

Filtra o `bdncp_tratado.parquet` para manter apenas os registros do **Poder Executivo Federal**, identificados por:

```sql
WHERE c_orgao_entidade_poder_id  = 'E'
  AND c_orgao_entidade_esfera_id = 'F'
```

A coluna `OutMGI` é preservada no arquivo resultante — o filtro analítico (`OutMGI = 0`) fica a cargo dos scripts downstream. Consequentemente, **o `bdncp_executivo_federal.parquet` herda o comportamento de grain descrito em §8.1**: não está no grain de item enquanto o filtro não for aplicado.

**Resultado medido:**

| Recorte | Linhas | `id_compra_item` distintos | `id_compra` distintos |
|---|---:|---:|---:|
| `bdncp_tratado.parquet` (universo nacional) | 19.220.175 | 6.576.765 | 776.937 |
| `bdncp_executivo_federal.parquet` (todas as linhas) | 13.596.346 | — | — |
| `bdncp_executivo_federal.parquet` com `OutMGI = 0` | **2.233.755** | **2.233.755** | **307.080** |

Ou seja: o Executivo Federal responde por 70,7% das linhas do universo nacional, mas a base analítica efetiva sobre a qual roda a série 08 tem **2,23 milhões de itens** em **307 mil contratações** — não os 13,6 milhões do arquivo bruto.

### Diagnóstico

`diagnostico_exec_federal.xlsx` contém duas abas:
- `01_resumo` — total de registros no bdncp_tratado, total filtrado e distribuição OutMGI
- `02_por_ano` — registros e contratações únicas por `i_ano` (apenas `OutMGI = 0`)

---

## 12. Script 07 — Tabulações preliminares simples

**Arquivo:** `07_tabulacoes_preliminares_simples.R`  
**Entrada:** `dados/bdncp_tratado.parquet`  
**Saída:** `tasks/tabulacoes-preliminares/outputs/tabulacoes_preliminares_simples_2025.xlsx`  
**Filtro temporal:** `YEAR(r_data_resultado) = 2025`

> **Script irmão.** Existe também `tasks/tabulacoes-preliminares/src/07_tabulacoes_data_resultado.R`, que gera as mesmas tabulações com `ANO_REF <- 2024` e grava em `tasks/tabulacoes-preliminares/outputs/tabulacoes_preliminares_data_resultado_2024.xlsx`. Os dois scripts compartilham a metodologia; diferem apenas no ano de referência e no formato de saída (`writexl` vs. `openxlsx`, este último com colunas de % do total e % do PIB).

### Filtro temporal

O critério de corte é o **ano da data de resultado** (`r_data_resultado`), não o ano de partição dos itens (`i_ano`). Isso inclui contratos cujos resultados foram registrados no ano de referência, independentemente de quando o item foi indexado no PNCP.

### Campo de valor: r_valor_total_homologado

O valor usado em todas as tabulações é **`r_valor_total_homologado`** — o valor homologado por item/resultado, proveniente da tabela de resultados (prefixo `r_`). Por estar no grain de item, pode ser **somado diretamente** sem subquery de colapso:

```sql
SELECT <dimensao>,
       SUM(r_valor_total_homologado) AS r_valor_total_homologado
FROM bdncp
WHERE OutMGI = 0 AND YEAR(r_data_resultado) = 2025
GROUP BY <dimensao>
```

> **Por que não `c_valor_total_homologado`?** Esse campo pertence à tabela de contratações e representa o valor total do contrato inteiro — o mesmo número se repete em todos os itens do contrato. Somar diretamente produziria múltipla contagem. Para usá-lo era necessário colapsar para grain de contratação via subquery com `MAX` antes de somar. O `r_valor_total_homologado` elimina essa necessidade e reflete o valor efetivamente homologado por item.

### Tabelas geradas

| Aba Excel | Dimensão | Filtro geográfico/institucional |
|---|---|---|
| `01_poder_esfera` | Poder × Esfera (cruzamento) | Universo completo |
| `02_natureza` | Natureza da compra (material/serviço) | Executivo Federal |
| `03_orgao_siorg` | Órgão (código SIORG + razão social) | Executivo Federal |
| `04_uf` | Unidade da Federação (`c_unidade_orgao_uf_sigla`) | Universo completo |
| `05_modalidade` | Modalidade de contratação | Universo completo |
| `06_min_superior` | Órgão superior (ministério), via `CASE WHEN` sobre razão social + *overrides* por `c_codigo_orgao` | Executivo Federal |
| `06b_min_superior` | Órgão superior (ministério), via *crosswalk* com `despesas_2024.xlsx` | Executivo Federal |

O filtro "Executivo Federal" aplica `c_orgao_entidade_poder_id = 'E' AND c_orgao_entidade_esfera_id = 'F'`.

### Tabelas 06 e 06b — Órgão superior (ministério)

O BDNCP identifica o órgão por **código SIORG** (`c_codigo_orgao`); a planilha de despesas orçamentárias usa **código SIAFI**. Os dois sistemas não se cruzam por código, então o agrupamento ministerial é feito de duas maneiras independentes, para conferência cruzada:

- **`06_min_superior`** — mapeamento direto em SQL: uma cadeia de `CASE WHEN` sobre `c_orgao_entidade_razao_social` (padrões `LIKE`), com *overrides* explícitos por `c_codigo_orgao` para as entidades que o nome não resolve. Tudo que não casa cai em `'Outros'`.
- **`06b_min_superior`** — *crosswalk* construído em R a partir de `despesas_2024.xlsx`: (1) match por nome normalizado (`toupper` + `iconv` para ASCII), que cobre sub-entidades homônimas nos dois sistemas (Fiocruz, INSS, comandos militares, universidades federais); (2) uma tabela de *overrides* por `c_codigo_orgao` para os grandes casos que o nome quebra — ministérios (que no despesas aparecem com sufixo "- ADMINISTRAÇÃO DIRETA") e o DNIT (com dezenas de códigos regionais). O *override* tem prioridade sobre o match por nome.

> As duas abas devem somar o mesmo total; a diferença entre elas está apenas na atribuição por ministério. Divergências apontam entidades mal mapeadas em um dos dois métodos.

### Tabela 02 — Natureza (detalhe)

Com `r_valor_total_homologado` já no grain de item, a tabela de natureza é uma agregação direta — não é necessário determinar "natureza dominante" por contrato:

```sql
SELECT i_material_ou_servico_nome,
       SUM(r_valor_total_homologado) AS r_valor_total_homologado
FROM bdncp
WHERE OutMGI = 0 AND YEAR(r_data_resultado) = 2025
  AND c_orgao_entidade_poder_id = 'E' AND c_orgao_entidade_esfera_id = 'F'
GROUP BY i_material_ou_servico_nome
```

> A abordagem de "natureza dominante" com três camadas SQL era necessária quando se usava `c_valor_total_homologado` (grain de contrato): era preciso eleger uma única natureza por contrato antes de somar. Com `r_valor_total_homologado` cada item contribui com seu próprio valor diretamente.
>
> **Comentários desatualizados no script.** Os comentários acima das Tabelas 1 e 2 em `07_tabulacoes_preliminares_simples.R` ainda mencionam "o MAX resolve o grain item" e "a natureza dominante entre seus itens" — resquícios da versão anterior. O SQL abaixo deles já é a versão direta com `SUM(r_valor_total_homologado)`; os comentários é que não foram atualizados.

### Tabela 03 — Órgão SIORG (detalhe)

Lista todos os órgãos do Executivo Federal com código SIORG (`c_codigo_orgao`) e razão social, ordenados por valor total homologado decrescente. Permite identificar os maiores compradores federais individualmente, sem agrupamento ministerial.

### Saída

O arquivo `tabulacoes_preliminares_simples_2025.xlsx` contém dados brutos (sem formatação de moeda, sem colunas Percent_Total ou Percent_PIB). Cada aba corresponde a uma tabela da lista acima. Pacote usado: `writexl` (o script também carrega `readxl`, para ler `despesas_2024.xlsx` na Tabela 06b).

---

## 13. Problemas encontrados e soluções

### P1 — Divergência de nomes de colunas entre anos

**Problema:** O SEGES renomeou colunas entre anos (ex.: `coluna_pncp` → `coluna`). O `union_by_name` do DuckDB criava colunas duplicadas com NAs.  
**Solução:** Script 04 detecta pares candidatos por similaridade Jaro-Winkler e aplica renomeação de alta confiança, gerando cópias normalizadas dos Parquets.

---

### P2 — Grain inadequado na Tabela 3 *(histórico — superado por P11)*

**Problema original:** A Tabela 3 usava `SUM(valor_total)` diretamente sobre os itens (grain de item), tornando-a metodologicamente distinta das demais tabelas.  
**Solução da época:** Reescrita para usar grain de contratação, com a natureza dominante determinada por `arg_max` sobre a soma de `i_valor_total` dos itens.  
**Situação atual:** ⚠️ **Não vale mais.** A adoção de `r_valor_total_homologado` (P11) tornou o colapso para grain de contratação desnecessário. **Nenhum script em uso emprega `arg_max`.** Registro mantido apenas como histórico da decisão.

---

### P3 — `ANY_VALUE` não-determinístico causa divergência residual *(histórico — superado por P11)*

**Problema:** `ANY_VALUE(c_valor_total_homologado)` podia selecionar valores diferentes entre queries quando o campo varia entre itens da mesma contratação.  
**Solução da época:** Substituição por `MAX(c_valor_total_homologado)`, determinístico e idêntico em qualquer query sobre o mesmo grupo.  
**Situação atual:** ⚠️ **Não vale mais.** Com `r_valor_total_homologado` no grain de item não há mais subquery de colapso, e portanto nem `ANY_VALUE` nem `MAX` nas tabulações. `MAX(c_valor_total_homologado)` sobrevive apenas em dois lugares: como critério 5 de desempate no script 06b e como coluna de inspeção no diagnóstico `diagnostico_duplicatas_v2.xlsx`.

---

### P4 — Detecção frágil da coluna de fornecedor em itens (script 05)

**Problema:** `grepl("forn", sc_iten$column_name)[1]` capturava o primeiro campo com "forn" no nome, que poderia ser `nome_fornecedor` em vez de `cod_fornecedor` dependendo da ordem do schema. O JOIN com fornecedores usaria o campo errado silenciosamente.  
**Solução:** `grepl("^cod_forn", ...)` — padrão ancorado no início do nome, específico para a coluna CNPJ.  
**Analogamente:** `grepl("^ni_forn", ...)` para a coluna de fornecedor em resultados.

---

### P5 — Desempate ambíguo em duplicatas com timestamps idênticos (script 06)

**Problema:** A lógica anterior marcava como `[DUPLICATA_MANTIDA]` o registro cuja `i_data_atualizacao` fosse igual ao `MAX` do grupo. Se dois registros tinham o mesmo timestamp, ambos recebiam `[DUPLICATA_MANTIDA]` e nenhum recebia `[DUPLICATA_EXCLUIDA]` — o grupo inteiro entrava na análise como se não houvesse duplicata.  
**Solução:** `ROW_NUMBER() OVER (PARTITION BY i_id_compra_item ORDER BY r_data_atualizacao DESC NULLS LAST, r_data_inclusao DESC NULLS LAST, i_data_atualizacao DESC NULLS LAST, i_data_inclusao DESC NULLS LAST)` — quatro níveis de desempate, priorizando datas de resultado antes das de item, garante exatamente um `rn = 1` por grupo.

---

### P6 — CAST VARCHAR para comparar timestamps (script 06)

**Problema:** A comparação `CAST(b.i_data_atualizacao AS VARCHAR) = CAST(di.data_mais_recente AS VARCHAR)` era frágil: o `MAX()` era calculado em R e gravado como data frame via `dbWriteTable`, podendo alterar o formato do timestamp durante a serialização.  
**Solução:** Eliminado automaticamente pela correção P5 — o `ROW_NUMBER()` opera inteiramente dentro do DuckDB sobre tipos temporais nativos, sem nenhum CAST ou passagem por R.

---

### P7 — Out of Memory no script 06

**Problema:** A operação `ROW_NUMBER() OVER (PARTITION BY ...)` sobre toda a base requer materialização em memória para ordenação. Em máquinas com pouca RAM livre (< 1 GB disponível), o DuckDB lança `Out of Memory Error`.  
**Solução:** Três configurações adicionadas logo após a conexão:
- `SET threads = 2` — reduz consumo paralelo de memória.
- `SET preserve_insertion_order = false` — reduz memória intermediária em operações de sort.
- `SET temp_directory = '...'` — permite spill to disk quando RAM esgota.

---

### P8 — Duplicatas de `id_compra` no parquet de contratações multiplicam o JOIN (script 05)

**Problema:** O parquet de contratações traz várias linhas para o mesmo `id_compra` — **confirmado: o máximo medido é de 67 linhas**. São versões sucessivas do mesmo processo, geradas pelas atualizações registradas no sistema de origem. Ao fazer o LEFT JOIN com itens, cada item era multiplicado por esse número de versões, produzindo `id_compra_item` repetidos em `bdncp_raw`. O Check 1 do script 06 sinalizava essas repetições via `ObsMGI`, mas o registro sobrevivente podia vir de qualquer duplicata de contratação, sem garantia de que seus campos (`c_valor_total_homologado`, etc.) fossem da versão mais recente.  
**Solução:** A view `v_contratacoes` no script 05 passou a usar `ROW_NUMBER() OVER (PARTITION BY id_compra ORDER BY contratacao_excluida ASC, data_atualizacao DESC, data_inclusao DESC)` para adicionar a coluna `obs_versao_cont` (`[VERSAO_MANTIDA_CONT]` ou `[VERSAO_EXCLUIDA_CONT]`).

**⚠️ Ponto de atenção — o que foi de fato executado.** A solução é de *marcação*, **não de exclusão**: **todas** as linhas de contratações entram no JOIN e **nenhuma é removida em nenhum momento**, nem antes nem depois. As versões antigas apenas recebem `OutMGI = 1` pelo critério vii do script 06, e continuam fisicamente na base. A prova está nos arquivos: `bdncp_raw.parquet` e `bdncp_tratado.parquet` têm as mesmas 19.220.175 linhas; `v_contratacoes` exporta as 775.854 linhas originais (772.680 mantidas + 3.174 excluídas). Qualquer leitura deste guia que sugira uma deduplicação *destrutiva* de contratações anterior ao JOIN está incorreta — isso nunca foi executado, e contraria a decisão transversal "marcar, nunca deletar".

**Escala real:** o efeito da duplicação de contratações é modesto — 3.174 linhas (0,41%) em 2.214 `id_compra`, somando +129.744 linhas no JOIN com itens (+1,9%). O que de fato inflou a base em 3× foi outro fenômeno, o produto cartesiano itens × resultados (§8.1 e §9).

**Consequência:** O Check 2 do script 06 (que detectava `COUNT(*) > COUNT(DISTINCT id_compra_item)` por `id_compra`) ficou redundante e foi removido. Apenas o Check 1 permanece.

---

### P9 — Desempate não-determinístico quando todas as datas são idênticas (script 06b)

**Problema:** Os quatro critérios de ordenação do `ROW_NUMBER()` no script 06 (`r_data_atualizacao`, `r_data_inclusao`, `i_data_atualizacao`, `i_data_inclusao`) não são suficientes quando dois registros duplicados têm exatamente os mesmos timestamps em todas essas colunas. Nesse caso, o DuckDB escolhe o vencedor de forma arbitrária dependendo do plano de execução — diferentes execuções do mesmo script podem marcar registros diferentes como `[DUPLICATA_MANTIDA]`, tornando o resultado não-reprodutível.  
**Solução:** O script 06b adicionou dois critérios adicionais de desempate após as quatro datas:
- **Critério 5:** `c_valor_total_homologado DESC NULLS LAST` — prefere a linha com maior valor homologado, assumindo que o registro mais completo tende a ter o valor correto.
- **Critério 6:** contagem de campos não-nulos nas colunas `c_`, `i_` e `r_` (excluindo `f_`) DESC — prefere a linha com mais dados preenchidos. A expressão é gerada dinamicamente a partir do schema, sendo robusta a mudanças futuras de colunas.

Com os seis critérios combinados, o desempate cobre os casos mais comuns de timestamps idênticos sem precisar de uma chave artificial.

---

### P10 — Cobertura incompleta de estados e municípios na base do ComprasGov

**Problema:** A base de dados do ComprasGov/PNCP não possui cobertura completa para entes subnacionais (estados e municípios). A adesão ao PNCP por parte de governos estaduais e municipais é ainda heterogênea: muitos entes ainda não publicam suas contratações na plataforma, ou o fazem de forma parcial. Isso significa que qualquer análise que inclua estados e municípios produziria totais sistematicamente subestimados e comparações entre entes distorcidas pela diferença de cobertura, não por diferenças reais de volume de compras.  
**Solução:** As análises foram restritas ao **Poder Executivo Federal**, cuja cobertura no PNCP é considerada completa e consistente ao longo do período analisado. O script 06c isola esse subconjunto (`c_orgao_entidade_poder_id = 'E'` e `c_orgao_entidade_esfera_id = 'F'`), e as tabulações do script 07 que envolvem desagregações institucionais (natureza da compra, órgão SIORG) aplicam esse filtro diretamente.

---

### P11 — `c_valor_total_homologado` não reflete o valor efetivamente homologado por item (scripts 07)

**Problema:** A primeira versão dos scripts usava `c_valor_total_homologado` — o valor total declarado no cabeçalho do **contrato inteiro**, campo da tabela de contratações (prefixo `c_`). Esse campo representa a intenção de contratação, não o valor efetivamente homologado em cada item. Dentro de um mesmo contrato, itens individuais podem ter resultados fracassados, revogados, desertos ou cancelados — e esses itens, mesmo após o filtro `OutMGI = 0`, ainda compõem o contrato cujo `c_valor_total_homologado` foi declarado. Usar esse campo significa atribuir o valor total do contrato a itens que, na prática, não geraram homologação, distorcendo o total calculado.  
**Solução:** Substituição por `r_valor_total_homologado` — o valor homologado registrado no **resultado de cada item**, campo da tabela de resultados (prefixo `r_`). Esse campo reflete o valor efetivamente homologado naquele item específico, sendo nulo ou zero nos itens sem resultado válido. Por já estar no grain de item, pode ser somado diretamente com `SUM`, sem necessidade de subquery de colapso para grain de contratação. Na versão anterior, usávamos subqueries com `MAX(c_valor_total_homologado)` para obter um valor único por contrato antes de somar — o que contornava a múltipla contagem por itens, mas não resolvia o problema de fundo: o valor do contrato continuava incluindo itens que não foram efetivamente homologados.

> **Ressalva importante:** "estar no grain de item" só é verdade **sob o filtro `OutMGI = 0`**. Sobre a base sem filtro, `SUM(r_valor_total_homologado)` conta a mesma linha até k² vezes (§8.1).

---

### P12 — O grain declarado não é o grain da base construída (scripts 05/06)

**Problema:** É intuitivo supor que `bdncp_raw`/`bdncp_tratado` estejam no grain `id_compra_item` ("uma linha por item"), já que itens é a tabela-fato. Não estão: são 19.220.175 linhas para 6.576.765 `id_compra_item` distintos (2,92 linhas por item). A causa é o join muitos-para-muitos entre `v_itens` e `v_resultados` — `id_compra_item` se repete nos dois lados, produzindo k² linhas para um item com k resultados (quatro itens sozinhos geram 6,9 milhões de linhas).  
**Solução documental:** o grain `id_compra_item` é propriedade da base **filtrada** (`OutMGI = 0` → 4.810.783 linhas = 4.810.783 itens distintos), não da base construída. Ver §8.1 e §9.  
**Solução técnica (pendente):** deduplicar `v_itens`/`v_resultados` por `id_compra_item` antes do join, ou usar chave composta com o identificador de resultado. Não implementada — a base em uso foi construída com o comportamento aqui descrito.

---

## 14. Reprodutibilidade

### Ordem de execução

Execute os scripts estritamente na ordem numérica:

```
01 → 02 → 03 → 04 → 05 → 06 → 06b → 06c → 07
```

Os scripts 02 e 03 são independentes entre si e podem rodar em paralelo, mas ambos precisam terminar antes do 04. O script 07 lê diretamente do `bdncp_tratado.parquet` gerado pelo 06b, sem depender do 06c; já o 06c é obrigatório para a série 08, que lê o `bdncp_executivo_federal.parquet`.

### Idempotência

⚠️ **Atenção — o comportamento não é uniforme.** Apenas os scripts **01, 02 e 03** verificam a existência do arquivo de saída e pulam o que já foi feito (retomada após queda). Os scripts **04, 05, 06, 06b, 06c e 07 sobrescrevem sempre**, sem checagem: rodá-los de novo refaz o trabalho do zero. Isso é seguro (as operações são determinísticas e reprodutíveis), mas custa tempo — o 05 e o 06 levam dezenas de minutos sobre a base completa.

Para **reprocessar um estágio**, delete os arquivos de saída daquele script e dos scripts posteriores, depois rode novamente na ordem.

| Script | Arquivos de saída a deletar para reprocessar |
|---|---|
| 01 | `dados/raw_csv/*.csv` |
| 02 | `dados/parquet/` (exceto `fornecedores/`) |
| 03 | `dados/parquet/fornecedores/` |
| 04 | `dados/parquet_normalizado/` |
| 05 | `dados/bdncp_raw.parquet`, `dados/bdncp.duckdb` e `dados/parquet_familia/` |
| 06 | `dados/bdncp_tratado.parquet` |
| 06b | `dados/bdncp_tratado.parquet` (sobrescreve — reprocessar 06b requer apenas re-rodar 06b) |
| 06c | `dados/bdncp_executivo_federal.parquet` |
| 07 | `tasks/tabulacoes-preliminares/outputs/tabulacoes_preliminares_simples_2025.xlsx` |

> **Cuidado com o 06b.** Ele lê e grava o **mesmo arquivo** (`bdncp_tratado.parquet`). É idempotente — a query descarta `ObsMGI`/`OutMGI` antigos (`SELECT * EXCLUDE (ObsMGI, OutMGI)`) e recalcula do zero, então rodá-lo duas vezes dá o mesmo resultado. Mas se ele falhar no meio da FASE 4, o `bdncp_tratado.parquet` pode ficar corrompido e será preciso re-rodar o 06 a partir do `bdncp_raw.parquet`.

### Verificação de consistência

**1. Estrutura da base (independente do ano de referência).** Os números abaixo foram medidos nos arquivos em uso e devem ser reproduzidos por uma reexecução do pipeline sobre os mesmos CSVs:

| Verificação | Valor esperado |
|---|---:|
| Linhas em `bdncp_raw.parquet` | 19.220.175 |
| Linhas em `bdncp_tratado.parquet` (deve ser **igual** à anterior) | 19.220.175 |
| Colunas: `bdncp_raw` → `bdncp_tratado` (+`ObsMGI`, +`OutMGI`) | 167 → 169 |
| `COUNT(DISTINCT i_id_compra_item)` | 6.576.765 |
| Linhas com `ObsMGI = ''` + `[DUPLICATA_MANTIDA]` (deve igualar a linha acima) | 6.576.765 |
| Linhas com `OutMGI = 0` | 4.810.783 |
| `COUNT(DISTINCT i_id_compra_item)` com `OutMGI = 0` (deve igualar a linha acima) | 4.810.783 |
| Linhas em `bdncp_executivo_federal.parquet` | 13.596.346 |
| Linhas em `bdncp_executivo_federal.parquet` com `OutMGI = 0` | 2.233.755 |

As duas igualdades marcadas são os testes que importam: a primeira confirma que **nada foi deletado** e que a marcação cobre todos os itens; a segunda confirma que a base filtrada **está** no grain `id_compra_item`.

```r
# teste do grain — deve retornar TRUE
dbGetQuery(con, "
  SELECT COUNT(*) = COUNT(DISTINCT i_id_compra_item) AS grain_ok
  FROM bdncp WHERE OutMGI = 0
")
```

**2. Tabulações do script 07.** Os totais devem obedecer:

- **Tabelas 01, 04 e 05** — universo completo (`OutMGI = 0`, `YEAR(r_data_resultado) = 2025`); **devem ter o mesmo total**.
- **Tabelas 02, 03, 06 e 06b** — subconjunto do Executivo Federal; totais menores, e **iguais entre si** (as quatro aplicam exatamente o mesmo filtro, mudando só a dimensão de agregação).

Para obter o total de referência do universo:

```r
dbGetQuery(con, "
  SELECT SUM(r_valor_total_homologado)
  FROM bdncp
  WHERE OutMGI = 0 AND YEAR(r_data_resultado) = 2025
")
```

Esse valor deve coincidir com a soma das linhas das tabelas `01_poder_esfera`, `04_uf` e `05_modalidade`.
