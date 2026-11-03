# Memória — Construção da Base BDNCP

Registro do processo de construção da base analítica **BDNCP** (Banco de Dados Nacional de Compras Públicas), do download bruto (script 01) até a base do Executivo Federal (script 06c). Reúne os pontos mais importantes, as decisões metodológicas e os problemas enfrentados em cada etapa.

## Visão geral do pipeline

| Script | O que produz | Saída principal |
|--------|--------------|-----------------|
| **01** `download_csvs.R` | Baixa os CSVs anuais do PNCP | `dados/raw_csv/` (15 CSVs) |
| **02** `csv_para_parquet.R` | Converte CSV → Parquet por ano | `dados/parquet/{familia}/ano=YYYY/` |
| **03** `fornecedores_api.R` | Extrai fornecedores da API | `dados/parquet/fornecedores/bloco_*.parquet` |
| **04** `normalizacao_nomes.R` | Harmoniza nomes de colunas entre anos | `dados/parquet_normalizado/` |
| **05** `construir_bdncp.R` | Une tudo (LEFT JOIN) | `dados/bdncp_raw.parquet` |
| **06** `tratamento_bdncp.R` | Marca duplicatas (ObsMGI) e qualidade (OutMGI) | `dados/bdncp_tratado.parquet` |
| **06b** `reclassificacao_duplicatas.R` | Refina o desempate de duplicatas | `dados/bdncp_tratado.parquet` (sobrescreve) |
| **06c** `base_executivo_federal.R` | Filtra Poder Executivo Federal | `dados/bdncp_executivo_federal.parquet` |

**Fonte dos dados:** repositório aberto do SEGES/ComprasGov (`repositorio.dados.gov.br/seges/comprasgov/anual`), com três "famílias" de arquivos do PNCP — **contratações** (`VW_FT_PNCP_COMPRA`), **itens** (`VW_FT_PNCP_COMPRA_ITEM`) e **resultados de itens** (`VW_DM_PNCP_ITEM_RESULTADO`) — para os anos **2021–2025**. Os **fornecedores** vêm de uma API à parte (Compras.gov.br).

> **A espinha dorsal da base é o PNCP, não o Compras.gov.br.** Os três arquivos do SEGES são *views* do acervo do **PNCP** — a via de carga em massa do mesmo conteúdo que a API do PNCP serve registro a registro. Do Compras.gov.br vem **apenas** o enriquecimento de fornecedores (`f_*`). Ver a seção *Procedência dos dados* ao final, que detalha a distinção e o que ela permite (ou não) afirmar sobre cobertura.

**Ferramenta central:** **DuckDB** em modo *streaming* (não carrega os arquivos na RAM), com **Parquet + compressão zstd** como formato intermediário. Isso permite processar dezenas de GB em uma máquina comum.

**Grain da base:** os itens são a tabela-fato; contratações, resultados e fornecedores são anexados por *join*. Mas atenção: **`id_compra_item` é o grain da base _filtrada_, não da base construída**. `bdncp_raw.parquet` e `bdncp_tratado.parquet` têm 19.220.175 linhas para apenas 6.576.765 `id_compra_item` distintos (2,92 linhas por item), porque os *joins* usados no processo de consolidação da base única multiplicam linhas. Só com `OutMGI = 0` chega-se verdadeiramente a uma linha por item (4.810.783 linhas = 4.810.783 itens). Ver *Uma linha por item? Só depois do filtro*, adiante.

**Prefixos de origem das colunas:** `i_` (itens), `c_` (contratações), `r_` (resultados), `f_` (fornecedores). Só `ObsMGI` e `OutMGI` ficam sem prefixo — 169 colunas ao todo (52 `i_`, 59 `c_`, 44 `r_`, 12 `f_`, 2 computadas).

---

## Decisões metodológicas transversais (as mais importantes)

