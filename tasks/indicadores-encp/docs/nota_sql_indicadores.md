# Nota SQL — Fórmulas de Cálculo dos Indicadores BDNCP

Levantamento de todos os scripts `tasks/indicadores-encp/src/08_*` do pipeline de indicadores. Para cada
indicador: uma **fórmula geral** (resumo da lógica, sem detalhes de construção de
tabelas auxiliares/consultas de diagnóstico) e a **fórmula SQL completa** (a query
que efetivamente produz o valor do indicador).

**Convenções comuns a todos os scripts:** `bdncp` = view do parquet
`bdncp_executivo_federal.parquet` com filtro `OutMGI = 0` (qualidade/deduplicação)
já aplicado; `{anos_sql}` = 2023, 2024, 2025 (interpolado via `glue()`). Os
indicadores de **participação** são calculados como `SUM(condição) / SUM(total) * 100`
(**percentual**). Não recebem `* 100`, por não serem percentuais: os **HHI** (E5, A9),
os **Quocientes Locacionais** (E1, E2 e os QLs sociais S3–S9, S13, S14, S16, S17),
o **índice de intensidade tecnológica** (E13, escala 1–4) e o **tempo em dias** (G1).

---

## Errata

Retificações de consultas já divulgadas. Cada entrada registra o que mudou, por
quê e o efeito numérico, para permitir a reconciliação com resultados anteriores.

### E-01 — G6 passa ao grain de item

**Consulta afetada:** G6 — Índice de Sucesso das Licitações, em
`08_indicadores_aprovados.R`.

**O que havia.** O índice era calculado no grain de **contratação**: uma CTE
agrupava por `i_id_compra` e marcava o processo como bem-sucedido se ao menos um
de seus itens estivesse adjudicado (`MAX(CASE WHEN i_situacao_compra_item = 2 …)`).
O denominador contava todas as contratações do ano, inclusive aquelas cujos itens
estavam todos "Em andamento".

**O que motivou a retificação.**

1. **Incompatibilidade com G3 e G4.** Esses dois sempre estiveram no grain de
   item. Com G6 em contratação, os três indicadores da mesma família mediam
   unidades diferentes — somá-los ou compará-los era inválido.
2. **A regra "ao menos um" superestimava o sucesso.** Uma contratação que
   adjudicou 1 item e deixou 9 desertos contava como sucesso pleno. Medida a
   diferença, a regra elevava o índice em cerca de 10 pontos percentuais frente
   ao grain de item. Contratações mistas são a norma: em 2024, 9.306 processos
   tinham item adjudicado convivendo com item deserto e 8.374 com item
   fracassado; apenas ~58% das contratações têm item único.
3. **Denominador contaminado.** Contratações inteiramente "Em andamento"
   entravam no denominador sem poder entrar no numerador, deprimindo o índice de
   forma variável conforme a maturidade do ano.

**O que passou a valer.** Numerador e denominador no grain de item, com o mesmo
denominador de G3 e G4 — itens com status final (2, 3, 4, 5). Ver a consulta
retificada na seção do G6.

**Efeito numérico.**

| Ano | Antes | Depois | Diferença |
|---|---:|---:|---:|
| 2023 | 84,99 | 78,29 | −6,70 pp |
| 2024 | 88,19 | 81,51 | −6,68 pp |
| 2025 | 88,60 | 83,51 | −5,09 pp |

**Ganho colateral.** Passa a valer exatamente `G6 + G3 + G4 + anulados = 100`,
propriedade que serve de teste de consistência automático e que o desenho
anterior não permitia.

**Nota de maturidade.** Os itens "Em andamento" eram 2,17% do total em 2023 e
2,09% em 2024, mas **11,21% em 2025** — cinco vezes mais. Excluí-los do
denominador é o que impede que a série sugira uma melhora de desempenho que na
verdade seria apenas imaturidade do dado. Ainda assim, os valores de 2025 devem
ser lidos como **provisórios**: os processos em aberto continuarão a se resolver.

---

## `08_indicadores_aprovados.R`

### E3 — Participação do Norte e Nordeste no Valor Homologado

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN f_ufSigla IN (<17 UFs do Norte + Nordeste>)
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e3_norte_nordeste
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN f_ufSigla IN ('AC','AM','AP','PA','RO','RR','TO',
                               'AL','BA','CE','MA','PB','PE','PI','RN','SE')
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e3_norte_nordeste
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E4 — Grau de Concentração do Sudeste

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN f_ufSigla IN ('ES','MG','RJ','SP')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e4_sudeste
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN f_ufSigla IN ('ES','MG','RJ','SP')
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e4_sudeste
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E5 — Índice de Concentração Regional (HHI por UF do fornecedor)

**Fórmula geral:**

```sql
WITH por_uf AS (
  SELECT COALESCE(f_ufSigla, 'SEM_UF') AS uf_cat,
         SUM(r_valor_total_homologado) AS val_uf
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY uf_cat
)
SELECT SUM(POWER(val_uf / SUM(val_uf) OVER (), 2)) AS e5_hhi_regional
FROM por_uf
-- "SEM_UF" (f_ufSigla nulo) entra como 28ª categoria; denominador = valor
-- total homologado geral (fórmula literal da ficha aprovada)
```

**Fórmula SQL completa:**

```sql
WITH por_uf AS (
  SELECT YEAR(r_data_resultado) AS ano,
    COALESCE(f_ufSigla, 'SEM_UF') AS uf_cat,
    SUM(r_valor_total_homologado) AS val_uf
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY ano, uf_cat
),
total_ano AS (
  SELECT ano, SUM(val_uf) AS total FROM por_uf GROUP BY ano
)
SELECT p.ano,
  SUM(POWER(p.val_uf / t.total, 2)) AS e5_hhi_regional
FROM por_uf p
JOIN total_ano t ON p.ano = t.ano
GROUP BY p.ano ORDER BY p.ano

-- "SEM_UF" contribui isoladamente com (valor_sem_uf/total)² ao HHI: 0,0057
-- (2023) / 0,0122 (2024) / 0,0044 (2025) — coluna contribuicao_sem_uf na
-- versão "com colunas" (e5_hhi_regional_2)
```

---

### E6 — Participação das MEIs no Valor Homologado

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_natureza_juridica_id = '2135'
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e6_mei
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_natureza_juridica_id = '2135'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e6_mei
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E7 — Participação das MEs no Valor Homologado

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_porte_fornecedor_id = '1'
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e7_me
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_porte_fornecedor_id = '1'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e7_me
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E8 — Participação das EPPs no Valor Homologado

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_porte_fornecedor_id = '2'
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e8_epp
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_porte_fornecedor_id = '2'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e8_epp
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E9 — Participação de MPEs em Contratações Não-Exclusivas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_porte_fornecedor_id IN ('1','2')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e9_mpe_nao_exclusivas
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
  AND i_tipo_beneficio_nome IN ('Sem benefício', 'Não se aplica')
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_porte_fornecedor_id IN ('1','2')
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e9_mpe_nao_exclusivas
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
  AND i_tipo_beneficio_nome IN ('Sem benefício', 'Não se aplica')
GROUP BY ano ORDER BY ano
```

---

### E11 — Participação das Compras com Margem de Preferência no Valor Homologado

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_aplicacao_margem_preferencia = TRUE
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e11_margem_preferencia
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_aplicacao_margem_preferencia = true
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e11_margem_preferencia
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### S1 — Participação de OSCs nas Compras Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_natureza_juridica_id IN ('3999','3069','3220','3301')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS s1_oscs
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_natureza_juridica_id IN ('3999','3069','3220','3301')
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS s1_oscs
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### S2 — Participação de Cooperativas nas Compras Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_natureza_juridica_id = '2143'
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS s2_cooperativas
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_natureza_juridica_id = '2143'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS s2_cooperativas
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### G1 — Tempo Médio de Conclusão das Contratações

**Fórmula geral:**

```sql
WITH por_contratacao AS (
  SELECT i_id_compra,
         DATEDIFF('day', c_data_publicacao_pncp, MAX(r_data_resultado)) AS dias
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY i_id_compra, c_data_publicacao_pncp
)
SELECT AVG(dias) AS g1_tempo_medio_dias
FROM por_contratacao
WHERE dias > 0
```

**Fórmula SQL completa:**

```sql
WITH por_contratacao AS (
  SELECT
    YEAR(MAX(r_data_resultado)) AS ano,
    i_id_compra,
    DATEDIFF('day',
             CAST(c_data_publicacao_pncp AS DATE),
             CAST(MAX(r_data_resultado)  AS DATE)) AS dias
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_data_resultado       IS NOT NULL
    AND c_data_publicacao_pncp IS NOT NULL
    AND r_valor_total_homologado > 0
  GROUP BY i_id_compra, c_data_publicacao_pncp
)
SELECT
  ano,
  ROUND(AVG(dias), 1) AS g1_tempo_medio_dias
FROM por_contratacao
WHERE dias > 0
GROUP BY ano ORDER BY ano
```

---

### G3 — Taxa de Licitações Desertas

**Fórmula geral:**

```sql
SELECT
  100.0 * SUM(CASE WHEN i_situacao_compra_item = 4 THEN 1 ELSE 0 END)
  / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END) AS g3_taxa_desertas
