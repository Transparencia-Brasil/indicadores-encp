# Metodologia dos Indicadores Calculados a partir do BDNCP — Projeto MGI/CEPAL

**Fonte de referência:** `Indicadores_Econômico, Social e Ambiental e Gestao 24-04-2026_Produto2.xlsx` (e `indicadores_incluidos_cesta_aprovados.xlsx`, para os indicadores da cesta incluída)
**Scripts de cálculo:**
- `tasks/indicadores-encp/src/08_indicadores_aprovados.R` — E3–E11, S1, S2, G1, G3–G6, A1–A12;
- `tasks/indicadores-encp/src/08_indicadores_aprovados_eco_faltantes.R` — E1, E2 (REGIC) e **E14** (Compras de Defesa: `E4` frase exata + `E4_kw` palavras‑chave);
- `tasks/indicadores-encp/src/08_indicadores_aprovados_incluidos_cesta.R` — E6 (proxy MEI), E10, E13, E16, E17, E18, E19, E21, G10, S11, S15, `P_familiar_indig_quil_ass`, `Inclusao_Equidade`;
- `tasks/indicadores-encp/src/08_indicadores_aprovados_RAIS_CNPJ_COMP.R` — S3, S4, S6, S7, S8, S9, S13, S14, **S16, S17** (indicadores que exigem a RAIS Identificada; documentado à parte em [metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md));
- `tasks/indicadores-encp/src/08_indicadores_aprovados_propostos_final.R` — **G11–G20, E22–E26, S18** (leva final proposta, fonte `Propostas_Indicadores_Novos.xlsx`, aba `Planilha1`).

