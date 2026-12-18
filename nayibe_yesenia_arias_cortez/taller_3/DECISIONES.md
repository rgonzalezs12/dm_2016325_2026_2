# Bitácora de decisiones · Taller 3

Cada entrada: fecha, decisión, evidencia y justificación. Esta bitácora alimenta el informe.

---

## 2026-11-28 · Lenguaje: R con microdatasus
- **Decisión:** todo el taller se hace en R, con `microdatasus` para la descarga y `arrow` para Parquet.
- **Evidencia:** el enunciado (sección 3.3) permite `microdatasus` (R) o `PySUS` (Python).
- **Justificación:** `fetch_datasus()` descarga y lee los `.dbc` del SIH-RD en un solo paso, y el resto del análisis (Quarto, SHAP con `shapviz`) se puede hacer en el mismo lenguaje.

## 2026-11-28 · Descarga un archivo a la vez y filtro inmediato de I50
- **Decisión:** `01_descarga.R` baja cada UF-mes por separado, filtra `DIAG_PRINC` que empieza por `I50` y guarda solo eso en `data/raw_i50/RD_<UF>_<año>_<mes>.parquet`.
- **Evidencia:** son 27 UF × 24 meses = 648 archivos; los de SP superan con facilidad las 200 000 filas y más de 100 columnas.
- **Justificación:** no hace falta conservar los archivos completos y así nunca se carga más de un UF-mes en memoria (CLAUDE.md, reglas 1 y 5).

## 2026-11-28 · Población: CID que empieza por I50, sin las exclusiones de la CIE-10
- **Decisión:** se toman `I500`, `I501`, `I509` (y cualquier otro código `I50*`). No se incluyen I11.0, I13.-, I97.1, P29.0 ni O75.4.
- **Evidencia:** son las exclusiones explícitas de I50 en la CIE-10.
- **Justificación:** esas insuficiencias cardíacas tienen otro origen (hipertensiva, renal, poscirugía, neonatal, obstétrica) y el filtro por prefijo ya las deja fuera.

## 2026-11-28 · Columnas guardadas como texto en la capa cruda
- **Decisión:** en `data/raw_i50/` todas las columnas se guardan como texto, más la columna `UF_ARCHIVO`.
- **Evidencia:** `read.dbc` puede devolver una columna como factor en un estado y como número en otro, y eso rompe la lectura conjunta de los Parquet.
- **Justificación:** el esquema queda igual en los 648 archivos. Los tipos y la decodificación (`process_sih`) se hacen en `02_limpieza`, donde se pueden documentar.

## 2026-11-28 · Archivos por mes de competencia
- **Decisión:** se descarga por mes de competencia (procesamiento), como los publica DATASUS.
- **Justificación:** eso hace que aparezcan internaciones con `DT_INTER` de 2023. Se cuantifica y se decide qué hacer en `02_limpieza`.

## 2026-11-29 · Reparar textos que no son UTF-8 válido antes de escribir el Parquet
- **Decisión:** en `01_descarga.R`, antes de `write_parquet`, los valores de texto que no son UTF-8 válido se convierten de latin1 a UTF-8 (`iconv`, con `?` como reemplazo si aun así falla). Los valores válidos no se tocan.
- **Evidencia:** en la primera corrida fallaron 98 UF-mes con el error de arrow `input string … is invalid UTF-8`. En PR 2024-01, el único valor inválido entre las 1587 filas I50 estaba en `AUD_JUST` ("LIBERADO PEL?O MEDICO AUDITOR"), un campo de texto libre del auditor.
- **Justificación:** sin la conversión se perdía el UF-mes completo por un solo carácter. `AUD_JUST` es un campo administrativo que no entra al modelo, así que el reemplazo no afecta el análisis. Los UF-mes fallidos se reintentaron con el script corregido.

## 2026-11-29 · Hay registros con el CID de tres caracteres "I50"
- **Decisión:** se conservan. El filtro por prefijo `I50` ya los incluye.
- **Evidencia:** en AC 2024-01 aparecen I500 = 21, I509 = 17 e I50 = 7.
- **Justificación:** son insuficiencia cardíaca sin subcategoría. En `02_limpieza` se tratan como "no especificada" (equivalente a I50.9) o como su propia categoría, y se documenta.

## 2026-11-30 · Completitud: se usa el último intento de cada UF-mes del log
- **Decisión:** `02_limpieza.R` deduplica `data/log_descarga.csv` por (uf, año, mes) y se queda con la última fila (el último intento). Además cuenta las filas reales de cada Parquet y las compara con `filas_i50` del log.
- **Evidencia:** el log tiene 782 filas (130 de intentos fallidos que luego se reintentaron) para 648 UF-mes distintos. El último intento es "ok" en los 648, existen los 648 Parquet y en los 648 el conteo del Parquet coincide con el log. Se revisaron 28.819.891 registros del SIH-RD, de los cuales 419.557 son I50. Tablas: `data/limpieza/completitud_uf_mes.csv` y `log_descarga_ultimo_intento.csv`.
- **Justificación:** es la prueba de que están los 27 estados × 24 meses (sección 4.1) sin contar dos veces los reintentos.

## 2026-11-30 · Columnas: cuáles se conservan
- **Decisión:** de las 114 columnas se eliminan 26 vacías o constantes, 11 casi constantes (≥ 99,9 % con el mismo valor), 11 identificadores o campos administrativos y 5 que no aplican o son redundantes. `N_AIH` queda solo como llave, `IDENT` se usa para consolidar las AIH repetidas y luego se elimina, y las 9 candidatas a proxy se separan en otro archivo. El detalle por columna está en `data/limpieza/perfil_columnas.csv`.
  - Vacías o constantes: `UTI_MES_IN/AN/AL`, `UTI_INT_IN/AN/AL`, los 9 `VAL_*` descontinuados (`VAL_SADT`, `VAL_RN`, `VAL_ACOMP`, `VAL_ORTP`, `VAL_SANGUE`, `VAL_SADTSR`, `VAL_TRANSP`, `VAL_OBSANG`, `VAL_PED1AC`), `DIAG_SECUN`, `NATUREZA`, `RUBRICA`, `TOT_PT_SP`, `CID_NOTIF`, `GESTRISCO`, `SEQ_AIH5`, `GESTOR_DT`, `INFEHOSP`, `CID_ASSO`, `CID_MORTE`.
  - Casi constantes: `UTI_INT_TO`, `IND_VDRL`, `HOMONIMO`, `NUM_FILHOS`, `INSTRU`, `CONTRACEP1`, `CONTRACEP2`, `CBOR`, `CNAER`, `VINCPREV`, `MARCA_UCI`.
  - Identificadores o administrativos: `CGC_HOSP`, `CNPJ_MANT`, `CPF_AUT`, `GESTOR_CPF`, `SEQUENCIA`, `REMESSA`, `CEP`, `AUD_JUST`, `SIS_JUST`, `INSC_PN`, `NUM_PROC`.
  - No aplican o redundantes: `ETNIA` (detalle de raza indígena, 99,9 % sin dato), `FAEC_TP` (solo se llena con `FINANC` = FAEC), `NASC` (la edad sale de `IDADE`; se usa solo para controlarla), `COD_IDADE` (se consume al calcular la edad), `UF_ARCHIVO` (pasa a llamarse `uf`).