FROM bdncp_ef_g3g4g6
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
-- fonte: view bdncp_ef_g3g4g6 (= bdncp sem os critérios iv/v do OutMGI, p/ manter
-- desertos/fracassados); grain de item por status, sem filtro de valor homologado
```

**Fórmula SQL completa:**

```sql
-- View bdncp_ef_g3g4g6 (critérios de qualidade do OutMGI exceto iv e v):
CREATE OR REPLACE VIEW bdncp_ef_g3g4g6 AS
SELECT * FROM read_parquet(...)
WHERE c_contratacao_excluida IS NOT DISTINCT FROM FALSE
  AND c_situacao_compra_nome  = 'Divulgada no PNCP'
  AND (c_valor_total_homologado IS NULL OR c_valor_total_homologado <= 8000000000)
  AND (ObsMGI IS NULL OR ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%')
  AND (c_obs_versao_cont IS NULL OR c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]');

-- Cálculo:
SELECT
  YEAR(c_data_publicacao_pncp) AS ano,
  100.0 * SUM(CASE WHEN i_situacao_compra_item = 4 THEN 1 ELSE 0 END)
  / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
    AS g3_taxa_desertas
FROM bdncp_ef_g3g4g6
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
  AND c_data_publicacao_pncp IS NOT NULL
GROUP BY ano ORDER BY ano
```

---

### G4 — Taxa de Licitações Fracassadas

**Fórmula geral:**

```sql
SELECT
  100.0 * SUM(CASE WHEN i_situacao_compra_item = 5 THEN 1 ELSE 0 END)
  / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END) AS g4_taxa_fracassadas
FROM bdncp_ef_g3g4g6
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
-- fonte: view bdncp_ef_g3g4g6 (mesma de G3)
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(c_data_publicacao_pncp) AS ano,
  100.0 * SUM(CASE WHEN i_situacao_compra_item = 5 THEN 1 ELSE 0 END)
  / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
    AS g4_taxa_fracassadas
FROM bdncp_ef_g3g4g6
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
  AND c_data_publicacao_pncp IS NOT NULL
GROUP BY ano ORDER BY ano
```

---

### G5 — Índice de Adoção da Margem de Preferência em Editais

**Fórmula geral:**

```sql
WITH por_compra AS (
  SELECT i_id_compra,
         MAX(CASE WHEN i_margem_preferencia_normal = TRUE
                    OR i_margem_preferencia_adicional = TRUE
                  THEN 1 ELSE 0 END) AS tem_margem
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY i_id_compra
)
SELECT 100.0 * SUM(tem_margem) / COUNT(*) AS g5_adocao_margem_preferencia
FROM por_compra
```

**Fórmula SQL completa:**

```sql
WITH por_compra AS (
  SELECT
    YEAR(MAX(r_data_resultado)) AS ano,
    i_id_compra,
    MAX(CASE WHEN i_margem_preferencia_normal    = TRUE
               OR i_margem_preferencia_adicional = TRUE
             THEN 1 ELSE 0 END) AS tem_margem
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY i_id_compra
)
SELECT
  ano,
  100.0 * SUM(tem_margem) / COUNT(*) AS g5_adocao_margem_preferencia
FROM por_compra
GROUP BY ano ORDER BY ano
```

---

### G6 — Índice de Sucesso das Licitações *(retificado — ver Errata E-01)*

> **⚠️ Errata E-01.** Esta consulta foi retificada: o cálculo passou do grain de
> contratação para o **grain de item**, e o denominador deixou de incluir os itens
> "Em andamento". A versão anterior está reproduzida ao final desta seção, para
> quem precise reconciliar números já divulgados.

**Fórmula geral:**

```sql
SELECT 100.0 * SUM(CASE WHEN i_situacao_compra_item = 2 THEN 1 ELSE 0 END)
             / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)
         AS g6_indice_sucesso
FROM bdncp_ef_g3g4g6
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
-- mesma estrutura de G3 e G4: numerador = itens no status alvo,
-- denominador = itens com status final (2, 3, 4, 5)
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(c_data_publicacao_pncp) AS ano,
  100.0 * SUM(CASE WHEN i_situacao_compra_item = 2 THEN 1 ELSE 0 END)
        / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
    AS g6_indice_sucesso
FROM bdncp_ef_g3g4g6
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
  AND c_data_publicacao_pncp IS NOT NULL
GROUP BY ano ORDER BY ano
```

**Propriedade de consistência.** No grain de item os quatro status finais são
mutuamente exclusivos e exaustivos, de modo que passa a valer exatamente:

```
G6 + G3 + G4 + taxa de anulados = 100
```

Verificado: 78,29 + 12,32 + 7,62 + 1,77 = 100,00 (2023); 81,51 + 7,46 + 8,68 +
2,35 = 100,00 (2024); 83,51 + 4,84 + 9,56 + 2,09 = 100,00 (2025). A igualdade
serve de teste automático — se a soma divergir de 100, há erro de filtro ou dupla
contagem.

<details>
<summary><b>Versão anterior (grain de contratação) — apenas para reconciliação</b></summary>

```sql
WITH por_compra AS (
  SELECT
    YEAR(c_data_publicacao_pncp)          AS ano,
    i_id_compra,
    MAX(CASE WHEN i_situacao_compra_item = 2
             THEN 1 ELSE 0 END)           AS tem_adjudicado
  FROM bdncp_ef_g3g4g6
  WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
    AND c_data_publicacao_pncp IS NOT NULL
  GROUP BY ano, i_id_compra
)
SELECT
  ano,
  100.0 * SUM(tem_adjudicado) / COUNT(*) AS g6_indice_sucesso
FROM por_compra
GROUP BY ano ORDER BY ano
```

Resultados que essa versão produzia: 84,99 (2023), 88,19 (2024), 88,60 (2025).

</details>

---

### A1 — Participação de Tecnologias Limpas nas Compras Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('tecnologias_limpas')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a1_tecnologias_limpas
-- amb_match('tema') = EXISTS na tabela curada amb_codigos casando pelo par
--   (i_material_ou_servico, i_cod_item_catalogo) = (tipo, código CATMAT/CATSER)
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
Indicadores ambientais (A1-A12) usam a função amb_match(temas, tbl='bdncp'), que expande para: EXISTS (SELECT 1 FROM amb_codigos a WHERE a.tema IN (temas) AND a.tipo = tbl.i_material_ou_servico AND a.cod = tbl.i_cod_item_catalogo). amb_codigos é uma tabela carregada a partir da planilha curada 'codigos para calculo indicadores ambientais.xlsx' (uma aba por tema, casamento pelo par tipo+código CATMAT/CATSER).

SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('tecnologias_limpas')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a1_tecnologias_limpas
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A2 — Participação da Economia Circular nas Compras Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('economia_circular')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a2_economia_circular
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('economia_circular')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a2_economia_circular
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A3 — Participação de Monitoramento e Gestão Ambiental e Territorial

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('monitoramento')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a3_monitoramento
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('monitoramento')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a3_monitoramento
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A4 — Participação de Contratações Voltadas à Regeneração Ambiental

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('regeneracao')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a4_regeneracao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('regeneracao')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a4_regeneracao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A5 — Participação de Compras Públicas Associadas à Mitigação Climática

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('mitigacao')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a5_mitigacao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('mitigacao')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a5_mitigacao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A6 — Participação de Compras Públicas Voltadas à Adaptação Climática

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('adaptacao')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a6_adaptacao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('adaptacao')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a6_adaptacao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A7 — Mitigação, Adaptação e Resiliência Climática nas Compras Verdes

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('mitigacao','adaptacao','resiliencia')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(CASE WHEN amb_match(temas_verde)
           THEN r_valor_total_homologado ELSE 0 END) * 100 AS a7_clima_verde
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match(c('mitigacao','adaptacao','resiliencia'))}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(CASE WHEN {amb_match(temas_verde)}
      THEN r_valor_total_homologado ELSE 0.0 END) * 100 AS a7_clima_verde
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano

-- temas_verde = c('tecnologias_limpas','economia_circular','regeneracao',
--   'energia_renovavel','conteudo_reciclado','monitoramento','mitigacao',
--   'adaptacao','resiliencia','bioeconomia','bioindustria')
```

---

### A8 — Participação das Compras de Energia Renovável nas Compras Verdes

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('energia_renovavel')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(CASE WHEN amb_match(temas_verde)
           THEN r_valor_total_homologado ELSE 0 END) * 100 AS a8_energia_renovavel
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('energia_renovavel')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(CASE WHEN {amb_match(temas_verde)}
      THEN r_valor_total_homologado ELSE 0.0 END) * 100 AS a8_energia_renovavel
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A9 — HHI — Concentração Regional das Compras Verdes

**Fórmula geral:**

```sql
WITH por_regiao AS (
  SELECT CASE WHEN f_ufSigla IN (UFs do Norte)        THEN 'Norte'
              WHEN f_ufSigla IN (UFs do Nordeste)     THEN 'Nordeste'
              WHEN f_ufSigla IN (UFs do Centro-Oeste) THEN 'Centro-Oeste'
              WHEN f_ufSigla IN (UFs do Sudeste)      THEN 'Sudeste'
              WHEN f_ufSigla IN (UFs do Sul)          THEN 'Sul'
              ELSE 'Sem UF' END               AS regiao,
         SUM(r_valor_total_homologado)        AS val_regiao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
    AND amb_match(temas_verde)
  GROUP BY regiao
)
SELECT SUM(POWER(val_regiao / SUM(val_regiao) OVER (), 2)) AS a9_hhi_verde
FROM por_regiao
-- 'Sem UF' entra como categoria extra; universo = cesta verde inteira
```

**Fórmula SQL completa:**

```sql
WITH por_regiao AS (
  SELECT
    YEAR(r_data_resultado) AS ano,
    CASE
      WHEN f_ufSigla IN ('AC','AM','AP','PA','RO','RR','TO')           THEN 'Norte'
      WHEN f_ufSigla IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
      WHEN f_ufSigla IN ('DF','GO','MT','MS')                         THEN 'Centro-Oeste'
      WHEN f_ufSigla IN ('ES','MG','RJ','SP')                         THEN 'Sudeste'
      WHEN f_ufSigla IN ('PR','RS','SC')                              THEN 'Sul'
      ELSE 'Sem UF'
    END                              AS regiao,
    SUM(r_valor_total_homologado)    AS val_regiao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
    AND {amb_match(temas_verde)}
  GROUP BY ano, regiao
),
total_ano AS (
  SELECT ano, SUM(val_regiao) AS total FROM por_regiao GROUP BY ano
)
SELECT p.ano,
  SUM(POWER(p.val_regiao / t.total, 2)) AS a9_hhi_verde
FROM por_regiao p
JOIN total_ano t ON p.ano = t.ano
GROUP BY p.ano ORDER BY p.ano

-- "Sem UF" contribui isoladamente com (valor_sem_uf/total)² ao HHI: 0,00006
-- (2023) / 0,00396 (2024) / 0,00006 (2025) — coluna contribuicao_sem_uf na
-- versão "com colunas" (a9_hhi_verde_2). Efeito bem menor que no E5 porque
-- a cesta verde tem cobertura de UF melhor que o BDNCP geral.
```

