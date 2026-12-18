"""generar_diccionario.py - Genera diccionario_datos.md leyendo la estructura REAL de la base SQLite.
Uso: python generar_diccionario.py"""
from pathlib import Path
import sqlite3
import esquema

AQUI = Path(__file__).resolve().parent


def main() -> None:
    con = sqlite3.connect(AQUI / "comparador_precios.sqlite")
    objs = con.execute("SELECT name, type FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' "
                       "ORDER BY type DESC, name").fetchall()
    out = ["# Diccionario de datos - comparador_precios.sqlite", "",
           "Generado automáticamente desde la base (`python generar_diccionario.py`).", ""]
    for nombre, tipo in objs:
        out += [f"## {nombre} ({'vista' if tipo == 'view' else 'tabla'})", "",
                esquema.DESCRIPCION_OBJETOS.get(nombre, ""), "",
                "| Columna | Tipo SQLite | Significado | Valores / unidad |", "|---|---|---|---|"]
        for _, col, t, *_ in con.execute(f'PRAGMA table_info("{nombre}")'):
            sig, val = esquema.descripcion_columna(nombre, col)
            out.append(f"| `{col}` | {t or ''} | {sig} | {val} |")
        n = con.execute(f'SELECT COUNT(*) FROM "{nombre}"').fetchone()[0]
        out += ["", f"Filas: {n}", ""]
    con.close()
    (AQUI / "diccionario_datos.md").write_text("\n".join(out), encoding="utf-8")
    print("diccionario_datos.md escrito")


if __name__ == "__main__":
    main()
