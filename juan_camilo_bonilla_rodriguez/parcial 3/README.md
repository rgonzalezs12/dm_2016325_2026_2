# Pago por internaciones con migraña y otros síndromes de cefalea

El taller estima al ingreso el pago final observado por el SUS en cada internación, incluidas las continuaciones enlazables, de la cohorte G43–G44. Brasil, 27 unidades federativas y 24 meses de procesamiento de 2024–2025. El filtro incluye las subcategorías de migraña (G43) y otros síndromes de cefalea (G44) registradas como diagnóstico principal. [CIE-10](https://icd.who.int/browse10/2019/en#/G43)

Abrir [taller_3.html](taller_3.html) para consultar resultados, limitaciones y gráficos sin instalar software. La fuente del informe es [taller_3.qmd](taller_3.qmd).

## Reproducción desde la descarga

Se utilizó Python 3.12 en Linux. Se necesita conexión para la instalación, el catálogo PySUS, los archivos SIH y la consulta del censo. Ejecutar desde esta carpeta en una terminal Bash con uv disponible.

```bash
uv venv --python 3.12 ~/.venvs/taller3
source ~/.venvs/taller3/bin/activate
uv pip install -r requirements.txt
python descargar.py
python preparar.py
OPENBLAS_NUM_THREADS=1 python modelar.py
QUARTO_PYTHON="$(command -v python)" quarto render taller_3.qmd
```

Las versiones de las bibliotecas y de Quarto CLI están fijas en requirements.txt. Los scripts escriben los resultados agregados y las figuras en resultados/. El informe lee esas salidas; para actualizarlo tras una revisión de los datos se debe volver a ejecutar la preparación, el modelamiento y el renderizado.

## Archivos y control de cobertura

- descargar.py consulta el catálogo del origen FTP en PySUS, descarga el grupo RD en formato Parquet desde el espejo y verifica la competencia de cada lote. Guarda una partición filtrada por UF y mes en ~/datos_sih_taller3/g43_g44. Una ficha CSV registra el número de filas fuente y de casos. Solo se omiten pares con ficha y partición completas. El comando admite, por ejemplo, `python descargar.py --uf AC --anio 2024 --mes 1`. Repetir el comando completo reanuda la descarga. La caché de PySUS se conserva fuera del repositorio.
- diccionario_sih_rd.xlsx es el anexo del curso. La preparación contrasta sus nombres de campo con la unión de los esquemas fuente y conserva las descripciones en resultados/perfil_columnas.csv.
- preparar.py exige las 648 fichas y particiones, identifica faltantes y constantes, revisa repetición de AIH y fechas, normaliza edades y enlaza la población del censo. Guarda la cohorte de trabajo fuera del repositorio y exporta las tablas descriptivas agregadas, el inventario por archivo y la auditoría de variables.
- modelar.py fija la semilla 341. Selecciona por WAPE de validación en 2024, reajusta con 2024 y evalúa 2025. El contraste con campos monetarios se limita a validación. El script calcula explicaciones SHAP, verifica su suma y genera las seis figuras de interpretación. Las explicaciones individuales omiten el número de AIH.
- taller_3.qmd genera el HTML autocontenido con tablas, fuentes, conclusiones y límites. Los CSV y PNG se pueden consultar por separado.

En [TabNet](https://tabnet.datasus.gov.br/cgi/deftohtm.exe?sih/cnv/nruf.def), seleccionar Brasil por residencia, filas por año de procesamiento, contenido «Internações», las 24 competencias y «Enxaqueca e outras síndromes de algias cefálicos» en la lista de morbilidad. La referencia consultada fue 11.874 internaciones en 2024 y 13.367 en 2025. El informe contrasta la cohorte de AIH iniciales con esos valores. Los archivos del SIH y el catálogo pueden actualizarse. El inventario incluido permite contrastar conteos en futuras reproducciones.