---

### A10 — Participação das Compras com Conteúdo Reciclado

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('conteudo_reciclado')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(CASE WHEN amb_match('economia_circular')
           THEN r_valor_total_homologado ELSE 0 END) * 100 AS a10_conteudo_reciclado
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('conteudo_reciclado')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(CASE WHEN {amb_match('economia_circular')}
      THEN r_valor_total_homologado ELSE 0.0 END) * 100 AS a10_conteudo_reciclado
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A11 — Participação das Compras em Produtos da Bioeconomia

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('bioeconomia')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a11_bioeconomia
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('bioeconomia')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a11_bioeconomia
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### A12 — Participação das Compras em Produtos da Bioindústria

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN amb_match('bioindustria')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS a12_bioindustria
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN {amb_match('bioindustria')}
      THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS a12_bioindustria
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

## `08_indicadores_aprovados_eco_faltantes.R`

### E1 — LQ de Fornecedores por Hierarquia Urbana (REGIC)

**Fórmula geral:**

```sql
WITH forn_c AS (
  SELECT categoria, COUNT(DISTINCT i_cod_fornecedor) AS forn_c
  FROM bdncp JOIN forn_cat USING (i_cod_fornecedor)
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY categoria
),
pop_c AS (
  SELECT categoria, SUM(populacao) AS pop_c
  FROM pop JOIN regic USING (cod_ibge) GROUP BY categoria
)
SELECT (forn_c / SUM(forn_c) OVER ()) / (pop_c / SUM(pop_c) OVER ()) AS e1_lq_forn
FROM forn_c JOIN pop_c USING (categoria)
```

**Fórmula SQL completa:**

```sql
WITH fa AS (
  SELECT DISTINCT YEAR(b.r_data_resultado) AS ano, b.i_cod_fornecedor, fc.categoria
  FROM bdncp b JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
  WHERE YEAR(b.r_data_resultado) IN (2023, 2024, 2025)
    AND b.r_valor_total_homologado > 0 AND fc.categoria IS NOT NULL
),
forn_c  AS (SELECT ano, categoria, COUNT(DISTINCT i_cod_fornecedor) AS forn_c FROM fa GROUP BY ano, categoria),
forn_br AS (SELECT ano, SUM(forn_c) AS forn_br FROM forn_c GROUP BY ano),
pop_c   AS (SELECT p.ano, r.categoria, SUM(p.populacao) AS pop_c
            FROM pop p JOIN regic r ON r.cod_ibge = p.cod_ibge GROUP BY p.ano, r.categoria),
pop_br  AS (SELECT ano, SUM(pop_c) AS pop_br FROM pop_c GROUP BY ano)
SELECT fc.ano, fc.categoria,
       (fc.forn_c * 1.0 / fb.forn_br) / (pc.pop_c * 1.0 / pb.pop_br) AS e1_lq_forn
FROM forn_c fc
JOIN forn_br fb ON fb.ano = fc.ano
JOIN pop_c  pc ON pc.ano = fc.ano AND pc.categoria = fc.categoria
JOIN pop_br pb ON pb.ano = fc.ano
ORDER BY fc.ano, fc.categoria

-- forn_cat: mapeamento fornecedor -> categoria REGIC (via município, matching
--   exato -> prefixo -> similaridade Jaro-Winkler >= 0.95 contra DTB 2024)
-- pop: população por município/ano (IBGE SIDRA, Censo 2022 + estimativas)
```

---

### E2 — LQ do Valor Homologado Médio dos Fornecedores por Hierarquia Urbana (REGIC)

**Fórmula geral:**

```sql
WITH val AS (
  SELECT categoria, SUM(r_valor_total_homologado) AS valor_c,
         COUNT(DISTINCT i_cod_fornecedor) AS forn_c
  FROM bdncp JOIN forn_cat USING (i_cod_fornecedor)
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY categoria
)
SELECT (valor_c / forn_c) / (SUM(valor_c) OVER () / SUM(forn_c) OVER ()) AS e2_lq_valor
FROM val
```

**Fórmula SQL completa:**

```sql
WITH val AS (
  SELECT YEAR(b.r_data_resultado) AS ano, fc.categoria,
         SUM(b.r_valor_total_homologado)   AS valor_c,
         COUNT(DISTINCT b.i_cod_fornecedor) AS forn_c
  FROM bdncp b JOIN forn_cat fc ON fc.i_cod_fornecedor = b.i_cod_fornecedor
  WHERE YEAR(b.r_data_resultado) IN (2023, 2024, 2025)
    AND b.r_valor_total_homologado > 0 AND fc.categoria IS NOT NULL
  GROUP BY ano, fc.categoria
),
br AS (SELECT ano, SUM(valor_c) AS valor_br, SUM(forn_c) AS forn_br FROM val GROUP BY ano)
SELECT v.ano, v.categoria,
       (v.valor_c * 1.0 / v.forn_c) / (b.valor_br * 1.0 / b.forn_br) AS e2_lq_valor
FROM val v JOIN br b ON b.ano = v.ano
ORDER BY v.ano, v.categoria
```

---

### E14 — Participação das Compras de Defesa nas Contratações Públicas (rótulo local 'E4' no script)

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN EXISTS (
             SELECT 1 FROM catalogo_bid c
             WHERE i_descricao ILIKE '%'||c.produto||'%'
                OR i_descricao_detalhada ILIKE '%'||c.produto||'%')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e4_defesa
-- casamento por FRASE COMPLETA contra Catalogo_BID_Produtos_Organizado.xlsx
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_pares),
     num AS (SELECT ano, SUM(v) AS valor_defesa FROM def GROUP BY ano),
     tot AS (SELECT ano, SUM(v) AS total FROM bdncp_def GROUP BY ano)
SELECT t.ano, COALESCE(num.valor_defesa, 0) / t.total * 100 AS e4_defesa
FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano

-- defesa_pares: casamento de i_descricao/i_descricao_detalhada (normalizados)
--   contra nomes de produto da aba 'Produtos' de Catalogo_BID_Produtos_Organizado.xlsx,
--   por FRASE COMPLETA com fronteira de palavra (piso conservador, recall baixo).
```

---

### E14 (alternativo) — Participação das Compras de Defesa — versão por PALAVRAS-CHAVE (maior recall, preliminar)

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN EXISTS (
             SELECT 1 FROM catalogo_kw_defesa k
             WHERE i_descricao ILIKE '%'||k.radical||'%'
                OR i_descricao_detalhada ILIKE '%'||k.radical||'%')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e4_defesa_kw
-- casamento por RADICAIS/palavras-chave (ex.: 'municao','fuzil','blindad')
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
WITH def AS (SELECT DISTINCT rid, ano, v FROM defesa_kw_pares),
     num AS (SELECT ano, SUM(v) AS valor_defesa FROM def GROUP BY ano),
     tot AS (SELECT ano, SUM(v) AS total FROM bdncp_def GROUP BY ano)
SELECT t.ano, COALESCE(num.valor_defesa,0) / t.total * 100 AS e4_defesa_kw
FROM tot t LEFT JOIN num ON num.ano = t.ano ORDER BY t.ano

-- defesa_kw_pares: casamento por radicais/palavras-chave curados manualmente
--   (maior recall que a versão por frase completa, mas exige mais curadoria;
--   versão sinalizada como preliminar/editável no script).
```

---

## `08_indicadores_aprovados_RAIS_CNPJ_COMP.R`

### S3 — QL Igualdade Salarial de Gênero — Principais Microempresas (Top 10% por valor)

**Fórmula geral:**

```sql
WITH agg AS (
  SELECT principal,
    SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
    SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
  FROM rais_emp_marc GROUP BY principal
)
SELECT ((sf/nf)/(sm/nm)) FILTER (principal=1) / ((sf/nf)/(sm/nm)) FILTER (principal=0)
  AS s3_ql_salarial_genero_micro
FROM agg
-- principal = top 10% fornecedoras de porte Micro por valor_contratado (NTILE)
```

**Fórmula SQL completa:**

```sql
WITH ranked AS (
  SELECT r.cnpj_estab, r.ano,
    NTILE(10) OVER (PARTITION BY r.ano ORDER BY r.valor_contratado DESC) AS grupo_venda
  FROM rais_emp_marc r WHERE r.fornecedora = 1 AND r.porte = 'Micro'
),
principais AS (SELECT cnpj_estab, ano FROM ranked WHERE grupo_venda = 1),
base AS (
  SELECT r.*, CASE WHEN p.cnpj_estab IS NOT NULL THEN 1 ELSE 0 END AS principal
  FROM rais_emp_marc r LEFT JOIN principais p USING (cnpj_estab, ano)
  WHERE r.porte = 'Micro'
    AND (p.cnpj_estab IS NOT NULL OR r.fornecedora = 0)
),
base_celulas AS (
  SELECT * FROM base
  JOIN (SELECT ano, cnae_div FROM base GROUP BY 1,2
        HAVING SUM(principal)>=1 AND SUM(1-principal)>=1) USING (ano, cnae_div)
),
agg AS (
  SELECT ano, principal,
    SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
    SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
  FROM base_celulas GROUP BY ano, principal
),
ratio AS (SELECT ano, principal,
  (sf/NULLIF(nf,0))/NULLIF(sm/NULLIF(nm,0),0) AS ratio_f_m FROM agg)
SELECT ano,
  MAX(CASE WHEN principal=1 THEN ratio_f_m END) AS ratio_principais,
  MAX(CASE WHEN principal=0 THEN ratio_f_m END) AS ratio_ref,
  MAX(CASE WHEN principal=1 THEN ratio_f_m END)
    /NULLIF(MAX(CASE WHEN principal=0 THEN ratio_f_m END),0) AS s3_ql_salarial_genero_micro
FROM ratio GROUP BY ano ORDER BY ano
```