- **Evidencia:** perfil de las 419.557 filas: porcentaje vacío, número de valores distintos y peso del valor más frecuente. Los `VAL_*` descontinuados valen 0 en todas las filas.
- **Justificación:** una columna sin variación no puede explicar el costo; los identificadores permitirían "memorizar" registros y no generalizan; los campos de planificación familiar y gestación no aplican a insuficiencia cardíaca. Los diagnósticos secundarios (`DIAGSEC1-9`, `TPDISEC1-9`) se conservan aunque estén casi vacíos en las posiciones altas, porque con ellos se construyen en `03_variables` la presencia y el capítulo del diagnóstico secundario.

## 2026-11-30 · Las proxies del costo se guardan aparte
- **Decisión:** `VAL_SH`, `VAL_SP`, `VAL_UTI`, `VAL_UCI`, `VAL_SH_FED`, `VAL_SP_FED`, `VAL_SH_GES`, `VAL_SP_GES` y `US_TOT` no van en `data/i50_limpio.parquet`. Quedan en `data/i50_proxies.parquet` (con `N_AIH` y `VAL_TOT`) solo para mostrar la evidencia en `03_variables`.
- **Evidencia preliminar:** `VAL_TOT = VAL_SH + VAL_SP` en el 99,86 % de las filas; `VAL_TOT / US_TOT` está entre 4,95 y 6,20 (la tasa de cambio). La evidencia formal (relación exacta, correlación, modelo con y sin) se presenta en `03_variables`.
- **Justificación:** el enunciado (4.3) exige que el modelo final no use variables que reconstruyen el costo. Separarlas desde la limpieza evita que entren al modelo por descuido, y aun así se puede documentar por qué se quitan. `QT_DIARIAS`, `DIAS_PERM`, `UTI_MES_TO`, `PROC_REA`, `COMPLEX`, `MORTE` y `COBRANCA` se dejan en la base limpia: su uso se decide en `03_variables`.

## 2026-11-30 · Decodificación de las categóricas
- **Decisión:** se decodifican `SEXO`, `RACA_COR`, `CAR_INT`, `ESPEC`, `COMPLEX`, `FINANC`, `GESTAO`, `MARCA_UTI`, `COBRANCA`, `REGCT`, `DIAG_PRINC` y `TPDISEC1-9` con etiquetas en español tomadas de las tablas de DATASUS (las mismas que usa `microdatasus::process_sih`). Se agregan `cobranca_grupo` (alta, permanencia, transferencia, óbito, cierre administrativo), `nat_jur_grupo` (primer dígito de la naturaleza jurídica de la tabla CONCLA: administración pública, entidad empresarial, sin fines de lucro), `uf` y `region`. `MORTE` pasa a lógica. Los códigos de procedimiento (`PROC_REA`, `PROC_SOLIC`), municipios y `CNES` se conservan como código. `GESTOR_TP` se deja como código porque no hay tabla oficial de etiquetas.
- **Evidencia:** el script informa cualquier código sin etiqueta; en la corrida final no quedó ninguno (los `0` de `TPDISEC` significan "sin dato" y pasan a NA). Valores de `SEXO` = 0/9 y `RACA_COR` = 99 (sin información) pasan a NA; en esta población no aparece ninguno.
- **Justificación:** el informe y el modelo necesitan categorías interpretables. `uf` sale del nombre del archivo, que es la UF del hospital que cobró.
- **`I50` sin subcategoría:** se deja como categoría propia ("I50 sin subcategoría", 13.402 filas) en vez de fusionarla con I50.9, porque puede reflejar una práctica de codificación del hospital y eso puede asociarse al costo.

## 2026-11-30 · Edad en años
- **Decisión:** `edad_anos` = `IDADE` si `COD_IDADE` = 4 (años); `IDADE`/12 si es 3 (meses); `IDADE`/365,25 si es 2 (días); 100 + `IDADE` si es 5 (más de 100 años).
- **Evidencia:** 416.649 en años, 1.689 en meses, 479 en días y 740 con código 5 (100 a 120 años). Contra la edad calculada con `NASC` y `DT_INTER`, 419.542 coinciden exactamente y 15 difieren en un año (redondeo del cumpleaños); ninguna difiere más. Hay 5.300 menores de 18 años y 113 mayores de 105.
- **Justificación:** el código 5 no significa "edad desconocida" sino centenas; sin esta corrección habría 740 "bebés" que en realidad tienen más de 100 años. Los mayores de 105 se conservan porque `NASC` los confirma.

## 2026-11-30 · Fechas y permanencia
- **Decisión:** las fechas se dejan como están; no se corrige ni elimina ninguna fila por fechas.
- **Evidencia:** no hay fechas vacías ni inválidas, ninguna `DT_SAIDA` anterior a `DT_INTER` y ninguna posterior al mes de competencia. `DIAS_PERM` = `DT_SAIDA` − `DT_INTER` en todas las AIH principales (419.482). Las 75 filas que no cumplen son todas tramos de larga permanencia (`IDENT` = 5), donde `DIAS_PERM` cuenta solo los días de ese tramo; tras consolidarlas (decisión siguiente) la igualdad se cumple en el 100 % de las filas.
- **Internaciones de 2023:** 12.584 internaciones (3,0 %) tienen `DT_INTER` en 2023 porque se cobraron en una competencia de 2024. Se conservan y se marcan con `inter_antes_2024`. Ninguna es anterior a 2023.
- **Justificación:** la población del taller se define por los archivos 2024-2025, que van por mes de competencia; una internación de diciembre de 2023 cobrada en enero de 2024 es parte de ese gasto. Simétricamente, las internaciones de finales de 2025 que se cobren en 2026 no están (limitación para el informe).

