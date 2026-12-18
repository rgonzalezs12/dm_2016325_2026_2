# Diccionario de datos

Base analítica `datos/procesados/base_analitica.parquet`: una fila por internación por obesidad (CID-10 E66), con 34.303 internaciones. Se genera con `variables.py` a partir del catálogo de ese archivo, y este documento también se genera desde ahí.

- **Momento**: *ingreso* = se conoce al autorizar la internación; *alta* = se conoce al cerrar la cuenta. Los modelos al ingreso solo usan las primeras.
- **Fuente**: SIH = SIH-RD de DATASUS; CNES = CNES-LT de diciembre de 2025; IBGE = población estimada (SIDRA, tabla 6579).

## Clave

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `N_AIH` | texto | - | SIH | Número de la AIH (identifica la internación) | 0,0 |

## Variable objetivo

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `VAL_TOT` | numérica | - | SIH | Valor total pagado por el SUS (R$) | 0,0 |

## Paciente

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `edad` | numérica | ingreso | SIH | Edad en años (IDADE y COD_IDADE) | 0,0 |
| `grupo_edad` | categórica | ingreso | SIH | Grupo de edad | 0,0 |
| `sexo` | categórica | ingreso | SIH | Sexo | 0,0 |
| `raza_cor` | categórica | ingreso | SIH | Raza o color | 0,0 |

## Municipio

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `region_res` | categórica | ingreso | SIH | Región de residencia | 0,0 |
| `fuera_municipio` | binaria | ingreso | SIH | 1 si se internó fuera de su municipio de residencia | 0,0 |
| `fuera_uf` | binaria | ingreso | SIH | 1 si se internó fuera de su estado | 0,0 |
| `log_pob_mun_res` | numérica | ingreso | IBGE | Logaritmo de la población del municipio de residencia | 0,0 |
| `log_pob_mun_hosp` | numérica | ingreso | IBGE | Logaritmo de la población del municipio del hospital | 0,0 |
| `capital_hosp` | binaria | ingreso | SIH | 1 si el hospital está en una capital | 0,0 |

## Hospital

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `uf_hosp` | categórica | ingreso | SIH | Estado del hospital | 0,0 |
| `region_hosp` | categórica | ingreso | SIH | Región del hospital | 0,0 |
| `cnes` | categórica | ingreso | SIH | Hospital (código CNES) | 0,0 |
| `nat_jur_grupo` | categórica | ingreso | SIH | Naturaleza jurídica del hospital (pública, empresarial, sin fines de lucro) | 0,0 |
| `gestao` | categórica | ingreso | SIH | Tipo de gestión (estatal o municipal) | 0,0 |
| `tp_unid` | categórica | ingreso | CNES | Tipo de establecimiento | 0,0 |
| `camas_total` | numérica | ingreso | CNES | Camas existentes en el hospital | 0,0 |
| `camas_uti` | numérica | ingreso | CNES | Camas de UCI en el hospital | 0,0 |
| `pct_camas_sus` | numérica | ingreso | CNES | Porcentaje de camas del SUS | 0,0 |