1. **Marcar, nunca deletar.** Em nenhuma etapa uma linha é removida da base — nem antes, nem depois do *join*. Problemas de qualidade e duplicatas são **sinalizados em colunas** (`c_obs_versao_cont`, `ObsMGI`, `OutMGI`), e o filtro analítico (`OutMGI = 0`) é aplicado só na hora de calcular indicadores. Isso preserva **auditabilidade** e permite reverter decisões.
   > **Verificado nos arquivos:** `bdncp_raw.parquet` e `bdncp_tratado.parquet` têm exatamente as mesmas **19.220.175 linhas**; o tratado só ganha duas colunas (167 → 169). A view `v_contratacoes` exporta as 775.854 linhas originais, com 3.174 delas marcadas `[VERSAO_EXCLUIDA_CONT]` — e nenhuma removida. **Não existe, em ponto algum do pipeline, uma deduplicação destrutiva de contratações anterior ao *join*.**

2. **DuckDB *streaming* + Parquet/zstd.** Todo o processamento pesado é feito em SQL sobre arquivos, sem materializar tudo na memória.

3. **Itens como tabela-fato.** Uma contratação tem vários itens; cada item pode ter vários resultados e um fornecedor. Manter o item como unidade evita perda de granularidade. O grain `id_compra_item`, porém, só se realiza **depois** do filtro `OutMGI = 0` (ver adiante).

4. **Marcação de duplicatas em dois níveis:** (a) **contratação** (`id_compra`) — versões do mesmo processo, marcadas no script 05; (b) **item** (`id_compra_item`) — repetições do mesmo item na base unificada, marcadas nos scripts 06/06b. Em ambos os casos: marcação, não remoção.

5. **`OutMGI` como filtro de qualidade em 7 critérios**, aplicado a jusante, não embutido na base.

6. **Enriquecimento de fornecedores só com cadastros ATIVOS** (`ativo=true` na API) — decisão que gera um **viés de cobertura conhecido** (ver script 03), relevante para os indicadores geográficos (UF e município do fornecedor).

Cada script grava também um **arquivo de diagnóstico** em `src/ETL/construcao-bdncp/outputs/diagnosticos/`, para rastreabilidade.

---

## 01 — `download_csvs.R` · Download dos CSVs brutos

**O que faz:** baixa os 15 CSVs (3 famílias × 5 anos) do repositório do SEGES/ComprasGov. O ano está apenas no **nome do arquivo** — a coluna `ano` só passa a existir no script 02, que a injeta como constante ao converter para Parquet.

**Pontos importantes / problemas:**
- Volume grande e conexão instável: **~15–20 GB no total**, com o maior arquivo em torno de **4 GB**. Timeout generoso (1 hora) via `options(timeout = 60*60)`.
- **Resiliente a quedas:** se um arquivo já existe e tem tamanho > 0, é **pulado**; em caso de erro, o arquivo **parcial é apagado** para não corromper a próxima execução. Basta rodar de novo para retomar.

---

## 02 — `csv_para_parquet.R` · CSV → Parquet particionado

**O que faz:** converte cada CSV em **Parquet particionado por ano** (`ano=YYYY/dados.parquet`), via `COPY ... read_csv_auto(...)` no DuckDB, com `sample_size = -1` (varre o arquivo inteiro para inferir tipos) e compressão zstd.

**Decisões / problemas enfrentados:**
- **`ignore_errors = true`** — necessário porque os CSVs do PNCP têm linhas malformadas que quebrariam a conversão; mas isso **descarta linhas silenciosamente**. Para não perder nada sem saber, o script roda um **diagnóstico de 3 métodos** (`diagnostico_linhas_descartadas.xlsx`):
  - **Método 1 — contagem binária:** conta bytes `\n` no CSV. **Superestima** o total, porque quebras de linha *dentro* de campos entre aspas (CSV válido) contam como linhas extras.
  - **Método 2 — `rejects_table` (DuckDB ≥ 0.9):** captura as linhas efetivamente rejeitadas, com o motivo.
  - **Método 3 — `COUNT(*)` DuckDB (CSV vs Parquet):** o DuckDB respeita aspas, então esse é o número **real** de descarte. `Diff = 0` → nenhuma linha foi realmente perdida.
