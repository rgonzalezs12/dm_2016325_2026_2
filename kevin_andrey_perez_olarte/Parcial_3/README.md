# Taller 3 · Costo de las internaciones por desprendimiento y desgarro de retina en el SUS (SIH/DATASUS)

Minería de Datos (2016325) · Universidad Nacional de Colombia · Autora: Kevin Andrey Perez Olarte  
Enfermedad: **desprendimiento y desgarro de la retina, CIE-10 H33** (diagnóstico principal) · Lenguaje: **Python**

> ## ⚠️ Estado de esta entrega: LEA ESTO PRIMERO
> El código está completo y se verificó de punta a punta **con datos sintéticos** (solo para comprobar que corre). **No se pudo descargar el DATASUS** al preparar este paquete, por lo que **no existe todavía ningún resultado real** (ni WAPE, ni SHAP, ni el HTML final). Para obtenerlos debe ejecutar el pipeline sobre la descarga real (pasos abajo). Hasta entonces, el informe no debe presentarse como entregable final.
> Pendientes de la estudiante: (1) **registrar la enfermedad en la planilla** del curso tras verificar que nadie más la tomó; (2) correr la descarga y el pipeline; (3) renderizar el documento y **leer cada resultado** antes de entregar; (4) abrir el Pull Request. El plazo original era el 4-dic-2026 (penalización de 0,5 por día de retraso).

## Reproducir el análisis, desde la descarga
```bash
cd taller_3
python -m venv .venv && source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements.txt

python descarga.py --verificar        # diagnóstico rápido: lista lo que PySUS ve para SP/2025/01
python descarga.py                    # 27 UF x 24 meses; reanudable; horas de duración; deja datos/manifiesto_descarga.csv
python ejecutar_todo.py --sin-descarga   # limpieza -> descriptivo -> proxies -> modelos -> SHAP  (o sin el flag para todo)
quarto render taller_3.qmd            # genera taller_3.html (autocontenido)
pytest tests/                         # 12 pruebas con datos sintéticos
```
Sin Quarto: el `.qmd` es un notebook de Jupyter con celdas `{python}`; puede ejecutarse con `quarto` o convertirse a `.ipynb`.
Variables de entorno opcionales: `TALLER3_DATOS` (carpeta de datos, por defecto `./datos`) y `TALLER3_SALIDAS`.

## Estructura
| Archivo | Contenido |
|---|---|
| `config.py` | Enfermedad, códigos CID, años, rutas, semilla, partición temporal y meta (todo en un lugar). |
| `descarga.py` | Descarga con **PySUS** de los 27 estados × 24 meses; filtra la enfermedad archivo por archivo (no cabe todo en memoria) y registra un manifiesto de completitud. |
| `limpieza.py` | Calidad de datos: columnas vacías/constantes/identificadores, edad, fechas y `DIAS_PERM`, duplicados de `N_AIH`, costos nulos/extremos. |
| `variables.py` | Decodificación, edad en años, capítulos CIE-10 y variables derivadas. |
| `descriptivo.py` | Tablas y figuras del análisis descriptivo. |
| `proxies.py` | Evidencia y decisión sobre variables que contienen o reconstruyen el costo (correlación, sumas exactas, cociente en dólares, ablación). |
| `modelos.py` | Partición temporal, WAPE, comparación de modelos (referencia, GLM Gamma, Random Forest, LightGBM con 4 pérdidas) y modelo final. |
| `interpretacion.py` | SHAP: importancia global, beeswarm, dependencia, efecto por categoría y dos internaciones (costo alto y bajo). |
| `ejecutar_todo.py` | Corre todo en orden. |
| `taller_3.qmd` | Documento. **Todas las cifras y conclusiones se calculan desde `salidas/`**; no hay números escritos a mano. |
| `tests/` | Pruebas y `ejecutar_sintetico.py` (corre todo con datos falsos en un directorio temporal). |
| `diccionario_sih_rd.xlsx` | Diccionario del curso (ya incluido). La auditoría de columnas y las decodificaciones se contrastaron con él. |

## Decisiones principales (se justifican en el documento)
- **Población:** diagnóstico principal H33 (H33.0–H33.5); unidad = internación (`N_AIH`).
- **Duplicados:** idénticos se eliminan; `N_AIH` repetida con filas distintas (continuación/larga permanencia) se **consolida sumando costos y días**.
- **Costo cero:** se excluye del modelamiento. **Extremos:** se conservan (el WAPE pondera por costo).
- **Proxies eliminados:** todos los componentes `VAL_*`, `US_TOT` y `TOT_PT_SP`. **Se conservan** días de permanencia/UCI (clínicos, pero solo se conocen al egreso: el modelo estima el costo final con la internación cerrada) y el procedimiento (con y sin él se reportan resultados).
- **Validación:** temporal por competencia (entrenamiento hasta jun-2025, validación jul–sep, prueba oct–dic 2025); la prueba se usa una sola vez.

## Qué NO está verificado (sea transparente en la entrega)
1. **La descarga contra el DATASUS real** (usa la API de PySUS 2.12; el grupo `RD` y los nombres de columna del catálogo no pudieron comprobarse). Si algo falla: `python descarga.py --verificar` y revise el manifiesto (`error`).
2. **Las tablas de decodificación** (`variables.py`) siguen el layout del DATASUS tal como se conoce, pero debe contrastarlas con `diccionario_sih_rd.xlsx`; los códigos desconocidos quedan como «código X».
3. **Que el WAPE < 15 % se alcance** con datos reales y sin proxies: no se sabe hasta correrlo. El documento informa lo que salga, cumpla o no.
4. **Integración CNES/IBGE:** no se hizo (trabajo futuro).

## Entrega por Pull Request
Copie esta carpeta como `taller_3/` dentro de su carpeta personal del repositorio de la clase, **sin** `datos/`, y abra el PR. Ningún archivo supera 100 MB. Incluya `taller_3.html` ya renderizado con **datos reales**.

## Declaración de uso de IA (borrador; ajústela a lo que usted hizo)
Se usó un asistente de IA (Claude, Anthropic) para diseñar y escribir el código, el documento y este README. Se probó con datos sintéticos (nunca reportados como resultados) y con pruebas unitarias. La estudiante debe ejecutar el análisis con los datos reales, revisar y entender cada decisión, y verificar los resultados antes de entregar.