## 2026-11-30 · N_AIH repetidos: se consolidan las AIH de larga permanencia
- **Decisión:** la unidad es la AIH, así que se deja una fila por `N_AIH`. Las AIH con varios registros se suman: valores, diarias y días de UCI se suman; `DT_INTER` es la más antigua, `DT_SAIDA` la última y `DIAS_PERM` se recalcula; paciente, hospital y procedimiento vienen del registro principal (`IDENT` = 1); desenlace (`COBRANCA`, `MORTE`) y competencia, del último tramo. Se agregan `registros_aih` y `larga_permanencia`. Las 4 AIH que solo tienen tramos de continuación (su registro principal es de 2023 y no está en la descarga) se excluyen.
- **Evidencia:** 111 filas comparten `N_AIH` (40 AIH). No hay filas idénticas: son 37 registros principales y 74 continuaciones de larga permanencia (`IDENT` = 5), cada una con el valor y los días de un mes. Ejemplo: la AIH 3124151574137 (MG) tiene 4 tramos de jul. a nov. de 2024 que suman R$ 9.671,50 y 122 días. Además hay 1 AIH con un único tramo `IDENT` = 5. Detalle en `data/limpieza/aih_repetidas.csv`.
- **Justificación:** borrar los tramos subestimaría el costo final de las estancias más largas, y tratarlos como internaciones distintas contaría dos veces al mismo paciente. Las AIH sin registro principal tienen el costo incompleto (falta lo cobrado en 2023), por eso no se usan. El efecto es mínimo (78 filas de 419.557), pero la regla queda documentada.

## 2026-11-30 · VAL_TOT: costos cero y extremos
- **Decisión:** se excluyen las 3 AIH con `VAL_TOT` = 0. Los valores extremos se conservan y se marcan con `val_tot_extremo` (fuera de la valla de Tukey Q1 − 3·IQR / Q3 + 3·IQR calculada sobre log(`VAL_TOT`)).
- **Evidencia:** no hay `VAL_TOT` nulos ni negativos. Las 3 AIH en cero son de MG, con `VAL_SH` = `VAL_SP` = 0 y procedimientos 0303170131/0303170140. La distribución es muy asimétrica: mediana R$ 912, media R$ 2.494, p99 R$ 24.215, máximo R$ 126.553, asimetría 7,1 (0,7 en escala log). El 1 % más caro concentra el 17 % del gasto. La valla de Tukey en reales marcaría 42.953 AIH (10 %) como atípicas, algo que no tiene sentido en una distribución tan sesgada; en escala log marca 2.585 por arriba (> R$ 31.148) y 173 por abajo (< R$ 43). La cola alta tiene mediana de 16 días y 71 % con UCI; la cola baja (< p1, R$ 52) corresponde en un 92 % a un solo procedimiento (0301060088, por revisar en SIGTAP en `03_variables`), con 31 % de estancias de 0 días.
- **Justificación:** una AIH de costo cero no informa el costo que se quiere predecir. Los extremos son pagos reales con explicación clínica (UCI, estancias largas, alta complejidad); quitarlos haría que el modelo subestime justo los casos que más pesan en el WAPE, que se calcula sobre la suma de los costos. La asimetría sugiere modelar en escala log en `05_modelos`. Resumen en `data/limpieza/resumen_val_tot.csv`.

## 2026-11-30 · Resultado de la limpieza
- **Flujo:** 419.557 registros I50 → 419.541 sin las AIH sin registro principal → 419.482 AIH únicas tras consolidar → **419.479 AIH** sin costo cero (`data/limpieza/flujo_registros.csv`).
- **Salidas:** `data/i50_limpio.parquet` (419.479 × 60, sin proxies) y `data/i50_proxies.parquet` (419.479 × 11).
- **Faltantes:** solo en los diagnósticos secundarios (`DIAGSEC1` falta en el 83,5 %: solo el 16,5 % de las AIH registra un diagnóstico secundario). Ninguna otra columna tiene faltantes.

---

# Paso 3 · Construcción de variables e identificación de proxies (`03_variables.R`)

## 2026-11-30 · Partición train/test antes de cualquier ajuste
- **Decisión:** 80 % train / 20 % test, estratificada por decil de `VAL_TOT`, con semilla 2016325. La columna `particion` queda en `data/i50_modelo.parquet` y la usan todos los pasos siguientes.
- **Evidencia:** train 335.580 AIH (media R$ 2.490, mediana R$ 912, p99 R$ 24.132); test 83.899 (media R$ 2.510, mediana R$ 912, p99 R$ 24.525). Tabla: `data/variables/particion_resumen.csv`.
- **Justificación:** el perfil de hospital y los modelos de evidencia de proxies ya se "ajustan" con datos, así que la partición tiene que existir antes. Estratificar por costo garantiza que la cola alta, que pesa mucho en el WAPE, esté en las dos partes en la misma proporción. El test no se usa en este paso para nada.

## 2026-11-30 · Variables del paciente, del tiempo y del lugar
- **Decisión:** `grupo_edad` (0-17, 18-39, 40-59, 60-69, 70-79, 80-89, 90+), `anio_inter`, `mes_inter`, `dia_semana_inter` y `fin_semana_inter` (de `DT_INTER`), `fuera_municipio` (`MUNIC_RES` ≠ `MUNIC_MOV`), `fuera_uf` y `extranjero` (`NACIONAL` ≠ 010). Las categorías con menos de 200 AIH en train se agrupan en "Otros" (`espec_g`, `regct_g`).
- **Evidencia:** 30,2 % de las internaciones ocurren fuera del municipio de residencia y 0,8 % fuera de la UF; 22,9 % empiezan en fin de semana. El grupo más grande es 70-79 años (112.502 AIH).
- **Justificación:** son las variables que pide la sección 4.2. Los cortes de edad separan a los niños (otra fisiopatología) y dan más detalle en la vejez, donde está la mayor parte de los casos. Agrupar niveles raros evita que un modelo vea en test una categoría que no vio al entrenar.