- **Encoding:** os CSVs podem vir em latin-1; o script documenta como forçar `encoding='latin-1'` se aparecerem caracteres embaralhados.

---

## 03 — `fornecedores_api.R` · Cadastro de fornecedores via API

**O que faz:** extrai fornecedores da **API de dados abertos do Compras.gov.br** (`modulo-fornecedor/1_consultarFornecedor`), paginando e gravando um Parquet a cada **bloco de 40 páginas** (~20 mil registros por bloco). Se cair, retoma do bloco seguinte (blocos já gravados são pulados).

**Decisão metodológica central (com efeito nos indicadores):**
- A consulta usa **`ativo = true`** → retorna apenas fornecedores **ativos no Compras.gov/SICAF**. Consequência: fornecedores **inativos/baixados (além de estrangeiros e pessoas físicas)** não são enriquecidos, o que explica boa parte das **ausências de `f_*`** (município, UF, CNAE) na base final — impacto direto em E3/E4/E5 (geografia) e E1/E2 (REGIC).

**Problemas técnicos enfrentados:**
- **Instabilidade em HTTP/2:** o servidor às vezes fechava a conexão de forma irregular (`HTTP/2 stream was not closed cleanly`). Solução: **forçar HTTP/1.1** (`req_options(http_version = 2)`, a constante do libcurl para HTTP/1.1).
- **Robustez de rede:** `req_retry` com até 5 tentativas, *backoff* exponencial, retentativa em erros transientes (429/500/502/503/504) e também em falhas de rede; *throttle* conservador de **120 req/min**.
- **API que ignora `tamanhoPagina`:** uma sondagem inicial checa se a API respeitou o tamanho de página pedido (500); se ela caiu para o default, o script **ajusta o tamanho** automaticamente.

---

## 04 — `normalizacao_nomes.R` · Harmonização de nomes de colunas

**Problema de fundo:** o PNCP **renomeou colunas ao longo dos anos** (schema *drift*), então o mesmo campo pode ter nomes diferentes em 2021 e 2024. Unir os anos sem tratar isso geraria colunas duplicadas/inconsistentes.

**Bloco 1 — Diagnóstico (`diagnostico_colunas.xlsx`):** lê **apenas o schema** (metadados, sem carregar dados) de cada parquet por família e ano, monta uma **matriz de presença** por ano e classifica cada coluna:
- `estavel` — presente em todos os anos;
- `candidata_renomeacao` — provável renomeação entre anos;
- `parcial` — em mais de um ano, mas não todos;
- `isolada` — em apenas um ano.

A detecção de **pares de renomeação** usa três camadas de confiança:
- **Alta:** sufixo conhecido confirmado (`_pncp`, `_resumida`);
- **Média:** similaridade **Jaro-Winkler ≥ 0,90** + relação de prefixo + **separação temporal** (uma coluna some quando a outra aparece);
- **Baixa:** apenas similaridade **≥ 0,80**.

**Bloco 2 — Normalização:** aplica **somente as renomeações de alta confiança** (conservador), gravando cópias em `dados/parquet_normalizado/` e **preservando os originais**. A forma canônica escolhida é o **nome mais curto** (ou o que apareceu primeiro, em caso de empate).

**O que de fato mudou:** comparando as duas pastas, **só os arquivos de `ano=2025` foram alterados** — 24 colunas renomeadas (13 em contratações, 6 em itens, 5 em resultados). Os anos 2021–2024 foram copiados sem alteração. Exemplos: `data_inclusao_pncp` → `data_inclusao`, `situacao_compra_nome_pncp` → `situacao_compra_nome`, `descricao_resumida` → `descricao`.

> **O sufixo `_pncp` não é removido em bloco.** Só some quando existe a coluna gêmea sem sufixo em outro ano. Seis colunas com `_pncp`/`_PNCP` **sobrevivem** na base final, por não terem par: `i_srk_pncp_item_compra`, `i_ID_contratacao_PNCP`, `c_data_publicacao_pncp`, `c_numero_controle_PNCP`, `r_id_contratacao_pncp`, `r_numero_controle_PNCP_compra`.