## Internación

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `anio_inter` | numérica | ingreso | SIH | Año de la internación | 0,0 |
| `mes_inter` | numérica | ingreso | SIH | Mes de la internación | 0,0 |
| `dia_semana_inter` | categórica | ingreso | SIH | Día de la semana de la internación | 0,0 |
| `car_int` | categórica | ingreso | SIH | Carácter (electiva o urgencia) | 0,0 |
| `espec` | categórica | ingreso | SIH | Especialidad de la cama | 0,0 |
| `proc_solic` | categórica | ingreso | SIH | Procedimiento solicitado (SIGTAP) | 0,0 |
| `dx_sub` | categórica | ingreso | SIH | Subcategoría del diagnóstico E66 | 0,0 |
| `proc_rea` | categórica | alta | SIH | Procedimiento realizado (SIGTAP) | 0,0 |
| `cambio_proc` | binaria | alta | SIH | 1 si el procedimiento realizado difiere del solicitado | 0,0 |
| `complex` | categórica | alta | SIH | Complejidad del procedimiento | 0,0 |
| `financ` | categórica | alta | SIH | Tipo de financiación (MAC o FAEC) | 0,0 |
| `faec_tp` | categórica | alta | SIH | Subtipo de financiación FAEC | 0,0 |
| `dias_perm` | numérica | alta | SIH | Días de permanencia | 0,0 |
| `uso_uti` | binaria | alta | SIH | 1 si usó UCI | 0,0 |
| `dias_uti` | numérica | alta | SIH | Días en UCI | 0,0 |
| `uso_uti_int` | binaria | alta | SIH | 1 si usó unidad intermedia | 0,0 |
| `desenlace` | categórica | alta | SIH | Desenlace (alta, transferencia, muerte, permanencia) | 0,0 |
| `muerte` | binaria | alta | SIH | 1 si murió en la internación | 0,0 |
| `n_diag_sec` | numérica | alta | SIH | Número de diagnósticos secundarios | 0,0 |
| `cap_diag_sec1` | categórica | alta | SIH | Capítulo CID-10 del primer diagnóstico secundario | 0,0 |
| `com_diabetes` | binaria | alta | SIH | Diabetes como diagnóstico secundario | 0,0 |
| `com_hipertension` | binaria | alta | SIH | Hipertensión como diagnóstico secundario | 0,0 |
| `com_apnea_sueno` | binaria | alta | SIH | Apnea del sueño como diagnóstico secundario | 0,0 |
| `com_dislipidemia` | binaria | alta | SIH | Dislipidemia como diagnóstico secundario | 0,0 |
| `com_higado_graso` | binaria | alta | SIH | Hígado graso como diagnóstico secundario | 0,0 |
| `rezago_cobro` | numérica | alta | SIH | Meses entre la salida y la competencia en que se pagó la AIH | 0,0 |

## Candidatas a proxy (no entran al modelo final)

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `VAL_SH` | numérica | - | SIH | Valor de servicios hospitalarios | 0,0 |
| `VAL_SP` | numérica | - | SIH | Valor de servicios profesionales | 0,0 |
| `VAL_UTI` | numérica | - | SIH | Valor de UCI | 0,0 |
| `VAL_UCI` | numérica | - | SIH | Valor de UCI (nueva codificación) | 0,0 |
| `VAL_SH_FED` | numérica | - | SIH | Complemento federal de servicios hospitalarios | 0,0 |
| `VAL_SP_FED` | numérica | - | SIH | Complemento federal de servicios profesionales | 0,0 |
| `VAL_SH_GES` | numérica | - | SIH | Complemento del gestor de servicios hospitalarios | 0,0 |
| `VAL_SP_GES` | numérica | - | SIH | Complemento del gestor de servicios profesionales | 0,0 |
| `US_TOT` | numérica | - | SIH | Valor total en dólares | 0,0 |
| `QT_DIARIAS` | numérica | - | SIH | Cantidad de diarias pagadas | 0,0 |
| `DIAR_ACOM` | numérica | - | SIH | Diarias de acompañante pagadas | 0,0 |

## Solo para el análisis descriptivo

| Variable | Tipo | Momento | Fuente | Descripción | % faltante |
|---|---|---|---|---|---|
| `grupo_estancia` | categórica | - | SIH | Días de permanencia agrupados | 0,0 |
| `tipo_uti` | categórica | - | SIH | Tipo de UCI utilizada | 0,0 |
| `grupo_proc` | categórica | - | SIH | Grupo del procedimiento realizado (bariátrica, plástica, múltiples, clínica, otra) | 0,0 |
| `uf_res` | categórica | - | SIH | Estado de residencia | 0,0 |
| `extremo_alto` | binaria | - | SIH | Costo extremo alto (escala log) | 0,0 |
| `competencia` | texto | - | SIH | Año y mes de competencia (AAAAMM) | 0,0 |

## Otros archivos

| Archivo | Contenido |
|---|---|
| `datos/sih_e66/RD<UF><AA><MM>.parquet` | Internaciones E66 de cada archivo SIH-RD, con sus 114 columnas originales como texto |
| `datos/procesados/base_limpia.parquet` | Base después de la limpieza (columnas originales convertidas, decodificadas con sufijo `_DESC`, edad en años, una fila por AIH) |
| `datos/externos/cnes_camas.parquet` | Camas por establecimiento (CNES-LT) |
| `datos/externos/poblacion_municipios.parquet` | Población estimada por municipio |
| `resultados/descarga_manifiesto.csv` | Estado y filas de cada uno de los 648 archivos |
| `diccionario_sih_rd.csv` | Descripción de las 114 variables originales del SIH-RD |