## 2026-11-30 · Diagnósticos secundarios
- **Decisión:** `n_diag_sec`, `tiene_diag_sec`, `cap_diag_sec1` (capítulo CIE-10 del primer diagnóstico secundario registrado) y banderas de comorbilidades frecuentes en insuficiencia cardíaca en cualquiera de las 9 posiciones: hipertensión (I10-I15), diabetes (E10-E14), enfermedad renal (N17-N19), neumonía (J12-J18), EPOC (J44), fibrilación auricular (I48), choque (R57), insuficiencia respiratoria (J96) y cardiopatía isquémica (I20-I25). `dsec_adquirido` marca si algún diagnóstico secundario se adquirió durante la internación (`TPDISEC` = 2).
- **Evidencia:** solo el 16,5 % de las AIH registra un diagnóstico secundario; el capítulo más común es IX (circulatorio). Mediana de `VAL_TOT` en train con y sin la comorbilidad: choque R$ 2.613 vs R$ 907; renal R$ 1.687 vs R$ 904; cardiopatía isquémica R$ 1.556 vs R$ 908 (`data/variables/comorbilidades.csv`). 34 códigos con formato inválido pasan a NA.
- **Justificación:** las comorbilidades graves (choque, falla renal) son una explicación clínica razonable de internaciones más caras. Limitación para el informe: el registro es incompleto (83,5 % sin diagnóstico secundario), así que "sin diagnóstico secundario" no significa "sin comorbilidad". `dsec_adquirido` es una complicación ocurrida en la internación, por eso va solo en el conjunto "al alta".

## 2026-11-30 · Procedimiento realizado agrupado
- **Decisión:** `PROC_REA` (358 códigos) se deja como categoría propia cuando tiene al menos 200 AIH en train y el resto se agrupa por grupo de la tabla SIGTAP (2 primeros dígitos: clínico, quirúrgico, trasplantes…) → `proc_rea_g` (20 niveles). Igual para `PROC_SOLIC` → `proc_solic_g`. Se agregan `grupo_proc_rea`, `proc_quirurgico` y `proc_cambio` (realizado ≠ solicitado).
- **Evidencia:** 92,8 % de las AIH tienen el mismo procedimiento, 0303060212 (tratamiento de la insuficiencia cardíaca), con mediana de R$ 920. Los quirúrgicos son pocos pero muy caros (0406010609: mediana R$ 58.186). 6,4 % de las AIH cambia de procedimiento.
- **Justificación:** con cientos de códigos raros un modelo memoriza; agrupar por la jerarquía oficial conserva la diferencia clínica y quirúrgica. Pendiente para el informe: poner el nombre SIGTAP de los procedimientos más frecuentes.

## 2026-11-30 · Hospital: perfil calculado con train y camas del CNES
- **Decisión:** (a) `hosp_aih_anio` (AIH I50 por año del hospital) y `hosp_pct_uti` (% de AIH del hospital con UCI, suavizado hacia la media nacional con 20 AIH ficticias), calculados **solo con train** y sin usar el costo. (b) Del CNES-LT de diciembre de 2024 (mitad del periodo, descargado con `microdatasus`, 27 archivos): `camas_sus`, `camas_uti_sus` (códigos de cama 74-86 y 51-52), `hosp_tiene_uti` y `tipo_establecimiento` (`TP_UNID`).
- **Evidencia:** 3.937 hospitales; 49 no tienen AIH en train y reciben volumen 0 y el % de UCI nacional. El 99,96 % de las AIH (3.924 hospitales) se encuentra en el CNES; las 164 restantes quedan con camas NA. Mediana: 126 camas SUS y 18 camas de UCI.
- **Justificación:** el hospital es una de las fuentes de variación del costo que pide la pregunta del taller, y el CNES suma puntos (4.2). Calcular el perfil solo con train evita que información del test entre al modelo. Un solo mes del CNES es una aproximación: las camas cambian poco en dos años. La codificación del hospital con el costo (*target encoding*) se deja para `05_modelos`, dentro de train.

## 2026-11-30 · Municipio: población del IBGE
- **Decisión:** `pob_mun_res` y `pob_mun_hosp` con la población estimada 2024 del IBGE (tabla 6579, API de agregados), unida por los 6 primeros dígitos del código IBGE.
- **Evidencia:** las 419.479 AIH encuentran la población de los dos municipios. Archivo: `data/externos/pob_municipios_2024.csv`.
- **Justificación:** el tamaño del municipio aproxima el acceso a hospitales de mayor complejidad.

## 2026-11-30 · Proxies en dinero: se excluyen todas
- **Decisión:** `VAL_SH`, `VAL_SP`, `VAL_UTI`, `VAL_UCI`, `VAL_SH_FED`, `VAL_SP_FED`, `VAL_SH_GES`, `VAL_SP_GES`, `US_TOT` y los 9 `VAL_*` descontinuados quedan fuera del modelo.
- **Evidencia** (`data/variables/proxies_*.csv`):
  - Relación exacta: `VAL_TOT = VAL_SH + VAL_SP` en el 99,86 % de las AIH; `VAL_TOT / US_TOT` está entre 4,95 y 6,20 en el 100 % (es la tasa de cambio). `VAL_UTI` está dentro de `VAL_SH` (97,7 %) y explica el 40,3 % del gasto total.
  - Correlación con `VAL_TOT` (train): `US_TOT` 0,998, `VAL_SH` 0,991, `VAL_SP` 0,744, `VAL_UTI` 0,650.
  - Modelo con y sin (regresión de log(`VAL_TOT`) evaluada en una validación dentro de train): base de ingreso WAPE 59,0 %; + `US_TOT` 4,3 %; + `VAL_SH` 4,8 %; + `VAL_SP` 22,4 %; + `VAL_UTI` 41,4 %. Al conjunto "al alta" (25,7 %) agregarle `VAL_SH` + `VAL_SP` lo baja a 1,7 %.
  - `VAL_UCI`, `VAL_*_FED` y `VAL_*_GES` son distintos de 0 en menos del 0,15 % de las AIH y no cambian el WAPE; los 9 `VAL_*` descontinuados son 0 en todas las AIH.
- **Justificación:** son el costo mismo, una parte de él o el costo en dólares. Un modelo con ellas "predice" sumando la factura, lo que el enunciado (4.3 y 7) declara inválido. Las casi vacías se excluyen por la misma razón (son dinero) aunque no aporten.