---

## 05 — `construir_bdncp.R` · Unificação (o *join* central)

**O que faz:** une as três famílias + fornecedores num único dataset analítico **`bdncp_raw`**, exportado como `bdncp_raw.parquet` e como banco `bdncp.duckdb` (5 views).

**Etapas e decisões:**
- **Schema discovery:** descobre dinamicamente as chaves de fornecedor (`cod_forn*` em itens, `ni_forn*` em resultados) — robusto a variações de nome.
- **Prefixação e exclusão de chaves:** todas as colunas recebem prefixo de origem (`i_`/`c_`/`r_`/`f_`); as chaves de *join* (`id_compra`, `id_compra_item`, `ano`, `cnpj`) e o `ni_fornecedor` de resultados são excluídas para não repetir.
- **Deduplicação de contratações (nível `id_compra`):** a view `v_contratacoes` marca versões do mesmo processo via `ROW_NUMBER()` — `PARTITION BY id_compra`, `ORDER BY contratacao_excluida ASC, data_atualizacao DESC, data_inclusao DESC`. A versão mantida recebe `[VERSAO_MANTIDA_CONT]` e as demais `[VERSAO_EXCLUIDA_CONT]` em **`c_obs_versao_cont`** (nada é removido).
- **O *join*:** **itens é a tabela-fato**. `LEFT JOIN` de contratações (por `id_compra`), resultados (por `id_compra_item`) e fornecedores (por `i.cod_fornecedor = f.cnpj`). O `LEFT` garante que **nenhum item se perde** mesmo se houvesse um sem contratação/resultado/fornecedor correspondente.

**Saídas:** `bdncp_raw.parquet` (19.220.175 linhas, 167 colunas), `bdncp.duckdb`, parquets intermediários por família em `dados/parquet_familia/`, e `diagnostico_bdncp_raw.xlsx` (schema + contagens por fonte, incluindo versões mantidas/excluídas de contratação).

> Importante: **este script não aplica nenhum tratamento de qualidade** — só unifica. Duplicatas de item e `OutMGI` ficam para o 06.

### Uma linha por item? Só depois do filtro

**Nenhuma das quatro tabelas de origem tem chave única**, e os `LEFT JOIN` multiplicam linhas:

**Por que o join com resultados explode.** A tabela de itens do PNCP já traz os campos de resultado consolidados. Um item com *k* resultados aparece *k* vezes em `itens` **e** *k* vezes em `resultados` — e o join por `id_compra_item` é muitos-para-muitos, produzindo **k² linhas**. Quatro itens sozinhos geram 6,9 milhões de linhas (36% da base):

| `id_compra_item` | Repetições | Linhas geradas |
|---|---:|---:|
| `1605520000009202400001` | 1.982 | 3.928.324 |
| `1605520000115202500001` | 1.198 | 1.435.204 |
| `1605570000030202500001` | 1.014 | 1.028.196 |
| `3801090000002202400012` | 710 | 504.100 |

> **Isso não enviesa os indicadores** — o filtro `OutMGI = 0` mantém exatamente uma linha por item. Mas significa que **qualquer agregação sobre a base sem esse filtro é inválida**, e que os registros marcados como `[DUPLICATA_EXCLUIDA]` **não são duplicatas exclusivas da fonte (oriundas, por exemplo, de um processo de atualização), mas resultam, principalmente, do processo de junção** (efeito fan-out do *join*).

> **Melhoria não implementada:** deduplicar `v_itens`/`v_resultados` por `id_compra_item` pode ser uma opção. Mas, o tratamento com o uso do filtro OutMGI garante que a deduplicação seja implementada e o grain analítico da base seja, de fato, uma linha por item (e foi como se procedeu aqui).

---

## 06 — `tratamento_bdncp.R` · ObsMGI + OutMGI

