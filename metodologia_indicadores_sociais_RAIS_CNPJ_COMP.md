# Metodologia — Indicadores Sociais RAIS (nível estabelecimento)
### Script: `08_indicadores_aprovados_RAIS_CNPJ_COMP.R`

---

## 1. Apresentação e objetivo

Este script calcula indicadores sociais sobre o perfil das empresas fornecedoras do executivo federal, cruzando dados da RAIS Identificada com o banco BDNCP (Base de Dados de Compras Públicas). Os indicadores medem se as fornecedoras do governo se destacam positivamente em dimensões de equidade de gênero, inclusão racial, acessibilidade e emprego formal, em comparação com o mercado de referência.

A unidade de análise é o **estabelecimento** (CNPJ completo de 14 dígitos). Cada estabelecimento é tratado como unidade independente: CNAE, UF e porte são observados diretamente, e uma empresa só é considerada fornecedora no estabelecimento cujo CNPJ exato consta no BDNCP.

O período coberto é **2023, 2024 e 2025**.

**Indicadores calculados neste script:** S3 (top 10% e top 20%), S4, S6, S7, S8, S9, S13, S14 (top 10% e top 20%), **S16** e **S17**. Todos, exceto o S13 (índice de focalização), são **Quocientes Locacionais (QL)** — razões em torno de 1, **não percentuais** — comparando fornecedoras ao mercado de referência dentro da mesma célula `(ano × divisão CNAE)`. A aba `Resumo` da saída (`indicadores_sociais_rais_cnpj_comp.xlsx`) traz uma linha por indicador × ano na coluna `valor_ql`.

### 2.1 RAIS Identificada

- **Fonte**: Ministério do Trabalho e Emprego (MTE)
- **Formato**: parquets particionados por ano (`ano=XXXX/`), lidos via DuckDB com `hive_partitioning = TRUE` e `union_by_name = TRUE`
- **Granularidade**: um registro por vínculo empregatício ativo em 31/12 de cada ano
- **Colunas utilizadas**:

| Coluna original | Papel |
|---|---|
| `CNPJ / CEI` | Identificador do estabelecimento (14 dígitos) |
| `CNPJ Raiz` | Identificador da empresa (8 dígitos) — não usado neste script |
| `Ind Vínculo Ativo 31/12 - Código` | Flag de vínculo ativo (filtro: `= '1'`) |
| `Tipo Vínculo - Código` | Tipo contratual (celetista, estatutário etc.) |
| `Sexo - Código` | Gênero do trabalhador (`'1'` = masculino, `'2'` = feminino) |
| `Raça Cor - Código` | Raça/cor autodeclarada |
| `Ind Portador Defic - Código` | Flag de PCD (`'1'` = sim) |
| `CBO 2002 Ocupação - Código` | Código de ocupação (CBO) |
| `CNAE 2.0 Classe - Código` | Atividade econômica do estabelecimento |
| `Município - Código` | Código IBGE do município (6 dígitos) |
| `Vl Rem Dezembro Nom` | Remuneração nominal de dezembro (em reais) |

> **Atenção — bug de 2025**: o parquet da RAIS 2025 apresenta um caractere invisível à esquerda na coluna `CNAE 2.0 Classe - Código`, fazendo com que o `LENGTH` retorne 6 em vez de 5. Além disso, 2025 armazena o código de **subclasse** (5 dígitos) enquanto anos anteriores armazenam a **classe** (4 dígitos). A derivação da divisão CNAE usa `REGEXP_REPLACE` para remover caracteres não numéricos antes de extrair os 2 primeiros dígitos, contornando ambos os problemas.

### 2.2 BDNCP — Executivo Federal

- **Fonte**: Portal Nacional de Contratações Públicas (PNCP), processado pelo pipeline do projeto
- **Arquivo**: `dados/bdncp_executivo_federal.parquet`
- **Filtro de escopo**: `OutMGI = 0` (restringe ao executivo federal, excluindo organismos fora do escopo)
- **Granularidade**: um registro por **item** homologado
- **Colunas utilizadas**:

| Coluna | Papel |
|---|---|
| `i_cod_fornecedor` | CNPJ do fornecedor vencedor (14 dígitos) |
| `f_nomeRazaoSocialFornecedor` | Razão social do fornecedor |
| `r_valor_total_homologado` | Valor homologado do item (em reais) |
| `r_data_resultado` | Data de homologação do resultado |
| `i_id_compra` | Identificador do processo/contrato |
| `YEAR(r_data_resultado)` | Ano de referência (derivado) |

> **Nota sobre valor**: o `r_valor_total_homologado` é o valor no nível do item. Para calcular o valor por contrato (sem dupla contagem de itens), seria necessário agrupar por `i_id_compra` e usar `MAX(c_valor_total_homologado)`. Neste script, o valor acumulado por fornecedor é a **soma direta dos valores dos itens** — decisão que pode ser revisada posteriormente.

---

## 3. Pipeline de pré-agregação

O script constrói quatro tabelas intermediárias em memória (DuckDB in-memory) antes de calcular qualquer indicador. Todas são temporárias: somem ao fechar a conexão.

### 3.1 Pré-agregação 1a — `rais_atrib`: atributos por estabelecimento

Lê os parquets da RAIS, aplica os filtros de inclusão e agrega todos os atributos por `(cnpj_estab, ano, uf, cnae_div)`.

**Filtros de inclusão aplicados nesta etapa:**

| Critério | Valor | Justificativa |
|---|---|---|
| Vínculo ativo | `= '1'` | Considera apenas trabalhadores com contrato vigente em 31/12 |
| Remuneração mínima | `>= 0,3 × SM do ano` | Exclui vínculos com remuneração irrealisticamente baixa (afastamentos, contribuintes individuais com salário-de-contribuição mínimo) |
| Remuneração máxima | `<= 150 × SM do ano` | Exclui outliers de remuneração que distorceriam médias salariais |

**Salários mínimos utilizados:**

| Ano | SM (R$) |
|---|---|
| 2023 | R$ 1.320 |
| 2024 | R$ 1.412 |
| 2025 | R$ 1.518 |

**Atributos calculados por estabelecimento:**

- `n_vinculos`: total de vínculos ativos (dentro do filtro de remuneração)
- `n_mulheres`, `n_homens`: contagem por gênero
- `n_negros`: trabalhadores pretos (código `4`) ou pardos (código `8`)
- `n_brancos`: trabalhadores brancos (código `2`)
- `n_raca_decl`: soma de negros + brancos (exclui não declarados e outras categorias)
- `n_chefia`: vínculos com CBO iniciado em `'1'` (Grande Grupo 1, no qual temos ocupações de Dirigentes)
- `n_mulheres_chefia`, `n_negros_chefia`, `n_chefia_raca_decl`: chefia por subgrupo
- `soma_remun_f`, `soma_remun_m`: massa salarial por gênero
- `soma_remun_negros`, `soma_remun_brancos`: massa salarial por raça
- `n_pcd`: trabalhadores com deficiência (`Ind Portador Defic = '1'`)
- `n_formal_ampliado`: vínculos com tipo contratual `10` (CLT por prazo indeterminado) ou `30` (servidor público estatutário) — restrito aos vínculos de maior estabilidade e qualidade do emprego

> **Derivação da divisão CNAE**: `SUBSTR(REGEXP_REPLACE("CNAE 2.0 Classe - Código", '[^0-9]', '', 'g'), 1, 2)` — remove todos os caracteres não numéricos e extrai os 2 primeiros dígitos. Funciona tanto para códigos de classe (4 dígitos, anos 2023/2024) quanto de subclasse (5 dígitos, 2025) e é imune ao caractere invisível do parquet de 2025.

> **Derivação da UF**: `SUBSTR("Município - Código", 1, 2)` — os dois primeiros dígitos do código IBGE do município correspondem ao código da UF.

> **Separação em dois passos**: a pré-ag. 1 é dividida em dois passos (`rais_atrib` → `rais_emp`) para contornar um erro interno do DuckDB que ocorre quando `TRY_CAST` sobre parquet é combinado com JOIN na mesma query.

