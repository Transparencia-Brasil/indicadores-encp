# indicadores-encp

Calcula os indicadores de monitoramento da ENCP sobre
`dados/bdncp_executivo_federal.parquet` e consolida a entrega.

| Script | Indicadores / função | Saída em `outputs/` |
|---|---|---|
| `src/08_indicadores_aprovados.R` | E3–E11, S1, S2, G1, G3–G6, A1–A12 | `indicadores_aprovados_bdncp.xlsx` |
| `src/08_indicadores_aprovados_eco_faltantes.R` | E1, E2 (REGIC), E14 | `indicadores_eco_faltantes_bdncp.xlsx` |
| `src/08_indicadores_aprovados_incluidos_cesta.R` | E6, E10, E13, E16–E19, E21, G10, S11, S15 e outros | `indicadores_incluidos_cesta_bdncp.xlsx` |
| `src/08_indicadores_aprovados_propostos_final.R` | G11–G20, E22–E26, S18 | `indicadores_propostos_final_bdncp.xlsx` |
| `src/08_indicadores_aprovados_RAIS_CNPJ_COMP.R` | indicadores sociais com RAIS identificada | `indicadores_sociais_rais_cnpj_comp.xlsx` |
| `src/09_consolida_indicadores.R` | junta as abas `Resumo_Simples` dos 08 | `lista_indicadores_consolidada.xlsx` |
| `src/09_indicadores_total.R` | planilha de entrega, uma aba por eixo | `indicadores_total.xlsx` |
| `docs/09_dashboard.Rmd` | painel interativo | `docs/tasks/indicadores-encp/docs/09_dashboard.html` |

Diagnósticos dos 08 vão para `outputs/diagnosticos/`.

```sh
Rscript tasks/indicadores-encp/src/08_indicadores_aprovados.R
Rscript -e "rmarkdown::render('tasks/indicadores-encp/docs/09_dashboard.Rmd', output_dir = 'docs/tasks/indicadores-encp/docs')"
```

**Insumos fora do repositório:** a RAIS identificada (variável de ambiente
`DIR_RAIS`) e o GeoJSON do mapa (`dados/assets/brazil-states.geojson`).
O `08_indicadores_aprovados_eco_faltantes.R` baixa população do SIDRA/IBGE com
cache em `dados/auxiliares/`.

**Insumos no repositório:** as planilhas de curadoria em [`inputs/`](inputs/),
descritas no README da pasta.

**Documentação:** [metodologia](docs/metodologia_indicadores_BDNCP.md),
[indicadores sociais com RAIS](docs/metodologia_indicadores_sociais_RAIS_CNPJ_COMP.md)
e [nota SQL](docs/nota_sql_indicadores.md) (com a errata).
