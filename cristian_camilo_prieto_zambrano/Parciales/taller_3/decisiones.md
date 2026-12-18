# Bitácora de decisiones — Taller 3 (ACV, CID-10 I60–I64)

Registro de lo que se encontró en los datos, qué se hizo y por qué. Al final se
reparte entre el documento `.qmd` (secciones de calidad, variables y proxies) y
el `README.md`.

Todas las decisiones las tomó el autor después de revisar la evidencia registrada en cada fila.

---

## 1. Población y descarga

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 1.1 | El SIH-RD 2024–2025 tiene 28.819.891 registros en 648 archivos (27 UF × 24 meses). | Descargar archivo por archivo con `microdatasus::fetch_datasus()` y conservar solo `DIAG_PRINC` I60–I64 antes de guardar. | No es necesario tener los 28,8 millones de registros en memoria; el filtro se aplica en el origen. Script `R/01_descarga.R`. | tomada |
| 1.2 | Los 648 archivos se descargaron completos; ninguno vacío. | Registro en `data/log_descarga.csv` con el total de filas de cada archivo y las de ACV. | Evidencia de la verificación de 27 estados × 24 meses (sección 4.1). | tomada |
| 1.3 | Población de estudio: 528.353 registros (257.220 en archivos de 2024 y 271.133 en archivos de 2025); 1,8 % de todas las internaciones del SUS. | — | Supera el mínimo de 10.000. | tomada |
| 1.4 | Los archivos se publican por **competencia** (mes de procesamiento y pago), no por fecha de internación. `DT_INTER`: 137 registros de 2019–2022, 18.874 de 2023, 257.572 de 2024 y 251.770 de 2025. `DT_SAIDA`: 14.081 en 2023. | La población se define por competencia: internaciones **pagadas** por el SUS en 2024–2025. Las variables de tiempo (mes, día de la semana) se construyen con `DT_INTER`. | Es la definición que corresponde a los archivos que pide descargar el taller, y el costo es un pago registrado en la competencia. Filtrar por fecha de internación dejaría incompleto el final de 2025 (lo facturado en 2026 no está). Limitación: hay un desfase entre internación y pago. | tomada |

## 2. Estructura y codificación

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 2.1 | 378 archivos con 113 columnas (ene-2024 a feb-2025) y 270 con 114 (mar–dic 2025). La columna adicional es `FONTE_ORC`. | Unir con `bind_rows()`; `FONTE_ORC` queda vacía antes de marzo de 2025 (57 % vacía). Se descarta. | El diccionario indica que existe desde marzo de 2025; además es constante donde existe. | tomada |
| 2.2 | 679 valores de `AUD_JUST` (justificación del auditor) venían en latin1 y no en UTF-8; rompían `trimws()`. | Convertir a UTF-8 solo los valores no válidos con `iconv()`. | No altera valores ya válidos. La columna se elimina después (3.4), pero la conversión permite perfilarla. | tomada |
| 2.3 | Todas las columnas se unen como texto. | Los tipos (numérico, fecha, factor) se asignan en la limpieza. | Evita conflictos de tipo entre archivos al unir. | tomada |