### 3.2 Pré-agregação 1b — `rais_emp`: porte e setor SEBRAE

Lê `rais_atrib` (já em memória) e adiciona duas colunas classificatórias usando o número de vínculos do próprio estabelecimento:

**Setor SEBRAE** (baseado na divisão CNAE):

| Divisão CNAE | Setor |
|---|---|
| 05 a 43 | Indústria |
| Demais | Comércio e Serviços |

**Porte SEBRAE** (número de vínculos por setor):

| | Micro | Pequena | Média | Grande |
|---|---|---|---|---|
| Indústria | ≤ 19 | ≤ 99 | ≤ 499 | > 499 |
| Comércio/Serviços | ≤ 9 | ≤ 49 | ≤ 99 | > 99 |

> **Nota**: o porte é calculado sobre os vínculos do **estabelecimento individual**, não da empresa inteira. Uma mesma empresa pode, portanto, ter estabelecimentos classificados em portes distintos.

### 3.3 Pré-agregação 2 — `fornecedores`: match BDNCP por CNPJ 14 dígitos

Lê o BDNCP (view filtrada por `OutMGI = 0`) e agrega por `(cnpj_estab, ano)`:

- `n_contratos`: processos distintos (`COUNT(DISTINCT i_id_compra)`)
- `n_itens`: itens distintos (`COUNT(DISTINCT i_id_compra_item)`)
- `valor_contratado`: soma dos valores dos itens (`SUM(r_valor_total_homologado)`)

**Filtros aplicados:**
- `r_valor_total_homologado > 0`
- `r_data_resultado IS NOT NULL`
- CNPJ com exatamente 14 dígitos numéricos (`REGEXP_MATCHES`)

> **Critério de fornecedora**: apenas o estabelecimento cujo CNPJ exato (14 dígitos) consta no BDNCP é marcado como fornecedor. Contratos firmados por outras filiais da mesma empresa não se transferem para este estabelecimento.

### 3.4 Pré-agregação 3 — `rais_emp_marc`: universo unificado com flag de fornecedora

LEFT JOIN de `rais_emp` (todos os estabelecimentos RAIS) com `fornecedores` (BDNCP) pela chave `(cnpj_estab, ano)`:

- `fornecedora = 1`: estabelecimento encontrado no BDNCP naquele ano
- `fornecedora = 0`: estabelecimento presente na RAIS mas sem registro no BDNCP
- `valor_contratado`: copiado do BDNCP para fornecedoras; zero para não-fornecedoras
- `n_contratos`, `n_itens`: idem

Esta tabela é a base de todos os cálculos de indicadores.

---

## 4. O match BDNCP × RAIS e suas implicações

### 4.1 Taxa de cobertura

O relatório de cobertura gerado pelo script mede, para os fornecedores do BDNCP com CNPJ válido de 14 dígitos:
- `pct_cnpj_match`: percentual de CNPJs com ao menos um vínculo RAIS no mesmo ano
- `pct_valor_match`: percentual do valor total contratado representado pelos CNPJs com match

Em geral, `pct_valor_match > pct_cnpj_match`: os fornecedores sem match são possivelmente MEIs, microempresas sem empregados e/ou prestadores de serviço com vínculos registrados em outro CNPJ (terceirização, subcontratação).

### 4.2 Motivos de não-match

Um fornecedor com CNPJ válido pode não aparecer na RAIS por diversas razões:

1. **MEI ou empresa sem empregados**: o titular é o único "trabalhador", mas o MEI não é um vínculo CLT e não consta na RAIS.
2. **Trabalhadores terceirizados**: os vínculos estão registrados no CNPJ da empresa terceirizada, não no da contratante.
3. **Nenhum vínculo ativo em 31/12**: empresa com atividade ao longo do ano, mas sem contrato vigente na data de referência da RAIS.
4. **Filtro de remuneração**: todos os vínculos do estabelecimento estão fora da faixa 0,3–150 SM.
5. **Empresa encerrada ou inativa**: constou no BDNCP mas não entregou RAIS naquele ano.

### 4.3 Implicação para os indicadores