---

### S4 — QL Participação Feminina na Força de Trabalho

**Fórmula geral:**

```sql
(SUM(n_mulheres)/SUM(n_vinculos)) FILTER (fornecedora=1)
/ (SUM(n_mulheres)/SUM(n_vinculos)) FILTER (fornecedora=0) AS s4_ql_participacao_feminina
FROM rais_emp_marc GROUP BY fornecedora
```

**Fórmula SQL completa:**

```sql
WITH agg AS (SELECT r.ano, r.fornecedora, SUM(r.n_mulheres) AS num, SUM(r.n_vinculos) AS den
  FROM rais_emp_marc r
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div) GROUP BY r.ano, r.fornecedora),
pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
SELECT ano,
  MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
  MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
  MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
    AS s4_ql_participacao_feminina
FROM pct GROUP BY ano ORDER BY ano
```

---

### S6 — QL Representatividade de Gênero na Direção

**Fórmula geral:**

```sql
(SUM(n_mulheres_chefia)/SUM(n_chefia)) FILTER (fornecedora=1)
/ (SUM(n_mulheres_chefia)/SUM(n_chefia)) FILTER (fornecedora=0) AS s6_ql_mulheres_direcao
FROM rais_emp_marc WHERE n_chefia > 0 GROUP BY fornecedora
```

**Fórmula SQL completa:**

```sql
WITH agg AS (SELECT r.ano, r.fornecedora,
  SUM(r.n_mulheres_chefia) AS num, SUM(r.n_chefia) AS den
  FROM rais_emp_marc r
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div) WHERE r.n_chefia > 0
  GROUP BY r.ano, r.fornecedora),
pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
SELECT ano,
  MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
  MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
  MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
    AS s6_ql_mulheres_direcao
FROM pct GROUP BY ano ORDER BY ano
```

---

### S7 — QL Inclusão Racial dos Fornecedores

**Fórmula geral:**

```sql
(SUM(n_negros)/SUM(n_raca_decl)) FILTER (fornecedora=1)
/ (SUM(n_negros)/SUM(n_raca_decl)) FILTER (fornecedora=0) AS s7_ql_participacao_negros
FROM rais_emp_marc GROUP BY fornecedora
```

**Fórmula SQL completa:**

```sql
WITH agg AS (SELECT r.ano, r.fornecedora,
  SUM(r.n_negros) AS num, SUM(r.n_raca_decl) AS den
  FROM rais_emp_marc r
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div) GROUP BY r.ano, r.fornecedora),
pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
SELECT ano,
  MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
  MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
  MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
    AS s7_ql_participacao_negros
FROM pct GROUP BY ano ORDER BY ano
```

---

### S8 — QL Igualdade Salarial Racial

**Fórmula geral:**

```sql
((SUM(soma_remun_negros)/SUM(n_negros))/(SUM(soma_remun_brancos)/SUM(n_brancos))) FILTER (fornecedora=1)
/ mesma_razão FILTER (fornecedora=0) AS s8_ql_salarial_racial
FROM rais_emp_marc GROUP BY fornecedora
```

**Fórmula SQL completa:**

```sql
WITH agg AS (SELECT r.ano, r.fornecedora,
  SUM(r.soma_remun_negros) AS sn, SUM(r.n_negros)  AS nn,
  SUM(r.soma_remun_brancos) AS sb, SUM(r.n_brancos) AS nb
  FROM rais_emp_marc r
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div) GROUP BY r.ano, r.fornecedora),
ratio AS (SELECT ano, fornecedora,
  (sn/NULLIF(nn,0))/NULLIF(sb/NULLIF(nb,0),0) AS ratio_n_b FROM agg)
SELECT ano,
  MAX(CASE WHEN fornecedora=1 THEN ratio_n_b END) AS ratio_forn,
  MAX(CASE WHEN fornecedora=0 THEN ratio_n_b END) AS ratio_ref,
  MAX(CASE WHEN fornecedora=1 THEN ratio_n_b END)
    /NULLIF(MAX(CASE WHEN fornecedora=0 THEN ratio_n_b END),0) AS s8_ql_salarial_racial
FROM ratio GROUP BY ano ORDER BY ano
```

---

### S9 — QL Representatividade Negra em Cargos de Chefia

**Fórmula geral:**

```sql
(SUM(n_negros_chefia)/SUM(n_chefia_raca_decl)) FILTER (fornecedora=1)
/ (SUM(n_negros_chefia)/SUM(n_chefia_raca_decl)) FILTER (fornecedora=0) AS s9_ql_negros_chefia
FROM rais_emp_marc WHERE n_chefia_raca_decl > 0 GROUP BY fornecedora
```

**Fórmula SQL completa:**

```sql
WITH agg AS (SELECT r.ano, r.fornecedora,
  SUM(r.n_negros_chefia) AS num, SUM(r.n_chefia_raca_decl) AS den
  FROM rais_emp_marc r
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div) WHERE r.n_chefia_raca_decl > 0
  GROUP BY r.ano, r.fornecedora),
pct AS (SELECT ano, fornecedora, num/NULLIF(den,0) AS p FROM agg)
SELECT ano,
  MAX(CASE WHEN fornecedora=1 THEN p END) AS pct_forn,
  MAX(CASE WHEN fornecedora=0 THEN p END) AS pct_ref,
  MAX(CASE WHEN fornecedora=1 THEN p END)/NULLIF(MAX(CASE WHEN fornecedora=0 THEN p END),0)
    AS s9_ql_negros_chefia
FROM pct GROUP BY ano ORDER BY ano
```

---

### S13 — Índice de Focalização em Empresas Inclusivas

**Fórmula geral:**

```sql
SELECT
  (SUM(valor_contratado) FILTER (fornecedora=1 AND inclusiva=1) / SUM(valor_contratado) FILTER (fornecedora=1))
  / (SUM(n_vinculos) FILTER (inclusiva=1) / SUM(n_vinculos)) AS s13_indice_focalizacao
FROM rais_emp_marc
-- inclusiva = n_mulheres/n_vinculos, n_negros/n_raca_decl ou n_pcd/n_vinculos
--   acima da MEDIAN(cnae_div) do respectivo indicador
```

**Fórmula SQL completa:**

```sql
WITH base AS (
  SELECT r.*,
    r.n_mulheres*1.0/NULLIF(r.n_vinculos,0)  AS pct_mulheres_emp,
    r.n_negros*1.0/NULLIF(r.n_raca_decl,0)   AS pct_negros_emp,
    r.n_pcd*1.0/NULLIF(r.n_vinculos,0)        AS pct_pcd_emp
  FROM rais_emp_marc r
  JOIN (
    SELECT ano, cnae_div
    FROM rais_emp_marc
    GROUP BY 1, 2
    HAVING SUM(fornecedora) >= 1 AND SUM(1 - fornecedora) >= 1
  ) AS celulas USING (ano, cnae_div)
),
medianas AS (
  SELECT ano, cnae_div,
    MEDIAN(pct_mulheres_emp) AS med_mulheres,
    MEDIAN(pct_negros_emp)   AS med_negros,
    MEDIAN(pct_pcd_emp)      AS med_pcd
  FROM base GROUP BY 1, 2
),
marcado AS (
  SELECT b.*,
    CASE WHEN b.pct_mulheres_emp >= m.med_mulheres
           OR b.pct_negros_emp   >= m.med_negros
           OR (b.n_pcd > 0 AND b.pct_pcd_emp >= m.med_pcd)
         THEN 1 ELSE 0 END AS inclusiva
  FROM base b JOIN medianas m USING (ano, cnae_div)
)
SELECT ano,
  (SUM(CASE WHEN fornecedora=1 AND inclusiva=1 THEN valor_contratado ELSE 0 END)
    /NULLIF(SUM(CASE WHEN fornecedora=1 THEN valor_contratado END),0))
    /NULLIF(SUM(CASE WHEN inclusiva=1 THEN n_vinculos ELSE 0 END)*1.0
    /NULLIF(SUM(n_vinculos),0),0) AS s13_indice_focalizacao
FROM marcado GROUP BY ano ORDER BY ano
```

---

### S14 — Índice Relativo de Formalização Ampliada — Campeãs (Top 10% por valor)

**Fórmula geral:**

```sql
(SUM(n_formal_ampliado)/SUM(n_vinculos)) FILTER (campea=1)
/ (SUM(n_formal_ampliado)/SUM(n_vinculos)) FILTER (campea=0) AS s14_ql_formal_ampliado
FROM rais_emp_marc GROUP BY campea
-- campea = top 10% fornecedoras por valor_contratado (NTILE)
```

**Fórmula SQL completa:**