## 3. Columnas vacías, constantes e identificadores

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 3.1 | 100 % vacías: `NUM_PROC`, `CPF_AUT`, `GESTOR_DT`, `INFEHOSP`; casi vacía: `CID_NOTIF`. | Eliminar. | Sin información. | tomada |
| 3.2 | Constantes (un solo valor): `UTI_MES_IN/AN/AL`, `UTI_INT_IN/AN/AL`, `VAL_SADT`, `VAL_RN`, `VAL_ACOMP`, `VAL_ORTP`, `VAL_SANGUE`, `VAL_SADTSR`, `VAL_TRANSP`, `VAL_OBSANG`, `VAL_PED1AC`, `DIAG_SECUN`, `NATUREZA`, `RUBRICA`, `TOT_PT_SP`, `CONTRACEP2`, `GESTRISCO`, `INSC_PN`, `SEQ_AIH5`, `CID_ASSO`, `CID_MORTE`, `FONTE_ORC`. | Eliminar. | Varianza cero; la mayoría son campos descontinuados según el diccionario (`DIAG_SECUN` → `DIAGSEC1`–`9`; `NATUREZA` → `NAT_JUR`). | tomada |
| 3.3 | `N_AIH` casi única (527.704 valores distintos). | Conservar solo como llave para detectar repetidos; no entra al modelo. | Es un identificador. | tomada |
| 3.4 | Identificadores o texto libre: `CGC_HOSP`, `CNPJ_MANT`, `CEP`, `GESTOR_CPF`, `SEQUENCIA`, `REMESSA`, `AUD_JUST`, `SIS_JUST`. | Eliminar. `CNES` se conserva solo como llave para datos del hospital; `MUNIC_RES` y `MUNIC_MOV` para variables de lugar. | Identifican personas, establecimientos o lotes; no aportan información generalizable al modelo. | tomada |
| 3.5 | Campos que solo se diligencian en AIH de esterilización o gestación: `NUM_FILHOS`, `INSTRU`, `CONTRACEP1`, `IND_VDRL` (además de `GESTRISCO`, `INSC_PN`, `CONTRACEP2`, ya constantes). | Eliminar. | No aplican a internaciones por ACV; el % con dato se imprime en `R/03_limpieza.R`. | tomada |

## 4. Registros repetidos

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 4.1 | 120 `N_AIH` aparecen más de una vez (769 registros): 674 son `IDENT = 5` y 95 `IDENT = 1`. No hay duplicados exactos. Las AIH de larga permanencia se facturan por tramos mensuales con el mismo `N_AIH`, la misma `DT_INTER` y `DIAS_PERM` igual al tramo (ej.: admisión 2023-08-17, cuatro tramos en 2024). | Excluir los 681 registros `IDENT = 5` (0,13 %). | Son institucionalizaciones crónicas facturadas por mes, no el episodio agudo de ACV; su costo total no se puede reconstruir dentro de la ventana porque empiezan antes de 2024. | tomada |
| 4.2 | Tras 4.1 no queda ningún `N_AIH` repetido: los 95 registros `IDENT = 1` que aparecían duplicados eran la AIH inicial de esas mismas estancias largas. | Se conservan (son el episodio agudo). La regla de "competencia más reciente" queda en el código como salvaguarda, pero no actuó. | — | tomada |

## 5. Edad

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 5.1 | `COD_IDADE`: 4 (años) = 526.769; 2 (días) = 270; 3 (meses) = 415; 5 (más de 100 años) = 898, con `IDADE` entre 0 y 29; 0 = 1 (código inválido, `NASC` = 1894). | Edad en años: años = `IDADE`; meses = `IDADE`/12; días = `IDADE`/365,25; código 5 = 100 + `IDADE`. Si falta o supera 110 años, se usa la edad calculada con `NASC`; si ninguna es plausible, NA. | Con código 5, `IDADE` registra los años por encima de 100. La edad así calculada coincide (±1 año) con la que se obtiene de `NASC` en el 100 % de los registros de cada código. | tomada |
| 5.2 | 37 edades no plausibles: el registro con `COD_IDADE = 0` y 36 con más de 110 años (hasta 129), confirmados por `NASC`. | Excluir (0,007 %). | Errores de registro de la fecha de nacimiento; su número es despreciable. | tomada |

## 6. Fechas y permanencia

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 6.1 | Sin fechas inválidas ni salidas anteriores a la internación. `DIAS_PERM` coincide con `DT_SAIDA − DT_INTER` en 99,87 %; los 681 que no coinciden son todos `IDENT = 5` (diferencia mediana: 314 días). | Se resuelve con 4.1. | En larga permanencia `DT_INTER` es la admisión original y `DIAS_PERM` el tramo facturado. | tomada |

