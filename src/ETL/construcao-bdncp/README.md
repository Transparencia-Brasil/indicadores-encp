# construcao-bdncp

Constrói o **BDNCP** a partir dos dados abertos do SEGES/ComprasGov (Lei
14.133/2021) e recorta o Poder Executivo Federal. Os scripts rodam em ordem
numérica; cada um lê a saída do anterior e para com `stop()` se ela não existir.

| Script | O que faz | Saída principal |
|---|---|---|
| `01_download_csvs.R` | baixa os CSVs por família e ano | `dados/raw_csv/` |
| `02_csv_para_parquet.R` | converte em parquet particionado | `dados/parquet/<familia>/ano=YYYY/` |
| `03_fornecedores_api.R` | consulta os fornecedores na API | `dados/parquet/fornecedores/` |
| `04_normalizacao_nomes.R` | padroniza nomes de colunas entre anos | `dados/parquet_normalizado/` |
| `05_construir_bdncp.R` | junta contratações × itens × resultados × fornecedores | `dados/bdncp_raw.parquet` |
| `06_tratamento_bdncp.R` | marca duplicatas e problemas (`ObsMGI`, `OutMGI`) | `dados/bdncp_tratado.parquet` |
| `06b_reclassificacao_duplicatas.R` | reclassifica duplicatas | `dados/bdncp_tratado.parquet` |
| `06c_base_executivo_federal.R` | filtra `poder = 'E'`, `esfera = 'F'` | `dados/bdncp_executivo_federal.parquet` |

Cada etapa grava uma planilha de conferência em `outputs/diagnosticos/`.

Rodar do zero exige ~20 GB de CSV e ~2 GB extras de temporários nos scripts 06/06b.
Para usar a base já pronta, veja [`dados/README.md`](../../../dados/README.md).

**Documentação:** [guia do pipeline](docs/GUIA_PIPELINE_BDNCP.md), decisão a
decisão, e [memória da base](docs/Mem%C3%B3ria_Base_BDNCP.md), com estrutura,
campos e grain.