```sql
WITH ranked AS (
  SELECT r.cnpj_estab, r.ano,
    NTILE(10) OVER (PARTITION BY r.ano ORDER BY r.valor_contratado DESC) AS grupo_venda
  FROM rais_emp_marc r WHERE r.fornecedora = 1
),
campeas AS (SELECT cnpj_estab, ano FROM ranked WHERE grupo_venda = 1),
base AS (
  SELECT r.*, CASE WHEN c.cnpj_estab IS NOT NULL THEN 1 ELSE 0 END AS campea
  FROM rais_emp_marc r LEFT JOIN campeas c USING (cnpj_estab, ano)
  WHERE r.fornecedora = 0 OR c.cnpj_estab IS NOT NULL
),
base_celulas AS (
  SELECT * FROM base
  JOIN (SELECT ano, cnae_div FROM base GROUP BY 1,2
        HAVING SUM(campea)>=1 AND SUM(1-campea)>=1) USING (ano, cnae_div)
),
agg AS (SELECT ano, campea, SUM(n_formal_ampliado) AS num, SUM(n_vinculos) AS den
  FROM base_celulas GROUP BY ano, campea),
pct AS (SELECT ano, campea, num/NULLIF(den,0) AS p FROM agg)
SELECT ano,
  MAX(CASE WHEN campea=1 THEN p END) AS pct_campeas,
  MAX(CASE WHEN campea=0 THEN p END) AS pct_ref,
  MAX(CASE WHEN campea=1 THEN p END)/NULLIF(MAX(CASE WHEN campea=0 THEN p END),0)
    AS s14_ql_formal_ampliado
FROM pct GROUP BY ano ORDER BY ano

-- n_formal_ampliado: vínculos com tipo de contrato 10 ou 30 (formalização ampliada)
-- nota: script usa cnpj_estab (CNPJ do estabelecimento), diferente da chave
--   CNPJ completo (14 dígitos) usada em S3-S9/S13/S16/S17.
```

---

### S16 — QL Igualdade Salarial de Gênero — Pequenas Empresas (ME/EPP)

**Fórmula geral:**

```sql
((SUM(soma_remun_f)/SUM(n_mulheres))/(SUM(soma_remun_m)/SUM(n_homens))) FILTER (grupo=1: fornecedoras ME/EPP)
/ mesma_razão FILTER (grupo=0: não-fornecedoras porte Micro/Pequena) AS s16_ql_salarial_genero_pe
FROM rais_emp_marc GROUP BY grupo
```

**Fórmula SQL completa:**

```sql
WITH forn_pe AS (
  SELECT r.*, 1 AS grupo
  FROM rais_emp_marc r
  JOIN cnpjs_pequenas cp USING (cnpj_estab, ano)
  WHERE r.fornecedora = 1
),
ref_pe AS (
  SELECT r.*, 0 AS grupo
  FROM rais_emp_marc r
  WHERE r.fornecedora = 0 AND r.porte IN ('Micro', 'Pequena')
),
combined AS (SELECT * FROM forn_pe UNION ALL SELECT * FROM ref_pe),
filtrado AS (
  SELECT * FROM combined
  JOIN (
    SELECT ano, cnae_div FROM combined GROUP BY 1, 2
    HAVING SUM(CASE WHEN grupo=1 THEN 1 ELSE 0 END) >= 1
       AND SUM(CASE WHEN grupo=0 THEN 1 ELSE 0 END) >= 1
  ) USING (ano, cnae_div)
),
agg AS (
  SELECT ano, grupo,
    SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
    SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
  FROM filtrado GROUP BY ano, grupo
),
ratio AS (
  SELECT ano, grupo,
    (sf / NULLIF(nf,0)) / NULLIF(sm / NULLIF(nm,0), 0) AS ratio_f_m
  FROM agg
)
SELECT ano,
  MAX(CASE WHEN grupo=1 THEN ratio_f_m END) AS ratio_forn_pe,
  MAX(CASE WHEN grupo=0 THEN ratio_f_m END) AS ratio_ref_pe,
  MAX(CASE WHEN grupo=1 THEN ratio_f_m END)
    / NULLIF(MAX(CASE WHEN grupo=0 THEN ratio_f_m END), 0) AS s16_ql_salarial_genero_pe
FROM ratio GROUP BY ano ORDER BY ano

-- cnpjs_pequenas: fornecedores com r_porte_fornecedor_id IN ('1','2') (ME/EPP)
```

---

### S17 — QL Igualdade Salarial de Gênero — Demais Empresas (Média/Grande)

**Fórmula geral:**

```sql
((SUM(soma_remun_f)/SUM(n_mulheres))/(SUM(soma_remun_m)/SUM(n_homens))) FILTER (grupo=1: fornecedoras 'Demais')
/ mesma_razão FILTER (grupo=0: não-fornecedoras porte Média/Grande) AS s17_ql_salarial_genero_demais
FROM rais_emp_marc GROUP BY grupo
```

**Fórmula SQL completa:**

```sql
WITH forn_demais AS (
  SELECT r.*, 1 AS grupo
  FROM rais_emp_marc r
  JOIN cnpjs_demais cd USING (cnpj_estab, ano)
  WHERE r.fornecedora = 1
),
ref_demais AS (
  SELECT r.*, 0 AS grupo
  FROM rais_emp_marc r
  WHERE r.fornecedora = 0 AND r.porte IN ('Media', 'Grande')
),
combined AS (SELECT * FROM forn_demais UNION ALL SELECT * FROM ref_demais),
filtrado AS (
  SELECT * FROM combined
  JOIN (
    SELECT ano, cnae_div FROM combined GROUP BY 1, 2
    HAVING SUM(CASE WHEN grupo=1 THEN 1 ELSE 0 END) >= 1
       AND SUM(CASE WHEN grupo=0 THEN 1 ELSE 0 END) >= 1
  ) USING (ano, cnae_div)
),
agg AS (
  SELECT ano, grupo,
    SUM(soma_remun_f) AS sf, SUM(n_mulheres) AS nf,
    SUM(soma_remun_m) AS sm, SUM(n_homens)   AS nm
  FROM filtrado GROUP BY ano, grupo
),
ratio AS (
  SELECT ano, grupo,
    (sf / NULLIF(nf,0)) / NULLIF(sm / NULLIF(nm,0), 0) AS ratio_f_m
  FROM agg
)
SELECT ano,
  MAX(CASE WHEN grupo=1 THEN ratio_f_m END) AS ratio_forn_demais,
  MAX(CASE WHEN grupo=0 THEN ratio_f_m END) AS ratio_ref_demais,
  MAX(CASE WHEN grupo=1 THEN ratio_f_m END)
    / NULLIF(MAX(CASE WHEN grupo=0 THEN ratio_f_m END), 0) AS s17_ql_salarial_genero_demais
FROM ratio GROUP BY ano ORDER BY ano

-- cnpjs_demais: fornecedores com r_porte_fornecedor_nome = 'Demais'
```

---

## `08_indicadores_aprovados_incluidos_cesta.R`

### E6 — Participação das MEIs (proxy Empresário Individual) [duplicado de E6 em 08_indicadores_aprovados.R]

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_natureza_juridica_id = '2135'
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e6_mei_proxy
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_natureza_juridica_id = '2135'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e6_mei_proxy
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E10 — Índice de Concentração em Demais Empresas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_porte_fornecedor_nome = 'Demais'
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e10_demais
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_porte_fornecedor_nome = 'Demais'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e10_demais
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### E13 — Índice de Intensidade Tecnológica

**Fórmula geral:**

```sql
SELECT SUM(r_valor_total_homologado * peso_tecnologico(f_codigoCnae))
  / SUM(r_valor_total_homologado) AS e13_indice_intens_tec
-- peso_tecnologico(f_codigoCnae) = CASE que atribui 1-4 pela taxonomia OCDE de
-- intensidade tecnológica à divisão/grupo do CNAE do fornecedor (f_codigoCnae)
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  ROUND(
    SUM(CASE WHEN (peso_cnae) IS NOT NULL
             THEN r_valor_total_homologado * (peso_cnae)
             ELSE 0 END)
    / SUM(r_valor_total_homologado),
  4) AS e13_indice_intens_tec
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano

-- peso_cnae = CASE baseado em f_codigoCnae // 100000 (divisão) e // 10000 (grupo):
--   4=Alta (farmacêutica 21, eletrônicos 26, aeronaves 303, armas 251)
--   3=Média-alta (veículos 29, máquinas 28, químicos 20, elétricos 27, instr.médicos 325)
--   2=Média-baixa (plásticos 22, minerais 23, metalurgia 24, manutenção M&E 33, div 30/32 exceto 303/325)
--   1=Baixa (alimentos 10-12, têxteis 13, vestuário 14, calçados 15, madeira 16,
--            papel 17, impressão 18, refino 19, móveis 31, div 25 exceto 251)
```

---

### E16 — Índice de Diferença entre o Valor Estimado e o Valor Homologado

**Fórmula geral:**

```sql
-- Fórmula: (homologado - estimado)/estimado * 100  [0% = plena aderência;
--   negativo = homologado abaixo do estimado; positivo = homologado acima].
-- Três subindicadores; o tratamento de outlier é por EXCLUSAO na cauda superior
-- da razão r = estimado/homologado (universo: quantidade/estimado/homologado > 0):
--   (1) E16          — baseline, sem corte
--   (2) E16_trim_p95 — exclui itens com r > p95 (por ano)
--   (3) E16_trim_iqr — exclui itens com r > Q3 + 1.5*IQR (cerca de Tukey, por ano)
SELECT SUM(homologado - estimado) / SUM(estimado) * 100 AS e16_var_baseline
FROM (SELECT i_quantidade * i_valor_unitario_estimado AS estimado,
             r_valor_total_homologado AS homologado
      FROM bdncp
      WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
        AND i_quantidade > 0 AND i_valor_unitario_estimado > 0
        AND r_valor_total_homologado > 0)
```

**Fórmula SQL completa:**

