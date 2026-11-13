# Projeto MGI/CEPAL — Indicadores de Compras Públicas

Sistema de monitoramento e avaliação da **ENCP** (Estratégia Nacional de Compras
Públicas). O repositório reúne a construção da base **BDNCP**, o cálculo dos
indicadores e a entrega final.

> **Origem do repositório.** Este repositório é um *fork* do repositório
> original do projeto, cedido pelo MGI (Ministério da Gestão e da Inovação em
> Serviços Públicos) à Transparência Brasil. A versão aqui mantida foi
> reorganizada (pastas `src/ETL`, `tasks` e `docs`) e pode divergir da original.

**Universo analítico:** Poder Executivo Federal, 2023–2025.
**Resultado:** 67 indicadores nas fichas técnicas (73 códigos calculados,
contando variantes e especificações alternativas).

> **Por que o recorte não é nacional.** A intenção original era construir um
> BDNCP de abrangência nacional. Isso não foi possível com as fontes empregadas
> — o repositório de dados abertos do SEGES —, porque parte dos municípios não
> declara suas contratações nesse sistema, o que foi confirmado junto ao MGI.
> Uma base nacional montada apenas com essas fontes teria cobertura desigual
> entre entes federativos, e qualquer comparação territorial refletiria a
> lacuna de declaração. Por isso a análise foi
> restringida ao **Poder Executivo Federal**, onde a cobertura é completa.

---

## Por onde começar

A documentação para leitura está publicada em
**<https://transparencia-brasil.github.io/indicadores-encp/>** (índice em
[`docs/index.html`](docs/index.html)).

| Se você quer… | Vá para |
|---|---|
| uma explicação simples de cada indicador | [`guia_didatico_indicadores_ENCP.html`](docs/tasks/indicadores-encp/docs/guia_didatico_indicadores_ENCP.html) |
| ler os resultados | [`Produto_3_JO_267665_final_assinado.pdf`](docs/referencias/Produto_3_JO_267665_final_assinado.pdf) |
| consultar um indicador específico | [`Base_Final_67_Indicadores_ENCP.xlsx`](tasks/indicadores-encp/inputs/Base_Final_67_Indicadores_ENCP.xlsx) |
| entender como um indicador é definido | [`metodologia_indicadores_BDNCP.md`](tasks/indicadores-encp/docs/metodologia_indicadores_BDNCP.md) |
| entender os indicadores sociais que usam a RAIS | [`metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md`](tasks/indicadores-encp/docs/metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md) |
| ver a consulta SQL que o produz | [`nota_sql_indicadores.md`](tasks/indicadores-encp/docs/nota_sql_indicadores.md) |
| saber como a base foi construída | [`GUIA_PIPELINE_BDNCP.md`](src/ETL/construcao-bdncp/docs/GUIA_PIPELINE_BDNCP.md) |
| conhecer a estrutura da base | [`Memória_Base_BDNCP.md`](src/ETL/construcao-bdncp/docs/Mem%C3%B3ria_Base_BDNCP.md) |
| rodar ou auditar o código | [`src/ETL/`](src/ETL/) e [`tasks/`](tasks/), na ordem numérica |