Os fornecedores sem match **não entram no numerador nem no denominador** dos indicadores — eles simplesmente desaparecem do universo de cálculo. Isso implica que os indicadores descrevem o perfil das **fornecedoras que têm emprego formal registrado na RAIS**. A interpretação dos índices deve considerar esse viés de seleção.

---

## 5. Decisões metodológicas

### 5.1 Célula de comparação (estrato)

Todos os indicadores do tipo Quociente Locacional (QL) comparam fornecedoras com o mercado de referência **dentro da mesma célula `(ano × divisão CNAE)`**. Isso controla o mix setorial: uma alta participação feminina em fornecedoras de saúde não é comparada com o restante da indústria automobilística, e sim com o restante dos estabelecimentos do mesmo setor de saúde.

Para que uma célula entre no cálculo, ela precisa ter **ao menos 1 estabelecimento fornecedor e ao menos 1 estabelecimento não-fornecedor** (`estrato_filtro`). Células sem contrafactual são excluídas para evitar divisões por zero e comparações sem sentido.

### 5.2 Classificação racial

O denominador dos indicadores raciais é `n_raca_decl` (negros + brancos), não `n_vinculos`. Isso exclui trabalhadores que não declararam raça (código `9` = não identificado, código `-1` = ignorado), evitando que a proporção de negros seja artificialmente diluída em estabelecimentos com muitos não-declarantes. 

Além disso, cumpre destacar que a variável de cor ou raça da Relação Anual de Informações Sociais (RAIS) apresenta limitações relevantes para análises sobre desigualdade racial no mercado de trabalho, especialmente até 2023. Por ser uma declaração do empregador (por heteroatribuição) — e não do próprio trabalhador —, o campo estava sujeito a heteroatribuição e elevadas taxas de não preenchimento, com a categoria "não informado" respondendo por parcela expressiva dos registros. Esse problema é particularmente grave no setor público, onde a fragmentação institucional e a menor capacidade administrativa de municípios e outros órgãos resultavam em cobertura ainda mais precária da variável. 

Estimativas do Ipea (SILVA, 2021; SILVEIRA, 2022) apontam que, em anos recentes, os dados de cor ou raça estavam ausentes para a grande maioria dos servidores públicos registrados na RAIS, tornando essa base inadequada para inferências sobre o perfil racial do funcionalismo sem tratamentos adicionais, como imputação estatística. Somente a partir de janeiro de 2024, com a regulamentação da Lei 14.553/2023 e sua implementação via eSocial, a autodeclaração pelo próprio trabalhador passou a ser obrigatória, vedando inclusive o campo "não informado" — medida que tende a melhorar substancialmente a qualidade futura dos dados, mas que não retroage sobre o estoque histórico de vínculos.

### 5.3 Cargos de chefia

Classificados pelo **Grande Grupo 1 do CBO 2002** (primeiro dígito do código CBO = `'1'`), que engloba membros das forças armadas, dirigentes gerais, diretores e gerentes. É uma proxy imperfeita mas disponível diretamente nos registros da RAIS.

Para identificar trabalhadores em posições de chefia e direção na RAIS, a utilização do Grande Grupo 1 da Classificação Brasileira de Ocupações (CBO2002) — que reúne membros de diretorias e conselhos, dirigentes da administração pública, gerentes e chefias intermediárias — mostra-se metodologicamente mais adequada do que o recurso, por exemplo, ao tipo de vínculo "diretor". Isso porque o campo de tipo de vínculo é preenchido pelo empregador com base na natureza contratual do trabalhador, e não necessariamente em suas atribuições funcionais reais, o que resulta em subcobertura e inconsistências, especialmente no setor público, onde os arranjos de designação para funções de confiança raramente se refletem no tipo de vínculo registrado. 

O Grande Grupo 1 da CBO2002, por sua vez, captura a função efetivamente exercida, permitindo identificar tanto diretores formais quanto ocupantes de cargos de gerência e coordenação nos setores público e privado de forma mais homogênea e comparável. Essa abordagem é particularmente relevante para análises de sub-representação de mulheres e negros em posições de liderança, uma vez que amplia o universo de cargos considerados e reduz o risco de invisibilizar grupos que alcançam posições de chefia intermediária sem necessariamente figurar como "diretores" nos registros administrativos.