```sql
WITH base AS (
  SELECT
    YEAR(r_data_resultado)                   AS ano,
    i_quantidade * i_valor_unitario_estimado AS estimado,
    r_valor_total_homologado                 AS homologado,
    (i_quantidade * i_valor_unitario_estimado)
      / r_valor_total_homologado             AS razao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND i_quantidade              > 0
    AND i_valor_unitario_estimado > 0
    AND r_valor_total_homologado  > 0
),
lim AS (
  SELECT ano,
    quantile_cont(razao, 0.95) AS p95,
    quantile_cont(razao, 0.25) AS q1,
    quantile_cont(razao, 0.75) AS q3
  FROM base GROUP BY ano
)
SELECT
  b.ano,
  -- (1) baseline, sem corte
  SUM(b.homologado - b.estimado) / SUM(b.estimado) * 100        AS e16_var_baseline,
  -- (2) trimming: exclui r > p95
  SUM(CASE WHEN b.razao <= l.p95 THEN b.homologado - b.estimado ELSE 0 END)
    / NULLIF(SUM(CASE WHEN b.razao <= l.p95 THEN b.estimado ELSE 0 END), 0) * 100
                                                                 AS e16_var_trim_p95,
  -- (3) trimming: exclui r > Q3 + 1.5*IQR (cerca de Tukey)
  SUM(CASE WHEN b.razao <= l.q3 + 1.5*(l.q3-l.q1) THEN b.homologado - b.estimado ELSE 0 END)
    / NULLIF(SUM(CASE WHEN b.razao <= l.q3 + 1.5*(l.q3-l.q1) THEN b.estimado ELSE 0 END), 0) * 100
                                                                 AS e16_var_trim_iqr
FROM base b JOIN lim l ON l.ano = b.ano
GROUP BY b.ano ORDER BY b.ano
```

---

### E17 — Índice de Intensidade das PDPs (Ministério da Saúde)

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN EXISTS (item casa c/ produto de PDP Vigente
             em i_descricao / i_descricao_detalhada)
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e17_intensidade_pdp_pct
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
  AND c_orgao_entidade_cnpj = '00394544000185'  -- Ministério da Saúde
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(b.r_data_resultado) AS ano,
  SUM(CASE WHEN EXISTS (
        SELECT 1 FROM pdp_vigentes p
        WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
           OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
      ) THEN b.r_valor_total_homologado ELSE 0.0 END)
    / SUM(b.r_valor_total_homologado) * 100        AS e17_intensidade_pdp_pct
FROM bdncp b
WHERE b.c_orgao_entidade_cnpj = '00394544000185'
  AND YEAR(b.r_data_resultado) IN (2023, 2024, 2025)
  AND b.r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano

-- pdp_vigentes: produtos de dados_PDPs.xlsx com Status da PDP = 'Vigente',
--   normalizados (tolower -> iconv ASCII//TRANSLIT -> toupper -> trimws)
-- c_orgao_entidade_cnpj = '00394544000185' identifica o Ministério da Saúde
```

---

### E18 — Índice de Internalização Avançada das PDPs (Fase IV)

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN EXISTS (item casa c/ produto de PDP Fase IV)
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(CASE WHEN EXISTS (item casa c/ produto de PDP Vigente)
           THEN r_valor_total_homologado ELSE 0 END) * 100 AS e18_internalizacao_pdp_pct
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
  AND c_orgao_entidade_cnpj = '00394544000185'  -- Ministério da Saúde
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(b.r_data_resultado) AS ano,
  SUM(CASE WHEN EXISTS (
        SELECT 1 FROM pdp_fase_iv p
        WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
           OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
      ) THEN b.r_valor_total_homologado ELSE 0.0 END)
    / NULLIF(SUM(CASE WHEN EXISTS (
        SELECT 1 FROM pdp_vigentes p
        WHERE UPPER(b.i_descricao)           LIKE '%' || p.produto_norm || '%'
           OR UPPER(b.i_descricao_detalhada)  LIKE '%' || p.produto_norm || '%'
      ) THEN b.r_valor_total_homologado ELSE 0.0 END), 0) * 100
      AS e18_internalizacao_pdp_pct
FROM bdncp b
WHERE b.c_orgao_entidade_cnpj = '00394544000185'
  AND YEAR(b.r_data_resultado) IN (2023, 2024, 2025)
  AND b.r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano

-- pdp_fase_iv: subconjunto de pdp_vigentes com Fase = 'IV'
```

---

### E19 — Aplicação da Margem de Preferência por NCM Elegível

**Fórmula geral:**

```sql
SELECT
  SUM(CASE WHEN r_aplicacao_margem_preferencia = TRUE
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS e19_margem_ncm_pct
FROM bdncp
JOIN ncm_margens ON <i_codigo_NCM normalizado (8 díg.)> = ncm_margens.ncm
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
-- ncm_margens: lista de NCMs elegíveis (lista_completa_ncm_margens.xlsx)
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(b.r_data_resultado) AS ano,
  SUM(CASE WHEN b.r_aplicacao_margem_preferencia = TRUE
           THEN b.r_valor_total_homologado ELSE 0.0 END)
    / SUM(b.r_valor_total_homologado) * 100 AS e19_margem_ncm_pct
FROM bdncp b
JOIN ncm_margens nm
  ON LPAD(CAST(TRY_CAST(b.i_codigo_NCM AS BIGINT) AS VARCHAR), 8, '0') = nm.ncm
WHERE b.r_valor_total_homologado > 0
  AND YEAR(b.r_data_resultado) IN (2023, 2024, 2025)
GROUP BY ano ORDER BY ano

-- ncm_margens: lista de NCMs elegíveis de lista_completa_ncm_margens.xlsx
```

---

### E20 — Racionalização de Bens Móveis [DIFERIDO]

**Fórmula geral:**

```sql
Sem fórmula — indicador diferido: BDNCP não contém campo para identificar aquisições por cessão/transferência de bens móveis.
```

**Fórmula SQL completa:**

```sql
-- Sem query de cálculo. Apenas registro de status:
SELECT 'E20' AS indicador, 'Diferido' AS status,
  'BDNCP nao contem campo para identificar bens moveis adquiridos por cessao ou transferencia' AS motivo
```

---

### E21 — CR5 — Concentração nos 5 Maiores Fornecedores

**Fórmula geral:**

```sql
WITH por_forn AS (
  SELECT YEAR(r_data_resultado) AS ano, i_cod_fornecedor,
         SUM(r_valor_total_homologado) AS valor_forn
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY ano, i_cod_fornecedor
),
ranked AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY ano ORDER BY valor_forn DESC) AS rn
  FROM por_forn
)
SELECT 100.0 * SUM(CASE WHEN rn <= 5 THEN valor_forn ELSE 0 END)
             / SUM(valor_forn) AS e21_cr5_pct
FROM ranked
-- top 5 por ano via ROW_NUMBER (PARTITION BY ano); rn <= 5 = os 5 maiores
```

**Fórmula SQL completa:**

```sql
WITH por_forn AS (
  SELECT
    YEAR(r_data_resultado) AS ano,
    i_cod_fornecedor,
    SUM(r_valor_total_homologado) AS valor_forn
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY ano, i_cod_fornecedor
),
ranked AS (
  SELECT *,
    ROW_NUMBER() OVER (PARTITION BY ano ORDER BY valor_forn DESC) AS rn
  FROM por_forn
),
total_ano AS (
  SELECT YEAR(r_data_resultado) AS ano,
    SUM(r_valor_total_homologado) AS valor_total
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY ano
)
SELECT r.ano,
  SUM(r.valor_forn) / t.valor_total * 100 AS e21_cr5_pct
FROM ranked r
JOIN total_ano t ON r.ano = t.ano
WHERE r.rn <= 5
GROUP BY r.ano, t.valor_total
ORDER BY r.ano

-- Sem desempate secundário no ROW_NUMBER (empates resolvidos arbitrariamente)
```

---

### G10 — Índice de Utilização do Sistema de Registro de Preços (SRP)

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN c_srp = TRUE
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS g10_srp_pct
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN c_srp = TRUE THEN r_valor_total_homologado ELSE 0.0 END)
    / SUM(r_valor_total_homologado) * 100 AS g10_srp_pct
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

---

### S11 — Participação da Agricultura Familiar nas Compras Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN c_amparo_legal_nome IN
           ('Lei 14.628/2023, Art. 4º', 'Lei 11.947/2009, Art. 14, 1º')
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(r_valor_total_homologado) * 100 AS s11_af_prop
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
-- Numerador (via amparo legal, comum a S11 e S15):
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN c_amparo_legal_nome IN
           ('Lei 14.628/2023, Art. 4º', 'Lei 11.947/2009, Art. 14, 1º')
           THEN r_valor_total_homologado ELSE 0 END) AS valor_af_bdncp
FROM bdncp
WHERE r_valor_total_homologado > 0
  AND YEAR(r_data_resultado) IN (2023, 2024, 2025)
GROUP BY ano ORDER BY ano;

-- S11 = valor_af_bdncp / valor_total_ano * 100 (percentual; razão calculada em R
-- via merge/transform). valor_total_ano = SUM(r_valor_total_homologado) de toda a
-- base, já calculado no topo do script como denominador de referência comum
```

---

### S15 — Participação das Compras da Agricultura Familiar no Total de Alimentos

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN c_amparo_legal_nome IN (<Leis PAA/PNAE-AF>)
             AND i_material_ou_servico = 'M'
             AND i_cod_item_catalogo IN (<códigos CATMAT de alimentos>)
           THEN r_valor_total_homologado ELSE 0 END)
  / SUM(CASE WHEN i_material_ou_servico = 'M'
               AND i_cod_item_catalogo IN (<códigos CATMAT de alimentos>)
           THEN r_valor_total_homologado ELSE 0 END) * 100 AS s15_af_alim_prop
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
-- Numerador (interseção amparo legal x alimento):
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN c_amparo_legal_nome IN
           ('Lei 14.628/2023, Art. 4º', 'Lei 11.947/2009, Art. 14, 1º')
           AND i_material_ou_servico = 'M' AND i_cod_item_catalogo IN (<codigos CATMAT alimentos>)
           THEN r_valor_total_homologado ELSE 0 END) AS valor_af_alimento
FROM bdncp
WHERE r_valor_total_homologado > 0 AND YEAR(r_data_resultado) IN (2023, 2024, 2025)
GROUP BY ano ORDER BY ano;

-- Denominador:
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(r_valor_total_homologado) AS valor_alimentos_ano
FROM bdncp
WHERE r_valor_total_homologado > 0
  AND i_material_ou_servico = 'M'
  AND i_cod_item_catalogo IN (<codigos CATMAT alimentos>)
  AND YEAR(r_data_resultado) IN (2023, 2024, 2025)
GROUP BY ano ORDER BY ano;

-- codigos CATMAT alimentos: coluna 'Código do Item' da aba Alimentos_humanos de
--   'códigos gêneros alimentícios.xlsx' (3.568 códigos, mesma lista de S15/A1-A12)
```

