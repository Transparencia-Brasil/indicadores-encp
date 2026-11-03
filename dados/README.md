# dados/

Pasta da base BDNCP em parquet. **O conteúdo não está no GitHub** (cerca de
2,6 GB): só este README é versionado. Obtenha os arquivos com a equipe e
coloque-os aqui, mantendo a estrutura abaixo.

> **Onde obter:** _(link para a pasta compartilhada a preencher)_

| Caminho | Tamanho | Quem gera | Quem lê |
|---|---|---|---|
| `bdncp_executivo_federal.parquet` | ~860 MB | `06c` | 07–10 — **é o único necessário para rodar as tasks** |
| `parquet/<familia>/ano=YYYY/` | ~890 MB | `02` e `03` | `04`; base bruta particionada por ano (2021–2025) |
| `parquet_familia/` | ~900 MB | — | parquets consolidados por família (contratações, itens, resultados, fornecedores) |
| `raw_csv/`, `parquet_normalizado/`, `bdncp_raw.parquet`, `bdncp_tratado.parquet`, `bdncp.duckdb` | ~20 GB | `01`–`06b` | intermediários, recriados ao rodar o ETL |
| `auxiliares/` | pequeno | `08_indicadores_aprovados_eco_faltantes.R` | cache de população (SIDRA/IBGE) e REGIC |
| `assets/brazil-states.geojson` | pequeno | — | mapa do `09_dashboard.Rmd` |

## Por que não está versionado

O `.gitattributes` do projeto configura `*.parquet` para **Git LFS** — era a
forma prevista para versionar a base. Os parquets foram depois postos no
`.gitignore` para manter o repositório leve. Para voltar a versioná-los via LFS,
basta remover as linhas correspondentes do `.gitignore` (com `git lfs install`
feito na máquina); considere a cota de armazenamento LFS da organização.