**Bloco 3 — Duplicatas de item e `ObsMGI`:** detecta `id_compra_item` que aparecem mais de uma vez na base unificada e marca cada linha em **`ObsMGI`**:
- `''` — item único;
- `[DUPLICATA_MANTIDA] ...` — versão escolhida do grupo;
- `[DUPLICATA_EXCLUIDA] ...` — demais versões.

O desempate usa `ROW_NUMBER()` — `PARTITION BY i_id_compra_item`, `ORDER BY r_data_atualizacao, r_data_inclusao, i_data_atualizacao, i_data_inclusao (DESC NULLS LAST)`. O `id_compra` entra na mensagem para rastreabilidade. **Nada é removido** — só marcado.

**Distribuição medida** (após o 06b):

| `ObsMGI` | Linhas | % |
|---|---:|---:|
| `''` (único) | 6.397.563 | 33,3% |
| `[DUPLICATA_MANTIDA]` | 179.202 | 0,9% |
| `[DUPLICATA_EXCLUIDA]` | 12.643.410 | 65,8% |

A marcação reduz corretamente a base a uma linha por item.

**Bloco 4 — `OutMGI` (filtro de qualidade em 7 critérios):** `OutMGI = 1` (excluído da análise) se **qualquer** um for verdadeiro:

| # | Critério | Regra |
|---|----------|-------|
| i | Contratação excluída | `c_contratacao_excluida IS DISTINCT FROM FALSE` |
| ii | Não divulgada no PNCP | `c_situacao_compra_nome != 'Divulgada no PNCP'` |
| iii | Valor implausível | `c_valor_total_homologado > 8.000.000.000` |
| iv | Resultado inválido | `r_situacao_compra_item_resultado_id != 1` (exclui cancelados e resultados NULL) |
| v | Item não homologado | `i_situacao_compra_item != 2` |
| vi | Duplicata de item descartada | `ObsMGI LIKE '[DUPLICATA_EXCLUIDA]%'` |
| vii | Versão antiga de contratação | `c_obs_versao_cont = '[VERSAO_EXCLUIDA_CONT]'` |

**Resultado medido:** `OutMGI = 0` em **4.810.783** linhas (25,0%) e `OutMGI = 1` em **14.409.392** (75,0%). Dos 75%, 65,8 pontos vêm do critério vi (o artefato do *join*); os demais critérios derrubam os 6.576.765 itens únicos para 4.810.783 efetivamente analisáveis (73%).

**Saída:** `bdncp_tratado.parquet` + `diagnostico_duplicatas.xlsx`.

**Nota técnica:** o DuckDB é configurado com `threads=2`, `memory_limit=10GB`, `preserve_insertion_order=false` e `temp_directory` no próprio diretório de dados — para dar conta do volume sem estourar RAM nem disco temporário.

---

## 06b — `reclassificacao_duplicatas.R` · Refino do desempate

**Problema resolvido:** o desempate do 06 podia deixar **empates** (dois registros do mesmo `id_compra_item` com a mesma data), gerando escolha não-determinística de qual versão manter.

**Solução:** recalcula `ObsMGI`/`OutMGI` com um `ORDER BY` **estendido**, acrescentando dois critérios:
1. `r_data_atualizacao` DESC
2. `r_data_inclusao` DESC
3. `i_data_atualizacao` DESC
4. `i_data_inclusao` DESC
5. **`c_valor_total_homologado` DESC** *(novo)*
6. **`n_nao_nulos` DESC** *(novo)* — nº de colunas preenchidas, contadas **apenas em `c_`/`i_`/`r_`**.

**Decisão importante:** a contagem de não-nulos **exclui as colunas `f_`** (fornecedores), porque `NULL` em fornecedor indica **ausência de match na API**, não dado incompleto — contá-las penalizaria injustamente itens de fornecedores não enriquecidos. A expressão de não-nulos é gerada dinamicamente a partir do schema (robusta a mudanças de colunas).

**Efeito:** entre as versões duplicadas, mantém-se a **mais recente e, em empate, a de maior valor homologado e mais completa**. Só `ObsMGI` e `OutMGI` mudam; o arquivo é **sobrescrito**. Diagnóstico em `diagnostico_duplicatas_v2.xlsx` (com comparação antes/depois).