---

### P_familiar_indig_quil_ass — Participação de Fornecedores da Agricultura Familiar, Indígenas, Quilombolas e Assentados nas Compras de Alimentos

**Fórmula geral:**

```sql
SELECT COUNT(DISTINCT CASE WHEN <fornecedor do grupo> AND <item de alimento>
                      THEN i_id_compra END)
  / COUNT(DISTINCT CASE WHEN <item de alimento>
                        THEN i_id_compra END) * 100 AS p_familiar_indig_quil_ass_pct
-- <fornecedor do grupo> = r_nome_razao_social_fornecedor ILIKE termos (quilombola,
--   indígena, assentado, agricultura/agricultor(es) familiar(es))
-- <item de alimento> = i_material_ou_servico = 'M'
--   AND i_cod_item_catalogo IN (<códigos CATMAT de alimentos>)
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  COUNT(DISTINCT CASE WHEN i_material_ou_servico = 'M'
                       AND i_cod_item_catalogo IN (<codigos CATMAT alimentos>)
                  THEN i_id_compra END)                             AS n_contratos_alimento,
  COUNT(DISTINCT CASE WHEN (
        r_nome_razao_social_fornecedor ILIKE '%QUILOMBOLA%'
        OR r_nome_razao_social_fornecedor ILIKE '%QUILOMBO%'
        OR r_nome_razao_social_fornecedor ILIKE '%INDIGENA%'
        OR r_nome_razao_social_fornecedor ILIKE '%ASSENTAD%'
        OR r_nome_razao_social_fornecedor ILIKE '%AGRICULTURA FAMILIAR%'
        OR r_nome_razao_social_fornecedor ILIKE '%AGRICULTOR FAMILIAR%'
        OR r_nome_razao_social_fornecedor ILIKE '%AGRICULTORES FAMILIARES%')
      AND i_material_ou_servico = 'M'
      AND i_cod_item_catalogo IN (<codigos CATMAT alimentos>)
                  THEN i_id_compra END)                             AS n_contratos_grupo_e_alimento
FROM bdncp
WHERE r_valor_total_homologado > 0
  AND YEAR(r_data_resultado) IN (2023, 2024, 2025)
GROUP BY ano ORDER BY ano

-- p_familiar_indig_quil_ass_pct = n_contratos_grupo_e_alimento / n_contratos_alimento * 100
```

---

### Inclusao_Equidade — Proporção de Contratos com Menção a Inclusão e Equidade

**Fórmula geral:**

```sql
WITH item_flags AS (
  SELECT i_id_compra,
         regexp_matches(c_objeto_compra || ' ' || i_descricao_detalhada, ...) AS ...
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
),
contrato_flags AS (  -- agrega por contrato (BOOL_OR de cada flag)
  SELECT i_id_compra, BOOL_OR(...) AS ... FROM item_flags GROUP BY i_id_compra
)
SELECT
  COUNT(*) FILTER (
    (termo_direto OR (termo_c/contexto E termo_contextual))
    AND NOT exclusão_dura AND NOT (exclusão_condicional SEM contratação/inserção))
  / COUNT(*) * 100 AS inclusao_equidade_pct
FROM contrato_flags
-- colunas de texto: c_objeto_compra, i_descricao_detalhada; termos na planilha
-- planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx
```

**Fórmula SQL completa:**

```sql
WITH item_flags AS (
    SELECT
      i_id_compra,
      YEAR(r_data_resultado) AS ano,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '\b(TERMOS_DIRETOS)\b', 'i')     AS f_direto,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '\b(TERMOS_CTX_REQUERIDO)\b', 'i')    AS f_ctx_req,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '\b(TERMOS_CONTEXTUAIS)\b', 'i') AS f_contextual,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '\b(TERMOS_EXCLUSAO_DURA)\b', 'i')  AS f_excl_hard,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '\b(TERMOS_EXCLUSAO_COND)\b', 'i')  AS f_excl_soft,
      regexp_matches(COALESCE(c_objeto_compra,'') || ' ' || COALESCE(i_descricao_detalhada,''), '\b(contratação de|inserção)\b', 'i')  AS f_ctx_forte
    FROM bdncp
    WHERE r_valor_total_homologado > 0
      AND YEAR(r_data_resultado) IN (2023, 2024, 2025)
  ),
  contrato_flags AS (
    SELECT
      i_id_compra,
      MAX(ano) AS ano,
      BOOL_OR(f_direto)     AS f_direto,
      BOOL_OR(f_ctx_req)    AS f_ctx_req,
      BOOL_OR(f_contextual) AS f_contextual,
      BOOL_OR(f_excl_hard)  AS f_excl_hard,
      BOOL_OR(f_excl_soft)  AS f_excl_soft,
      BOOL_OR(f_ctx_forte)  AS f_ctx_forte
    FROM item_flags
    GROUP BY i_id_compra
  )
  SELECT
    ano,
    COUNT(*) AS n_contratos_total,
    SUM(CASE WHEN
        (f_direto OR (f_ctx_req AND f_contextual))
        AND NOT f_excl_hard
        AND NOT (f_excl_soft AND NOT f_ctx_forte)
      THEN 1 ELSE 0 END) AS n_contratos_incl
  FROM contrato_flags
  GROUP BY ano ORDER BY ano

-- TERMOS_DIRETOS (26 termos, contam isolados): pessoas com deficiência,
--   beneficiário reabilitado, reabilitado da previdência, mulheres vítimas de
--   violência, população negra, pessoas negras, igualdade racial, equidade
--   racial, comunidade quilombola, comunidade indígena, povos e comunidades
--   tradicionais, LGBTQI, orientação sexual, identidade de gênero, egresso(s)
--   do sistema prisional, população/pessoas em situação de rua, cooperativa/
--   associação de catadores, grupos vulnerabilizados, grupos sub-representados,
--   inclusão produtiva, ação(ões) afirmativa(s), igualdade de oportunidades.
-- TERMOS_CTX_REQUERIDO (11 termos, exigem termo contextual junto): PcD, PCD,
--   mulheres, quilombola, povos indígenas, LGBT, pessoa com deficiência,
--   pessoa privada de liberdade, catadores, grupos vulneráveis, inclusão social.
-- TERMOS_CONTEXTUAIS (13 termos): cláusula, critério, condição, contratação de,
--   inserção, reserva de vagas, cota, prioridade, preferencialmente, não
--   discriminação, diversidade, equidade, vulnerabilidade social.
-- TERMOS_EXCLUSAO_DURA (4, vetam sempre): piso tátil, rampa, cadeira de rodas,
--   software leitor de tela.
-- TERMOS_EXCLUSAO_COND (4, vetam salvo 'contratação de'/'inserção' junto):
--   acessibilidade, tecnologia assistiva, Libras, braille.
-- Fonte dos termos: planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx
--   (abas Dicionario_Termos, Termos_Contextuais, Exclusoes_Cuidados).
```

---

## `08_indicadores_aprovados_propostos_final.R`

Indicadores da leva final proposta (`Propostas_Indicadores_Novos.xlsx`, aba
`Planilha1`). Duas views são usadas neste script:

- **`bdncp`** — o parquet do Executivo Federal com `OutMGI = 0`, como nos demais
  scripts. Serve aos indicadores de **valor** (G11–G14, E22–E26, S18).
- **`bdncp_status`** — aplica os critérios de qualidade do `OutMGI` **exceto** os
  dois que tratam do status do resultado e do item, que são justamente a variável
  medida em G15–G20. Equivale à view usada em G3 e G4.

```sql
CREATE VIEW bdncp_status AS
SELECT * FROM read_parquet('bdncp_executivo_federal.parquet', union_by_name=true)
WHERE c_contratacao_excluida IS NOT DISTINCT FROM FALSE
  AND c_situacao_compra_nome  = 'Divulgada no PNCP'
  AND (c_valor_total_homologado IS NULL OR c_valor_total_homologado <= 8000000000)
  AND (ObsMGI IS NULL OR ObsMGI NOT LIKE '[DUPLICATA_EXCLUIDA]%')
  AND (c_obs_versao_cont IS NULL OR c_obs_versao_cont != '[VERSAO_EXCLUIDA_CONT]')
```

**Modalidades.** Casadas por `c_modalidade_id`, não pelo nome — o rótulo textual
varia entre anos. Pregão e Concorrência agregam as variantes eletrônica e
presencial, porque a fórmula-fonte não qualifica o meio:

| Modalidade | Filtro |
|---|---|
| Pregão | `c_modalidade_id IN (6, 7)` |
| Concorrência | `c_modalidade_id IN (4, 5)` |
| Dispensa | `c_modalidade_id = 8` |
| Inexigibilidade | `c_modalidade_id = 9` |

**Grain.** Todos os indicadores deste script são calculados no grain de **item**.

---

### G11 a G14 — Participação por Modalidade no Valor Homologado

**Fórmula geral:** (o filtro `<modalidade>` muda em cada um dos quatro)

```sql
SELECT SUM(CASE WHEN <modalidade> THEN r_valor_total_homologado ELSE 0.0 END)
     / SUM(r_valor_total_homologado) * 100
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025) AND r_valor_total_homologado > 0
```

**Fórmula SQL completa:** (exemplo com G11 — Pregão)

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN c_modalidade_id IN (6, 7)
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS g11_pregao
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

G12 troca o filtro por `c_modalidade_id IN (4, 5)`; G13 por `= 8`; G14 por `= 9`.