## 7. Variable objetivo `VAL_TOT`

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 7.1 | Muy asimétrica: mediana R$ 841, media R$ 2.401, máximo R$ 167.925; percentil 99 = R$ 22.152. | Conservar los extremos (son pagos reales); modelar en escala log. | El WAPE pondera por el valor, así que las internaciones caras pesan mucho en la meta. | tomada |
| 7.2 | 7 registros con `VAL_TOT` = 0. | Eliminar. | Una internación sin pago no tiene costo que predecir. | tomada |
| 7.3 | 202 registros cuestan menos de R$ 44: todos `IDENT = 1`, estancia mediana de 1 día; motivos de salida 12 (alta mejorado, 76) y 31 (transferencia, 59). | Conservar. | Son atenciones cortas reales (estabilización y traslado a un centro de referencia). El motivo de salida entra como variable. | tomada |

## 8. Diagnóstico

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 8.1 | I64 (ACV no especificado como hemorrágico o isquémico) = 402.242 (76 %); I63 = 53.813; I61 = 38.133; I60 = 23.814; I62 = 10.351. | Conservar los cinco códigos; el código de 3 caracteres entra como variable. | La alta proporción de I64 es un hallazgo en sí (posible limitación de acceso a imágenes o de codificación) y va en la discusión. | tomada |

## 9. Variables derivadas (`R/03_limpieza.R`)

| Variable | Construcción |
|----------|--------------|
| `edad`, `grupo_edad` | Ver 5.1; grupos <18, 18–39, 40–59, 60–69, 70–79, 80+. |
| `diag3` | Código CID-10 de 3 caracteres del diagnóstico principal. |
| `sexo`, `raza_color` | Decodificados según el diccionario. |
| `caracter_int` | `CAR_INT`: electiva, urgencia, accidentes, otras lesiones. |
| `especialidad` | `ESPEC` 01–08 decodificados; los códigos poco frecuentes (09, 12, 13) se agrupan en "Otra". |
| `desenlace`, `muerte` | Primer dígito de `COBRANCA`: alta, permanencia, transferencia, óbito, cierre administrativo; `MORTE`. |
| `uci` | 1 si `UTI_MES_TO` > 0. |
| `nat_juridica` | Primer dígito de `NAT_JUR`: pública, empresarial, sin fines de lucro. |
| `uf_hosp`, `region` | UF del archivo (estado del hospital) y región IBGE. |
| `uf_res`, `fuera_municipio`, `fuera_uf` | Comparación de `MUNIC_RES` y `MUNIC_MOV`. |
| `anio_cmpt`, `mes_cmpt` | Competencia. |
| `mes_inter`, `dia_semana`, `fin_de_semana` | De `DT_INTER`. |
| `n_diag_sec`, `tiene_diag_sec`, `cap_diag_sec1` | Número de diagnósticos secundarios (`DIAGSEC1`–`9`) y capítulo CIE-10 del primero. |
| `hta`, `diabetes`, `fibrilacion` | Algún diagnóstico secundario en I10–I15, E10–E14 o I48: comorbilidades clínicamente relevantes para el ACV. |

## 10. Hallazgos de la limpieza (`R/03_limpieza.R`)