---

## 06c — `base_executivo_federal.R` · Recorte do Executivo Federal

**O que faz:** filtra `bdncp_tratado.parquet` para o **Poder Executivo Federal**:
```sql
WHERE c_orgao_entidade_poder_id  = 'E'
  AND c_orgao_entidade_esfera_id = 'F'
```
gerando **`bdncp_executivo_federal.parquet`** — a base sobre a qual rodam todos os scripts de indicadores (série 08).

**O que este filtro descarta:** a base de entrada é o **universo nacional do PNCP** (19.220.175 linhas, com estados, municípios, DF, Judiciário e Legislativo); a saída tem 13.596.346 linhas (70,7%) do Executivo Federal. O recorte federal é decisão *desta* etapa, não uma limitação da fonte — os demais entes continuam disponíveis em `bdncp_tratado.parquet` caso a análise se amplie. Ver *Procedência dos dados*.

**Tamanho real da base analítica.** Como o `OutMGI` é preservado, o arquivo herda o comportamento de grain descrito na seção 05. Aplicando o filtro:

| Recorte | Linhas | `id_compra_item` distintos | `id_compra` distintos |
|---|---:|---:|---:|
| `bdncp_executivo_federal.parquet` (bruto) | 13.596.346 | — | — |
| com `OutMGI = 0` | **2.233.755** | **2.233.755** | **307.080** |

**Diagnóstico:** `diagnostico_exec_federal.xlsx` reporta o % do total que é Executivo Federal, a distribuição de `OutMGI` e as contratações únicas por ano (com `OutMGI = 0`).

---

## Encadeamento final

```
01 download ─► 02 csv→parquet ─► 04 normaliza nomes ─┐
                                                     ├─► 05 join ─► bdncp_raw.parquet
03 API fornecedores ─────────────────────────────────┘
        │
        ▼
06 ObsMGI + OutMGI ─► 06b refino do desempate ─► bdncp_tratado.parquet
        │
        ▼
06c filtro Executivo Federal ─► bdncp_executivo_federal.parquet ─► (scripts 08: indicadores)
```

**Base final para os indicadores:** `dados/bdncp_executivo_federal.parquet` — 13.596.346 linhas, 169 colunas prefixadas por origem, com as marcações de qualidade (`OutMGI`, `ObsMGI`, `c_obs_versao_cont`). **O grain `id_compra_item` só vale sob `WHERE OutMGI = 0`** (2.233.755 itens). Todo script da série 08 deve aplicar esse filtro antes de qualquer agregação.

### Testes de sanidade

Reexecutando o pipeline sobre os mesmos CSVs, estes números devem se repetir:

| Verificação | Esperado |
|---|---:|
| Linhas em `bdncp_raw.parquet` | 19.220.175 |
| Linhas em `bdncp_tratado.parquet` — **igual à anterior** (prova de que nada foi deletado) | 19.220.175 |
| Colunas `bdncp_raw` → `bdncp_tratado` | 167 → 169 |
| `COUNT(DISTINCT i_id_compra_item)` no tratado | 6.576.765 |
| `ObsMGI = ''` + `[DUPLICATA_MANTIDA]` — **igual à anterior** | 6.576.765 |
| Linhas com `OutMGI = 0` | 4.810.783 |
| `COUNT(DISTINCT i_id_compra_item)` com `OutMGI = 0` — **igual à anterior** (prova do grain) | 4.810.783 |
| Linhas em `bdncp_executivo_federal.parquet` | 13.596.346 |
| … com `OutMGI = 0` | 2.233.755 |

---

## Procedência dos dados — PNCP e Compras.gov.br

### O que é PNCP (quase tudo)