## 2026-11-30 · Variables de uso y desenlace: cuáles se conservan
- **Decisión:**
  - **Se conservan** (solo en el conjunto "al alta"): `DIAS_PERM`, `UTI_MES_TO`, el tipo de UCI (`MARCA_UTI` agrupado), `PROC_REA` agrupado, `COMPLEX` y el desenlace (`COBRANCA` agrupado en alta, permanencia, transferencia, óbito, cierre).
  - **Se excluyen:** `QT_DIARIAS` y `DIAR_ACOM` (diarias facturadas: cantidades de cobro, no clínicas, y redundantes con `DIAS_PERM`) y `MORTE` (idéntica a `COBRANCA` = óbito en el 100 % de las AIH).
- **Evidencia:** ninguna está en reales. `UTI_MES_TO` es la que más se acerca a reconstruir una parte del costo: `VAL_UTI` > 0 si y solo si `UTI_MES_TO` > 0, y en el 80 % de las AIH con UCI `VAL_UTI` = días de UCI × la tarifa diaria del tipo de UCI (R$ 600 adulto II, R$ 700 tipo III, R$ 800 coronaria). Aun así, agregarla a la base baja el WAPE a 29,2 %, lejos del 4-5 % de las proxies en dinero: dice cuánto se usó, no cuánto se cobró en total. `DIAS_PERM` lo baja a 54,8 %, `PROC_REA` a 58,0 %, `COBRANCA` a 58,0 %. `QT_DIARIAS` + `UTI_MES_TO` = `DIAS_PERM` en el 73,8 % de las AIH; `QT_DIARIAS` tiene correlación 0,05 con el costo.
- **Justificación:** la pregunta del taller pide predecir el costo "a partir de las características … de la propia internación"; los días, la UCI, el procedimiento y el desenlace son esas características. Se conocen solo al cerrar la AIH, así que el modelo con ellas sirve para estimar o auditar el costo de una internación terminada (presupuesto, cobros atípicos), no para anticiparlo al ingreso. Por eso se construyen **dos conjuntos** y en `05_modelos` se comparan:
  - **ingreso** (41 variables): paciente, tiempo, lugar, diagnóstico principal, procedimiento solicitado, comorbilidades, hospital y municipio. Responde "¿se puede anticipar?".
  - **alta** (57 variables): ingreso + permanencia, UCI, procedimiento realizado, complejidad, financiamiento, desenlace y complicaciones. Es el candidato a modelo final para la meta de WAPE < 15 %.
- **Advertencia para el informe:** con `UTI_MES_TO` y el tipo de UCI el modelo aprende en parte la tabla de tarifas del SUS. Es legítimo (son cantidades de atención, no dinero), pero hay que decirlo y mostrar su peso en SHAP en `06_shap`.

## 2026-11-30 · Salida del paso 3
- `data/i50_modelo.parquet`: 419.479 AIH × 63 columnas (`N_AIH`, `particion`, `CNES` como identificador, `DT_INTER`, `VAL_TOT`, `log_val_tot` y los 57 predictores). El script se detiene si alguna proxy en dinero, `QT_DIARIAS`, `DIAR_ACOM`, `MORTE` o `val_tot_extremo` (derivada del objetivo) llega a esa base.
- Faltantes: solo las camas del CNES (164 AIH, 0,04 %).
- La lista de predictores de cada conjunto está en `data/variables/conjuntos_variables.csv`.

## 2026-11-30 · Conjunto de variables del modelo final: "al alta"
- **Decisión:** el modelo final de `05_modelos` usa el conjunto **al alta** (57 variables). El conjunto **al ingreso** (41) se entrena solo como comparación, para responder si el costo se puede anticipar.
- **Evidencia:** con regresión lineal, el WAPE de validación es 59,0 % al ingreso y 25,7 % al alta; las proxies en dinero lo bajan a 4-5 % (`data/variables/proxies_modelo_con_sin.csv`).
- **Justificación:** decisión de la estudiante. La pregunta del taller incluye las características de la propia internación, y los días, la UCI, el procedimiento y el desenlace son cantidades de atención, no dinero. Limitación para el informe: el modelo estima el costo de una internación ya cerrada, no al momento del ingreso.

---

# Paso 4 · Análisis descriptivo (`04_descriptivo.R`)

## 2026-11-30 · Qué se describe con toda la población y qué solo con train
- **Decisión:** los conteos (por año, mes, estado y región), el perfil de los pacientes y los faltantes se describen con **toda la población** (419.479 AIH). Todo lo que usa `VAL_TOT` (distribución, extremos, costo por grupo) se calcula **solo con train** (335.580 AIH).
- **Evidencia:** la partición estratificada deja entre el 78,3 % y el 80,4 % de cada UF en train (`data/descriptivo/particion_por_uf.csv`), así que las dos miradas describen la misma población.
- **Justificación:** contar internaciones no ajusta nada y la sección 4.4 pide caracterizar la población de estudio; en cambio, mirar el costo del test podría influir en decisiones de modelado (transformaciones, agrupaciones, umbrales) y filtrar información. El test queda intacto para `05_modelos`.

## 2026-11-30 · Dos fechas para contar: competencia e internación
- **Decisión:** las internaciones por año y mes se muestran por mes de competencia (cobro, que define los 24 archivos) y por mes de `DT_INTER`.
- **Evidencia:** por competencia, 205.370 AIH en 2024 y 214.109 en 2025 (entre 15.809 y 19.926 por mes). Por fecha de internación aparecen 12.568 de 2023 (3,0 %) y los últimos meses caen: diciembre de 2025 tiene 8.407 internaciones contra unas 17.000 de un mes normal, porque muchas se cobrarán en 2026. Hay estacionalidad de invierno: en 2024 julio y agosto están 12 % por encima del mes promedio y febrero 11 % por debajo (`internaciones_mes.csv`, `estacionalidad_2024.csv`).
- **Justificación:** sin esta distinción, la caída de finales de 2025 parecería una baja real de casos. Es un efecto del corte de los datos (limitación para el informe).