| # | Hallazgo | Decisión | Justificación | Estado |
|---|----------|----------|---------------|--------|
| 10.1 | Flujo: 528.353 → 527.672 (sin `IDENT = 5`) → 527.665 (`VAL_TOT` > 0) → 527.628 (edad válida). | Registrado en `data/flujo_limpieza.csv`. | — | tomada |
| 10.2 | 43 columnas eliminadas (vacías, constantes, identificadores, campos de esterilización/gestación); `IND_VDRL` tiene dato en 0,079 %. | — | Ver 3.1–3.5. | tomada |
| 10.3 | `uci` (`UTI_MES_TO` > 0) coincide exactamente con `MARCA_UTI` ≠ 00. 21,5 % de las internaciones usan UCI. | Usar `uci` y `UTI_MES_TO`; `MARCA_UTI` es redundante. | — | tomada |
| 10.4 | `MARCA_UCI` (nueva codificación de UCI): 99,99 % en 00. | Eliminar. | Casi constante. | tomada |
| 10.5 | Diagnósticos secundarios: solo 16,4 % tiene alguno; hipertensión 6,9 %, diabetes 2,1 %, fibrilación auricular 0,3 %. | Se conservan las variables, con advertencia. | La prevalencia real de hipertensión en pacientes con ACV es mucho mayor: estas variables reflejan la práctica de codificación, no la comorbilidad real. Va en limitaciones. | tomada |
| 10.6 | `ESPEC`: 92 % clínica, 7 % quirúrgica; otras categorías con < 1.500 casos. `COMPLEX`: 02 (media) 95,7 %, 03 (alta) 4,3 %. `FINANC`: 06 (MAC) 98 %, 04 (FAEC) 2 %. | Agrupar categorías raras de especialidad para modelar. `COMPLEX` y `FINANC` dependen del procedimiento; se conservan con él en el escenario "al alta" (ver 11). | — | tomada |
| 10.7 | `GESTAO` toma valores 1 y 2; el diccionario no dice cuál es estatal y cuál municipal. | Ver 14.2. | — | tomada |
| 10.8 | 37 % de las internaciones ocurre fuera del municipio de residencia; 0,9 % fuera del estado. | Variables `fuera_municipio` y `fuera_uf`. | Refleja la regionalización de la atención del ACV. | tomada |

## 11. Variables proxy (`R/04_proxies.R`, `R/05_modelos.R`)

Partición fija 80/20 (semilla 2026) en `data/particion.rds`: 422.102 registros de entrenamiento y 105.526 de prueba. Todos los modelos se evalúan sobre el mismo conjunto de prueba. Línea base (mediana global): WAPE 77,25 %.

| Variable | Evidencia | Decisión | Estado |
|----------|-----------|----------|--------|
| `VAL_SH`, `VAL_SP`, `VAL_SH_FED`, `VAL_SP_FED`, `VAL_SH_GES`, `VAL_SP_GES` | `VAL_SH + VAL_SP + complementos = VAL_TOT` en el 100 % de los registros (diferencia < R$ 0,01). Correlación de `VAL_SH` con `VAL_TOT`: 0,991. | Eliminar: reconstruyen el costo. | tomada |
| `VAL_UTI`, `VAL_UCI` | Sumar `VAL_UTI` rompe la identidad (78 %): ya está incluido en `VAL_SH`. Correlación 0,859. | Eliminar: es un componente del costo. | tomada |
| `US_TOT` | `US_TOT / VAL_TOT` es la tasa de cambio del mes (0,161–0,202; desviación estándar dentro de cada competencia ≈ 0,00002). Correlación 0,998. | Eliminar: es el costo en otra unidad. | tomada |
| `QT_DIARIAS`, `DIAR_ACOM` | Conteos de diarias pagadas (facturación). Correlación 0,044 y 0,009. | Excluir: son campos de cobro y aportan poco. | tomada |
| `PROC_REA` (y `COMPLEX`, `FINANC`, que dependen de él) | Solo: WAPE 61,5 %. 367 procedimientos; 80,6 % es 0303040149 (tratamiento clínico del ACV), cuyo costo va de R$ 479 (p10) a R$ 4.148 (p90). | Conservar en el escenario "al alta": es un predictor fuerte, pero no reconstruye el costo. | tomada |
| `PROC_SOLIC` | Igual a `PROC_REA` en 95,5 %; solo: WAPE 64,8 %. Se conoce al ingreso. | Conservar en ambos escenarios. | tomada |
| `UTI_MES_TO` (días de UCI), `DIAS_PERM` | Días de UCI solos: WAPE 35,5 %; con `PROC_REA`: 25,7 %. `DIAS_PERM` solo: 71,8 %. Son cantidades de atención, no dinero; la rúbrica pide describir el costo según UCI y días. | Conservar en el escenario "al alta"; medir su aporte por ablación en `R/05_modelos.R`. | tomada |