Para os indicadores raciais de chefia (S9), o denominador é `n_chefia_raca_decl` (gestores que declararam raça), não `n_chefia`, pelo mesmo motivo da decisão 5.2.

### 5.4 Emprego formal ampliado

`n_formal_ampliado` inclui apenas os tipos de vínculo `10` (CLT por prazo indeterminado) e `30` (servidor público estatutário) — os vínculos de **maior estabilidade e qualidade do emprego**, em linha com a definição do decreto para o indicador de formalização ampliada (linha 18). Tipos menos estáveis (prazo determinado, temporários, intermitentes) são deliberadamente excluídos. O limiar mínimo de remuneração exigido pelo decreto já é atendido pelo filtro geral de inclusão (≥ 0,3 SM, decisão 5.1).

### 5.5 Definição de "empresa inclusiva" (S13)

Um estabelecimento é classificado como **inclusivo** se estiver **acima ou igual à mediana setorial** em ao menos uma das três dimensões:
- proporção de mulheres (`n_mulheres / n_vinculos`)
- proporção de negros (`n_negros / n_raca_decl`)
- proporção de PCD (`n_pcd / n_vinculos`)

O critério é **OR** (basta se destacar em uma dimensão), não AND. As medianas são calculadas por célula `(ano × cnae_div)` sobre todos os estabelecimentos (fornecedores + não-fornecedores juntos), servindo como parâmetro setorial.

Para a dimensão PCD: um estabelecimento só pode ser classificado como inclusivo via PCD se tiver `n_pcd > 0`. Sem essa restrição, a mediana de proporção de PCD é zero na maioria dos setores (porque a maioria dos estabelecimentos não tem nenhum PCD), e a condição `0 >= 0` classificaria 100% dos estabelecimentos como inclusivos nessa dimensão.

### 5.6 Definição de "campeã" (S14)

Campeãs são as fornecedoras no **top 10%** (ou top 20%, calculado separadamente) por `valor_contratado` dentro de cada ano. O valor utilizado é a soma dos itens BDNCP acumulada na pré-ag. 2 — não o valor do contrato deduplcado.

O grupo de comparação do S14 é o **mercado de referência puro** (estabelecimentos não-fornecedores, `fornecedora = 0`). Fornecedoras fora do top tier são excluídas de ambos os grupos, evitando que o denominador misture dois perfis distintos (outras fornecedoras e o mercado geral).

### 5.7 Definição de "principais microempresas fornecedoras" (S3)

O decreto (linha 4) restringe o S3 aos **principais fornecedores do Estado, dentre as microempresas** — por exemplo, as de maior valor contratado. Para aderir a essa definição, o S3 não usa todas as microempresas fornecedoras: seleciona apenas as **principais**, definidas como o top 10% (ou top 20%, calculado separadamente) por `valor_contratado` dentro de cada ano, entre os microestabelecimentos fornecedores. A seleção usa `NTILE`, do mesmo modo que o S14.

O grupo de comparação é o **mercado de referência puro** (microestabelecimentos não-fornecedores, `fornecedora = 0`). Microempresas fornecedoras fora do top tier são excluídas de ambos os grupos. O `valor_contratado` que ordena o ranking é a soma de `r_valor_total_homologado` por estabelecimento/ano (definida na pré-ag. 2).

### 5.8 Segmentação por porte para S16 e S17

S16 e S17 medem o QL de igualdade salarial de gênero em dois segmentos de porte distintos, cada um com **fornecedoras** e **mercado de referência** definidos de forma coerente:

| Indicador | Segmento | Fornecedoras (BDNCP) | Mercado de referência (RAIS não-fornecedoras) |
|-----------|----------|----------------------|-----------------------------------------------|
| **S16** | Pequeno porte (ME/EPP) | CNPJ no BDNCP com `r_porte_fornecedor_id IN ('1','2')` | porte SEBRAE ∈ {`Micro`, `Pequena`} |
| **S17** | "Demais" (médias/grandes) | CNPJ no BDNCP com `r_porte_fornecedor_nome = 'Demais'` | porte SEBRAE ∈ {`Media`, `Grande`} |

