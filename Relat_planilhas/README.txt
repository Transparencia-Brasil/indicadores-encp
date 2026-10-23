================================================================================
RELATÓRIO FINAL E PLANILHAS — PROJETO MGI/CEPAL
================================================================================

Essa subpasta reúne o Relatório Final, assim como a Base final com os 67
indicadores; planilhas de consolidação e apoio direto à leitura dos resultados
apresentados no documento; e planilhas utilizadas em curadoria para construção
de indicadores.


DESCRIÇÃO DOS ARQUIVOS
--------------------------------------------------------------------------------

* "Produto_3_JO_267665_final_assinado.pdf" — Relatório: o documento incorpora os
  comentários das diretorias, descreve o processo metodológico realizado,
  apresenta o conjunto final de 67 indicadores e suas respectivas fichas
  técnicas, além da construção e análise do BDNCP.

* "Base_Final_67_Indicadores_ENCP.xlsx" — constitui o arquivo principal de
  consolidação dos indicadores. Cada linha corresponde a um indicador e reúne os
  17 campos utilizados nas fichas técnicas, servindo também como base para a
  geração automatizada das fichas por mala direta. O arquivo incorpora,
  adicionalmente, os campos de rastreabilidade entre a codificação final e
  aquela utilizada durante o desenvolvimento dos scripts, incluindo código
  oficial, código utilizado nos scripts, nome final do indicador e nome
  utilizado nos scripts. Dessa forma, o próprio arquivo desempenha a função de
  tabela De-Para, permitindo acompanhar eventuais alterações de nomenclatura e
  codificação sem perda da correspondência com os procedimentos de cálculo.

* "Comparativo_OCP_Proposta_MGI_CEPAL.xlsx" — sistematiza a análise de
  correspondência e aderência entre os indicadores e referenciais identificados
  na Open Contracting Partnership e o conjunto desenvolvido no âmbito da
  consultoria MGI/CEPAL. A base registra os vínculos identificados, a
  viabilidade de operacionalização com os dados disponíveis e os respectivos
  códigos, permitindo rastrear as convergências, diferenças e possibilidades de
  desenvolvimento futuro entre a proposta nacional e os referenciais
  internacionais examinados.

* "Comparativo_Iniciativas_Indicadores_ENCP.xlsx" — apresenta o mapeamento das
  161 iniciativas do Plano de Ação da ENCP em relação aos indicadores propostos.
  A base registra, para cada iniciativa, a tipologia adotada, os códigos e a
  classificação de aderência, bem como sua eventual vinculação aos indicadores
  correspondentes. O detalhamento item a item permite compreender por que
  determinadas iniciativas admitem acompanhamento por indicadores substantivos,
  enquanto outras requerem marcos de implementação, produtos, prazos ou dependem
  de condições e dados ainda não disponíveis. Os resultados agregados dessa
  análise são apresentados no Relatório Final, enquanto o arquivo preserva a
  rastreabilidade completa das 161 iniciativas.

* "Planilhas de apoio_curadoria/" — subpasta contendo as planilhas de apoio ou
  curadoria para cálculo de alguns dos indicadores, e que constam nos scripts de
  cálculo de indicadores. Reúne dois conjuntos: as planilhas de CURADORIA,
  elaboradas no âmbito da consultoria para classificar itens, códigos
  CATMAT/CATSER, NCM e termos textuais; e as BASES DE REFERÊNCIA EXTERNA do
  IBGE, necessárias aos indicadores de recorte territorial. São lidas em tempo
  de execução pelos scripts 08_indicadores_aprovados.R,
  08_indicadores_aprovados_eco_faltantes.R e
  08_indicadores_aprovados_incluidos_cesta.R — sem elas, esses cálculos não são
  reproduzíveis.

  Curadoria da consultoria:

    - "codigos para calculo indicadores ambientais.xlsx"
      Indicadores: A1–A12
      Códigos CATMAT/CATSER classificados por tema ambiental, uma aba por tema.

    - "códigos gêneros alimentícios.xlsx"
      Indicadores: S11, S15, P_familiar
      Códigos de gêneros alimentícios (aba "Alimentos_humanos").

    - "planilha_apoio_calculo_P_incl_inclusao_equidade.xlsx"
      Indicador: Inclusao_Equidade
      Dicionário de termos, termos contextuais e exclusões da busca textual.

    - "dados_PDPs.xlsx"
      Indicadores: E17, E18
      Parcerias para o Desenvolvimento Produtivo vigentes e suas fases.

    - "lista_completa_ncm_margens.xlsx"
      Indicador: E19
      NCMs elegíveis à margem de preferência.

    - "Catalogo_BID_Produtos_Organizado.xlsx"
      Indicadores: E14, E14_kw
      Catálogo de produtos de defesa (abas "Produtos" e "Ambiguidades").

    - "Classificacao_OCDE_CNAE_Intensidade_Tecnológica.xlsx"
      Indicador: E13
      Correspondência entre divisões e grupos da CNAE e as faixas de
      intensidade em P&D da OCDE (aba "OCDE_CNAE").

      NOTA: diferentemente das demais, essa planilha não é lida em tempo de
      execução. Os pesos das faixas de intensidade estão transcritos
      diretamente no SQL do script, como regras CASE WHEN sobre f_codigoCnae.
      Ela é a FONTE DOCUMENTAL da classificação — permite auditar de onde vêm
      os pesos —, mas alterá-la não muda o indicador: para isso é preciso
      editar também o script de cálculo.

  Bases de referência externa (IBGE):

    - "RELATORIO_DTB_BRASIL_2024_MUNICIPIOS.xls"
      Indicadores: E1, E2
      Divisão Territorial Brasileira 2024.

    - "REGIC2018_Municipios_Hierarquia_e_regiao.xlsx"
      Indicadores: E1, E2
      Hierarquia urbana da REGIC 2018 (aba "Hierarquia e região").


================================================================================
Projeto MGI/CEPAL. Universo analítico: Poder Executivo Federal, 2023–2025, a
partir do BDNCP (construído por meio das fontes do SEGES e API nos dados
abertos do dados.gov.br).
================================================================================