As três famílias baixadas pelo script 01 são *views* do data warehouse do SEGES/MGI construídas **sobre o acervo do PNCP** — os próprios nomes de arquivo dizem isso (`VW_FT_PNCP_COMPRA`, `VW_FT_PNCP_COMPRA_ITEM`, `VW_DM_PNCP_ITEM_RESULTADO`). O repositório `repositorio.dados.gov.br/seges/` é a **via de carga em massa** do mesmo acervo que a API do PNCP serve registro a registro; não é uma fonte concorrente nem um subconjunto.

O schema confirma campo a campo: `c_numero_controle_PNCP`, `i_ID_contratacao_PNCP`, `c_data_publicacao_pncp`, `c_situacao_compra_nome = 'Divulgada no PNCP'`, `c_amparo_legal_*`, `c_modalidade_id`, `c_modo_disputa_id`, `c_srp`, `c_tipo_instrumento_convocatorio_*` — é o modelo de dados da Lei 14.133/2021 tal como o PNCP o define.

**Cobertura, verificada empiricamente** em `bdncp_tratado.parquet` (isto é, *antes* do recorte do 06c), por esfera e poder do órgão:

| esfera | poder | linhas | órgãos |
|---|---|---:|---:|
| F | E | 13.596.346 | 733 |
| E | E | 1.890.115 | 599 |
| M | N | 1.677.361 | 691 |
| E | N | 609.719 | 32 |
| F | J | 402.369 | 31 |
| M | E | 293.407 | 503 |
| N | N | 282.862 | 686 |
| D | E | 178.852 | 51 |
| … | | | |

> ⚠️ **A coluna é de _linhas_, não de itens.** Como explicado na seção 05, a base tem 2,92 linhas por `id_compra_item`. Estes números servem para demonstrar **presença** de cada esfera/poder na base, que é o ponto desta seção — mas não devem ser lidos como contagens de itens nem comparados com volumes de compras. Para isso, filtre `OutMGI = 0` e conte `DISTINCT i_id_compra_item`.

Há município, estado, Distrito Federal, Judiciário e Legislativo. **A base bruta é o universo nacional do PNCP**, não o que transita pelo Compras.gov.br/SIASG. O recorte para Executivo Federal é obra exclusiva do script 06c.

### O que é Compras.gov.br (só os fornecedores)

As 12 colunas `f_*` — `f_ativo`, `f_codigoCnae`, `f_nomeCnae`, `f_nomeMunicipio`, `f_ufSigla`, `f_porteEmpresaId/Nome`, `f_naturezaJuridicaId/Nome`, `f_habilitadoLicitar`, `f_cpf`, `f_nomeRazaoSocialFornecedor` — vêm do cadastro **SICAF**, pela API do Compras.gov.br (script 03). **Não têm equivalente no PNCP.**

O PNCP carrega do fornecedor apenas o que consta no *resultado do item*: `r_nome_razao_social_fornecedor`, `r_porte_fornecedor_id`, `r_natureza_juridica_id`, `r_codigo_pais`. **Nenhum CNAE vem na tabela de itens ou resultados, daí um motivo relevante para enriquecimento com a API de fornecedores.**

### As duas APIs do PNCP (não confundir)

| URL | O que é | Serve para extração? |
|---|---|---|
| `pncp.gov.br/api/pncp/` | **API de integração** — rota de *escrita*, usada pelos sistemas que publicam no PNCP. Quase toda `POST`/`PUT`/`PATCH`/`DELETE`, com autenticação; os poucos `GET` exigem CNPJ + ano + sequencial já conhecidos. | Não |
| `pncp.gov.br/api/consulta/` | **API pública de consulta** (`/v1/contratacoes/publicacao`, `/v1/atas`, `/v1/contratos`, `/v1/pca`). Pagina por faixa de data e modalidade. | Sim, mas 5 anos de base nacional exigiriam dezenas de milhares de chamadas — o CSV anual do SEGES é uma via mais fácil para este volume, com o mesmo conteúdo. |

---

## Apêndice — DuckDB *streaming* + Parquet + zstd (por que essa combinação)

Três peças que se encaixam e são o que torna todo o pipeline viável numa máquina comum, apesar do volume (dezenas de GB).

### DuckDB — um "banco analítico dentro do R"