O porte das **fornecedoras** vem do enquadramento declarado no **PNCP** (`r_porte_fornecedor_*`), enquanto o porte do **mercado de referência** vem da classificação **SEBRAE** por número de vínculos calculada na pré-ag. 1b (decisão 3.2). São duas taxonomias distintas — a do PNCP é uma autodeclaração de enquadramento legal (ME/EPP/Demais); a do SEBRAE é derivada do tamanho do estabelecimento na RAIS. A correspondência ME/EPP ↔ Micro/Pequena e Demais ↔ Média/Grande é uma aproximação de porte, não uma identidade exata. Os CNPJs de fornecedores por segmento são materializados em `cnpjs_pequenas` e `cnpjs_demais` (apenas CNPJ de 14 dígitos, `r_valor_total_homologado > 0`). Como nos demais QLs, aplica-se a estratificação por `cnae_div` (só entram células com fornecedora e contrafactual).

---

## 6. Indicadores

Todos os QLs seguem a mesma estrutura geral:

```
QL = (atributo nas fornecedoras) / (atributo no mercado de referência)
```

- **QL > 1**: fornecedoras se destacam positivamente em relação ao mercado
- **QL = 1**: desempenho idêntico ao mercado
- **QL < 1**: fornecedoras ficam abaixo do mercado

O cálculo é sempre feito **agregando primeiro por grupo** (soma de numeradores e denominadores antes de dividir), não como média de proporções individuais. Isso evita que estabelecimentos menores (com mais variância) distorçam o resultado.

---

### S3 — QL Igualdade Salarial de Gênero (Microempresas)

**Universo**: apenas microestabelecimentos (`porte = 'Micro'`)

**Grupo numerador**: as **principais** microempresas fornecedoras — top 10% (ou top 20%) por `valor_contratado` no ano (ver decisão 5.7).
**Grupo denominador**: microestabelecimentos não-fornecedores (mercado de referência).

**Fórmula**:

```
ratio_F/M = salário médio feminino / salário médio masculino
         = (Σ soma_remun_f / Σ n_mulheres) / (Σ soma_remun_m / Σ n_homens)

QL_S3 = ratio_F/M (principais micro fornecedoras) / ratio_F/M (micro do mercado de referência)
```

Calculado para dois cortes:
- `s3_ql_salarial_genero_micro_10pct`: principais = top 10% das micro fornecedoras
- `s3_ql_salarial_genero_micro_20pct`: principais = top 20% das micro fornecedoras

**Filtro de células válidas**: só entram as células `(ano × cnae_div)` com ao menos 1 principal e ao menos 1 micro não-fornecedora.

**Interpretação**: QL > 1 indica que o gap salarial de gênero é **menor** nas principais microempresas fornecedoras do que nas microempresas do mercado de referência. A restrição a microempresas isola o efeito em um segmento onde a informalidade salarial é mais frequente e onde políticas de compras públicas podem ter maior impacto marginal.

---

### S4 — QL Participação Feminina

**Universo**: todos os estabelecimentos

**Fórmula**:

```
pct_mulheres = n_mulheres / n_vinculos

QL_S4 = pct_mulheres (fornecedoras) / pct_mulheres (mercado de referência)
```

**Interpretação**: QL > 1 indica que as fornecedoras empregam proporcionalmente mais mulheres do que o mercado de referência no mesmo setor.

---

### S6 — QL Mulheres em Direção

**Universo**: estabelecimentos com ao menos um cargo de chefia (`n_chefia > 0`)

**Fórmula**:

```
pct_mulheres_chefia = n_mulheres_chefia / n_chefia

QL_S6 = pct_mulheres_chefia (fornecedoras) / pct_mulheres_chefia (mercado de referência)
```

**Interpretação**: QL > 1 indica maior representação feminina em posições de liderança nas fornecedoras. O filtro `n_chefia > 0` evita que estabelecimentos sem nenhum cargo de gestão entrem no denominador (o que tornaria a proporção indefinida).

