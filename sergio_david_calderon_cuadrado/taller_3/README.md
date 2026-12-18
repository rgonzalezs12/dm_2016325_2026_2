# Taller 3 — Costo de internaciones F10–F19 (SIH/DATASUS)

## Estructura

```
taller_3/
├── descargar_sih_rd.py          # 1. descarga SIH-RD (27 UF x 24 meses) y filtra F10–F19
├── scripts/
│   ├── limpieza.py              # 2. limpieza, variables, IBGE, partición y evidencia de proxies
│   ├── descriptivo.py           # 3. tablas y gráficos del análisis descriptivo
│   ├── modelos.py               # 4. entrenamiento, evaluación y comparación de modelos
│   └── interpretacion_shap.py   # 5. valores y gráficos SHAP
├── taller_3.qmd                 # informe: llama las funciones de scripts/ y explica los resultados
├── taller_3.html                # versión renderizada
├── requirements.txt
└── data/                        # NO se sube al repositorio (.gitignore)
    ├── sih_rd_personalizado_2024_2025.csv
    └── POP2025_20260113.xls     # IBGE: se descarga sola la primera vez
```

Los módulos de `scripts/` solo contienen funciones (no imprimen ni guardan archivos);
el `.qmd` las importa y las llama en orden.

## Cómo reproducir

1. Crear el entorno e instalar dependencias: `pip install -r requirements.txt`
2. Descargar y filtrar los datos: `python descargar_sih_rd.py` (genera `data/sih_rd_personalizado_2024_2025.csv`)
3. Renderizar el informe: `quarto render taller_3.qmd`