DuckDB é um banco de dados **OLAP** (analítico) que roda **dentro do próprio processo do R** — não tem servidor nem instalação externa (a analogia usual é *"o SQLite da análise de dados"*). Duas características importam aqui:
- Ele **consulta arquivos Parquet e CSV diretamente** (`read_parquet('...')`), sem precisar "importar" os dados para um banco.
- É **colunar e vetorizado**: processa lotes de colunas, o que é rápido para agregações, *joins* e *window functions* — exatamente o que os scripts fazem.

### "Modo streaming" — processar sem carregar tudo na RAM

Quando se faz, por exemplo:

```sql
COPY (SELECT * FROM read_csv_auto('arquivo_de_4GB.csv'))
TO 'saida.parquet' (FORMAT 'parquet', COMPRESSION 'zstd')
```

o DuckDB **não abre o arquivo inteiro na memória**: lê em **pedaços** (lotes de linhas), transforma cada lote e vai **gravando o Parquet aos poucos**. Um CSV de 4 GB é convertido usando algumas centenas de MB de RAM, não 4 GB. É o processamento **maior-que-a-memória** (*out-of-core*).

Quando uma operação precisa juntar muitos dados de uma vez (por exemplo, o `ROW_NUMBER()` de deduplicação nos scripts 06/06b, que ordena grupos), o DuckDB **derrama o excedente para o disco** em vez de estourar a RAM. Por isso as configurações:

```r
dbExecute(con, "SET memory_limit = '10GB'")
dbExecute(con, glue("SET temp_directory = '{...}'"))   # onde derramar o excedente
dbExecute(con, "SET preserve_insertion_order = false")  # libera o motor a reordenar/streamar
```

> **"streaming" = ler e escrever em fluxo, em pedaços**, sem materializar a base inteira na memória.

### Parquet — colunar, tipado e compactado

O CSV bruto do PNCP é texto puro, orientado a linhas, sem tipos e gigante. O Parquet resolve os três problemas:
- **Colunar:** guarda os dados por coluna. Se um cálculo só precisa de `r_valor_total_homologado` e `i_ano`, o DuckDB **lê só essas colunas** (*projection pushdown*).
- **Com estatísticas por bloco (*row group*):** guarda min/max por coluna, então filtros como `WHERE i_ano = 2025` **pulam blocos inteiros** sem ler (*predicate pushdown*).
- **Tipado:** preserva números, datas e booleanos (o CSV transforma tudo em texto).
- **Particionável:** por isso o script 02 grava em `.../ano=2023/`, `.../ano=2024/` — só a partição do ano de interesse é aberta.

### zstd — o compressor

**zstd** (Zstandard) é o algoritmo de compressão aplicado **dentro** do Parquet, coluna por coluna (o `COMPRESSION 'zstd'` nos `COPY`). A vantagem é o **equilíbrio**: taxa de compressão alta (dados de compras, cheios de texto repetido, encolhem muito) com **descompressão muito rápida** — arquivos pequenos no disco e ainda rápidos de ler.

### Como se combinam no pipeline

1. **Uma vez** (script 02): o CSV enorme, lento e sem tipos vira **Parquet+zstd** — pequeno, tipado, colunar e particionado por ano.
2. **Todo o resto** (join no 05, `ObsMGI`/`OutMGI` no 06/06b, filtro EF no 06c): roda **SQL direto sobre os Parquets**, em streaming, gravando novos Parquets com `COPY (...) TO`. A base completa **nunca precisa caber na RAM**.

Resultado prático: dá para construir e reprocessar, repetidas vezes, uma base de ~19 milhões de linhas e ~170 colunas numa máquina comum — porque o DuckDB lê/escreve em fluxo e o Parquet+zstd mantém tudo compacto e rápido de acessar.

---

*Documento de memória do processo de construção da base. Para as fórmulas dos indicadores calculados sobre esta base, ver `metodologia_indicadores_BDNCP`, `metodologia_indicadores_sociais_RAIS_CNPJ_COMP` e `nota_sql_indicadores`.*
