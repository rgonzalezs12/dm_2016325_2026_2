# Taller 3 — SIH-RD N18

Proyecto de preparación, auditoría, modelamiento e interpretación de costos de internación por N18 con datos SIH-RD de Brasil.

## Estructura
- `R/` y scripts `.R`: descarga, consolidación, preparación, auditoría, modelamiento y SHAP.
- `data/`: datos de trabajo. No subir datos originales o pesados si la rúbrica lo prohíbe.
- `models/`: modelos entrenados.
- `outputs/`: tablas, métricas y gráficos derivados.
- `reports/informe_final.qmd`: informe reproducible.
- `reports/informe_final.html`: informe renderizado.

## Renderizar
Desde la raíz del repositorio:

```bash
quarto render reports/informe_final.qmd --to html
```

El informe utiliza resultados ya generados en `outputs/`. Si algún gráfico no aparece, comprobar que el PNG correspondiente exista en esa carpeta.

## Nota de resultados
Los resultados distinguen las especialidades 01 y 03. Ningún modelo comparado alcanzó WAPE inferior al 15 %. La disponibilidad temporal de predictores hospitalarios se trata con cautela y SHAP se interpreta como explicación del modelo, no como causalidad.