## 2026-11-30 · Tasas por estado con la población del IBGE
- **Decisión:** además del conteo, se reporta la tasa de internaciones por 100.000 habitantes por año, con la población IBGE 2024 sumada por UF. El estado es el del hospital que cobró. Un municipio sin estimación 2024 (Boa Esperança do Norte, MT, creado en 2023) se omite del total.
- **Evidencia:** tasa nacional de 98,7; va de 42,9 (AC) a 165,5 (PR). Por región, el Sur (140,1) casi duplica al Norte (77,2) (`internaciones_uf.csv`, `internaciones_region.csv`).
- **Justificación:** SP tiene más AIH solo porque tiene más habitantes; la tasa permite comparar estados. Las diferencias pueden reflejar acceso a hospitales y no solo la frecuencia de la enfermedad (asociación, no causalidad). La internación fuera de la UF es el 0,8 %, así que usar la UF del hospital casi no cambia la tasa.

## 2026-11-30 · Distribución de VAL_TOT: se describe en escala log y los extremos se conservan
- **Decisión:** el costo se grafica en escala logarítmica, los diagramas de caja se muestran sin puntos atípicos (los extremos se cuantifican aparte) y los extremos se conservan, como se decidió en `02_limpieza`.
- **Evidencia (train):** media R$ 2.490, mediana R$ 912, media geométrica R$ 1.289, desviación estándar R$ 5.302 (CV 213 %), asimetría 7,1 y curtosis 68 en reales, pero 0,7 y 2,9 en log. Entre el p5 y el p25 el costo casi no cambia (R$ 699 a R$ 725): es el valor de la tarifa del tratamiento clínico. El 1 % más caro se lleva el 17 % del gasto y el 10 % más caro el 54 % (Gini 0,60). La valla de Tukey en log (k = 3) marca 2.054 extremos altos (> R$ 31.114, 0,6 % de las AIH y 12,8 % del gasto; 60 % quirúrgicas, 56 % con UCI) y 134 bajos (< R$ 43). La valla clásica en reales marcaría el 14,9 % de las AIH (`val_tot_*.csv`).
- **Justificación:** en reales la gráfica sería una sola barra pegada al cero; en log se ve la forma real. Los extremos altos tienen explicación clínica (cirugía, UCI) y pesan mucho en el WAPE: quitarlos haría al modelo ciego justo donde más importa.

## 2026-11-30 · Hallazgos sobre el costo que orientan el modelado
- **UCI:** el 20,2 % de las AIH usa UCI y se lleva el 59,4 % del gasto (mediana R$ 4.917 contra R$ 804 sin UCI). La UCI adulto tipo II es la más común (56.000 AIH en train).
- **Permanencia:** el costo crece con los días (Spearman 0,59): mediana de R$ 715 con 1-2 días y de R$ 4.558 con más de 30. Dentro de cada tramo de días, la UCI multiplica el costo (`04_costo_permanencia_uti.png`).
- **Desenlace:** las que terminan en óbito cuestan más (mediana R$ 1.439, 44 % con UCI) que las altas (R$ 863); las transferencias cuestan menos (R$ 771), porque el resto del costo queda en la AIH del otro hospital.
- **Procedimiento:** las quirúrgicas son el 1,4 % de las AIH y el 13,5 % del gasto (mediana R$ 21.274).
- **Hospital frente a estado:** el hospital explica el 27 % de la varianza de log(`VAL_TOT`) (eta², hospitales con ≥ 30 AIH) y la UF solo el 1,2 %. El costo medio por hospital va de R$ 701 (p10) a R$ 3.978 (p90), y se correlaciona con el % de AIH del hospital con UCI (Spearman 0,89). Los hospitales sin camas de UCI en el CNES cobran casi siempre la tarifa básica (mediana R$ 723).
- **Paciente:** edad mediana 69 años (74 % con 60 o más), 52,6 % hombres. El costo baja con la edad (mediana R$ 1.396 en menores de 18 y R$ 803 en 90+) y casi no cambia por sexo o raza.
- **Estabilidad en el tiempo:** la mediana mensual del costo se mueve entre R$ 888 y R$ 938 en los 24 meses; no hay un cambio de tarifa que obligue a separar los años.
- **Consecuencia para `05_modelos`:** conviene modelar en log, usar un modelo que capture interacciones (UCI × días) y codificar el hospital (CNES) con el costo dentro de train (validación cruzada), porque es la fuente de variación más fuerte después de la UCI y los días.

## 2026-11-30 · Faltantes: no se imputa nada
- **Decisión:** no se imputa. Los diagnósticos secundarios faltantes ya están como la categoría "Sin diagnóstico secundario"; las camas del CNES que faltan (164 AIH, 0,04 %) se dejan como NA para que el modelo las trate (el boosting maneja NA) o se codifican como categoría propia en `05_modelos`.
- **Evidencia:** de las 114 columnas crudas, 95 no tienen vacíos, 7 están vacías en más del 99,9 % (eliminadas en `02_limpieza`) y 12 tienen entre 0 y 99,9 % (sobre todo `DIAGSEC1-9` y CNPJ). En la base de modelamiento solo faltan las camas del CNES. El 83,5 % de las AIH no registra diagnóstico secundario, y el porcentaje que sí lo registra va del 1 % al 54,5 % según la UF. Las AIH sin diagnóstico secundario cuestan algo menos (mediana R$ 875 contra R$ 1.151). Las 126 AIH de train sin camas CNES son baratas (mediana R$ 723) (`faltantes_*.csv`, `04_faltantes.png`).
- **Justificación:** la enorme diferencia entre estados muestra que registrar el diagnóstico secundario es una práctica de codificación, no la ausencia de comorbilidades; imputarlo inventaría información. Las camas que faltan son tan pocas que cualquier tratamiento razonable da el mismo resultado.

---

# Paso 5 · Modelamiento (`05_modelos.R`)

## 2026-11-30 · Esquema de validación: todo se decide dentro de train y el test se usa una vez
- **Decisión:** train (335.580 AIH) se divide al azar (semilla 2016325) en 80 % ajuste y 20 % validación. Con la validación se eligen el modelo, los hiperparámetros, el número de iteraciones (early stopping, paciencia de 100) y la retransformación. Después se reentrena con todo train usando esas mismas iteraciones y se mide **una sola vez** en test (83.899 AIH).
- **Evidencia:** el WAPE de validación y el de test del modelo final casi coinciden (12,38 % y 12,01 %), igual que en los demás modelos (`data/modelos/metricas_test.csv`, columna `WAPE_validacion`).
- **Justificación:** si el test se usara para escoger entre modelos, su WAPE dejaría de ser una estimación honesta del error con datos nuevos. Se usan las mismas iteraciones al reentrenar porque no hay forma de saber cuántas más convendrían sin mirar el test.