**Dos escenarios de modelamiento**, para responder "¿podemos anticiparlo?":
- **Al ingreso:** paciente, hospital, municipio, diagnóstico y procedimiento solicitado.
- **Al alta:** además procedimiento realizado, días de estancia, días y tipo de UCI, desenlace, complejidad y financiamiento.

## 12. Modelamiento (`R/05_modelos.R`)

| # | Decisión | Justificación | Estado |
|---|----------|---------------|--------|
| 12.1 | Variable respuesta en escala log; la predicción se devuelve con `exp()`. | `VAL_TOT` es muy asimétrica; `exp` de la media en log estima la mediana condicional, que es la que minimiza el error absoluto (la base del WAPE). | tomada |
| 12.2 | Modelos: regresión lineal (línea base interpretable) y XGBoost. | La clase 17 desaconseja SVM con kernel y KNN con más de 10⁵ filas. | tomada |
| 12.3 | Categorías con menos de 200 casos en entrenamiento se agrupan en "Otro" (procedimientos, especialidad, tipo de UCI, etc.); el volumen de cada hospital se cuenta solo en entrenamiento. | Evita categorías sin datos y fuga de información del conjunto de prueba. | tomada |
| 12.4 | XGBoost: early stopping con 15 % del entrenamiento como validación; luego se reentrena con todo el entrenamiento y el número óptimo de rondas. | El conjunto de prueba no se usa para ajustar nada. | tomada |

### Resultados en prueba (105.526 internaciones)

| Modelo | Escenario | WAPE | MAE (R$) | R² |
|--------|-----------|------|----------|----|
| Regresión lineal (log) | Al ingreso | 62,90 % | 1.520,5 | 0,257 |
| Regresión lineal (log) | Al alta | 33,18 % | 801,9 | 0,390 |
| XGBoost (log) | Al ingreso | 56,11 % | 1.356,2 | 0,368 |
| **XGBoost (log)** | **Al alta** | **12,85 %** | **310,6** | **0,961** |
| XGBoost sin `proc_rea` (ni complejidad/financiamiento) | Al alta | 14,97 % | 361,9 | 0,936 |
| XGBoost sin `dias_perm` | Al alta | 15,20 % | 367,3 | 0,954 |
| XGBoost sin días ni tipo de UCI | Al alta | 41,40 % | 1.000,7 | 0,657 |

| # | Hallazgo | Decisión | Estado |
|---|----------|----------|--------|
| 12.5 | El XGBoost "al alta" cumple la meta (12,85 %). XGBoost supera ampliamente a la regresión lineal en ambos escenarios (interacciones y no linealidades, p. ej. días de UCI × tipo de UCI). | Modelo final: XGBoost "al alta". | tomada |
| 12.6 | Con la información del ingreso el costo no se anticipa bien (WAPE 56 %): lo que más lo determina ocurre durante la internación. | Hallazgo central para la gerente. | tomada |
| 12.7 | Ablación: los días y el tipo de UCI son lo que más aporta (sin ellos el WAPE sube a 41,4 %). `proc_rea` y `dias_perm` aportan ~2 puntos cada uno; sin cualquiera de los dos el modelo queda justo en el límite del 15 %. | Ver 14.1: se conservan, reconociendo que reconstruyen el componente de UCI. | tomada |

## 13. Interpretación SHAP (`R/06_shap.R`)

Muestra de 5.000 internaciones del conjunto de prueba. Aditividad verificada (diferencia máxima 3×10⁻⁵). Costo base: R$ 1.116,6. Escala log: un SHAP de +0,5 multiplica el costo por ≈1,65.

