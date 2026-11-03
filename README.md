# Projeto MGI/CEPAL — Indicadores de Compras Públicas

Sistema de monitoramento e avaliação da **ENCP** (Estratégia Nacional de Compras
Públicas). O repositório reúne a construção da base **BDNCP**, o cálculo dos
indicadores e a entrega final.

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

| Se você quer… | Vá para |
|---|---|
| uma explicação simples de cada indicador | [`guia_didatico_indicadores_ENCP.html`](guia_didatico_indicadores_ENCP.html) |
| ler os resultados | [`Relat_planilhas/Produto_3_JO_267665_final_assinado.pdf`](Relat_planilhas/Produto_3_JO_267665_final_assinado.pdf) |
| consultar um indicador específico | [`Relat_planilhas/Base_Final_67_Indicadores_ENCP.xlsx`](Relat_planilhas/Base_Final_67_Indicadores_ENCP.xlsx) |
| entender como um indicador é definido | [`metodologia_indicadores_BDNCP.md`](metodologia_indicadores_BDNCP.md) |
| entender os indicadores sociais que usam a RAIS | [`metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md`](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md) |
| ver a consulta SQL que o produz | [`nota_sql_indicadores.md`](nota_sql_indicadores.md) |
| saber como a base foi construída | [`GUIA_PIPELINE_BDNCP.md`](GUIA_PIPELINE_BDNCP.md) |
| conhecer a estrutura da base | [`Memória_Base_BDNCP.md`](Mem%C3%B3ria_Base_BDNCP.md) |
| rodar ou auditar o código | [`R/`](R/), na ordem numérica |

Todos os documentos têm versão `.html` para leitura no navegador. Os `.md` são a
fonte — é neles que se edita. A exceção é o `guia_didatico_indicadores_ENCP.html`,
escrito direto em HTML e sem `.md` correspondente: é o material didático para
gestores, com os 67 indicadores em linguagem simples e uma seção exploratória de
novos indicadores (trabalho decente, regeneração, economia circular e tecnologias
limpas), cujos números vêm de `R/10_exploracao_novos_indicadores.R`.

---

## Estrutura

```
raiz/              documentação metodológica e referências
R/                 19 scripts, do download à entrega
dados/             base construída, parquets e diagnósticos
Relat_planilhas/   relatório final, base dos 67 e curadoria
```

**Raiz** — cinco documentos metodológicos, cada um em `.md` + `.html`:

- `GUIA_PIPELINE_BDNCP` — como a base foi montada, decisão a decisão
- `Memória_Base_BDNCP` — estrutura, campos e grain da base
- `metodologia_indicadores_BDNCP` — definição de cada indicador, com errata
- `metodologia_indicadores_sociais_RAIS_CNPJ_COMP` — os que exigem a RAIS
- `nota_sql_indicadores` — as consultas SQL (também em `.xlsx`)

Mais três PDFs de referência (plano de trabalho, manual da API, capítulo de
livro) e o `.Rproj`.

**`R/`** — o pipeline em ordem:

| Scripts | Etapa |
|---|---|
| `01`–`05` | download dos CSVs, conversão em parquet, API de fornecedores, construção do BDNCP |
| `06`–`06c` | tratamento, deduplicação e recorte do Executivo Federal |
| `07` | tabulações preliminares |
| `08_*` | cálculo dos indicadores — cinco scripts |
| `09_*` | consolidação, planilha de entrega e dashboard |
| `10` | exploração de novos indicadores (não oficiais) → `dados/diagnosticos/novos_indicadores_exploratorio.xlsx` |

O `09_dashboard.html` é a saída renderizada do `.Rmd` — abre direto no navegador,
sem precisar rodar nada.

**`dados/`** — `parquet/` guarda a base bruta particionada por ano (2021 a 2025,
janela mais larga que a analítica), com os fornecedores em blocos;
`parquet_familia/` traz os parquets consolidados por família — contratações,
itens, resultados e fornecedores, um arquivo cada, reunindo todos os anos;
`bdncp_executivo_federal.parquet` é a base analítica final; `diagnosticos/`
reúne as conferências feitas ao longo do tratamento; e `indicadores/` traz a
planilha consolidada, `indicadores_total.xlsx`.

**`Relat_planilhas/`** — a entrega: relatório assinado, base dos 67 indicadores,
dois comparativos (OCP e iniciativas da ENCP) e a subpasta de curadoria. Tem
README próprio descrevendo cada arquivo.

---

## Três coisas a saber antes de usar

**Git LFS é obrigatório.** Os parquets somam cerca de 2,6 GB e estão sob LFS.
Sem `git lfs install` antes do clone, você recebe ponteiros de texto no lugar
dos dados.

**A base só tem grain de item sob `OutMGI = 0`.** O arquivo bruto tem 13,6
milhões de linhas para bem menos itens distintos: além das duplicatas já
presentes na origem, os joins que montaram a base foram feitos antes da
deduplicação e multiplicaram ainda mais os registros. Qualquer agregação sem
esse filtro conta a mesma compra várias vezes. A escolha foi deliberada —
preservar a informação em vez de apagá-la. As duplicatas e demais ocorrências
problemáticas são marcadas, não excluídas, e o `OutMGI` recupera a
granularidade desejada no momento das tabulações e da construção dos
indicadores. Assim toda exclusão permanece auditável.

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