Os `.md` são a fonte — é neles que se edita. A versão `.html` de cada um fica em
`docs/`, no mesmo caminho relativo; hoje o site só publica o eixo ambiental (veja
[Publicação](#publicação)). A exceção é o `guia_didatico_indicadores_ENCP.html`,
escrito direto em HTML e sem `.md` correspondente: é o material didático para
gestores, com os 67 indicadores em linguagem simples e uma seção exploratória de
novos indicadores (trabalho decente, regeneração, economia circular e tecnologias
limpas), cujos números vêm de `tasks/novos-indicadores/src/10_exploracao_novos_indicadores.R`.

---

## Estrutura

```text
src/ETL/construcao-bdncp/      etapas 01–06c: dos CSVs à base do Executivo Federal
  src/R/                       scripts
  docs/                        guia do pipeline e memória da base (.md)
  outputs/diagnosticos/        conferências de cada etapa (.xlsx)
tasks/
  tabulacoes-preliminares/     07: tabulações exploratórias da base
  indicadores-encp/            08–09: cálculo, consolidação e entrega dos indicadores
    src/                       scripts 08_* e 09_*
    inputs/                    base dos 67, comparativos e planilhas de curadoria
    outputs/                   planilhas de indicadores (indicadores_total.xlsx)
    docs/                      metodologias, nota SQL e dashboard (.md/.Rmd)
  novos-indicadores/           10: exploração de novos indicadores (não oficiais)
docs/                          site publicado (GitHub Pages): HTMLs + index.html
  referencias/                 PDFs de acesso restrito — não publicados no site
dados/                         base em parquet — fora do Git (veja dados/README.md)
```

Cada task segue o padrão `src/` (código), `inputs/` (o que ela lê além da base),
`outputs/` (o que ela grava) e `docs/` (fontes da documentação).

**O pipeline em ordem:**

| Scripts | Etapa | Onde |
|---|---|---|
| `01`–`05` | download dos CSVs, conversão em parquet, API de fornecedores, construção do BDNCP | `src/ETL/construcao-bdncp/src/R/` |
| `06`–`06c` | tratamento, deduplicação e recorte do Executivo Federal | `src/ETL/construcao-bdncp/src/R/` |
| `07` | tabulações preliminares | `tasks/tabulacoes-preliminares/src/` |
| `08_*` | cálculo dos indicadores — cinco scripts | `tasks/indicadores-encp/src/` |
| `09_*` | consolidação, planilha de entrega e dashboard | `tasks/indicadores-encp/src/` e `docs/` |
| `10` | exploração de novos indicadores (não oficiais) | `tasks/novos-indicadores/src/` |
| `11` | indicadores de editais da TB, TB-1 a TB-3 (não oficiais; alimentam o `eixo_ambiental_ENCP.html`) | `tasks/novos-indicadores/src/` |

O dashboard é a saída renderizada de `tasks/indicadores-encp/docs/09_dashboard.Rmd`,
publicada em `docs/tasks/indicadores-encp/docs/09_dashboard.html`.

**`tasks/indicadores-encp/inputs/`** — base dos 67 indicadores (que também é a
tabela De-Para entre códigos oficiais e códigos dos scripts), dois comparativos
(OCP e iniciativas da ENCP) e as planilhas de curadoria lidas pelos scripts 08.
Tem README próprio descrevendo cada arquivo.

**`docs/referencias/`** — relatório final assinado (Produto 3), plano de
trabalho, manual da API e um capítulo de livro. Ficam no repositório, mas o
`docs/_config.yml` os exclui do site.

---

## Dados

A base não está no GitHub: os parquets somam cerca de 2,6 GB e estão no
`.gitignore`. O [`dados/README.md`](dados/README.md) diz onde obtê-los e onde
colocá-los. Com `dados/bdncp_executivo_federal.parquet` no lugar, as tasks 07–10
rodam direto; as etapas 01–06c reconstroem a base do zero (~20 GB de CSV).

O `.gitattributes` mantém os parquets configurados para **Git LFS** — a forma
que o projeto previa para versioná-los. Hoje nenhum parquet é versionado, então
o LFS não envia nada; para versionar, basta tirar os parquets do `.gitignore`
(com `git lfs install` feito na máquina).

---

## Publicação

O site é servido pelo GitHub Pages a partir de `docs/` no branch `main`.
**Atenção:** no plano da organização, o site é **público** mesmo com o
repositório privado. Só entra em `docs/` o que pode ser lido por qualquer pessoa;
dados com CPF ou nomes de pessoas físicas (como a amostra em
`tasks/tabulacoes-preliminares/outputs/`) nunca vão para lá.

**Só o `eixo_ambiental_ENCP.html` é público.** Os demais HTMLs continuam em
`docs/`, mas são de acesso restrito: o `docs/_config.yml` os exclui do site (como
faz com `docs/referencias/`), e o índice os lista na seção "Documentos do projeto
(acesso restrito)", com links para o `.md` no repositório privado. O
`_render-docs.R` lê essa lista de exclusão e não recoloca no índice o que estiver
excluído. Para publicar outro documento, tire-o do `exclude` e adicione-o à seção
pública do `docs/file-structure.json`.

O índice informa que este repositório é apenas uma replicação, feita pela
Transparência Brasil, dos resultados do repositório original desenvolvido pelo MGI.

Para publicar um documento editado:

```sh
Rscript _render-docs.R tasks/indicadores-encp/docs/metodologia_indicadores_BDNCP.md
```

O script gera o HTML no caminho espelhado em `docs/`, reescreve os links (`.md` →
`.html`; código → URL no GitHub, via `_links.lua`) e atualiza o
`docs/file-structure.json`, que alimenta o índice. Títulos e descrições do índice
são editados à mão nesse JSON; documentos novos entram em "Sem classificação".

---

## Quatro coisas a saber antes de usar

**A base só tem grain de item sob `OutMGI = 0`.** O arquivo bruto tem 13,6
milhões de linhas para bem menos itens distintos: além das duplicatas já
presentes na origem, os joins que montaram a base foram feitos antes da
deduplicação e multiplicaram ainda mais os registros. Qualquer agregação sem
esse filtro conta a mesma compra várias vezes. A escolha foi deliberada —
preservar a informação em vez de apagá-la. As duplicatas e demais ocorrências
problemáticas são marcadas, não excluídas, e o `OutMGI` recupera a
granularidade desejada no momento das tabulações e da construção dos
indicadores. Assim toda exclusão permanece auditável.

**Alguns insumos ficam fora do repositório.** A RAIS identificada, usada por
`08_indicadores_aprovados_RAIS_CNPJ_COMP.R`, é indicada pela variável de ambiente
`DIR_RAIS`. O mapa do dashboard lê `dados/assets/brazil-states.geojson`.

**O G6 foi retificado em agosto de 2026.** Passou do grain de contratação para o
de item: de 84,99 / 88,19 / 88,60 para **78,29 / 81,51 / 83,51**. Se você
comparar com material anterior, veja a Errata E-01 na metodologia.

---

## Escala dos indicadores

Percentual (× 100) em todos os de razão, **exceto**: índices HHI (E5, A9, E22),
quocientes locacionais (E1, E2 e os QLs sociais), índice 1–4 do E13, e G1, em
dias. O E16 e suas variantes são percentuais que podem ser negativos.

---

*Os valores de 2025 são provisórios: 11,2% dos itens ainda constavam como
"Em andamento" na apuração, contra cerca de 2% em 2023 e 2024.*