**Base de dados:** `dados/bdncp_executivo_federal.parquet` (todos os quatro scripts leem esta base com `OutMGI = 0`)
**Universo:** Poder Executivo Federal (`c_orgao_entidade_poder_id = 'E'` e `c_orgao_entidade_esfera_id = 'F'`)
**Período analítico:** 2023, 2024 e 2025
**Escala:** todos os indicadores de **participação** são expressos em **percentual (× 100)** — ver [2.6](#26-escala-e-unidade-dos-indicadores). Exceções (não percentuais): E1/E2 e os QLs sociais (S3–S9, S13, S14, S16, S17) são **quocientes locacionais** (razões em torno de 1); E5/A9 são **índices HHI**; E13 é um **índice de escala 1–4** (média ponderada); G1 é medido em **dias**.
**Última atualização:** agosto de 2026 — ver [Errata](#0-errata-e-histórico-de-revisões)

> Os indicadores sociais que dependem da **RAIS Identificada** (S3, S4, S6–S9, S13, S14, S16, S17) **não** são calculados nos scripts do BDNCP — são produzidos em script próprio, com documento metodológico separado ([metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md)). Este documento cobre os indicadores calculáveis a partir do BDNCP, distribuídos por quatro scripts (`08_indicadores_aprovados.R`, `08_indicadores_aprovados_eco_faltantes.R`, `08_indicadores_aprovados_incluidos_cesta.R` e `08_indicadores_aprovados_propostos_final.R`).

---

## Sumário

0. [Errata e histórico de revisões](#0-errata-e-histórico-de-revisões)
1. [Panorama geral dos indicadores aprovados](#1-panorama-geral-dos-indicadores-aprovados)
2. [Infraestrutura de cálculo](#2-infraestrutura-de-cálculo)
3. [Princípios metodológicos transversais](#3-princípios-metodológicos-transversais)
4. [Eixo Econômico](#4-eixo-econômico)
5. [Eixo Social](#5-eixo-social)
6. [Eixo Gestão](#6-eixo-gestão)
7. [Eixo Ambiental](#7-eixo-ambiental)
8. [Indicadores aprovados não calculáveis com o BDNCP](#8-indicadores-aprovados-não-calculáveis-com-o-bdncp)
9. [Referências metodológicas](#9-referências-metodológicas)

---

## 0. Errata e histórico de revisões

Registro de retificações em indicadores já divulgados. Cada entrada descreve o que mudou, a motivação e o efeito numérico, para permitir a reconciliação com resultados anteriores. O SQL correspondente está em [nota_sql_indicadores.md](nota_sql_indicadores.md), seção *Errata*.

### E-01 — G6 (Índice de Sucesso das Licitações) passa ao grain de item

**Data:** agosto de 2026 · **Indicador:** G6 · **Script:** `08_indicadores_aprovados.R`

**O que havia.** O índice era calculado no grain de **contratação**: um processo contava como bem-sucedido se **ao menos um** de seus itens estivesse adjudicado. O denominador incluía todas as contratações do ano, inclusive as cujos itens estavam integralmente "Em andamento".

**Por que foi retificado.**

1. **Incompatibilidade com G3 e G4.** Esses dois sempre estiveram no grain de item. Com G6 em contratação, os três indicadores da mesma família mediam unidades diferentes — compará-los ou somá-los era inválido.

2. **A regra "ao menos um" superestimava o sucesso.** Uma contratação que adjudicava 1 item e deixava 9 desertos contava como sucesso pleno. Medida a diferença, a regra elevava o índice em cerca de 10 pontos percentuais frente ao grain de item. E o caso não é raro: em 2024, 9.306 contratações tinham item adjudicado convivendo com item deserto e 8.374 com item fracassado; apenas ~58% das contratações têm item único.

3. **Denominador contaminado.** Contratações inteiramente "Em andamento" entravam no denominador sem poder entrar no numerador, deprimindo o índice de forma variável conforme a maturidade do ano.

**O que passou a valer.** Numerador e denominador no grain de item, com o mesmo denominador de G3 e G4 — itens com status final (`i_situacao_compra_item IN (2,3,4,5)`).

**Efeito numérico.**

| Ano | Antes | Depois | Diferença |
|---|---:|---:|---:|
| 2023 | 84,99 | 78,29 | −6,70 pp |
| 2024 | 88,19 | 81,51 | −6,68 pp |
| 2025 | 88,60 | 83,51 | −5,09 pp |

**Ganho colateral — propriedade de partição.** No grain de item os quatro status finais são mutuamente exclusivos e exaustivos, de modo que passa a valer exatamente:

```
G6 + G3 + G4 + taxa de anulados = 100
```

Verificado: 78,29 + 12,32 + 7,62 + 1,77 = 100,00 (2023); 81,51 + 7,46 + 8,68 + 2,35 = 100,00 (2024); 83,51 + 4,84 + 9,56 + 2,09 = 100,00 (2025). A igualdade funciona como teste de consistência automático — se divergir de 100, há erro de filtro ou dupla contagem.

**Documentos afetados por esta errata:** a seção [G6](#g6--índice-de-sucesso-das-licitações-retificado--ver-errata-e-01) e a tabela de status da [6.1](#61-views-utilizadas-no-eixo-gestão) deste documento; a seção G6 da nota SQL; a planilha `lista_indicadores_consolidada.xlsx`; o dashboard e o relatório.

---

### E-02 — E6 deixa de ser publicado em duplicidade

**Data:** agosto de 2026 · **Indicador:** E6 · **Scripts:** `08_indicadores_aprovados.R` e `08_indicadores_aprovados_incluidos_cesta.R`

Dois scripts exportavam o código E6. O de `08_indicadores_aprovados.R` media a participação de MEIs pelo campo de porte do fornecedor e retornava **zero**, porque o PNCP não distingue MEI de ME nesse campo. O de `08_indicadores_aprovados_incluidos_cesta.R` usa a **proxy por natureza jurídica** (`r_natureza_juridica_id = 2135`, Empresário Individual), que é a versão documentada na [Seção 4](#e6--participação-das-meis-no-valor-homologado) deste documento.

**O que mudou:** o E6 de valor zero saiu do `Resumo_Simples` de `08_indicadores_aprovados.R`. A aba de diagnóstico `E6_MEI_limitacao` permanece, por registrar a limitação do campo de porte. O E6 canônico passa a ser exclusivamente a proxy.

---

### E-03 — Uniformização da escala nos documentos derivados

**Data:** agosto de 2026 · **Alcance:** transversal

O `× 100` já havia sido aplicado ao SQL de todos os indicadores de razão, mas dois consumidores não haviam acompanhado.

**Rótulo de unidade.** O `Resumo_Simples` registrava `"proporção (0–1)"` para valores que já eram percentuais. Passou a marcar como percentual todos os indicadores de razão, mantendo escala própria apenas para os índices HHI (E5, A9, E22), os quocientes locacionais (E1, E2 e os QLs sociais), o índice de intensidade tecnológica (E13) e o tempo em dias (G1).

**Relatório.** `09_relatorio.Rmd` multiplicava o valor por 100 ao formatar, sobre um dado que já vinha em percentual. O `valor * 100` foi removido, `A9` e `E22` entraram na lista de índices e G1 passou a ser formatado em dias.

**Dashboard.** Nenhuma correção foi necessária: `09_dashboard.Rmd` normaliza os percentuais para proporção no carregamento (`valor / 100`) e os formatadores convertem de volta na exibição — desenho internamente consistente. O único ajuste foi acrescentar **E22** à lista de códigos que não são percentuais, para que o HHI geográfico não fosse dividido por 100 indevidamente.

**Efeito numérico:** nenhum sobre os indicadores.

> **Nota de consistência.** Convivem duas convenções: os arquivos `.xlsx` guardam percentuais em escala 0–100, e o dashboard trabalha internamente em 0–1. A conversão está isolada no carregamento e documentada no próprio script. Ao acrescentar um indicador que não seja percentual, é obrigatório incluí-lo em `cods_nao_pct` — caso contrário, ele será dividido por 100 sem necessidade.

---

## 1. Panorama geral dos indicadores aprovados

A tabela abaixo consolida todos os indicadores com status **Aprovado** nas abas da planilha de referência, indicando se são calculáveis exclusivamente com o BDNCP e se foram **efetivamente calculados** (no script 08 ou no script dedicado de econômicos faltantes / no script de RAIS).

> **Convenção:** ✅ = sim | ❌ = não | ⚠️ = parcial/com ressalvas | 🔜 = aprovado, cálculo diferido | 🔗 = calculado em script de RAIS separado

### Eixo Econômico (15 aprovados)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| E1 | LQ de Fornecedores por Hierarquia Urbana (REGIC) | ❌ | ✅ |
| E2 | Quociente Locacional de Equilíbrio Territorial (= LQ do Valor Homologado Médio) | ❌ | ✅ |
| E3 | Participação do Norte e Nordeste no Valor Homologado | ✅ | ✅ |
| E4 | Grau de Concentração do Sudeste | ✅ | ✅ |
| E5 | Índice de Concentração Regional (HHI por UF) | ✅ | ✅ |
| E6 | Participação das MEIs no Valor Homologado | ✅ ⚠️ | ✅ ⚠️ |
| E7 | Participação das MEs no Valor Homologado | ✅ | ✅ |
| E8 | Participação das EPPs no Valor Homologado | ✅ | ✅ |
| E9 | Participação de MPEs em Contratações Não-Exclusivas | ✅ | ✅ |
| E10 | Índice de Concentração em Grandes Empresas ("Demais") | ✅ ⚠️ | ✅ |
| E11 | Participação das Compras com Margem de Preferência | ✅ ⚠️ | ✅ |
| E12 | Índice de Dependência Externa | ❌ | ❌ |
| E13 | Índice de Intensidade Tecnológica | ❌ ⚠️ | ✅ |
| E14 | Participação das Compras de Defesa | ⚠️ | ✅ ⚠️ |
| E15 | Participação das Compras de Energia | ⚠️ | ❌ |

**Indicadores econômicos adicionais (cesta incluída — `indicadores_incluidos_cesta_aprovados.xlsx`)**

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| E16 | Índice de Diferença entre o Valor Estimado e o Valor Homologado | ✅ | ✅ |
| E17 | Índice de Intensidade das PDPs (Ministério da Saúde) | ❌ | ✅ ⚠️ |
| E18 | Índice de Internalização Avançada das PDPs (Fase IV) | ❌ | ✅ ⚠️ |
| E19 | Aplicação da Margem de Preferência por NCM Elegível | ❌ | ✅ |
| E20 | Racionalização de Bens Móveis | ✅ | 🔜 |
| E21 | CR5 — Concentração nos 5 Maiores Fornecedores | ✅ | ✅ |

**Indicadores econômicos da leva final proposta** (`Propostas_Indicadores_Novos.xlsx`, aba `Planilha1`)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| E22 | HHI Geográfico de Fornecedores (por Região) | ✅ | ✅ |
| E23 | Grau de Concentração do Sul | ✅ | ✅ |
| E24 | Grau de Concentração do Centro-Oeste | ✅ | ✅ |
| E25 | CR4 Estadual | ✅ | ✅ |
| E26 | Participação de Pessoas Físicas nas Contratações | ✅ | ✅ |

> **E22–E25** localizam a compra pela **sede do fornecedor** (`f_ufSigla`, cadastro SICAF), na mesma convenção de E3, E4 e E5 — inclusive quanto ao denominador, que é o valor homologado total, com os itens sem UF formando categoria própria. **E26** usa `r_tipo_pessoa`. Calculados em [`tasks/indicadores-encp/src/08_indicadores_aprovados_propostos_final.R`](../src/08_indicadores_aprovados_propostos_final.R).

> **E1 e E2 (REGIC):** ❌ em "Calc. só BDNCP?" porque exigem bases externas (REGIC 2018, população/SIDRA e DTB/IBGE), mas ✅ em "Calculado?" — **são calculados** no script dedicado [`tasks/indicadores-encp/src/08_indicadores_aprovados_eco_faltantes.R`](../src/08_indicadores_aprovados_eco_faltantes.R) (fórmulas na [Seção 4](#4-eixo-econômico); cobertura e perda amostral do casamento município→REGIC em [3.4](#34-cobertura-do-casamento-município--regic-indicadores-e1-e-e2)).
>
> **Notas de cálculo:** **E10** é uma proxy — participação das empresas de porte "Demais" (nem ME nem EPP) no valor homologado —, sem cruzamento com a RAIS (⚠️ = proxy, não a identificação de grandes empresas por CNPJ). **E13** é uma média ponderada de intensidade tecnológica a partir do CNAE do fornecedor (⚠️ não é "por região"). **E14** (Compras de Defesa) é calculado por casamento textual com o catálogo BID em duas variantes (frase exata e palavras‑chave — preliminar). **E16–E21** vêm da cesta incluída, calculados em [`tasks/indicadores-encp/src/08_indicadores_aprovados_incluidos_cesta.R`](../src/08_indicadores_aprovados_incluidos_cesta.R). **E20** (bens móveis), **E12** (Dependência Externa) e **E15** (Energia) ficam diferidos.

### Eixo Social (15 aprovados)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| S1 | Participação de OSCs nas Compras Públicas | ✅ | ✅ |
| S2 | Participação de Cooperativas nas Compras Públicas | ✅ | ✅ |
| S3 | Índice relativo de igualdade salarial de gênero (micro) | ❌ | 🔗 |
| S4 | Índice relativo de participação feminina na força de trabalho | ❌ | 🔗 |
| S5 | Proporção de Compras junto a Negócios de Impacto | ❌ | ❌ |
| S6 | Índice relativo de representatividade de gênero na direção | ❌ | 🔗 |
| S7 | Índice relativo de inclusão racial dos fornecedores | ❌ | 🔗 |
| S8 | Índice relativo de igualdade salarial racial | ❌ | 🔗 |
| S9 | Índice relativo de representatividade negra em cargos de chefia | ❌ | 🔗 |
| S10 | Proporção de Publicações com Menção a Inclusão/Equidade (DOU) | ❌ | ❌ |
| S11 | Participação da Agricultura Familiar nas Compras Públicas | ✅ | ✅ |
| S12 | Proporção de Publicações de Contratações de Alimentação c/ Grupos Tradicionais | ❌ | ❌ |
| S13 | Índice de Focalização em Empresas Inclusivas | ❌ | 🔗 |
| S14 | Índice relativo de formalização ampliada | ❌ | 🔗 |
| S15 | Participação das Compras da Agricultura Familiar no Total de Alimentos | ✅ | ✅ |

**Indicador social da leva final proposta** (`Propostas_Indicadores_Novos.xlsx`, aba `Planilha1`)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| S18 | Participação de Cooperativas e OSCs nas Compras Públicas | ✅ | ✅ |

> **S18** unifica num único numerador os conjuntos que S1 (OSCs) e S2 (cooperativas) medem separadamente. Calculado em [`tasks/indicadores-encp/src/08_indicadores_aprovados_propostos_final.R`](../src/08_indicadores_aprovados_propostos_final.R).

> Os indicadores marcados com 🔗 (S3, S4, S6, S7, S8, S9, S13, S14 e ainda **S16 e S17** — QL de igualdade salarial de gênero nos segmentos ME/EPP e "Demais", não listados na tabela acima por não terem código próprio na planilha-fonte original) exigem cruzamento BDNCP × **RAIS Identificada** pelo CNPJ do fornecedor e são calculados em script dedicado, documentado em [metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md). Os indicadores sociais calculados a partir do BDNCP são **S1, S2** (`08_indicadores_aprovados.R`) e **S11, S15** (`08_indicadores_aprovados_incluidos_cesta.R`).

> Calculamos ainda dois indicadores sociais complementares, por busca textual no BDNCP: **`P_familiar_indig_quil_ass`** (participação de fornecedores da agricultura familiar, indígenas, quilombolas e assentados nas compras de alimentos) e **`Inclusao_Equidade`** (contratos com menção a inclusão e equidade). Ver metodologia na [Seção 5](#5-eixo-social).

### Eixo Ambiental (17 aprovados)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| A1 | Participação de Tecnologias Limpas | ✅ | ✅ |
| A2 | Participação da Economia Circular | ✅ | ✅ |
| A3 | Participação de Monitoramento e Gestão Ambiental | ✅ | ✅ |
| A4 | Participação de Contratações Voltadas à Regeneração Ambiental | ✅ | ✅ |
| A5 | Participação de Compras Associadas à Mitigação Climática | ✅ | ✅ |
| A6 | Participação de Compras Voltadas à Adaptação Climática | ✅ | ✅ |
| A7 | Participação da Mitigação, Adaptação e Resiliência nas Compras Verdes | ✅ | ✅ |
| A8 | Participação das Compras de Energia Renovável | ✅ | ✅ |
| A9 | HHI — Concentração Regional das Compras Verdes | ✅ | ✅ |
| A10 | Participação das Compras de Produtos com Conteúdo Reciclado | ✅ | ✅ |
| A11 | Participação das Compras em Produtos da Bioeconomia | ✅ | ✅ |
| A12 | Participação das Compras em Produtos da Bioindústria | ✅ | ✅ |
| A13 | Participação de Compras em Energia de Alta Emissão – Consumo | ✅ | 🔜 |
| A14 | Participação de Compras em Energia de Alta Emissão – Investimento | ✅ | 🔜 |
| A15 | HHI de Concentração Carbônica (HHI_C) | ✅ | 🔜 |
| A16 | HHI de Concentração Carbônica – Investimento | ✅ | 🔜 |
| A17 | Participação das Compras em Setores de Alta Intensidade Carbônica | ✅ | 🔜 |

> **A1–A12 são calculados no script 08** a partir de lista curada de códigos CATMAT/CATSER (11 trilhas) — metodologia completa na [seção 7](#7-eixo-ambiental). A1–A6 e A11/A12 têm denominador = total geral; **A7/A8/A9** usam a "cesta de compras verdes" (união das 11 trilhas, deduplicada por conjunto — ver [7.5](#75-deduplicação-da-cesta-de-compras-verdes)); A10 usa o total do eixo economia circular. **A13–A17** aguardam a curadoria de energia de alta/baixa emissão e da taxonomia de intensidade carbônica.

### Eixo Gestão (10 aprovados)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| G1 | Tempo Médio de Conclusão das Contratações | ✅ | ✅ |
| G2 | Índice de Intensidade Financeira das Contratações de Soluções Inovadoras | ❌ | ❌ |
| G3 | Taxa de Licitações Desertas | ✅ | ✅ |
| G4 | Taxa de Licitações Fracassadas | ✅ | ✅ |
| G5 | Índice de Adoção da Margem de Preferência em Editais | ✅ | ✅ |
| G6 | Índice de Sucesso das Licitações | ✅ | ✅ |
| G7 | Número Médio de Licitantes por Modalidade | ❌ | ❌ |
| G8 | Número Médio de Licitantes por Tipo de Objeto | ❌ | ❌ |
| G9 | Número Médio de Licitantes por Porte da Contratação | ❌ | ❌ |
| G10 | Índice de Utilização do Sistema de Registro de Preços | ✅ | ✅ |

**Indicadores de gestão da leva final proposta** (`Propostas_Indicadores_Novos.xlsx`, aba `Planilha1`)

| Código | Nome | Calc. só BDNCP? | Calculado? |
|:------|:-----------------------------|:--------:|:--------:|
| G11 | Participação do Pregão no Valor Homologado | ✅ | ✅ |
| G12 | Participação da Concorrência no Valor Homologado | ✅ | ✅ |
| G13 | Participação da Dispensa no Valor Homologado | ✅ | ✅ |
| G14 | Participação da Inexigibilidade no Valor Homologado | ✅ | ✅ |
| G15 | Taxa de Licitações Desertas — Pregão | ✅ | ✅ |
| G16 | Taxa de Licitações Desertas — Concorrência | ✅ | ✅ |
| G17 | Taxa de Licitações Fracassadas — Pregão | ✅ | ✅ |
| G18 | Taxa de Licitações Fracassadas — Concorrência | ✅ | ✅ |
| G19 | Taxa de Sucesso — Pregão | ✅ | ✅ |
| G20 | Taxa de Sucesso — Concorrência | ✅ | ✅ |

> **G11–G14** desdobram a composição do valor homologado por modalidade; as quatro somam ~100%. **G15–G20** desdobram G3, G4 e G6 por modalidade, com o mesmo grain, universo e ano de referência — o que os torna diretamente comparáveis aos agregados. Calculados em [`tasks/indicadores-encp/src/08_indicadores_aprovados_propostos_final.R`](../src/08_indicadores_aprovados_propostos_final.R).

---

## 2. Infraestrutura de cálculo

### 2.1 Base de dados

Todos os cálculos partem do arquivo `dados/bdncp_executivo_federal.parquet`, que contém o BDNCP filtrado para o **Poder Executivo Federal** (script `06c_base_executivo_federal.R`). O arquivo preserva a coluna `OutMGI` com todos os seus valores (0 e 1), cabendo ao script de indicadores escolher o conjunto adequado via views.

### 2.2 Grain da base

Cada linha reúne campos de contratação (`c_`), item (`i_`), resultado (`r_`) e fornecedor (`f_`) no mesmo registro. O grain **`i_id_compra_item`** — uma linha por item — vale para a base **sob o filtro `OutMGI = 0`**, que é como todos os indicadores de valor a consultam.

⚠️ **O arquivo bruto não está nesse grain.** Antes do filtro há 13.596.346 linhas para bem menos itens distintos, porque os `LEFT JOIN` que montaram a base multiplicam linhas — o mesmo `id_compra_item` se repete nas tabelas de itens e de resultados, e o join entre elas é muitos-para-muitos. É o critério vi do `OutMGI` que reduz cada grupo a uma única linha. Qualquer agregação feita sem `OutMGI = 0` conta a mesma compra várias vezes. Detalhamento em [GUIA_PIPELINE_BDNCP.md](../../../src/ETL/construcao-bdncp/docs/GUIA_PIPELINE_BDNCP.md), §8.1.

Indicadores que precisam de grain de **contratação** exigem agregação via CTE com `GROUP BY i_id_compra`.

### 2.3 Views utilizadas

O script cria três views sobre o parquet:

**`bdncp`** — view analítica principal, com todos os filtros de qualidade:
```sql
SELECT * FROM read_parquet(...)
WHERE OutMGI = 0
```
Usada em: E3–E11, S1–S2, G1, G5 e A1–A12.

**`bdncp_ef_completo`** — sem nenhum filtro; usada apenas em verificações e diagnósticos pontuais:
```sql
SELECT * FROM read_parquet(...)
```

**`bdncp_ef_g3g4g6`** — aplica os critérios de qualidade do OutMGI com exceção dos critérios **iv** (status do resultado) e **v** (status do item), que excluiriam justamente os itens desertos, fracassados e em andamento que precisamos contar:
```sql
SELECT * FROM read_parquet(...)
WHERE c_contratacao_excluida IS NOT DISTINCT FROM FALSE   -- critério i
  AND c_situacao_compra_nome  = 'Divulgada no PNCP'       -- critério ii
  AND (c_valor_total_homologado IS NULL
       OR c_valor_total_homologado <= 8000000000)          -- critério iii
  AND (ObsMGI IS NULL OR ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%') -- critério vi
  AND (c_obs_versao_cont IS NULL
       OR c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]')   -- critério vii
```
Usada em: G3, G4, G6.

### 2.4 Campo de valor

Em todos os indicadores baseados em valor monetário, usa-se **`r_valor_total_homologado`** — o valor homologado registrado no resultado de cada item, já no grain de item e somável diretamente via `SUM`. O campo `c_valor_total_homologado` (cabeçalho do contrato) não é utilizado nos indicadores porque: (a) repete-se em todos os itens do mesmo contrato, gerando múltipla contagem; (b) inclui itens cujos resultados foram fracassados ou cancelados, distorcendo o valor efetivamente homologado.

### 2.5 Critérios OutMGI

A coluna `OutMGI` é construída pelos scripts 06 e 06b com sete critérios de exclusão. O valor `OutMGI = 0` (incluído na análise) exige que **todos** os critérios sejam satisfeitos simultaneamente:

| # | Critério | Coluna |
|---|----------|--------|
| i | Contratação não excluída | `c_contratacao_excluida IS NOT DISTINCT FROM FALSE` |
| ii | Situação = "Divulgada no PNCP" | `c_situacao_compra_nome = 'Divulgada no PNCP'` |
| iii | Valor ≤ R$ 8 bilhões | `c_valor_total_homologado <= 8.000.000.000` |
| iv | Resultado válido | `r_situacao_compra_item_resultado_id = 1` |
| v | Item adjudicado | `i_situacao_compra_item = 2` |
| vi | Não é duplicata de item descartada | `ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%'` |
| vii | Não é versão antiga de contratação | `c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]'` |

### 2.6 Escala e unidade dos indicadores

Todos os indicadores de **participação** são expressos em **percentual (× 100)**, para leitura uniforme entre eixos e scripts. Os indicadores que não são percentuais por natureza seguem em sua escala própria, conforme o quadro:

| Escala | Indicadores | Observação |
|--------|-------------|------------|
| **Percentual (× 100)** | E3, E4, E6, E7, E8, E9, E10, E11, E14 (frase exata e palavras‑chave), E16 (baseline, `E16_trim_p95`, `E16_trim_iqr`), E17, E18, E19, E21; S1, S2, S11, S15, `P_familiar_indig_quil_ass`, `Inclusao_Equidade`; G3, G4, G5, G6, G10; A1–A8, A10, A11, A12 | Indicadores de participação (E16 pode ser negativo) |
| **Quociente Locacional (razão ≈ 1)** | E1, E2 | Adimensionais; invariantes à deflação |
| **Índice HHI (0–1)** | E5, A9 | Soma de quadrados de participações |
| **Índice de escala 1–4** | E13 | Média ponderada dos pesos de intensidade tecnológica (ver [E13](#e13--índice-de-intensidade-tecnológica)) |
| **Dias** | G1 | Tempo médio de conclusão |

Os QLs sociais da RAIS (S3, S4, S6–S9, S13, S14, S16, S17) também são razões em torno de 1 — documentados no [documento da RAIS](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md).

---

## 3. Princípios metodológicos transversais

Esta seção reúne as decisões metodológicas que atravessam vários indicadores. Cada indicador específico remete a estes princípios em vez de repeti-los.

### 3.1 Tratamento de "Não se aplica" e "Não Informado" no denominador

Nos indicadores de participação por porte (E6, E7, E8, E10), o denominador é o **valor total homologado geral** (apenas `r_valor_total_homologado > 0`), sem excluir as categorias `Não se aplica` e `Não Informado` da coluna `r_porte_fornecedor_nome`. Optamos por não excluir nenhuma categoria de porte, mantendo o mesmo universo (o total das compras) para todos esses indicadores.

O caso do E9 é distinto: seu denominador é o universo de **itens não-exclusivos** (`i_tipo_beneficio_nome IN ('Sem benefício', 'Não se aplica')`), pois o indicador mede a competitividade das MPEs nos certames de concorrência aberta (ver [E9](#e9--participação-de-mpes-em-contratações-não-exclusivas)).

### 3.2 Cobertura geográfica e identificação de fornecedores

Os indicadores que dependem da UF do fornecedor (`f_ufSigla`, preenchida via API no script 03) — E3, E4 e E5 — convivem com um conjunto de itens **sem informação geográfica**. Entender a composição desses casos é essencial para interpretar os indicadores e para não confundir "ausência de UF" com "falha de cruzamento".

**Por que `f_ufSigla` pode estar nulo.** Em ordem de relevância empírica (valor homologado, anos 2023–2025):

1. **Identificador não-brasileiro (70–81% do valor sem match):** fornecedores estrangeiros registrados com identificadores que não seguem o padrão CPF (11 dígitos) ou CNPJ (14 dígitos), sem dado geográfico disponível.
2. **CNPJ sem match na API (15–19%):** fornecedor brasileiro com CNPJ válido, mas sem retorno da API. Causas prováveis: (a) defasagem temporal entre a licitação e a coleta da API; (b) CNPJ de filial vs. matriz (o resultado da compra registra um, o cadastro tem o outro); (c) erro de preenchimento no cadastro da licitação (dígitos incorretos, pontuação onde se esperam apenas números).
3. **CPF — pessoa física (3–11%):** fornecedor pessoa física, sem UF de pessoa jurídica.

**Cobertura observada na base (execução de junho/2026).** A query de verificação `e3e4_cobertura_uf` mede, por ano, o percentual do valor homologado com `f_ufSigla` preenchido:

| Ano | Itens | Valor homologado (R$) | % do valor com UF | % do valor sem UF |
|-----|------:|----------------------:|------------------:|------------------:|
| 2023 | 349.498 | 559,2 bi | 92,44 | 7,56 |
| 2024 | 870.384 | 1.477,0 bi | 88,95 | 11,05 |
| 2025 | 909.476 | 1.729,3 bi | 93,33 | 6,67 |

A cobertura geográfica é, portanto, alta (≈ 89–93% do valor), com 2024 apresentando a maior lacuna (11,05%). **Todas as 27 UFs estão representadas** na base — nenhuma unidade da federação fica de fora do numerador de E3/E4 nem do conjunto de UFs do HHI (E5). As maiores concentrações de valor estão em DF, SP, RJ, MG e PR, como esperado pela centralização das compras federais em Brasília e nos grandes centros.

**Distinção importante — "sem UF" ≠ "join falhou".** A ausência de `f_ufSigla` **não** significa, por si só, que o cruzamento com a API falhou: um fornecedor pode ter match bem-sucedido e ainda assim não ter UF cadastrada. Para medir falha **completa** de cruzamento (todas as colunas `f_*` nulas), o teste correto é `f_razao_social IS NULL`, pois a razão social é sempre preenchida quando há match na API. O diagnóstico de cobertura geográfica do script mede, portanto, o **valor de fornecedores brasileiros identificados (natureza jurídica conhecida) que não têm dado geográfico disponível** — e não a taxa bruta de falha de join.

**Identificação de fornecedores estrangeiros (critério proxy).** Quando for necessário isolar fornecedores estrangeiros (por exemplo, para indicadores de dependência externa), a classificação direta por `r_natureza_juridica_nome = 'Empresa Domiciliada no Exterior'` é insuficiente, pois fornecedores sem retorno da API ficam com natureza jurídica nula. O critério ampliado combina a condição direta com uma *proxy*:

```sql
r_natureza_juridica_nome = 'Empresa Domiciliada no Exterior'
OR (
  r_natureza_juridica_nome IS NULL
  AND f_ufSigla            IS NULL
  AND i_cod_fornecedor     IS NOT NULL
  AND NOT REGEXP_MATCHES(i_cod_fornecedor, '^[0-9]{11}$|^[0-9]{14}$')
)
```

A *proxy* identifica fornecedores que: (a) não têm classificação da API, (b) não têm UF brasileira, (c) têm código identificador, e (d) esse código não tem formato de CPF nem de CNPJ. **Limitação remanescente:** empresas estrangeiras com filial registrada no Brasil possuem CNPJ de 14 dígitos e não são capturadas pels *proxy*. (Nota técnica: dentro de `glue("...")` no R, as chaves dos quantificadores regex devem ser duplicadas — `{{11}}` e `{{14}}`.)

### 3.3 Determinismo em rankings e medidas de concentração

Indicadores de concentração que dependem de ranquear fornecedores (por exemplo, um CR5 — participação dos cinco maiores — caso E10 venha a ser implementado) enfrentam a escolha entre `ROW_NUMBER()` e `RANK()` em caso de empate exato de valor:

- **`ROW_NUMBER()`** é não determinístico no empate: o banco escolhe arbitrariamente qual fornecedor empatado ocupa a posição de corte, podendo gerar resultados diferentes entre execuções. Em compensação, **garante um número fixo** de fornecedores no numerador (exatamente 5, no caso do CR5).
- **`RANK()`** resolve o empate atribuindo a mesma posição a valores iguais, mas faz o "top 5" ter mais ou menos de 5 fornecedores conforme os empates de fronteira, fazendo a composição do numerador variar entre anos e prejudicando a comparabilidade da série.

**Decisão:** para séries históricas comparáveis, manter `ROW_NUMBER()` sem critério secundário de desempate. O número fixo de fornecedores no numerador é mais importante do que a resolução "justa" de empates raros; a não determinância é aceita como limitação conhecida e deve ser registrada em bloco de verificação de empates (que foi feita e não se mostrou o caso, já que no nosso banco dificilmente haveria empate, ou seja, um mesmo valor total homologado de resultado de itens em R$, que coincide até na casa decimal, de centavos)

### 3.4 Cobertura do casamento município → REGIC (indicadores E1 e E2)

Os indicadores **E1** (LQ de Fornecedores por Hierarquia Urbana) e **E2** (LQ do Valor Homologado Médio por Hierarquia Urbana) são calculados em script dedicado — [`tasks/indicadores-encp/src/08_indicadores_aprovados_eco_faltantes.R`](../src/08_indicadores_aprovados_eco_faltantes.R) — pois exigem bases externas ao BDNCP: a **REGIC 2018** (hierarquia urbana) e a **população municipal** (SIDRA/IBGE), além da **DTB 2024/IBGE** como crosswalk de município → código IBGE.

**Fonte de população por ano de compra.** Não existe estimativa municipal de 2023 (a tabela SIDRA 6579 salta de 2021 para 2024, pois 2022 é ano de Censo). Por isso usa-se, por ano: **2023 → Censo 2022** (SIDRA tab. 4714, var. 93 "População residente" — contagem real, o ano mais próximo); **2024 → Estimativa 2024** e **2025 → Estimativa 2025** (SIDRA tab. 6579). Como E1/E2 são razões de participações por categoria, a sensibilidade ao ano exato da população é baixa; o critério fica explícito no script (`pop_fontes`, PONTO DE ATENÇÃO 03). Os valores são **nominais** — e, por serem o LQ uma razão, o resultado é **invariante à deflação** (o deflator de cada ano cancela na razão), inclusive na leitura da evolução anual.

**Por que há "não classificados".** O BDNCP **não traz o código IBGE** do município do fornecedor — só o nome (`f_nomeMunicipio`) e a sigla de UF (`f_ufSigla`), vindos da API do Compras.gov.br (ver caixa em [3.2](#32-cobertura-geográfica-e-identificação-de-fornecedores)). Casamos `(município, UF)` normalizados contra a DTB → código IBGE e daí para a REGIC. Um fornecedor fica **sem categoria REGIC** por uma de duas razões: (i) não tem município na base (a API não retornou), ou (ii) tem município, mas o nome não casou com a DTB.

**Casamento em 3 camadas.** Para elevar a cobertura sem perder rigor, o casamento é feito em camadas, da mais segura para a mais frouxa:

1. **exato** — nome normalizado (minúsculas, sem acento, só `[a-z0-9]`) igual à DTB, na mesma UF;
2. **sem_prefixo** — remove rótulos que o cadastro do Compras.gov antepõe ("Estância Turística de…", "Estância Hidromineral de…", "Município de…") e re-tenta o match exato;
3. **fuzzy** — melhor candidato na **mesma UF** por `jaro_winkler_similarity`, aceitando apenas similaridade **≥ 0,95**.

Salvaguardas: o fuzzy é restrito à **mesma UF** (elimina homônimos entre estados) e usa **limiar alto**; todos os pares não-exatos são exportados para auditoria manual (aba `Reclassificados_audit` do indicador; e `fuzzy_candidatos` — inclusive abaixo do limiar — no diagnóstico).

**Cobertura observada (execução de junho/2026, Executivo Federal, 2023–2025).** Dos **93.477** fornecedores distintos, o casamento em camadas classifica **~72,9%** deles, cobrindo **~91,5% do valor homologado** (o match exato cobria ~90,3%; as camadas sem_prefixo + fuzzy recuperam **+399 fornecedores / ≈ R$ 4,5 bi**, concentrados em poucos pares de grafia). A decomposição das **causas do não-match** (diagnóstico sobre o match exato), no nível de fornecedor:

| Causa | Fornecedores | % forn. | % valor |
|-------|-------------:|--------:|--------:|
| **MATCH exato** | 68.754 | 73,6 | 90,3 |
| A2 — sem município: CNPJ não-ativo no Compras.gov/SICAF na coleta | 11.645 | 12,5 | 2,9 |
| A1 — sem município: CPF (pessoa física, sem município de PJ) | 11.442 | 12,2 | 2,2 |
| A3 — sem município: id atípico (estrangeiro/fora do padrão CPF/CNPJ) | 1.196 | 1,3 | 3,4 |
| B — com município, sem match exato na DTB (grafia divergente/novo) | 440 | 0,5 | 1,2 |

**Leitura.** Cerca de **94% do não-match (em nº de fornecedores) é ausência de município na origem** (buckets A1–A3) — as mesmas causas de [3.2](#32-cobertura-geográfica-e-identificação-de-fornecedores) (a API do Compras.gov.br só cobre fornecedores ativos no SICAF; estrangeiros e pessoas físicas não têm município de PJ). **Não é falha do cruzamento e não é recuperável por técnica de texto.** O bucket **B** (≈ R$ 4,5 bi) **é** corrigível e é o que as camadas sem_prefixo + fuzzy recuperam (ex.: "ESTÂNCIA TURÍSTICA DE EMBU DAS ARTES" → "Embu das Artes"; "São João de Merti" → "Meriti"; "Brodosqui" → "Brodowski"). Subir além de ~91,5% do valor exigiria uma **fonte externa de CNPJ → município** para os buckets A — trabalho à parte.

**Decisão metodológica.** E1/E2 usam a **base classificada** no numerador e no denominador (Forn_BR, ValorHom_BR, Pop_BR), e a perda amostral é reportada — conforme recomenda o próprio guia da REGIC ("registrar como não classificado e informar a perda amostral; não redistribuir sem critério verificável"). Como o casamento é um **piso conservador**, os valores devem ser lidos nesse espírito.

**Reprodutibilidade.** O diagnóstico completo é gerado por [`R/diagnostico_cobertura_regic.R`](R/diagnostico_cobertura_regic.R) → `tasks/indicadores-encp/outputs/diagnosticos/diagnostico_cobertura_regic.xlsx` (abas `resumo_causas`, `exemplos_sem_match`, `cobertura_item`).

---

## 4. Eixo Econômico

> **E1 e E2** exigem bases externas ao BDNCP (REGIC 2018, população/IBGE, DTB 2024) e são calculados no script dedicado [`tasks/indicadores-encp/src/08_indicadores_aprovados_eco_faltantes.R`](../src/08_indicadores_aprovados_eco_faltantes.R); a operacionalização do casamento município→REGIC, a fonte de população e a cobertura/perda amostral estão em [3.4](#34-cobertura-do-casamento-município--regic-indicadores-e1-e-e2). Os indicadores E3–E11 abaixo são calculados no script 08 a partir do próprio BDNCP.

### E1 — LQ de Fornecedores por Hierarquia Urbana (REGIC)

**Fórmula:** LQ_c = (Fornecedores_c / Fornecedores_BR) / (População_c / População_BR)

**O que mede:** se a base de **fornecedores vencedores** está sobre ou sub-representada em cada nível da rede urbana, comparada ao peso **populacional** daquele nível. LQ_c > 1 = sobrerrepresentação (mais fornecedores do que o esperado pela população); LQ_c < 1 = sub-representação.

**Categorias (c):** as 5 da hierarquia urbana da REGIC 2018 — Metrópole, Capital Regional, Centro Sub-regional, Centro de Zona, Centro Local (subníveis A/B/C agregados; ver harmonização em [3.4](#34-cobertura-do-casamento-município--regic-indicadores-e1-e-e2)).

**Colunas-chave / unidade:**
- **Fornecedor** = `i_cod_fornecedor` (CNPJ completo / estabelecimento), contado como `COUNT(DISTINCT i_cod_fornecedor)`;
- **Categoria** do fornecedor = hierarquia REGIC do seu município-sede (`f_nomeMunicipio` + `f_ufSigla` → DTB → código IBGE → REGIC);
- **População** = população municipal do IBGE (Censo 2022 para 2023; estimativas para 2024/2025).

**Grão e denominador:** ano a ano. `Fornecedores_BR` e `População_BR` usam a **base classificada** (soma das 5 categorias); fornecedores sem categoria REGIC ficam de fora e a perda amostral é reportada (ver [3.4](#34-cobertura-do-casamento-município--regic-indicadores-e1-e-e2)). `População_c` é a soma da população de **todos** os municípios da categoria (não só os com fornecedor).

### E2 — LQ do Valor Homologado Médio dos Fornecedores por Hierarquia Urbana (REGIC)

**Fórmula:** LQ_c = (ValorHom_c / Fornecedores_c) / (ValorHom_BR / Fornecedores_BR)

**O que mede:** se os fornecedores sediados em cada nível da rede urbana recebem, **em média**, contratos de maior ou menor valor que a média nacional por fornecedor. LQ_c > 1 = valor médio por fornecedor acima da média do Brasil; LQ_c < 1 = abaixo. **Não usa população.**

**Colunas-chave:** `ValorHom` = `SUM(r_valor_total_homologado)`; `Fornecedores` = `COUNT(DISTINCT i_cod_fornecedor)` (CNPJ completo) — ambos por ano e por categoria REGIC.

**Grão e denominador:** ano a ano, sobre a **base classificada** (mesma de E1). `ValorHom_BR` e `Fornecedores_BR` são os totais classificados do ano; a média nacional é `ValorHom_BR / Fornecedores_BR`.

**Nota de escala:** E1 e E2 são **adimensionais** (razões de razões), em torno de 1; não recebem ×100 (não são percentuais) e são **invariantes à deflação** — ver [3.4](#34-cobertura-do-casamento-município--regic-indicadores-e1-e-e2).

### E3 — Participação do Norte e Nordeste no Valor Homologado

**Fórmula:** Σ(valor homologado de itens com fornecedor de UF do Norte ou Nordeste) / Σ(valor total homologado)

**Coluna-chave:** `f_ufSigla` — UF do fornecedor vencedor (tabela de fornecedores, coletada via API no script 03).

**UFs do Norte:** AC, AM, AP, PA, RO, RR, TO
**UFs do Nordeste:** AL, BA, CE, MA, PB, PE, PI, RN, SE

**Ponto de atenção — cobertura geográfica:** itens sem `f_ufSigla` **entram no denominador mas não no numerador**, produzindo leve subestimativa. A composição e o volume desses itens (≈ 7–11% do valor) estão detalhados em [3.2](#32-cobertura-geográfica-e-identificação-de-fornecedores). A query `e3e4_cobertura_uf` mede o percentual do valor sem UF por ano).

---

### E4 — Grau de Concentração do Sudeste

**Fórmula:** Σ(valor de fornecedores do Sudeste) / Σ(valor total)

**Coluna-chave:** `f_ufSigla` ∈ {ES, MG, RJ, SP}

**Ponto de atenção:** mesma questão de cobertura de `f_ufSigla` descrita em E3 e detalhada em [3.2](#32-cobertura-geográfica-e-identificação-de-fornecedores). Os dois indicadores compartilham as queries de verificação e o mesmo denominador.

---

### E5 — Índice de Concentração Regional (HHI)

**Fórmula (literal da ficha aprovada):** Σ [(valor homologado das contratações com fornecedores na UF *i* / valor total homologado de **todas** as contratações)²]

**Coluna-chave:** `f_ufSigla`

**Denominador:** o **valor total homologado geral**, sem exclusão. Para que as 28 parcelas do HHI somem exatamente 1 (propriedade matemática do índice), itens com `f_ufSigla IS NULL` são agrupados em uma **28ª categoria, "SEM_UF"**, que entra no somatório como mais uma parcela ao quadrado.

**⚠ Limitação — "SEM_UF" agrega cobertura de dado ao índice:** a categoria "SEM_UF" representa entre 6,7% e 11,1% do valor por ano (2024 tem a pior cobertura) e sua contribuição própria ao HHI — o termo `(valor_sem_uf / total)²` — varia proporcionalmente: **0,0057 (2023), 0,0122 (2024), 0,0044 (2025)**. Ou seja, parte da variação do HHI entre anos reflete mudança na completude do dado, não mudança real na concentração geográfica das compras. A tabela `E5_HHI_regional` exportada inclui a coluna `contribuicao_sem_uf` para transparência sobre o tamanho desse efeito, além de `pct_valor_sem_uf` e `n_categorias` (sempre 28).

**Resultados (2023–2025):** 0,1494 / 0,1031 / 0,1150.

---

### E6 — Participação das MEIs no Valor Homologado

**Fórmula:** Σ(valor de itens com fornecedor enquadrado como *proxy* de MEI) / Σ(valor total homologado)

**Coluna-chave (proxy):** `r_natureza_juridica_id = 2135` (Empresário Individual — código CONCLA/IBGE)

**⚠️ Nota metodológica — aproximação por natureza jurídica:** o sistema ComprasGov/PNCP **não distingue MEI de ME** no campo de porte do fornecedor (`r_porte_fornecedor_nome`), que registra apenas as categorias **ME, EPP, Demais, Não se aplica e Não Informado** — "MEI" não existe como categoria separada. Legalmente, o MEI é uma modalidade de Microempresa (LC 123/2006) e recebe os mesmos benefícios licitatórios; o sistema registra ambos como "ME", tornando impossível separar os dois grupos por esse campo.

Para contornar essa limitação, adota-se como **proxy** a natureza jurídica **Empresário Individual** (`r_natureza_juridica_id = 2135`). O fundamento é que todo MEI constitui-se juridicamente como Empresário Individual — é a única forma jurídica disponível ao MEI. A relação, contudo, **não é biunívoca**:

- **Todo MEI é Empresário Individual** (código 2135) ✓
- **Nem todo Empresário Individual é MEI** — existem EIs com receita acima do teto MEI ou que optaram por não aderir ao regime simplificado.

O indicador E6, portanto, **pode superestimar** a participação dos MEIs stricto sensu, ao capturar todos os Empresários Individuais — MEIs e não-MEIs — que venceram licitações. A magnitude depende da proporção de EIs não-MEI na base de fornecedores vencedores, informação não disponível no BDNCP.

**Denominador:** valor total homologado geral (`SUM(r_valor_total_homologado)`, filtro apenas `> 0`), sem exclusão de categorias de porte (ver [3.1](#31-tratamento-de-não-se-aplica-e-não-informado-no-denominador)).

**Alternativa mais precisa (fora do escopo atual):** cruzamento com o cadastro de CNPJ da Receita Federal (Simples Nacional) para identificar o enquadramento MEI com certeza.

---

### E7 — Participação das MEs no Valor Homologado

**Fórmula:** Σ(valor com `r_porte_fornecedor_id = '1'`) / Σ(valor total homologado)

**Coluna-chave:** `r_porte_fornecedor_id = '1'` (código confirmado via verificação na base)

**Nota:** o id '1' corresponde a ME e inclui os MEIs, que no PNCP são registrados como "ME" (ver E6).

**Denominador:** valor total homologado geral (filtro apenas `> 0`), sem exclusão de categorias de porte (ver [3.1](#31-tratamento-de-não-se-aplica-e-não-informado-no-denominador)).

---

### E8 — Participação das EPPs no Valor Homologado

**Fórmula:** Σ(valor com `r_porte_fornecedor_id = '2'`) / Σ(valor total homologado)

**Coluna-chave:** `r_porte_fornecedor_id = '2'` (EPP, confirmado via verificação)

**Denominador:** idêntico ao de E7 — valor total homologado geral, sem exclusão de categorias de porte (ver [3.1](#31-tratamento-de-não-se-aplica-e-não-informado-no-denominador)).

---

### E9 — Participação de MPEs em Contratações Não-Exclusivas

**Fórmula:** Σ(valor MPE em itens não-exclusivos) / Σ(valor total em itens não-exclusivos)

**Colunas-chave:**
- `i_tipo_beneficio_nome IN ('Sem benefício', 'Não se aplica')` — define os itens "não-exclusivos" (aqueles onde a cota exclusiva para MPE **não** está ativa)
- `r_porte_fornecedor_id IN ('1', '2')` — MPE (ME + EPP)

**Denominador:** total de itens não-exclusivos. **"Não se aplica" em porte não é excluído** aqui — diferentemente de E7/E8 —, porque o denominador de E9 é o universo de itens em concorrência aberta, que inclui todos os vencedores independentemente de porte.

**Interpretação:** mede a competitividade das MPEs nos certames onde grandes empresas também podem participar (sem reserva de cota).

---

### E11 — Participação das Compras com Margem de Preferência no Valor Homologado

**Fórmula:** Σ(valor de itens com margem de preferência efetivamente aplicada) / Σ(valor total)

**Coluna-chave:** `r_aplicacao_margem_preferencia = TRUE` (BOOLEAN, prefixo `r_` = tabela de resultados)

**Distinção importante — E11 vs. G5:** este indicador mede a **aplicação efetiva** da margem de preferência no resultado da licitação — a margem foi de fato acionada e um fornecedor nacional venceu em razão dela. É diferente de G5, que mede a **adoção no edital** (se o comprador previu a margem antes da licitação). Um edital pode prever a margem (G5 = sim) mas ela não ser acionada por ausência de concorrente estrangeiro (E11 = não). Os dois indicadores são complementares.

---

### E10 — Índice de Concentração em "Demais" Empresas

**Fórmula:** Σ(valor com `r_porte_fornecedor_nome = 'Demais'`) / Σ(valor total homologado) × 100

**Coluna-chave:** `r_porte_fornecedor_nome = 'Demais'` — fornecedores que **não** são ME nem EPP (proxy de médias/grandes empresas).

**Denominador:** valor total homologado **geral, sem exclusões** (apenas `r_valor_total_homologado > 0`), o mesmo de E6/E7/E8 (ver [3.1](#31-tratamento-de-não-se-aplica-e-não-informado-no-denominador)). Resultados: 91,18% / 78,33% / 80,85%.

**Nota — proxy por porte declarado:** identificamos as grandes empresas pelo **porte declarado no PNCP** (`'Demais'`), sem cruzamento com a RAIS/CNPJ. A proxy captura todo fornecedor fora do enquadramento ME/EPP, não apenas grandes empresas em sentido estrito.

**Escala:** percentual (× 100).

---

### E13 — Índice de Intensidade Tecnológica

**Fórmula:** Σ(`r_valor_total_homologado` × peso_CNAE) / Σ(`r_valor_total_homologado`) — **média ponderada** dos pesos de intensidade tecnológica, ponderada pelo valor homologado.

**Coluna-chave:** `f_codigoCnae` (CNAE do fornecedor, 7 dígitos, coletado via API no script 03). Divisão CNAE = `f_codigoCnae // 100000`; grupo = `f_codigoCnae // 10000`.

**Pesos (classificação OCDE/CNAE — `Classificacao_OCDE_CNAE_Intensidade_Tecnológica.xlsx`):**

| Peso | Faixa de intensidade | Exemplos (divisões CNAE) |
|------|----------------------|--------------------------|
| 4 | Alta | Farmacêutica (21), eletrônicos/ópticos (26), aeronaves (grupo 303), armas e munições (grupo 251) |
| 3 | Média-alta | Veículos (29), máquinas (28), químicos (20), elétricos (27), instrumentos médico-odontológicos (grupo 325) |
| 2 | Média-baixa | Plásticos/borracha (22), minerais não-metálicos (23), metalurgia (24), manutenção/reparação M&E (33), div. 30 exceto 303, div. 32 exceto 325 |
| 1 | Baixa | Alimentos/bebidas/fumo (10–12), têxteis (13), vestuário (14), couro/calçados (15), madeira (16), papel (17), impressão (18), refino (19), móveis (31), div. 25 exceto 251 |
| NULL | Não-manufatura | Demais CNAEs (serviços, comércio, agropecuária, extrativa) — **peso 0 no numerador**, mas o valor permanece no denominador |

**Denominador:** valor total homologado **geral**. Fornecedores sem CNAE de manufatura entram com peso 0 no numerador (mas contam no denominador), de modo que o índice é "diluído" pela fração não-manufatureira das compras. Por isso, na prática, o índice observado fica **entre 0 e 4** e tipicamente **abaixo de 1** (a maior parte do valor das compras federais não é de manufatura). A saída reporta também `pct_manufatura_no_total` (fração do valor com CNAE de manufatura) para contextualizar a leitura.

**Escala:** **índice de escala 1–4** (média ponderada) — **não é percentual** e não recebe × 100. Cobertura de `f_codigoCnae`: ≈ 90% dos itens por valor.

---

### E14 — Participação das Compras de Defesa

> Calculado em [`tasks/indicadores-encp/src/08_indicadores_aprovados_eco_faltantes.R`](../src/08_indicadores_aprovados_eco_faltantes.R). **Rótulo local `E4`** no script (código global **E14** na planilha/metodologia — não confundir com o E4 = "Grau de Concentração do Sudeste" do script principal).

**Fórmula:** Σ(valor homologado de itens de defesa) / Σ(valor homologado total geral) × 100

**Identificação de "defesa" — casamento textual com o catálogo BID** (`Catalogo_BID_Produtos_Organizado.xlsx`). Calculado em **duas variantes**, exportadas separadamente:

1. **`E4` (frase exata):** o item é de defesa se a descrição normalizada (`i_descricao`/`i_descricao_detalhada`) contém o **nome de produto** completo do catálogo BID (aba `Produtos`) como sub-sequência delimitada por espaços. Termos ambíguos (que colidiriam com itens não-militares) são sinalizados via aba `Defesa_por_produto`; há também a variante de sensibilidade `e4_defesa_sem_ambiguos`. É a estimativa **conservadora** (piso, baixo recall).
2. **`E4_kw` (palavras-chave — preliminar/editável):** casa por **radicais/palavras-chave** curados (`defesa_kw`), com correspondência por prefixo de palavra. Cobre mais itens (maior recall), ao custo de possíveis falsos positivos. É uma lista **editável**, a refinar caso a caso.

**Grão:** item; **denominador:** valor total homologado geral (view `bdncp`, OutMGI = 0). Ambas as variantes entram na aba `Resumo_Simples` (`E4` e `E4_kw`) e, no consolidado `indicadores_total.xlsx`, aparecem como **E14** e **E14_kw**.

**Escala:** percentual (× 100). Resultados (frase exata): 0,0075% / 0,045% / 0,042%; (palavras-chave): 1,15% / 2,31% / 1,56% — a distância entre as duas variantes evidencia a sensibilidade do indicador ao critério de identificação.

---

### E16 — Índice de Diferença entre o Valor Estimado e o Valor Homologado

**Fórmula:** (Σ valor homologado − Σ valor estimado) / Σ valor estimado × 100

**Colunas-chave (nível de item):** valor estimado = `i_quantidade × i_valor_unitario_estimado` (calculado por item para evitar a dupla contagem que ocorreria com `c_valor_total_estimado`, repetido em todos os itens do contrato); valor homologado = `r_valor_total_homologado`.

**Interpretação:** mede a aderência entre o que foi estimado e o que foi efetivamente homologado. **0% = plena aderência**; **valor negativo = homologado abaixo do estimado**; **valor positivo = homologado acima do estimado**. Quanto mais próximo de zero, maior a aderência. Filtros de base: `i_quantidade > 0`, `i_valor_unitario_estimado > 0` e `r_valor_total_homologado > 0` (cobertura ≈ 96–99% dos itens).

**Tratamento de outliers (por exclusão) — três subindicadores:** a razão `r = estimado/homologado` tem cauda superior muito pesada — poucos itens com `i_valor_unitario_estimado` implausível (r na casa de centenas/milhares) concentram somas de estimado na ordem de trilhões de reais e dominam o índice. O tratamento **remove** esses itens (não os substitui), sempre na cauda superior de `r`. Os limiares são calculados **por ano**:

| Subindicador | Itens retidos | Resultados 2023 / 2024 / 2025 |
|--------------|---------------|-------------------------------|
| **E16** (baseline) | todos (as 3 colunas > 0) | −95,75% / −99,52% / −99,61% |
| **E16_trim_p95** | exclui `r > p95` | −8,02% / −17,64% / −15,04% |
| **E16_trim_iqr** | exclui `r > Q3 + 1,5·IQR` (cerca de Tukey) | −6,91% / −16,42% / −14,07% |

O **baseline** é fortemente puxado pelos outliers de estimativa (valores próximos de −100%, pois nesses itens o estimado é ordens de grandeza maior que o homologado). As variantes **E16_trim_p95** e **E16_trim_iqr** removem a cauda superior de `r` e fornecem a leitura de diferença real: em média, o homologado fica ≈ 7–18% **abaixo** do estimado. O corte por 1,5×IQR é mais rigoroso que o p95 (a cerca de Tukey ≈ 2,8 no pool, contra p95 ≈ 3,8), removendo ~9% dos itens contra ~5%. As três saem na aba `Resumo_Simples` (`E16`, `E16_trim_p95`, `E16_trim_iqr`) e no consolidado `indicadores_total.xlsx`.

**Escala:** percentual (× 100) nas três variantes.

---

### E17 — Índice de Intensidade das PDPs (Ministério da Saúde)

**Fórmula:** Σ(valor de itens do MS que casam com produto de PDP vigente) / Σ(valor total do MS) × 100

**Recorte do Ministério da Saúde:** `c_orgao_entidade_cnpj = '00394544000185'` (verificado como equivalente ao filtro por nome `ILIKE '%MINISTERIO DA SAUDE%'`).

**Identificação de PDP:** casamento textual (`LIKE '%produto%'`) de `i_descricao`/`i_descricao_detalhada` contra a coluna `Produto` de `dados_PDPs.xlsx`, filtrada por `Status da PDP = 'Vigente'`. Normalização: `tolower()` **antes** de `iconv(..., 'ASCII//TRANSLIT')` (evita perda do 1º caractere no Windows).

**⚠ Limitação — matching textual:** falsos positivos (ex.: "INSULINA" casa qualquer item com essa palavra) e falsos negativos (nomes muito abreviados) são esperados. A saída reporta `n_itens_pdp_casados` para avaliação da cobertura. Refinamento futuro: usar CATMAT/NCM se a planilha PDP passar a trazê-los.

**Escala:** percentual (× 100).

---

### E18 — Índice de Internalização Avançada das PDPs (Fase IV)

**Fórmula:** Σ(valor MS em itens que casam com PDP **Fase IV**) / Σ(valor MS em itens que casam com PDP **vigente**) × 100

Mesma base e mesmo mecanismo de casamento textual de E17, mas o **denominador** é o valor das PDPs vigentes (não o total do MS) e o **numerador** é o subconjunto em Fase IV (`Fase == 'IV'`). Mede o grau de internalização avançada dentro do universo PDP.

**Escala:** percentual (× 100). Mesmas limitações de matching textual de E17.

---

### E19 — Aplicação da Margem de Preferência por NCM Elegível

**Fórmula:** Σ(valor com `r_aplicacao_margem_preferencia = TRUE`) / Σ(valor total) × 100 — **restrito aos itens cujo `i_codigo_NCM` está na lista de NCMs elegíveis**.

**Fonte da lista:** `lista_completa_ncm_margens.xlsx` (raiz do projeto). NCMs lidos removendo caracteres não-dígitos e mantendo comprimento 6–8, normalizados a 8 dígitos com zero-padding. O casamento com o BDNCP usa `LPAD(TRY_CAST(i_codigo_NCM AS BIGINT), 8, '0')`.

**Denominador:** ⚠️ diferente de E11 — aqui o denominador é o valor **apenas dos itens com NCM elegível** (via `JOIN` com a tabela de NCMs), não o total geral. E19 mede, portanto, entre os produtos elegíveis à margem, quanto do valor teve a margem efetivamente aplicada. A saída reporta `pct_coberto` (fração dos itens com NCM na lista).

**Escala:** percentual (× 100).

---

### E21 — CR5 — Concentração nos 5 Maiores Fornecedores

**Fórmula:** Σ(valor dos 5 maiores fornecedores no ano) / Σ(valor total homologado) × 100

**Grão:** fornecedor (`i_cod_fornecedor`) × ano. O ranking dos 5 maiores usa `ROW_NUMBER()` **sem critério secundário de desempate** — número fixo de 5 fornecedores no numerador, priorizando comparabilidade da série sobre a resolução "justa" de empates raros (ver [3.3](#33-determinismo-em-rankings-e-medidas-de-concentração)). Um diagnóstico prévio (`E21_top5_diag`) lista, por ano, os cinco maiores com razão social e CNPJ.

**Escala:** percentual (× 100).

---

### E22 — HHI Geográfico de Fornecedores (por Região)

**Fórmula:** Σ[(valor homologado da região *i* / valor homologado total) ²], sobre as cinco macrorregiões mais a categoria "Sem UF".

**Coluna-chave:** `f_ufSigla` (UF da sede do fornecedor, cadastro SICAF), mapeada para macrorregião.

**View utilizada:** `bdncp` (OutMGI = 0)

**Ano de referência:** `YEAR(r_data_resultado)`

**Grain:** item

**Denominador:** valor homologado total, **sem exclusão**. Itens com `f_ufSigla` nulo formam a categoria `'Sem UF'`, que entra no somatório como qualquer outra parcela — é o que mantém as parcelas somando 1, propriedade matemática do índice. Mesma decisão adotada em [E5](#e5--índice-de-concentração-regional-hhi) e [A9](#73-indicadores-sobre-a-cesta-de-compras-verdes-a7-a8-a9).

**Escala:** índice HHI, de 0 a 1 — **não** recebe × 100. Com seis categorias, o piso teórico de dispersão perfeita é ≈ 0,167; 1,0 seria concentração total numa única região.

**⚠️ Cobertura e leitura do índice:** a UF do fornecedor está preenchida em 92,44% (2023), 88,95% (2024) e 93,33% (2025) do valor homologado. A parcela "Sem UF" contribui para o índice como se fosse concentração, quando na verdade é lacuna de cadastro — o SICAF só devolve fornecedores ativos. As colunas `pct_valor_sem_uf` e `contribuicao_sem_uf` da aba de auditoria isolam esse efeito.

**Valores observados:** 0,3584 (2023), 0,2752 (2024), 0,2989 (2025).

---

### E23 — Grau de Concentração do Sul

**Fórmula:** Σ(valor homologado com fornecedores sediados em PR, RS ou SC) / Σ(valor homologado total) × 100

**Coluna-chave:** `f_ufSigla IN ('PR','RS','SC')`

**View utilizada:** `bdncp` (OutMGI = 0) · **Ano:** `YEAR(r_data_resultado)` · **Grain:** item

**Denominador:** valor homologado total, sem excluir os itens sem UF — mesma convenção de E3 e E4, o que torna os quatro comparáveis entre si.

**Escala:** percentual (× 100).

**Valores observados:** 8,37% (2023), 10,00% (2024), 9,95% (2025).

---

### E24 — Grau de Concentração do Centro-Oeste

Idêntico a E23 em view, ano, grain, denominador e escala, trocando o conjunto de UFs por `('DF','GO','MT','MS')`.

**Valores observados:** 21,43% (2023), 16,80% (2024), 17,63% (2025).

> A magnitude do Centro-Oeste reflete a concentração de fornecedores sediados no **Distrito Federal**, sede de grandes contratados do governo federal — não necessariamente atividade econômica regional. A mesma ressalva vale para o E25.

---

### E25 — CR4 Estadual

**Fórmula:** Σ(valor homologado das 4 UFs mais representativas no ano) / Σ(valor homologado total) × 100

**Coluna-chave:** `f_ufSigla`

**View utilizada:** `bdncp` (OutMGI = 0) · **Ano:** `YEAR(r_data_resultado)` · **Grain:** item

**Determinismo do ranking:** `ROW_NUMBER() OVER (PARTITION BY ano ORDER BY val_uf DESC)` **sem critério secundário de desempate**, fixando quatro UFs no numerador — mesma convenção de [E21](#e21--cr5--concentração-nos-5-maiores-fornecedores) e da [3.3](#33-determinismo-em-rankings-e-medidas-de-concentração). Empates exatos de valor entre UFs são inviáveis nessa ordem de grandeza.

**Denominador:** valor homologado total. A categoria "Sem UF" **fica fora do ranking** — não é unidade federativa — mas **permanece no denominador**, coerente com E22–E24.

**Escala:** percentual (× 100).

**Valores observados:** 70,59% (2023), 54,75% (2024), 59,76% (2025). As quatro UFs foram sempre **SP, RJ, DF e MG**, com RJ e DF alternando a segunda posição.

---

### E26 — Participação de Pessoas Físicas nas Contratações Públicas

**Fórmula:** Σ(valor homologado com fornecedores pessoa física) / Σ(valor homologado total) × 100

**Coluna-chave:** `r_tipo_pessoa = 'PF'`

**View utilizada:** `bdncp` (OutMGI = 0) · **Ano:** `YEAR(r_data_resultado)` · **Grain:** item

**⚠️ Por que não `f_cpf`:** o campo existe no schema e seria o candidato natural, mas está **integralmente nulo** — zero registros preenchidos em 2,1 milhão de itens. A causa está na extração de fornecedores (`03_fornecedores_api.R`), que consulta a API com `ativo = true` e devolve apenas cadastros com CNPJ. O campo utilizável é `r_tipo_pessoa`, proveniente do resultado do item.

**Terceira categoria:** além de `'PF'` e `'PJ'`, a base traz `'PE'` (pessoa estrangeira), com 9.385 itens e R$ 22,5 bi no triênio. Não entra no numerador — o indicador mede pessoa física, não nacionalidade do fornecedor. A aba de auditoria reporta esse valor à parte.

**Escala:** percentual (× 100).

**Valores observados:** 1,41% (2023), 0,34% (2024), 0,81% (2025).

---

## 5. Eixo Social

> Dos 15 indicadores sociais aprovados, **apenas S1 e S2** são calculados neste script — os dois únicos baseados exclusivamente em atributos do fornecedor presentes no BDNCP (natureza jurídica). Os indicadores S3, S4, S6, S7, S8, S9, S13 e S14 dependem do cruzamento com a **RAIS Identificada** (composição de gênero, raça, salários, cargos de chefia da força de trabalho) e são calculados em script próprio, com metodologia detalhada em [metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md). Os indicadores S5 (Negócios de Impacto), S10 e S12 (análise textual do DOU) e S11/S15 (Agricultura Familiar) não são calculáveis com as fontes atuais — ver [seção 8](#8-indicadores-aprovados-não-calculáveis-com-o-bdncp).

### S1 — Participação de OSCs nas Compras Públicas

**Fórmula:** Σ(valor homologado de itens vencidos por OSCs) / Σ(valor total)

**Coluna-chave:** `r_natureza_juridica_id` — código CONCLA/IBGE da natureza jurídica do fornecedor

**OSCs identificadas:**

| ID CONCLA | Natureza jurídica |
|-----------|-------------------|
| 3999 | Associação Privada |
| 3069 | Fundação Privada |
| 3220 | Organização Religiosa |
| 3301 | Organização Social |

Os IDs foram confirmados via query de verificação na base (a tabela completa de naturezas jurídicas presentes — `s1_todas_naturezas` — está disponível para auditoria).

> **Nota metodológica:** adotamos uma seleção mais ampla que a definição estrita de OSC da Lei 13.019/2014 (associações e fundações privadas sem fins lucrativos e organizações religiosas), incluindo também Organização Social (3301). A eventual inclusão de Serviço Social Autônomo (Sistema S) e de comunidade indígena no numerador permanece em aberto.

**Denominador:** universo completo — nenhuma categoria de natureza jurídica é excluída. OSC é uma subcategoria do total de fornecedores, e o indicador mede sua participação no total geral.

---

### S2 — Participação de Cooperativas nas Compras Públicas

**Fórmula:** Σ(valor homologado de itens vencidos por cooperativas) / Σ(valor total)

**Coluna-chave:** `r_natureza_juridica_id = '2143'` (Cooperativa — código CONCLA confirmado via busca `ILIKE '%cooperativa%'` na base)

**Denominador:** mesmo que S1 — universo completo, sem exclusões.

---

### S11 — Participação da Agricultura Familiar nas Compras Públicas

**Fórmula:**

$$S11 = \frac{\Sigma(\text{r\_valor\_total\_homologado com amparo legal de PAA/PNAE-AF})}{\Sigma(\text{r\_valor\_total\_homologado total BDNCP})}$$

**Numerador — nativo do BDNCP via amparo legal (`c_amparo_legal_nome`):** optamos por identificar as compras de agricultura familiar dentro do próprio BDNCP, via amparo legal, mantendo numerador e denominador na mesma fonte (valor homologado). A coluna `c_amparo_legal_nome` contém o valor canônico completo "Lei X/AAAA, Art. Y" (lei **e** artigo, sem variantes de formatação como "Lei nº"). Dois amparos identificam compras de agricultura familiar:

| Amparo legal (`c_amparo_legal_nome`) | Programa | Descrição confirmada na base |
|---|---|---|
| `Lei 14.628/2023, Art. 4º` | PAA | "O Poder Executivo federal, estadual, distrital e municipal poderá adquirir, dispensada a licitação, os alimentos produzidos pelos beneficiários fornecedores..." |
| `Lei 11.947/2009, Art. 14, 1º` | PNAE (cota de AF) | "aquisição de gêneros alimentícios diretamente da agricultura familiar e do empreendedor familiar rural..., priorizando-se os assentamentos da reforma agrária, as comunidades tradicionais indígenas, as comunidades quilombolas e os grupos formais e informais de mulheres." |

**Cuidado com amparo semelhante excluído:** existe também `Lei 14.628/2023, Art. 12` no mesmo diploma do PAA, mas trata do **mecanismo de pagamento** ("o pagamento aos beneficiários fornecedores será efetuado diretamente pela União..."), não da autorização de compra em si — excluído do filtro.

**Denominador:** `SUM(r_valor_total_homologado)` de todo o BDNCP (view `bdncp`, OutMGI = 0) — mesmo `total_por_ano` usado em outros indicadores do script.

**Resultados (2023–2025):** 0,0016% / 0,059% / 0,083%.

**⚠ Limitação — escala federal-apenas:** o numerador soma ~R$0,9 milhão (2023), R$87,1 milhões (2024) e R$116,5 milhões (2025). Como `bdncp_executivo_federal.parquet` cobre **apenas o Executivo Federal**, e a esmagadora maioria da execução de PAA/PNAE ocorre via **transferências a estados e municípios** (fora do escopo desta base), S11 mede apenas a fatia de compras de agricultura familiar homologadas **diretamente pelo Executivo Federal** sob esses dois amparos legais — não o programa nacional PAA/PNAE como um todo.

**⚠ Limitação — ausência de `Lei 11.947/2009, Art. 14, 1º` em 2023–2024:** esse amparo só aparece na base em 2025 (307 contratos, R$26,6 milhões); zero em 2023 e 2024. Pode refletir a prática de citação do amparo legal ao longo do tempo, não necessariamente ausência real de compras PNAE-AF pelo Executivo Federal nesses anos.

---

### S15 — Participação das Compras da Agricultura Familiar no Total de Compras de Alimentos

**Fórmula:**

$$S15 = \frac{\Sigma(\text{r\_valor\_total\_homologado com amparo legal de PAA/PNAE-AF} \cap \text{item de alimento})}{\Sigma(\text{r\_valor\_total\_homologado} \mid \text{item de alimento})}$$

**Numerador:** mesmo filtro de amparo legal de S11 (`Lei 14.628/2023, Art. 4º` + `Lei 11.947/2009, Art. 14, 1º`), restrito à interseção com a lista de códigos CATMAT de alimentos (`i_material_ou_servico = 'M'` + `i_cod_item_catalogo` na lista de `códigos gêneros alimentícios.xlsx`, mesma usada em S15/P_familiar_indig_quil_ass).

**Validação da interseção:** ~96–100% do valor sob esses dois amparos já está classificado como gênero alimentício pelo CATMAT (99,85% em 2023, 99,79% em 2024, 95,86% em 2025) — confirma que os amparos identificam corretamente compras de alimentos da agricultura familiar, e que restringir à interseção tem efeito marginal sobre o numerador.

**Denominador:** `SUM(r_valor_total_homologado)` de itens de alimento no BDNCP — mesmo denominador usado em P_familiar_indig_quil_ass.

**Resultados (2023–2025):** 0,088% / 1,71% / 2,14%.

**⚠ Limitações:** as mesmas de S11 (escala federal-apenas, ausência do amparo PNAE-AF em 2023–2024).

---

### P_familiar_indig_quil_ass — Participação de Fornecedores da Agricultura Familiar, Indígenas, Quilombolas e Assentados nas Compras de Alimentos

**Fórmula:**

$$P\_familiar\_indig\_quil\_ass = \frac{\text{Nº contratos com fornecedor do grupo} \cap \text{contratos de alimentos}}{\text{Nº contratos de alimentos}} \times 100$$

**Numerador — busca textual em `r_nome_razao_social_fornecedor`:**

Não há coluna estruturada no BDNCP identificando fornecedores como agricultores familiares, indígenas, quilombolas ou assentados. A identificação é feita por busca textual (`ILIKE`) na razão social do fornecedor, com os termos:

| Termo de busca | Grupo |
|----------------|-------|
| `%QUILOMBOLA%`, `%QUILOMBO%` | Quilombola |
| `%INDIGENA%` | Indígena |
| `%ASSENTAD%` | Assentado (cobre "assentado" e "assentamento") |
| `%AGRICULTURA FAMILIAR%`, `%AGRICULTOR FAMILIAR%`, `%AGRICULTORES FAMILIARES%` | Agricultura familiar |

Termos confirmados por amostragem de nomes distintos que casam com os padrões na base 2023–2025 (predominantemente cooperativas e associações de agricultores familiares, quilombolas, indígenas e de assentamentos — sem falsos positivos aparentes na amostra revisada).

**Denominador — contratos de alimentos:** mesma lista de códigos CATMAT usada para o denominador de S15, da planilha `códigos gêneros alimentícios.xlsx` (aba `Alimentos_humanos`, coluna "Código do Item", 3.568 códigos), filtrando `i_material_ou_servico = 'M'`.

**Grain:** contratação (`i_id_compra`), não item — tanto numerador quanto denominador contam contratos distintos, não valores.

**Decisão metodológica — escopo do numerador:** restringimos o numerador à **interseção** entre contratos com fornecedor do grupo e contratos de alimentos (não ao total de contratos desses fornecedores, que poderia incluir itens não-alimentares), para evitar inflar o indicador com contratos não relacionados a alimentos. A diferença prática é pequena: por exemplo, em 2023 há 206 contratos totais com fornecedores do grupo, dos quais 201 (98%) já são de alimentos.

**Resultados (2023–2025):** 7,75% / 4,87% / 6,78%.

**Relação com S12:** este indicador é conceitualmente próximo de S12 (Proporção de Publicações de Contratações de Alimentação c/ Grupos Tradicionais), mas usa um método inteiramente diferente — busca textual direta no BDNCP em vez de análise do Diário Oficial da União (DOU) via INLABS. Não substitui S12 formalmente (que segue não calculado), mas oferece uma aproximação viável com dados já disponíveis no BDNCP.

**Limitação:** por ser busca textual na razão social, o indicador depende de o fornecedor identificar-se explicitamente como pertencente a esses grupos no nome cadastral (ex.: "Cooperativa da Agricultura Familiar..."). Fornecedores desses grupos com nomes que não mencionam a categoria (ex.: cooperativas com nomes de fantasia sem esses termos) não são capturados — o indicador é um piso, não uma medida exaustiva.

---

### Inclusao_Equidade — Proporção de Contratos com Menção a Inclusão e Equidade

**Fórmula:**

$$Inclusao\_Equidade = \frac{\text{Nº contratos homologados com menção qualificada a inclusão/equidade}}{\text{Nº total de contratos homologados}} \times 100$$

**Numerador — busca textual em `c_objeto_compra` e `i_descricao_detalhada`:**

Não há coluna estruturada no BDNCP que identifique cláusulas de inclusão/equidade. A identificação é feita por busca textual via expressão regular (`regexp_matches` com fronteira de palavra `\b`, case-insensitive) sobre os dois campos concatenados, seguindo o dicionário e as regras da planilha de apoio `planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx` (raiz do projeto).

**Por que fronteira de palavra (`\b`):** a busca exige que o termo apareça como palavra isolada (`regexp_matches(texto, '\bTERMO\b', 'i')`). Sem isso, siglas curtas como "PCD" (Pessoa com Deficiência) colidiriam como substring com termos não relacionados — por exemplo "CPCD" (código de modelo de empilhadeira, "Empilhadeira Modelo CPCD30N-RW15A") e "PCDL" (sigla de manutenção predial) —, gerando falsos positivos sem relação com inclusão.

**Pipeline da busca (conforme a planilha de apoio):**

1. **Termos diretos** (26 termos com "Uso no numerador" = "Sim" na aba `Dicionario_Termos`) — contam isoladamente: pessoas com deficiência, beneficiário reabilitado, reabilitado da previdência, mulheres vítimas de violência, população negra, pessoas negras, igualdade racial, equidade racial, comunidade quilombola, comunidade indígena, povos e comunidades tradicionais, LGBTQI, orientação sexual, identidade de gênero, egresso(s) do sistema prisional, população/pessoas em situação de rua, cooperativa/associação de catadores, grupos vulnerabilizados, grupos sub-representados, inclusão produtiva, ação(ões) afirmativa(s), igualdade de oportunidades.

2. **Termos que exigem revisão de contexto** (11 termos, expandindo "PcD / PCD") — só contam se aparecerem no mesmo contrato **junto com** um termo contextual (item 3): PcD, PCD, mulheres, quilombola, povos indígenas, LGBT, pessoa com deficiência, pessoa privada de liberdade, catadores, grupos vulneráveis, inclusão social.

3. **Termos contextuais** (aba `Termos_Contextuais`, 13 termos): cláusula, critério, condição, contratação de, inserção, reserva de vagas, cota, prioridade, preferencialmente, não discriminação, diversidade, equidade, vulnerabilidade social.
   *Simplificação assumida:* usa-se a lista contextual completa para todos os termos do item 2, em vez de subconjuntos específicos por termo sugeridos em alguns comentários da planilha (ex.: só cláusula/critério/condição/contratação/inserção para "pessoa com deficiência") — trade-off para manter a lógica auditável em SQL.

4. **Exclusões** (aba `Exclusoes_Cuidados`):
   - **Exclusão dura** ("Excluir do P_incl", `Não recomendado`): piso tátil, rampa, cadeira de rodas, software leitor de tela — vetam o contrato sempre que presentes, mesmo com termo de grupo-alvo.
   - **Exclusão condicional** ("Não usar isoladamente"): acessibilidade, tecnologia assistiva, Libras, braille — vetam o contrato **a menos que** também haja "contratação de" ou "inserção" no texto (per a orientação "Entrar se associado a contratação/inserção de pessoas com deficiência").

**Grain e agregação:** contratação (`i_id_compra`). Os sinalizadores (termo direto, termo com contexto, termo contextual, exclusões) são calculados por item e agregados por contrato via `BOOL_OR` antes da classificação final — isso captura combinações onde o termo de grupo está no objeto da compra (`c_objeto_compra`, repetido em todos os itens do contrato) e o termo contextual aparece na descrição de um item específico (`i_descricao_detalhada`) do mesmo contrato.

**Denominador:** total de contratos homologados no BDNCP (view `bdncp`, OutMGI = 0), sem filtro de item ou setor.

**Resultados (2023–2025):** 0,12% / 0,22% / 0,25%.

**⚠ Limitação residual:** alguns falsos positivos podem persistir — por exemplo, contratos de rotina de órgãos cujo próprio nome contém um termo de grupo-alvo (ex.: qualquer compra da FUNAI — Fundação Nacional dos Povos Indígenas — pode mencionar "Povos Indígenas" no texto só por ser o nome do órgão contratante, não por tratar de inclusão). A busca textual não distingue nome da instituição de conteúdo da cláusula. O indicador deve ser lido como uma aproximação, não uma medida exata.

---

### S18 — Participação de Cooperativas e OSCs nas Compras Públicas

**Fórmula:** Σ(valor homologado com cooperativas e OSCs) / Σ(valor homologado total) × 100

**Coluna-chave:** `r_natureza_juridica_id IN ('2143','3999','3069','3220','3301')`

**View utilizada:** `bdncp` (OutMGI = 0) · **Ano:** `YEAR(r_data_resultado)` · **Grain:** item

**Composição do numerador.** Indicador unificado: soma, num único numerador, os dois conjuntos de natureza jurídica que S1 (OSCs) e S2 (cooperativas) medem separadamente.

| Código CONCLA | Natureza jurídica | Itens | Valor no triênio |
|---|---|---:|---:|
| 3069 | Fundação Privada | 8.358 | R$ 31,0 bi |
| 2143 | Cooperativa | 11.017 | R$ 2,8 bi |
| 3999 | Associação Privada | 14.267 | R$ 1,6 bi |
| 3220 | Organização Religiosa | 19 | R$ 10,5 mi |
| 3301 | Organização Social (OS) | 1 | R$ 7,7 mi |

**Denominador:** valor homologado total. Nenhuma categoria de natureza jurídica é excluída — OSCs e cooperativas são subconjuntos do universo de fornecedores, e o indicador mede sua participação no total.

**Escala:** percentual (× 100).

**Nota de enquadramento.** Fundação privada sem fins lucrativos **é** organização da sociedade civil: a Lei 13.019/2014 (MROSC) define OSC como entidade privada sem fins lucrativos que não distribua excedentes, abrangendo associações e fundações, e o IBGE adota o mesmo universo na FASFIL (*Fundações Privadas e Associações Sem Fins Lucrativos*). A inclusão do código 3069 está correta e não deve ser revista. Verificado também que PNCP e SICAF classificam essas entidades de forma consistente.

**⚠️ Concentração do numerador.** Ainda que o enquadramento esteja correto, o indicador é altamente concentrado: **duas entidades respondem por 57% do numerador** — Fundação Butantan (R$ 10,98 bi em 22 itens, contratos de imunobiológicos) e FIOTEC, fundação de apoio da Fiocruz (R$ 9,29 bi). O restante da faixa superior é composto majoritariamente por fundações de apoio universitário constituídas sob a Lei 8.958/1994. Um indicador de participação setorial que depende de dois contratantes é sensível ao calendário de compras desses contratos específicos.

**⚠️ O agregado e seus componentes se movem em direções opostas.** Decomposto por ano, em % do valor homologado total:

| Ano | Fundações (3069) | Cooperativas (2143) | Associações (3999) | **S18** |
|---|---:|---:|---:|---:|
| 2023 | 16,70 | 0,45 | 0,13 | **17,28** |
| 2024 | 7,09 | 0,42 | 0,41 | **7,93** |
| 2025 | 6,50 | **1,11** | **0,52** | **8,14** |

O total cai pela metade no triênio enquanto cooperativas e associações mais que dobram. A leitura da série agregada, isolada, sugere o contrário do que ocorreu com esses dois segmentos.

**Recomendação de publicação.** Divulgar o S18 **acompanhado da decomposição** — total, fundações, cooperativas e associações —, não como ressalva de rodapé, mas como séries visíveis lado a lado. A fórmula e o enquadramento permanecem intactos; o que se evita é que a leitura agregada esconda movimentos opostos.

**⚠️ Categorias em aberto.** Não estão incluídos, seguindo o recorte já adotado em [S1](#s1--participação-de-oscs-nas-compras-públicas): `3077` (Serviço Social Autônomo — SESC, SENAI, SEBRAE; 1.009 itens, R$ 823 mi) e `3239` (Comunidade Indígena; 1 item, R$ 0,1 mi). Se a definição de OSC vier a abranger serviços sociais autônomos, o indicador precisa ser recalculado.

**Valores observados:** 17,28% (2023), 7,93% (2024), 8,14% (2025).

> **Pendências identificadas, fora do escopo desta entrega.** (a) Parte dos itens tem `r_natureza_juridica_id` **nulo** embora o SICAF classifique o fornecedor corretamente — 140 itens da FIOTEC, por exemplo. Esses itens ficam fora do numerador de S1, S2 e S18, produzindo subcontagem cuja extensão ainda não foi medida. Um `COALESCE` com o campo do SICAF resolveria. (b) O campo `f_nomeCnae` registra "Administração Pública em Geral" para as fundações de apoio universitário, e poderia servir de proxy para separá-las das demais OSCs sem exigir curadoria de CNPJ — a Fundação Butantan escaparia dessa regra, por ter CNAE de atenção à saúde.

---

## 6. Eixo Gestão

### 6.1 Views utilizadas no Eixo Gestão

Os indicadores G3, G4 e G6 precisam de itens com `i_situacao_compra_item ≠ 2` (desertos, fracassados, em andamento), que são excluídos pelo `OutMGI = 0`. Por isso, **não** usam a view `bdncp`, mas sim a view `bdncp_ef_g3g4g6`, que aplica todos os critérios de qualidade do OutMGI **exceto** os critérios iv (status do resultado) e v (status do item).

Os critérios omitidos intencionalmente:
- **Critério iv** (`r_situacao_compra_item_resultado_id != 1`): itens desertos e fracassados não têm resultado — seriam excluídos como NULL indevidamente.
- **Critério v** (`i_situacao_compra_item != 2`): é exatamente o que esses indicadores analisam.

Os critérios mantidos (i, ii, iii, vi, vii) eliminam contratos excluídos, não publicados formalmente, com valores implausíveis, duplicatas de itens e versões antigas de contratos — todos os problemas de qualidade relevantes que causariam dupla contagem ou ruído.


**Valores distintos de `i_situacao_compra_item` confirmados na base:**

| ID | Nome | Uso nos indicadores |
|----|------|---------------------|
| 1 | Em andamento | **Excluído** do denominador de G3, G4 e G6 |
| 2 | Homologado | **Numerador de G6**; denominador de G3 e G4 |
| 3 | Anulado/Revogado/Cancelado | Denominador de G3, G4 e G6 |
| 4 | Deserto | **Numerador de G3**; denominador de G4 e G6 |
| 5 | Fracassado | **Numerador de G4**; denominador de G3 e G6 |

Desde a [Errata E-01](#e-01--g6-índice-de-sucesso-das-licitações-passa-ao-grain-de-item), os três indicadores compartilham o mesmo grain (item) e o mesmo denominador (status final), de modo que **G6 + G3 + G4 + taxa de anulados = 100**.

### 6.2 Por que o ano de referência é a publicação do edital

G3, G4 e G6 — e os desdobramentos por modalidade G15–G20 — datam a série por `YEAR(c_data_publicacao_pncp)`, e não pela data de resultado usada nos indicadores de valor. A razão é que **um certame deserto não produz resultado**, logo não tem data de resultado para servir de referência.

Verificado na base, por status do item (2023–2025):

| Status | Itens | Com `r_data_resultado` | % |
|---|---:|---:|---:|
| 2 — Homologado | 2.130.252 | 2.130.250 | **100,00** |
| 5 — Fracassado | 229.517 | 2.436 | **1,06** |
| 4 — Deserto | 194.497 | 1.213 | **0,62** |
| 3 — Anulado/Revogado/Cancelado | 55.885 | 3.215 | 5,75 |
| 1 — Em andamento | 157.043 | 4.990 | 3,18 |

Datar por `r_data_resultado` descartaria **99,4% dos desertos e 98,9% dos fracassados**. O G3 de 2024, por exemplo, cairia de 84.721 para 535 itens no numerador, e a taxa desabaria de 7,46% para cerca de 0,05% — o indicador viraria ruído.

> **Resíduo conhecido.** Cerca de 3.649 itens (0,62% dos desertos e 1,06% dos fracassados) estão marcados com esses status **e** têm data de resultado, combinação que a princípio não deveria ocorrer. As hipóteses plausíveis são reclassificação posterior (o item teve resultado e depois foi remarcado) ou inconsistência de cadastro na origem. Não afeta os cálculos, porque o numerador conta pelo status e o denominador não depende dessa data.

### 6.3 Maturidade do dado e a leitura de 2025

A proporção de itens "Em andamento" salta no ano mais recente:

| Ano | Em andamento | % dos itens |
|---|---:|---:|
| 2023 | 11.413 | 2,17% |
| 2024 | 24.213 | 2,09% |
| 2025 | 121.417 | **11,21%** |

Excluí-los do denominador é o que impede que a série sugira uma melhora de desempenho que seria apenas imaturidade do dado — mantidos no denominador, o índice de sucesso de 2025 cairia de 83,51% para 74,15%, uma queda de 9,36 pp inteiramente artificial.

Ainda assim, **os valores de 2025 devem ser lidos como provisórios**: os processos em aberto continuarão a se resolver, e itens desertos e fracassados se resolvem mais cedo que homologações. Vale para G3, G4, G6 e para os desdobramentos G15–G20.

---

### G1 — Tempo Médio de Conclusão das Contratações

**Fórmula:** AVG [ MAX(r_data_resultado) − c_data_publicacao_pncp ] por contratação

**Colunas-chave:**
- `c_data_publicacao_pncp` (TIMESTAMP) — data de publicação do edital no PNCP
- `r_data_resultado` (DATE) — data do resultado por item

**View utilizada:** `bdncp` (OutMGI = 0, apenas itens adjudicados)

**Ano de referência:** `YEAR(MAX(r_data_resultado))` — ano em que o último item do processo foi homologado.

**Decisão de grain:** o BDNCP está no grain de item, mas o indicador é por **contratação**. Para cada `i_id_compra`, agrega-se com `MAX(r_data_resultado)` como data de encerramento do processo (data em que o último item foi adjudicado).

**Validação do uso do MAX:** verificação empírica por faixa de número de itens adjudicados mostrou que `media_datas_distintas` ficou entre 1,0 e 1,4 em toda a distribuição. Isso confirma que os itens de um mesmo processo são homologados quase sempre na mesma data, tornando `MAX ≈ MIN ≈ data real de conclusão`. O leve gradiente da média de dias conforme aumenta o número de itens reflete um efeito genuíno (processos maiores levam mais tempo), não um artefato do uso do MAX.

**Exclusão de dias ≤ 0:** registros onde `r_data_resultado < c_data_publicacao_pncp` indicam inconsistências cadastrais (provavelmente datas de publicação incorretas) e são excluídos do cálculo. Na execução do script, o volume desses registros cresce ano a ano mas permanece pequeno em termos relativos: **455** contratações em 2023 (≈ 0,8%), **8.268** em 2024 (≈ 7,7%) e **9.854** em 2025 (≈ 8,8%).

**Distribuição assimétrica:** a distribuição de dias é fortemente assimétrica à direita (cauda longa de processos com prazos muito longos). A média é sistematicamente maior que a mediana — na execução de junho/2026, a **mediana ficou em 6–7 dias** nos três anos, enquanto a **média subiu de 21,6 (2023) para 30,3 (2024) e 37,3 (2025) dias**. Os processos com mais de um ano de duração são raros (6 em 2023, 76 em 2024, 269 em 2025), mas puxam a média para cima. O script calcula e registra ambas as medidas; para descrever o "processo típico", **a mediana é mais representativa**; a média é útil para estimar o total de dias acumulados no sistema.

---

### G3 — Taxa de Licitações Desertas

**Fórmula:** n(itens com `i_situacao_compra_item = 4`) / n(itens com status final)

**Coluna-chave:** `i_situacao_compra_item = 4` (Deserto — confirmado na base)

**View utilizada:** `bdncp_ef_g3g4g6`

**Ano de referência:** `YEAR(c_data_publicacao_pncp)` — ano de publicação do edital.

**Grain:** item (nível nativo do BDNCP). A fórmula original menciona "licitações" (processos), mas o status deserto é registrado ao nível do item no PNCP — um mesmo processo pode ter itens adjudicados e itens desertos simultaneamente. O cálculo no grain de processo exigiria uma regra de agregação adicional não especificada (todos os itens desertos? pelo menos um?), optando-se pela granularidade nativa.

**Denominador:** itens com **status final** (`i_situacao_compra_item IN (2, 3, 4, 5)`). Itens "Em andamento" (id = 1) são excluídos porque ainda não têm resultado definido — incluí-los diluiria artificialmente a taxa.

---

### G4 — Taxa de Licitações Fracassadas

**Fórmula:** n(itens com `i_situacao_compra_item = 5`) / n(itens com status final)

**Coluna-chave:** `i_situacao_compra_item = 5` (Fracassado — confirmado na base)

Todas as decisões metodológicas são idênticas às de G3 (view, grain, denominador, ano de referência).



---

### G5 — Índice de Adoção da Margem de Preferência em Editais

**Fórmula:** n(contratações com ao menos 1 item com margem prevista no edital) / n(total de contratações)

**Colunas-chave:**
- `i_margem_preferencia_normal` (BOOLEAN) — margem de preferência básica prevista no edital
- `i_margem_preferencia_adicional` (BOOLEAN) — margem adicional prevista no edital

**View utilizada:** `bdncp` (OutMGI = 0)

**Grain:** contratação (`i_id_compra`). Um contrato "adotou margem" se ao menos um de seus itens tem `i_margem_preferencia_normal = TRUE` **OU** `i_margem_preferencia_adicional = TRUE`.

**Por que OR entre normal e adicional:** ambas as modalidades representam a decisão do comprador de adotar o instrumento no edital e devem ser contadas. Um edital que usa apenas a adicional também está adotando a política — excluí-lo subestimaria o indicador.

**Distinção entre as modalidades:**
- **Normal:** beneficia produtos fabricados no Brasil frente a equivalentes estrangeiros (Art. 26, Lei 14.133/2021). É a margem base.
- **Adicional:** sobrepõe-se à normal para produtos com maior conteúdo nacional, aferido pelo PPB (Processo Produtivo Básico), ou que atendam a critérios de inovação tecnológica.

**Distinção em relação a E11:**
- **G5** mede adoção **no edital** — o comprador previu a margem antes da licitação (colunas `i_`, preenchidas na fase de publicação).
- **E11** mede aplicação **efetiva no resultado** — a margem foi de fato acionada e um fornecedor nacional venceu por causa dela (coluna `r_aplicacao_margem_preferencia`).
- Os dois indicadores são complementares: um edital pode prever a margem (G5 = sim) mas ela não ser acionada se não houver concorrente estrangeiro (E11 = não).

**⚠️ Zero estrutural em 2023:** todos os registros de 2023 têm `i_margem_preferencia_normal = FALSE` e `i_margem_preferencia_adicional = FALSE`. Isso não é ausência de dado — é zero genuíno. A margem de preferência foi instituída pela Lei 14.133/2021 e sua adoção depende de regulamentação setorial; o crescimento observado de 2024 (≈ 0,14%) para 2025 (≈ 1,09%) possivelmente reflete a progressiva entrada em vigor dessa regulamentação.

**Nota sobre a fonte:** a planilha lista como fonte "DOU", mas o BDNCP registra `i_margem_preferencia_normal` e `i_margem_preferencia_adicional` diretamente a partir dos dados do PNCP, sem necessidade de consulta ao Diário Oficial.

---

### G6 — Índice de Sucesso das Licitações *(retificado — ver Errata E-01)*

> **⚠️ Retificado em agosto de 2026.** O cálculo passou do grain de contratação para o **grain de item**, e o denominador deixou de incluir os itens "Em andamento". Valores: de 84,99 / 88,19 / 88,60 para **78,29 / 81,51 / 83,51**. Motivação e efeito completos na [Errata E-01](#e-01--g6-índice-de-sucesso-das-licitações-passa-ao-grain-de-item).

**Fórmula:** n(itens com `i_situacao_compra_item = 2`) / n(itens com status final)

**Coluna-chave:** `i_situacao_compra_item = 2` (Homologado/Adjudicado)

**View utilizada:** `bdncp_ef_g3g4g6`

**Grain:** item — o mesmo de G3 e G4. O status de adjudicação é registrado no PNCP por item, e uma contratação pode ter itens adjudicados e itens desertos simultaneamente.

**Denominador:** itens com **status final** (`i_situacao_compra_item IN (2, 3, 4, 5)`), idêntico ao de G3 e G4. Itens "Em andamento" (id = 1) são excluídos por ainda não terem desfecho.

**Ano de referência:** `YEAR(c_data_publicacao_pncp)` — ano de publicação do edital.

**Propriedade de partição:** `G6 + G3 + G4 + taxa de anulados = 100`, exatamente. Serve de teste de consistência do trio.

**Por que usar `bdncp_ef_g3g4g6` e não `bdncp`:** o denominador de G6 deve incluir **todos** os processos — incluindo os que fracassaram ou foram desertos. A view `bdncp` (OutMGI = 0) conteria apenas processos bem-sucedidos no denominador, tornando o índice trivialmente próximo de 1. A view `bdncp_ef_g3g4g6` inclui os processos com qualquer status final, permitindo a comparação correta entre sucesso e insucesso.

**Nota sobre a fonte:** a planilha lista como fonte "DOU", mas os dados de adjudicação estão diretamente disponíveis no BDNCP via `i_situacao_compra_item`.

---

### G10 — Índice de Utilização do Sistema de Registro de Preços (SRP)

**Fórmula:** Σ(valor homologado com `c_srp = TRUE`) / Σ(valor total homologado) × 100

**Coluna-chave:** `c_srp` (BOOLEAN) — indica se a contratação foi conduzida via Sistema de Registro de Preços.

**View utilizada:** `bdncp` (OutMGI = 0). Diferente de G3/G4/G6, este indicador não depende do status final do item (deserto/fracassado/em andamento), por isso não precisa da view `bdncp_ef_g3g4g6`.

**Grain:** item (nível nativo do BDNCP), ponderado por valor homologado.

**Cobertura:** 100% dos itens com `r_valor_total_homologado > 0` têm `c_srp` preenchido (sem NULL) nos três anos.

**Valores observados:** 27,99% (2023), 37,75% (2024), 33,94% (2025).

**Nota conceitual:** este indicador mede a **adoção do instrumento de gestão SRP** no processo de contratação — por isso classificado no Eixo Gestão, no mesmo grupo de G1 (tempo de conclusão), G3/G4 (desertas/fracassadas), G5 (margem de preferência em edital) e G6 (sucesso da licitação), todos indicadores sobre *como* a contratação foi conduzida, e não sobre atributos do fornecedor (Econômico), do objeto (Ambiental) ou do impacto distributivo (Social).

---

### 6.4 Indicadores da leva final proposta — G11 a G20

Os dez indicadores desta subseção vêm de `Propostas_Indicadores_Novos.xlsx`, aba `Planilha1`, e são calculados em [`tasks/indicadores-encp/src/08_indicadores_aprovados_propostos_final.R`](../src/08_indicadores_aprovados_propostos_final.R). Dividem-se em dois grupos: **G11–G14** medem a composição do valor homologado por modalidade; **G15–G20** desdobram G3, G4 e G6 por modalidade.

#### Identificação das modalidades

O casamento é feito por `c_modalidade_id`, **não pelo nome** — o rótulo textual está sujeito a variação de grafia entre anos. A verificação na base mostrou que Pregão e Concorrência aparecem desdobrados em eletrônico e presencial:

| id | `c_modalidade_nome` | Itens | % do valor homologado (2023–2025) |
|---:|---|---:|---:|
| 6 | Pregão — Eletrônico | 1.451.043 | 48,22 |
| 8 | Dispensa | 569.175 | 23,19 |
| 9 | Inexigibilidade | 105.504 | 22,17 |
| 4 | Concorrência — Eletrônica | 3.402 | 6,22 |
| 5 | Concorrência — Presencial | 217 | 0,20 |
| 7 | Pregão — Presencial | 13 | 0,00 |
| 3 | Concurso | 4 | 0,00 |

Como a fórmula-fonte diz apenas "Pregão" e "Concorrência", sem qualificar o meio, as variantes são **agregadas**: Pregão = `c_modalidade_id IN (6,7)`; Concorrência = `IN (4,5)`; Dispensa = `= 8`; Inexigibilidade = `= 9`.

---

#### G11 a G14 — Participação por Modalidade no Valor Homologado

**Fórmula:** Σ(valor homologado da modalidade) / Σ(valor homologado total) × 100

**Coluna-chave:** `c_modalidade_id` · **Valor:** `r_valor_total_homologado`

**View utilizada:** `bdncp` (OutMGI = 0) · **Ano:** `YEAR(r_data_resultado)` · **Grain:** item

**Denominador:** valor homologado total do ano, sem excluir modalidade alguma.

**Escala:** percentual (× 100).

**Consistência:** as quatro modalidades cobrem praticamente todo o valor homologado, de modo que **G11 + G12 + G13 + G14 ≈ 100**. Verificado: 100,01 (2023), 100,00 (2024), 100,00 (2025). O resíduo é Concurso e modalidades marginais.

**Valores observados:**

| Código | Modalidade | 2023 | 2024 | 2025 |
|---|---|---:|---:|---:|
| G11 | Pregão | 37,12 | 53,82 | 47,04 |
| G12 | Concorrência | 0,42 | 5,40 | 9,22 |
| G13 | Dispensa | 40,43 | 21,15 | 19,35 |
| G14 | Inexigibilidade | 22,04 | 19,63 | 24,39 |

> A queda da Dispensa de 40,4% para ~20% e a subida da Concorrência de 0,4% para 9,2% ao longo do triênio são os movimentos mais expressivos da série.

---

#### G15 a G20 — Desertas, Fracassadas e Sucesso por Modalidade

**Fórmula:** n(itens da modalidade no status alvo) / n(itens da modalidade com status final) × 100

**Coluna-chave:** `i_situacao_compra_item` — 4 (deserto), 5 (fracassado), 2 (adjudicado)

**View utilizada:** `bdncp_status`, que aplica os critérios de qualidade do `OutMGI` **exceto** os critérios iv e v — os mesmos omitidos em `bdncp_ef_g3g4g6` e pela mesma razão: são justamente o status do resultado e do item que se quer medir.

**Ano de referência:** `YEAR(c_data_publicacao_pncp)` — ver [6.2](#62-por-que-o-ano-de-referência-é-a-publicação-do-edital).

**Grain:** item — ver [6.5](#65-por-que-o-grain-de-item).

**Denominador:** itens **da mesma modalidade** com status final (`IN (2,3,4,5)`). Numerador e denominador restritos ao mesmo recorte: a taxa mede o desempenho *dentro* do Pregão (ou da Concorrência), não a participação da modalidade no total. Um denominador com o universo inteiro confundiria desempenho com volume.

**Escala:** percentual (× 100).

**Consistência:** dentro de cada modalidade, **sucesso + deserta + fracassada + anulada = 100**. Verificado nas duas modalidades, nos três anos.

**Valores observados:**

| Código | Indicador | 2023 | 2024 | 2025 |
|---|---|---:|---:|---:|
| G15 | Desertas — Pregão | 8,80 | 4,69 | 3,46 |
| G16 | Desertas — Concorrência | 4,07 | 1,34 | 1,09 |
| G17 | Fracassadas — Pregão | 12,87 | 11,65 | 12,14 |
| G18 | Fracassadas — Concorrência | 19,46 | 4,77 | 4,47 |
| G19 | Sucesso — Pregão | 75,35 | 80,59 | 81,88 |
| G20 | Sucesso — Concorrência | 74,66 | 92,45 | 90,21 |

**Relação com os agregados.** G15/G16 desdobram G3, G17/G18 desdobram G4 e G19/G20 desdobram G6 — mesmo universo, mesmo grain, mesmo ano de referência. A soma das partes **não reconstitui exatamente** o agregado, porque G3, G4 e G6 cobrem todas as modalidades, incluindo Dispensa e Inexigibilidade, enquanto os desdobramentos cobrem apenas Pregão e Concorrência. A diferença é atribuível às modalidades não cobertas, não a divergência metodológica.

**⚠️ Base pequena na Concorrência.** G16, G18 e G20 apoiam-se em poucos itens — 442 em 2023, 1.867 em 2024 e 1.746 em 2025, contra centenas de milhares no Pregão. A oscilação de G18 (19,46% → 4,77%) e de G20 (74,66% → 92,45%) entre 2023 e 2024 deve ser lida com essa fragilidade em mente.

---

### 6.5 Por que o grain de item

G3, G4, G6 e os desdobramentos G15–G20 são calculados no grain de **item**, ainda que as fórmulas-fonte falem em "licitações".

O motivo é que o desfecho do certame — adjudicado, deserto, fracassado — é registrado no PNCP **por item**, não por processo: uma mesma contratação pode ter itens adjudicados e itens desertos ao mesmo tempo. Medido na base, essa combinação é frequente, não excepcional: em 2024, **9.306 contratações** têm item adjudicado convivendo com item deserto e **8.374** com item fracassado; apenas cerca de **58%** das contratações têm item único.

Subir para o grain de processo exigiria uma regra de agregação que a fórmula não especifica — "todos os itens desertos" ou "ao menos um item deserto" —, e as duas produzem resultados muito distintos. Medida a divergência no caso das desertas, a regra "ao menos um" dá aproximadamente o dobro da regra "todos"; no caso das fracassadas, de 4 a 9 vezes mais:

| Ano | Desertas "ao menos um" | Desertas "todos" | Fracassadas "ao menos um" | Fracassadas "todos" |
|---|---:|---:|---:|---:|
| 2023 | 20,41 | 10,76 | 5,82 | 0,67 |
| 2024 | 15,34 | 7,51 | 7,95 | 0,90 |
| 2025 | 8,59 | 4,05 | 8,89 | 1,94 |

A regra "todos" descaracteriza o fracasso: produziria taxas entre 0,67% e 1,94%, quando o fenômeno atinge de 6% a 9% dos processos. O grain de item dispensa a arbitragem e traz a propriedade de partição verificável.

---

## 7. Eixo Ambiental

Os 17 indicadores ambientais aprovados são todos calculáveis com o BDNCP, pois baseiam-se na identificação de itens por **códigos CATMAT/CATSER** e/ou **descrição dos itens**, cruzados com o valor homologado (`r_valor_total_homologado`). O script 08 calcula **A1–A12**; **A13–A17** estão diferidos por falta de curadoria (ver [7.6](#76-indicadores-diferidos-a13a17)).

### 7.1 Classificação por lista curada de códigos CATMAT/CATSER

**Fonte dos códigos:** planilha `codigos para calculo indicadores ambientais.xlsx`, com uma aba por tema. A posição das colunas varia entre abas, então o script detecta as colunas **"Código do Item"** e **"Base"/"Origem"** pelo nome, não pela posição.

**Mapeamento aba → indicador:**

| Aba da planilha | Tema interno | Indicador(es) |
|-----------------|--------------|---------------|
| tecnologias limpas | `tecnologias_limpas` | A1; cesta verde |
| Economia circular | `economia_circular` | A2; denom. de A10; cesta verde |
| monitoramento gestao ambiental | `monitoramento` | A3; cesta verde |
| regeneração | `regeneracao` | A4; cesta verde |
| mitigação climatica | `mitigacao` | A5; numerador de A7; cesta verde |
| adaptação climática | `adaptacao` | A6; numerador de A7; cesta verde |
| resiliência climática | `resiliencia` | numerador de A7; cesta verde |
| energia renovavel | `energia_renovavel` | numerador de A8; cesta verde |
| conteudo reciclado | `conteudo_reciclado` | numerador de A10; cesta verde |
| bioeconomia | `bioeconomia` | A11; cesta verde |
| bioindústria | `bioindustria` | A12; cesta verde |

As 11 abas são carregadas na tabela `amb_codigos` (registrada no DuckDB) e todas entram em cálculo: como tema próprio de um indicador e/ou como componente da **cesta de compras verdes** (ver [7.5](#75-deduplicação-da-cesta-de-compras-verdes)).

**Colunas-chave no BDNCP:**
- `i_cod_item_catalogo` (DOUBLE) — código do item no catálogo (CATMAT ou CATSER);
- `i_material_ou_servico` (VARCHAR) — `'M'` = Material (código é CATMAT), `'S'` = Serviço (código é CATSER).

**O casamento é feito SEMPRE pelo par (tipo, código)** — o mesmo número pode existir nos dois catálogos, então casar só pelo número classificaria itens errados. No SQL, um predicado `EXISTS` testa o par contra a tabela `amb_codigos`:

```sql
EXISTS (SELECT 1 FROM amb_codigos a
         WHERE a.tema IN ('<temas do indicador>')
           AND a.tipo = bdncp.i_material_ou_servico
           AND a.cod  = bdncp.i_cod_item_catalogo)
```

**Recorte da lista:** usa-se a lista curada **completa** de cada aba (equivalente ao recorte "Ampliado"). As colunas Indicador Restrito/Intermediário/Ampliado e Green Core/Peripheral da planilha permitem recortes de sensibilidade mais estritos, se desejado.

> **Nota técnica (Windows):** a normalização dos nomes de aba aplica `tolower()` **antes** de `iconv(..., to = "ASCII//TRANSLIT")` — o win_iconv descarta a primeira letra quando ela é maiúscula (ex.: "Economia" → "conomia"), o que faria a aba "Economia circular" não ser reconhecida.

### 7.2 Indicadores com denominador = total geral (A1–A6, A11, A12)

**Fórmula comum:** Σ(valor homologado dos itens que casam com a lista curada do tema) / Σ(valor total homologado)

**View utilizada:** `bdncp` (OutMGI = 0) · anos 2023–2025 · `r_valor_total_homologado > 0`

**Denominador:** valor total homologado **geral** — sem exclusões, conforme as fórmulas aprovadas ("/ Valor total homologado das compras públicas"). Itens sem código de catálogo permanecem no denominador (não entram no numerador).

| Código | Indicador | Numerador (tema da lista curada) |
|--------|-----------|----------------------------------|
| A1 | Participação de Tecnologias Limpas | tecnologias_limpas |
| A2 | Participação da Economia Circular | economia_circular |
| A3 | Monitoramento e Gestão Ambiental e Territorial | monitoramento |
| A4 | Contratações Voltadas à Regeneração Ambiental | regeneracao |
| A5 | Compras Associadas à Mitigação Climática | mitigacao |
| A6 | Compras Voltadas à Adaptação Climática | adaptacao |
| A11 | Produtos da Bioeconomia | bioeconomia |
| A12 | Produtos da Bioindústria | bioindustria |

Um item que casa com mais de um tema conta em **cada** indicador correspondente — estes indicadores são independentes entre si e não devem ser somados como se fossem partições disjuntas.

**Escala:** todos (A1–A6, A11, A12) são expressos em **percentual** (× 100). Ver [2.6](#26-escala-e-unidade-dos-indicadores).

### 7.3 Indicadores sobre a cesta de compras verdes (A7, A8, A9)

A **cesta de compras verdes** é o universo de itens classificados em **qualquer** das 11 trilhas, tomado por **união de conjunto** (cada item conta uma vez) — ver [7.5](#75-deduplicação-da-cesta-de-compras-verdes). É o denominador de A7 e A8 e o universo do A9.

| Código | Indicador | Numerador | Denominador |
|--------|-----------|-----------|-------------|
| A7 | Mitigação, Adaptação e Resiliência nas Compras Verdes | `mitigacao` ∪ `adaptacao` ∪ `resiliencia` | cesta verde |
| A8 | Compras de Energia Renovável nas Compras Verdes | `energia_renovavel` | cesta verde |
| A9 | HHI — Concentração Regional das Compras Verdes | — | cesta verde |

**A9 (HHI regional):** Σ[(valor_região / valor_verde_total)²] sobre as 5 macrorregiões **+ "Sem UF" como 6ª categoria**, dentro do universo da cesta verde (mesmo tratamento do E5, ver [seção E5](#e5--índice-de-concentração-regional-hhi)). `f_ufSigla` é mapeado para macrorregião (N, NE, CO, SE, S); itens sem UF entram como categoria própria no numerador e permanecem no denominador (`valor_verde_total` = cesta verde inteira, igual à usada em A7/A8).

**⚠ Limitação:** assim como em E5, a categoria "Sem UF" agrega cobertura de dado ao índice, não concentração geográfica real. A contribuição própria do "Sem UF" ao HHI (`contribuicao_sem_uf` na saída `A9_HHI_verde`) foi: **0,00006 (2023) / 0,00396 (2024) / 0,00006 (2025)** — bem menor, em termos absolutos, que no E5, porque a cesta verde tem cobertura de UF muito melhor que o BDNCP geral (só 0,8%-6,3% do valor verde não tem UF, contra 6,7%-11,1% no total geral). Ainda assim, 2024 se destaca com contribuição ~66× maior que 2023/2025, pela pior cobertura de UF naquele ano.

**Resultados (2023–2025):** 0,4735 / 0,2461 / 0,5249.

### 7.4 A10 — Conteúdo Reciclado (denominador = eixo economia circular)

**Fórmula:** Σ(valor de itens com conteúdo reciclado) / Σ(valor do eixo economia circular). Diferente de A1–A6, o denominador **não** é o total geral, mas o conjunto de itens da trilha `economia_circular`. Numerador e denominador usam set membership (sem deduplicação por eixo principal); na base, o numerador fica ≈ 98% contido no denominador, de modo que a razão é bem-comportada.

### 7.5 Deduplicação da cesta de compras verdes

Um mesmo código CATMAT/CATSER pode estar em mais de uma das 11 trilhas (na base, 638 de 1.766 pares distintos aparecem em 2+ trilhas). Somar as trilhas contaria os itens compartilhados mais de uma vez (a soma dos conjuntos infla a cesta em ≈ +10,5%).

A deduplicação adotada é **por conjunto** (set membership), **sem atribuir um "eixo principal"**:

- **A cesta verde é a UNIÃO das 11 trilhas, contada uma vez por item** (predicado `EXISTS`). Esse é o único ponto em que a dupla contagem importaria, e fica resolvido por construção. É o denominador de A7/A8 e o universo de A9.
- **Cada indicador usa o conjunto da(s) sua(s) trilha(s)**, fiel à fórmula (A7 = união de mitigação∪adaptação∪resiliência; A8 = energia renovável; etc.). Dentro de cada numerador, a união de conjunto já evita dupla contagem.
- **A sobreposição entre indicadores distintos é aceita por ser desprezível** (ex.: A7∩A8 ≈ R$ 2,5 mi, 0,04% da cesta). A7 e A8 são frações independentes da cesta e não precisam somar a 100%.

Não se usa ordem de prioridade entre trilhas porque não se produz uma decomposição particionada da cesta. Em vez disso, a transparência da duplicidade é exportada nas abas `sobreposicao_trilhas`, `sobreposicao_resumo` e `sobreposicao_pares` do arquivo `tasks/indicadores-encp/outputs/diagnosticos/exploracao_ambiental_itens.xlsx`. Detalhes completos em [`metodologia_deduplicacao_cesta_verde.md`](metodologia_deduplicacao_cesta_verde.md).

### 7.6 Indicadores diferidos (A13–A17)

**A13/A14** (Energia de Alta Emissão — Consumo e Investimento), **A15/A16** (HHI de Concentração Carbônica e Investimento) e **A17** (Setores de Alta Intensidade Carbônica) constam como aprovados, mas dependem da curadoria de energia de alta/baixa emissão e da taxonomia de intensidade carbônica, ainda não disponível. Cálculo diferido até a disponibilização dessas listas CATMAT/CATSER.

### 7.7 Limitação — cobertura de código em serviços (piso conservador)

As fórmulas aprovadas preveem classificação por "códigos CATMAT/CATSER **e descrições** do PNCP". Aplicamos **apenas o código de catálogo**. A cobertura do código é assimétrica: **materiais** têm ≈ 91% dos itens com `i_cod_item_catalogo` preenchido; **serviços**, apenas ≈ 6%. Indicadores cujo conteúdo está concentrado em serviços (em particular **A3** e **A4**) ficam **subestimados** — as estimativas de A1–A12 devem ser lidas como **piso conservador**. A complementação por descrição (`i_descricao`) é a principal evolução prevista.

## 8. Indicadores aprovados não calculáveis com o BDNCP

### 8.1 Eixo Gestão — G7, G8, G9 (Número Médio de Licitantes)

Esses três indicadores exigem o **número de fornecedores que submeteram proposta** por processo licitatório. Essa informação **não existe** nos dados disponíveis:

- **BDNCP (CSV bulk):** registra apenas o resultado (quem venceu) e, no SRP, quem foi classificado. Não há coluna de contagem de participantes em nenhuma das tabelas de contratações, itens ou resultados — verificado na inspeção do schema completo (169 colunas).
- **API do Compras.gov.br (manual v2.0, jan/2026):** o termo "participantes" no manual refere-se exclusivamente a **órgãos que aderem a uma Ata de Registro de Preços** (SRP), não a licitantes. Não existe endpoint para número de propostas submetidas por processo.

O dado de licitantes por processo fica restrito às plataformas de pregão eletrônico (Comprasnet, BEC/SP etc.), que não fazem parte do pipeline atual.

**G2 — IIFCSI (Soluções Inovadoras):** requer identificação de contratos de soluções inovadoras via Diário Oficial da União (DOU/INLABS). Não há campo equivalente no BDNCP.

### 8.2 Eixo Econômico

| Código | Razão para não calcular |
|--------|------------------------|
| E12 | Exige coeficientes de importação (PIA-IBGE + COMEXSTAT) |
| E15 | Viável com lista CATMAT/CATSER de energia — cálculo diferido |
| E20 | O BDNCP não tem campo para identificar bens móveis adquiridos por cessão/transferência — diferido |

> **Saíram desta lista (agora calculados):**
> - **E1 e E2** — exigem bases externas (REGIC/IBGE, população, DTB), mas **já são calculados** no script dedicado [`tasks/indicadores-encp/src/08_indicadores_aprovados_eco_faltantes.R`](../src/08_indicadores_aprovados_eco_faltantes.R) — fórmulas na [Seção 4](#4-eixo-econômico) e operacionalização/cobertura em [3.4](#34-cobertura-do-casamento-município--regic-indicadores-e1-e-e2).
> - **E10** — calculado como **proxy** por porte "Demais" (não requer RAIS); ver [E10](#e10--índice-de-concentração-em-demais-empresas).
> - **E13** — calculado como média ponderada de intensidade tecnológica a partir do CNAE do fornecedor; ver [E13](#e13--índice-de-intensidade-tecnológica).
> - **E14** — calculado por casamento textual com o catálogo BID (frase exata e palavras‑chave); ver [E14](#e14--participação-das-compras-de-defesa).
> - **E16, E17, E18, E19, E21** — calculados em [`tasks/indicadores-encp/src/08_indicadores_aprovados_incluidos_cesta.R`](../src/08_indicadores_aprovados_incluidos_cesta.R) (cesta incluída); ver [Seção 4](#4-eixo-econômico).

### 8.3 Eixo Social

A maioria dos indicadores sociais (S3–S15) não é calculada neste script:

- **S3, S4, S6, S7, S8, S9, S13, S14** — exigem cruzamento com a **RAIS Identificada** pelo CNPJ do fornecedor para obter características da força de trabalho (composição de gênero, raça, salários, cargos de chefia). São calculados em script dedicado, documentado em [metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md](metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md).
- **S5** — requer o cadastro CADIMPACTO (Negócios de Impacto).
- **S10, S12** — requerem análise textual do DOU via INLABS.

**S1, S2, S11 e S15** são calculáveis com o BDNCP. Em S11/S15 (Agricultura Familiar), o numerador é **nativo do BDNCP**, via amparo legal (`c_amparo_legal_nome` = `Lei 14.628/2023, Art. 4º` para PAA e `Lei 11.947/2009, Art. 14, 1º` para a cota de AF do PNAE), mantendo numerador e denominador na mesma fonte (valor homologado). Os valores são bem comportados (0–100%), mas em escala reduzida — medem apenas compras homologadas diretamente pelo Executivo Federal, não o programa nacional PAA/PNAE como um todo (majoritariamente executado por estados/municípios, fora do escopo de `bdncp_executivo_federal.parquet`). Ver metodologia completa na [Seção 5](#s11--participação-da-agricultura-familiar-nas-compras-públicas).

---

## 9. Referências metodológicas

- Lei Complementar 123/2006 — Estatuto Nacional da Microempresa e da Empresa de Pequeno Porte.
- Lei 14.133/2021 — Nova Lei de Licitações e Contratos Administrativos (margem de preferência, Art. 26).
- Lei 13.019/2014 — Marco Regulatório das Organizações da Sociedade Civil (OSCs).

---