## 2026-11-30 · Hospital: target encoding fuera de pliegue
- **Decisión:** `te_hosp` = media de log(`VAL_TOT`) de las AIH del hospital (`CNES`), encogida hacia la media general con 20 AIH ficticias. En el conjunto que entrena se calcula fuera de pliegue (5 pliegues: cada AIH recibe el valor calculado con los otros 4) y en el que se evalúa con todo el conjunto de entrenamiento. Un hospital sin AIH en train recibe la media general (36 AIH en validación, 57 en test).
- **Evidencia:** correlación de `te_hosp` con log(`VAL_TOT`) de 0,51 en validación. Quitar `te_hosp` al modelo final sube el WAPE de validación de 12,38 % a 12,62 %: aporta poco, porque `hosp_pct_uti`, las camas del CNES, el tipo de UCI y el procedimiento ya capturan la mayor parte del efecto del hospital.
- **Justificación:** el hospital explica el 27 % de la varianza del log costo (paso 4), pero tiene unos 3.900 niveles y no cabe como categoría. Calcularlo fuera de pliegue evita que cada AIH "vea" su propio costo, y calcularlo solo con train evita filtrar el test. El suavizado impide que un hospital con 2 AIH reciba un valor extremo.

## 2026-11-30 · Modelos comparados
- **Decisión:** se comparan, con los mismos datos y la misma validación:
  1. **Línea base sin variables:** la mediana de train para todas.
  2. **Línea base "tabla de tarifas":** la mediana de train por procedimiento realizado × uso de UCI.
  3. **Regresión lineal** de log(`VAL_TOT`) con todas las variables "al alta" + `te_hosp`, conteos en log1p, camas faltantes imputadas con la mediana de train más un indicador, e interacción días × UCI.
  4. **LightGBM log · L2:** error cuadrático sobre log(`VAL_TOT`), predicción exp(ŷ).
  5. **LightGBM L1:** error absoluto directamente sobre `VAL_TOT` en reales, con una rejilla pequeña de tamaño de árbol (63, 127 y 255 hojas).
  Además, el LightGBM elegido se entrena con el conjunto "al ingreso" y sin `te_hosp`, y la regresión lineal también con "al ingreso".
- **Justificación:** las líneas base muestran cuánto aporta modelar (y la segunda, cuánto de la tarifa del SUS se explica solo con procedimiento y UCI). La regresión lineal es interpretable pero no capta interacciones sin especificarlas; el boosting sí, y en el paso 4 la UCI cambia la pendiente del costo con los días. Se cumplen los "al menos dos modelos diferentes" de la sección 4.5.

## 2026-11-30 · Pérdida y retransformación: se predice la mediana, no la media
- **Decisión:** el modelo final usa pérdida L1 (error absoluto) sobre `VAL_TOT` en reales. En los modelos en log, la predicción es exp(ŷ), sin corrección de *smearing*.
- **Evidencia (validación):** LightGBM L1 12,38 % frente a LightGBM log · L2 13,17 %. En la regresión lineal, exp(ŷ) da 22,86 % y exp(ŷ) · smearing (factor 1,045, que lleva a la media) 23,81 %.
- **Justificación:** el WAPE divide la suma de errores absolutos entre una constante (el gasto total), así que minimizar el WAPE es exactamente minimizar el error absoluto, y el mejor pronóstico para eso es la mediana condicional. La pérdida L1 optimiza justo eso; exp de la media del log también estima la mediana, y el smearing la empujaría hacia la media, que es peor para esta métrica. Costo de esta elección: un modelo de mediana subestima un poco el gasto total (−3,3 % en test); si la gerencia quisiera presupuestar la suma, convendría un modelo de la media (por ejemplo LightGBM log · L2 con smearing, o pérdida Tweedie).

## 2026-11-30 · Modelo final: LightGBM L1, 127 hojas, 4.442 iteraciones
- **Decisión:** LightGBM con pérdida L1, 127 hojas, mínimo 50 AIH por hoja, tasa de aprendizaje 0,1, 80 % de variables y de filas por árbol, `lambda_l2` = 1, 4.442 iteraciones; 58 predictores (57 "al alta" + `te_hosp`). Guardado en `data/modelos/lgb_final.txt`, con sus insumos en `data/modelos/insumos_shap.rds` y `te_hosp.parquet` para `06_shap`.
- **Evidencia:** rejilla en validación: 63 hojas 12,47 % (4.997 iteraciones, casi el tope de 5.000), 127 hojas 12,38 %, 255 hojas 12,49 % (`rejilla_lightgbm.csv`). Las diferencias son de una décima: el resultado no depende de un ajuste fino.
- **Justificación:** es el de menor WAPE de validación. La rejilla es pequeña a propósito: cada ajuste tarda de 1 a 3 minutos en un solo hilo (el binario de `lightgbm` de CRAN para macOS no trae OpenMP) y la ganancia esperable de más búsqueda es marginal.

## 2026-11-30 · Resultado en test: WAPE 12,0 %, cumple la meta
- **Evidencia** (`data/modelos/metricas_test.csv`, `figuras/05_wape_modelos.png`):

  | Modelo | Conjunto | WAPE test | IC 95 % bootstrap |
  |---|---|---|---|
  | Mediana global | — | 71,2 % | 70,8-71,6 |
  | Mediana por procedimiento × UCI | alta | 42,2 % | 41,7-42,9 |
  | Regresión lineal log | alta | 25,0 % | 23,5-26,5 |
  | LightGBM log · L2 | alta | 12,7 % | 12,5-13,0 |
  | **LightGBM L1 (final)** | **alta** | **12,0 %** | **11,8-12,3** |
  | Regresión lineal log | ingreso | 57,8 % | 57,2-58,3 |
  | LightGBM | ingreso | 51,6 % | 50,9-52,2 |

  En el modelo final: error absoluto medio R$ 302 por AIH, mediana del error R$ 66, R² en reales 0,94.