| # | Hallazgo | Para la discusión |
|---|----------|-------------------|
| 13.1 | Importancia: días de UCI 36,3 %; volumen del hospital 11,7 %; procedimiento realizado 11,7 %; días de estancia 10,9 %; especialidad 5,8 %; UF 5,5 %; tipo de UCI 4,3 %. | El costo lo explican sobre todo la intensidad de la atención (UCI, cirugía, estancia) y el hospital. |
| 13.2 | Las variables clínicas del paciente pesan poco: edad 0,8 %, tipo de ACV (`diag3`) 0,5 %, hipertensión 0,1 %, diabetes y fibrilación ≈ 0. | Su efecto pasa por las decisiones de atención (un ACV hemorrágico encarece porque lleva a UCI o cirugía) y SHAP se lo atribuye a esas variables. Además, las comorbilidades están subregistradas (10.5). Asociación ≠ causalidad. |
| 13.3 | Caso de costo alto (observado R$ 22.513; predicho R$ 25.209): 43 años, cama quirúrgica, procedimiento del grupo 04.03 de SIGTAP (cirugía del sistema nervioso), alta complejidad, FAEC, 22 días, sin UCI. Principales aportes: especialidad quirúrgica +1,08, complejidad +0,53, procedimiento +0,43. | El efecto de la cirugía se reparte entre variables correlacionadas (especialidad, complejidad, procedimiento, financiamiento). Está codificado como I64 (no especificado) pese a la neurocirugía: inconsistencia de codificación. |
| 13.4 | Caso de costo bajo (observado R$ 426,70; predicho R$ 420,56): 77 años, I61, tratamiento clínico (grupo 03.03), 4 días, sin UCI, hospital pequeño en AM. Principales aportes: sin UCI −0,39, procedimiento −0,22, volumen bajo −0,13. | — |
| 13.5 | Volumen del hospital: el efecto crece rápido hasta unas 500 internaciones por ACV y luego se estabiliza (SHAP de −0,6 a +0,4). | Consistente con que los hospitales grandes son centros de referencia que reciben casos más complejos; asociación, no efecto causal. |

## 14. Decisiones finales (4 de diciembre)

| # | Hallazgo | Decisión | Estado |
|---|----------|----------|--------|
| 14.1 | Tarifa diaria de UCI casi fija por tipo: en el código 75 (95.751 internaciones) el 82,3 % paga exactamente R$ 600/día; código 76: R$ 700. `VAL_UTI` es el 44,5 % del gasto total. | Se conservan días y tipo de UCI: no reconstruyen la variable respuesta (solos, WAPE 35,5 %) y son una característica de la internación. Se reconoce en el documento que reconstruyen el componente de UCI y se reporta la ablación (sin ellos, WAPE 41,4 %).  | tomada |
| 14.2 | `GESTAO` = 1 o 2; el diccionario dice "estatal o municipal" sin indicar cuál es cuál. | Se reporta como tipo de gestión 1/2 con esa nota (importancia SHAP 1,1 %). | tomada |
| 14.3 | Procedimientos de los casos SHAP (SIGTAP): 04.03.07.017-1, tratamiento del ACV isquémico agudo con trombectomía mecánica; 03.03.04.007-6, tratamiento conservador de la hemorragia cerebral. El caso con trombectomía está codificado como I64 en vez de I63. | Incluido en la discusión como ejemplo de inconsistencia de codificación. | tomada |
| 14.4 | Por decil de costo, el modelo final sobreestima las internaciones baratas (D1: +14,2 %) y subestima las de costo medio y alto; WAPE de 22,8 % en D1 y 10,9 % en D10. Gasto total en prueba: −1,88 % (al alta), −29,0 % (al ingreso). | El −29 % se explica porque exp(predicción en log) estima la mediana; se documenta como limitación (corrección de *smearing* como trabajo futuro). | tomada |
| 14.5 | Fuentes externas (CNES, IBGE) no integradas. | Trabajo futuro. | tomada |
