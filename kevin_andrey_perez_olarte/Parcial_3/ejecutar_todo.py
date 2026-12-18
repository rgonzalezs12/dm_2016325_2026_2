"""ejecutar_todo.py - Corre el análisis completo en orden: descarga -> limpieza -> descriptivo -> proxies -> modelos -> SHAP.
Uso:  python ejecutar_todo.py                 # incluye la descarga (horas)
      python ejecutar_todo.py --sin-descarga  # si datos/filtrado/ ya existe
Luego renderice el documento:  quarto render taller_3.qmd"""
import argparse
import time


def paso(nombre, fn):
    t0 = time.time()
    print(f"\n===== {nombre} =====")
    fn()
    print(f"({time.time() - t0:.0f} s)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sin-descarga", action="store_true")
    a = ap.parse_args()
    import descarga, descriptivo, interpretacion, limpieza, modelos, proxies
    if not a.sin_descarga:
        import sys
        sys.argv = ["descarga.py"]
        paso("1. Descarga SIH-RD (PySUS)", descarga.main)
    paso("2. Calidad de datos, limpieza y variables", limpieza.main)
    paso("3. Análisis descriptivo", descriptivo.main)
    paso("4. Variables proxy del costo", proxies.main)
    paso("5. Modelamiento", modelos.main)
    paso("6. Interpretación con SHAP", interpretacion.main)
    print("\nListo. Renderice: quarto render taller_3.qmd")


if __name__ == "__main__":
    main()