---

### S7 — QL Inclusão Racial

**Universo**: todos os estabelecimentos

**Fórmula**:

```
pct_negros = n_negros / n_raca_decl

QL_S7 = pct_negros (fornecedoras) / pct_negros (mercado de referência)
```

**Interpretação**: QL > 1 indica maior proporção de trabalhadores negros nas fornecedoras, em relação ao mercado de referência do mesmo setor. O denominador `n_raca_decl` exclui não-declarantes para não penalizar estabelecimentos com alta taxa de não-declaração.

---

### S8 — QL Igualdade Salarial Racial

**Universo**: todos os estabelecimentos

**Fórmula**:

```
ratio_N/B = salário médio negros / salário médio brancos
          = (soma_remun_negros / n_negros) / (soma_remun_brancos / n_brancos)

QL_S8 = ratio_N/B (fornecedoras) / ratio_N/B (mercado de referência)
```

**Interpretação**: QL > 1 indica que a desigualdade salarial racial é **menor** (razão mais próxima de 1) nas fornecedoras do que no mercado de referência do mesmo setor.

---

### S9 — QL Negros em Posições de Chefia

**Universo**: estabelecimentos com ao menos um gestor que declarou raça (`n_chefia_raca_decl > 0`)

**Fórmula**:

```
pct_negros_chefia = n_negros_chefia / n_chefia_raca_decl

QL_S9 = pct_negros_chefia (fornecedoras) / pct_negros_chefia (mercado de referência)
```

**Interpretação**: QL > 1 indica maior representação de negros em cargos de liderança nas fornecedoras. O denominador é restrito a gestores que declararam raça, pelo mesmo motivo do S7.

---

### S13 — Índice de Focalização em Empresas Inclusivas

Este indicador mede se as compras públicas estão **concentradas nas empresas socialmente mais inclusivas** do mercado.

**Passo 1 — Classificar estabelecimentos como inclusivos:**

Para cada estabelecimento, calcula:
- `pct_mulheres_emp = n_mulheres / n_vinculos`
- `pct_negros_emp = n_negros / n_raca_decl`
- `pct_pcd_emp = n_pcd / n_vinculos`

Calcula a mediana de cada proporção por célula `(ano × cnae_div)` sobre todos os estabelecimentos.

Um estabelecimento é **inclusivo** se:
```
pct_mulheres_emp >= mediana setorial de mulheres
OR pct_negros_emp >= mediana setorial de negros
OR (n_pcd > 0 AND pct_pcd_emp >= mediana setorial de PCD)
```

**Passo 2 — Calcular o índice:**

```
pct_compras_inclusivas = valor comprado de fornecedoras inclusivas
                        / valor total comprado de fornecedoras

pct_mercado_inclusivas = vínculos em estabelecimentos inclusivos
                        / vínculos totais em todos os estabelecimentos

S13 = pct_compras_inclusivas / pct_mercado_inclusivas
```

**Interpretação**: S13 é um QL. S13 > 1 significa que empresas inclusivas recebem uma fatia das compras públicas maior do que sua representação no mercado de trabalho — a política de compras está bem focalizada nas empresas com melhores práticas. S13 < 1 indica subfocalização.

---

### S14 — QL Emprego Formal nas Campeãs

Este indicador mede se os **maiores fornecedores** (as "campeãs") têm taxas de emprego formal mais elevadas do que o mercado de referência geral.

**Definição de campeã**: estabelecimentos fornecedores no top 10% (ou 20%) por `valor_contratado` dentro de cada ano, usando `NTILE(10)` (ou `NTILE(5)`) ordenado de forma decrescente.

**Universo de comparação**: o grupo de controle é composto exclusivamente por **estabelecimentos não-fornecedores** (`fornecedora = 0`). Fornecedoras menores (fornecedora = 1, mas fora do top tier) são excluídas de ambos os grupos, evitando misturar dois perfis distintos no denominador.