- **Confiabilidad con datos nuevos:** el WAPE de validación (12,38 %) y el de test (12,01 %) son casi iguales y el IC 95 % bootstrap (1.000 remuestreos de AIH de test) queda entero por debajo del 15 %. Por grupo (`wape_por_grupo_test.csv`): 11,2-12,4 % en las cinco regiones; 9,7 % en AIH con UCI y 15,5 % sin UCI; 20,1 % en las quirúrgicas (1,5 % de las AIH) y 14,9 % cuando el desenlace es "permanencia". El error más alto está en los deciles 7-8 del costo observado (16-22 %), es decir, AIH de R$ 1.000-2.000 que el modelo confunde con la tarifa básica. La calibración por decil de la predicción es buena (`05_calibracion_deciles.png`).
- **Al ingreso no se puede anticipar bien:** con solo lo que se sabe al ingresar, el mejor modelo queda en 51,6 %. Lo que determina el costo (UCI, días, procedimiento realizado, desenlace) solo se conoce al cerrar la AIH.
- **Limitaciones:** (a) el modelo estima el costo de una internación cerrada, no al ingreso; (b) con `UTI_MES_TO` y el tipo de UCI aprende en parte la tabla de tarifas del SUS (paso 3); (c) 112 AIH de test (0,13 %) reciben una predicción de R$ 1, el piso que impone el script porque la pérdida L1 puede dar valores ≤ 0 en los costos muy bajos (son AIH de R$ 22 a R$ 3.486, mediana R$ 111). Aportan el 0,17 % del error absoluto total, así que no cambian el WAPE; no se corrigieron después de ver el test para no ajustar el modelo con él. La regresión lineal tiene R² negativo en reales (−0,41) aunque su R² en log es 0,92: unas pocas predicciones extremas al pasar de log a reales, lo que muestra que el WAPE es una mejor métrica que el R² para esta distribución.

---

# Paso 7 · Informe (`taller_3.qmd`)

## 2026-12-01 · El informe lee las salidas de los scripts, no recalcula
- **Decisión:** `taller_3.qmd` solo lee las tablas CSV de `data/limpieza/`, `data/variables/`, `data/descriptivo/` y `data/modelos/` y las figuras de `figuras/`. Los números del texto se escriben con código en línea a partir de esas tablas, no a mano.
- **Justificación:** CLAUDE.md y el enunciado (sección 7) exigen que todo resultado reportado salga de ejecutar los scripts entregados. Así, si se vuelve a correr un paso, el informe se actualiza solo al renderizar, y el render tarda segundos en vez de repetir los 20 minutos del modelo.

---

# Paso 6 · Interpretación con SHAP (`06_shap.R`)

## 2026-12-01 · SHAP exacto de LightGBM sobre 5.000 AIH de test
- **Decisión:** los valores SHAP se calculan con TreeSHAP del propio LightGBM (`predict(type = "contrib")`), sin `shapviz` ni otros paquetes, sobre una muestra aleatoria de 5.000 AIH de **test** (semilla 2016325). Las figuras se hacen con `ggplot2`.
- **Evidencia:** el modelo cargado reproduce la predicción de `05_modelos.R` (diferencia máxima R$ 0) y base + Σ SHAP = predicción en las 5.000 AIH. TreeSHAP tarda ~0,1 s por AIH (9,4 min la muestra); todo test tardaría más de 2 horas. El WAPE en la muestra (12,4 %) es igual al de todo test (12,0 %).
- **Justificación:** se explica el comportamiento con datos no vistos, que es como se usaría el modelo. Como el modelo predice en reales (L1), los SHAP quedan en reales y se suman: base + contribuciones = costo predicho. Las variables que miden lo mismo (UCI: días, tipo, uso, % de la estancia; hospital: camas, costo típico, % UCI, volumen…) se suman por grupo para no repartir un mismo efecto entre columnas correlacionadas.

## 2026-12-01 · Resultados de SHAP
- **Importancia por grupo** (`data/shap/importancia_grupos.csv`): UCI 44,8 %, hospital 19,1 %, procedimiento realizado 17,0 %, permanencia 12,1 %; paciente 0,4 %, comorbilidades 0,6 %, desenlace 1,3 %. La variable individual más importante es `UTI_MES_TO` (R$ 1.270 de |SHAP| medio).
- **UCI y tarifa:** la suma de los SHAP de la UCI crece unos R$ 503 por día en UCI adulto tipo II (tarifa R$ 600, R² 0,98), R$ 621 en tipo III (tarifa R$ 700) y R$ 683 en coronaria II (tarifa R$ 800) (`uci_pendiente_por_dia.csv`). Confirma lo anticipado en el paso 3: el modelo aprende la regla de pago de la UCI a partir de los días; no es una proxy en dinero.
- **Casos individuales:** regla fijada antes de mirarlos: entre las AIH con error < 5 %, la más cercana al p99 (alto) y al p10 (bajo) del costo de test. El caso alto (R$ 24.619) es una cirugía cardiovascular de alta complejidad (0406010633) de 4 días; el bajo (R$ 699) es el tratamiento clínico típico sin UCI en un hospital pequeño.
- **Limitación:** dentro del grupo del hospital las variables se reparten el efecto con signos opuestos (% de AIH con UCI frente a camas de UCI), por eso se interpretan juntas.

---

# Reproducibilidad · `renv.lock`

## 2026-12-01 · Lockfile de las dependencias usadas, sin activar renv
- **Decisión:** `renv.lock` se crea con `renv::lockfile_create(type = "implicit")`, que lee los paquetes que cargan los scripts `01`-`06` y `taller_3.qmd` y registra sus versiones instaladas y sus dependencias (76 paquetes, R 4.6.2). No se ejecuta `renv::init()`.
- **Evidencia:** paquetes usados directamente: arrow, data.table, dplyr, ggplot2, jsonlite, knitr, lightgbm, microdatasus, ragg, readr, rmarkdown, scales, tibble y tidyr. `microdatasus` queda registrado desde GitHub (rfsaldanha, commit 7109ec2), porque no está en CRAN.
- **Justificación:** el enunciado (5.1) pide un archivo de dependencias con versiones fijas. `renv::init()` crearía una biblioteca propia del proyecto y un `.Rprofile` que cambiaría cómo arranca R en la carpeta en medio del trabajo; el lockfile solo es suficiente para que `renv::restore()` reproduzca el entorno. `.renvignore` evita que renv recorra los 648 Parquet de `data/`.