**Consistência:** as quatro modalidades cobrem praticamente todo o valor
homologado, então `G11 + G12 + G13 + G14 ≈ 100` (verificado: 100,01 / 100,00 /
100,00 em 2023, 2024 e 2025). O resíduo é Concurso e modalidades marginais.

---

### G15 a G20 — Desertas, Fracassadas e Sucesso por Modalidade

**Fórmula geral:** (variam o `<status>` — 4 deserto, 5 fracassado, 2 adjudicado —
e a `<modalidade>`)

```sql
SELECT 100.0 * SUM(CASE WHEN i_situacao_compra_item = <status> THEN 1 ELSE 0 END)
             / SUM(CASE WHEN i_situacao_compra_item IN (2,3,4,5) THEN 1 ELSE 0 END)
FROM bdncp_status
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025) AND <modalidade>
```

**Fórmula SQL completa:** (exemplo com G15 — desertas no Pregão)

```sql
SELECT
  YEAR(c_data_publicacao_pncp) AS ano,
  100.0 * SUM(CASE WHEN i_situacao_compra_item = 4 THEN 1 ELSE 0 END)
        / SUM(CASE WHEN i_situacao_compra_item IN (2, 3, 4, 5) THEN 1 ELSE 0 END)
    AS g15_desertas_pregao
FROM bdncp_status
WHERE YEAR(c_data_publicacao_pncp) IN (2023, 2024, 2025)
  AND c_data_publicacao_pncp IS NOT NULL
  AND c_modalidade_id IN (6, 7)
GROUP BY ano ORDER BY ano
```

| Indicador | Status | Modalidade |
|---|---|---|
| G15 | 4 (deserto) | Pregão |
| G16 | 4 (deserto) | Concorrência |
| G17 | 5 (fracassado) | Pregão |
| G18 | 5 (fracassado) | Concorrência |
| G19 | 2 (adjudicado) | Pregão |
| G20 | 2 (adjudicado) | Concorrência |

**Numerador e denominador na mesma modalidade** — a taxa mede o desempenho
*dentro* do Pregão (ou da Concorrência), não a participação da modalidade no
total. Um denominador com o universo inteiro confundiria desempenho com volume.

**Ano de referência:** `YEAR(c_data_publicacao_pncp)`, a data do edital — um
certame deserto nunca chega a ter data de resultado.

**Consistência:** dentro de cada modalidade, `sucesso + deserta + fracassada +
anulada = 100`. Verificado nas duas modalidades, nos três anos.

---

### E22 — HHI Geográfico de Fornecedores (por Região)

**Fórmula geral:**

```sql
SELECT SUM(POWER(valor_da_regiao / valor_total_homologado, 2)) AS e22_hhi_regional
-- 5 macrorregiões + 'Sem UF' como sexta categoria
```

**Fórmula SQL completa:**

```sql
WITH por_regiao AS (
  SELECT
    YEAR(r_data_resultado) AS ano,
    CASE
      WHEN f_ufSigla IN ('AC','AM','AP','PA','RO','RR','TO')           THEN 'Norte'
      WHEN f_ufSigla IN ('AL','BA','CE','MA','PB','PE','PI','RN','SE') THEN 'Nordeste'
      WHEN f_ufSigla IN ('DF','GO','MT','MS')                          THEN 'Centro-Oeste'
      WHEN f_ufSigla IN ('ES','MG','RJ','SP')                          THEN 'Sudeste'
      WHEN f_ufSigla IN ('PR','RS','SC')                               THEN 'Sul'
      ELSE 'Sem UF'
    END                              AS regiao,
    SUM(r_valor_total_homologado)    AS val_regiao
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY ano, regiao
),
total_ano AS (SELECT ano, SUM(val_regiao) AS total FROM por_regiao GROUP BY ano)
SELECT p.ano, SUM(POWER(p.val_regiao / t.total, 2)) AS e22_hhi_regional
FROM por_regiao p JOIN total_ano t ON p.ano = t.ano
GROUP BY p.ano ORDER BY p.ano
```

**Denominador e a categoria "Sem UF".** A UF vem da sede do fornecedor
(`f_ufSigla`, cadastro SICAF), que cobre entre 89% e 93% do valor conforme o ano.
Os itens sem UF **não são excluídos**: formam a categoria `'Sem UF'`, que entra no
somatório como qualquer outra — é o que mantém as parcelas somando 1, propriedade
matemática do índice. Mesma decisão já adotada em E5 e A9. O custo é que parte do
índice reflete lacuna de cobertura, e não concentração real; as colunas
`pct_valor_sem_uf` e `contribuicao_sem_uf` da aba de auditoria isolam esse efeito.

**Escala:** índice de 0 a 1 — **não** recebe `* 100`. Com 6 categorias, o piso
teórico de dispersão perfeita é ~0,167.

---

### E23 e E24 — Grau de Concentração do Sul e do Centro-Oeste

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN f_ufSigla IN (<UFs da região>)
                THEN r_valor_total_homologado ELSE 0.0 END)
     / SUM(r_valor_total_homologado) * 100
FROM bdncp
```

**Fórmula SQL completa:** (exemplo com E23 — Sul)

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN f_ufSigla IN ('PR','RS','SC')
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e23_sul
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

E24 troca as UFs por `('DF','GO','MT','MS')`. O denominador é o valor homologado
total, sem excluir os itens sem UF — mesma regra do E22 e dos demais indicadores
geográficos (E3, E4).

---

### E25 — CR4 Estadual

**Fórmula geral:**

```sql
SELECT SUM(valor das 4 UFs mais representativas) / SUM(valor total) * 100
```

**Fórmula SQL completa:**

```sql
WITH por_uf AS (
  SELECT YEAR(r_data_resultado) AS ano, f_ufSigla,
         SUM(r_valor_total_homologado) AS val_uf
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
    AND f_ufSigla IS NOT NULL
  GROUP BY ano, f_ufSigla
),
ranqueado AS (
  SELECT ano, f_ufSigla, val_uf,
         ROW_NUMBER() OVER (PARTITION BY ano ORDER BY val_uf DESC) AS posicao
  FROM por_uf
),
total_geral AS (
  SELECT YEAR(r_data_resultado) AS ano, SUM(r_valor_total_homologado) AS total
  FROM bdncp
  WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
    AND r_valor_total_homologado > 0
  GROUP BY ano
)
SELECT t.ano,
  SUM(CASE WHEN r.posicao <= 4 THEN r.val_uf ELSE 0 END) / t.total * 100 AS e25_cr4
FROM ranqueado r JOIN total_geral t ON r.ano = t.ano
GROUP BY t.ano, t.total ORDER BY t.ano
```

**Determinismo do ranking:** `ROW_NUMBER()` sem critério secundário de desempate,
fixando quatro UFs no numerador — mesma convenção de E21 (CR5). Empates exatos de
valor entre UFs são inviáveis nessa ordem de grandeza.

**"Sem UF" fica fora do ranking** (não é unidade federativa) mas **permanece no
denominador**, coerente com E22–E24. As quatro UFs observadas foram sempre SP,
RJ, DF e MG, com RJ e DF alternando a segunda posição.

---

### E26 — Participação de Pessoas Físicas nas Contratações Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_tipo_pessoa = 'PF' THEN r_valor_total_homologado ELSE 0.0 END)
     / SUM(r_valor_total_homologado) * 100
FROM bdncp
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_tipo_pessoa = 'PF'
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS e26_pessoas_fisicas
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

**⚠️ Não usar `f_cpf`.** O campo existe no schema mas está **integralmente nulo**:
a extração de fornecedores (script 03) consulta a API com `ativo = true` e devolve
apenas cadastros com CNPJ. A coluna utilizável é `r_tipo_pessoa`, que vem do
resultado do item.

**Terceira categoria.** Além de `'PF'` e `'PJ'`, a base traz `'PE'` (pessoa
estrangeira), com R$ 22,5 bi no triênio. Ela não entra no numerador — o indicador
mede pessoas físicas, não nacionalidade. A aba de auditoria reporta esse valor à
parte.

---

### S18 — Participação de Cooperativas e OSCs nas Compras Públicas

**Fórmula geral:**

```sql
SELECT SUM(CASE WHEN r_natureza_juridica_id IN ('2143','3999','3069','3220','3301')
                THEN r_valor_total_homologado ELSE 0.0 END)
     / SUM(r_valor_total_homologado) * 100
FROM bdncp
```

**Fórmula SQL completa:**

```sql
SELECT
  YEAR(r_data_resultado) AS ano,
  SUM(CASE WHEN r_natureza_juridica_id IN ('2143','3999','3069','3220','3301')
           THEN r_valor_total_homologado ELSE 0.0 END)
  / SUM(r_valor_total_homologado) * 100 AS s18_coop_oscs
FROM bdncp
WHERE YEAR(r_data_resultado) IN (2023, 2024, 2025)
  AND r_valor_total_homologado > 0
GROUP BY ano ORDER BY ano
```

**Composição do numerador.** Indicador unificado: soma os conjuntos que S1 e S2
medem separadamente.

| Código CONCLA | Natureza jurídica | Valor no triênio |
|---|---|---:|
| 3069 | Fundação Privada | R$ 31,0 bi |
| 2143 | Cooperativa | R$ 2,8 bi |
| 3999 | Associação Privada | R$ 1,6 bi |
| 3220 | Organização Religiosa | R$ 10,5 mi |
| 3301 | Organização Social (OS) | R$ 7,7 mi |

**⚠️ Composição desequilibrada:** Fundação Privada responde por cerca de 87% do
numerador. O indicador é, na prática, dominado por fundações — a aba de auditoria
abre o valor por natureza jurídica para tornar isso visível.

**⚠️ Em aberto:** `3077` (Serviço Social Autônomo — SESC, SENAI, SEBRAE, R$ 823
mi) e `3239` (Comunidade Indígena, R$ 0,1 mi) **não** estão incluídos, seguindo o
recorte já adotado em S1. Se a definição de OSC vier a abranger serviços sociais
autônomos, o indicador precisa ser recalculado.

---