**Filtro de células válidas**: só entram no cálculo as células `(ano × cnae_div)` com ao menos 1 campeã e ao menos 1 não-fornecedora.

**Fórmula**:

```
taxa_formal = n_formal_ampliado / n_vinculos

QL_S14 = taxa_formal (campeãs) / taxa_formal (mercado de referência)
```

onde `n_formal_ampliado` conta apenas os vínculos de maior estabilidade — CLT por prazo indeterminado (tipo `10`) e estatutários (tipo `30`), conforme decisão 5.4.

Calculado para dois limiares:
- `s14_ql_formal_10pct`: campeãs = top 10% das fornecedoras por valor
- `s14_ql_formal_20pct`: campeãs = top 20% das fornecedoras por valor

**Perfil descritivo das campeãs** (`s14_perfil_campeas`): reporta, para o top 10%:
- Número de estabelecimentos campeãs por ano
- Concentração de valor (`pct_valor_campeas`): quanto % do valor total contratado vai para o top 10%
- Tamanho médio em vínculos das campeãs vs. demais fornecedoras

**Interpretação**: QL > 1 indica que os maiores fornecedores do governo têm mercado de trabalho mais formalizado que a média do mercado. O perfil descritivo contextualiza o resultado — um QL alto tem mais relevância quando as campeãs concentram uma fração expressiva das compras.

---

### S16 — QL Igualdade Salarial de Gênero (Pequenas Empresas — ME/EPP)

**Universo**: segmento de pequeno porte. **Fornecedoras** = estabelecimentos cujo CNPJ consta no BDNCP com `r_porte_fornecedor_id IN ('1','2')` (ME ou EPP); **mercado de referência** = estabelecimentos não-fornecedores com porte SEBRAE ∈ {`Micro`, `Pequena`} (ver decisão 5.8).

**Fórmula**:

```
ratio_F/M = salário médio feminino / salário médio masculino
         = (Σ soma_remun_f / Σ n_mulheres) / (Σ soma_remun_m / Σ n_homens)

QL_S16 = ratio_F/M (fornecedoras ME/EPP) / ratio_F/M (mercado de referência do segmento)
```

**Filtro de células válidas**: só entram as células `(ano × cnae_div)` com ao menos 1 fornecedora do segmento e ao menos 1 não-fornecedora do segmento.

**Interpretação**: QL > 1 indica que o gap salarial de gênero é **menor** nas fornecedoras de pequeno porte do que nas pequenas empresas do mercado de referência. Complementa o S3, que isola as **principais** microempresas fornecedoras; o S16 cobre todo o segmento ME/EPP, sem recorte de top tier.

---

### S17 — QL Igualdade Salarial de Gênero (Demais Empresas)

**Universo**: segmento "Demais" (médias/grandes). **Fornecedoras** = estabelecimentos cujo CNPJ consta no BDNCP com `r_porte_fornecedor_nome = 'Demais'`; **mercado de referência** = estabelecimentos não-fornecedores com porte SEBRAE ∈ {`Media`, `Grande`} (ver decisão 5.8).

**Fórmula**: idêntica à de S16, aplicada ao segmento "Demais":

```
QL_S17 = ratio_F/M (fornecedoras 'Demais') / ratio_F/M (mercado de referência médias/grandes)
```

**Filtro de células válidas**: células `(ano × cnae_div)` com ao menos 1 fornecedora "Demais" e ao menos 1 não-fornecedora do segmento.

**Interpretação**: QL > 1 indica menor gap salarial de gênero nas grandes fornecedoras do governo do que nas médias/grandes do mercado de referência. Lido em conjunto, o par **S16/S17** mostra em qual segmento de porte a política de compras está associada a fornecedoras com maior equidade salarial de gênero.

---

*Referências:

SILVA, Tatiana Dias; LOPEZ, Felix Garcia. Perfil racial do serviço civil ativo do Executivo Federal (1999-2020). Nota Técnica Diest n. 49. Brasília: Ipea, 2021.

SILVEIRA, Leonardo. Imputação da informação de raça/cor na RAIS para o setor público brasileiro. Nota Técnica Diest n. 59. Brasília: Ipea, 2022. 
