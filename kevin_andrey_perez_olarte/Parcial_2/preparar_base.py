"""preparar_base.py - Construye comparador_precios.sqlite desde las copias crudas de raw/ (se ejecuta UNA vez).

Qué hace (nada se digita: todo sale de raw/, que dejó el scraper del Taller 1 en R):
  1. Reprocesa en modo offline cada ejecución de raw/ con scraper.ejecutar_recoleccion (mismos datos, validación
     antes de insertar, trazabilidad hasta el archivo crudo en `observaciones.raw_clave`).
  2. Si se da --original (la base que produjo el código R), compara y registra en `correcciones` cada diferencia:
     forma/subcategoría, subcategoría de producto y observaciones sin precio. Cada fila trae valor anterior,
     valor nuevo y motivo.

Uso:   python preparar_base.py [--original ruta/comparador_precios_R.sqlite] [--rehacer]
"""
from __future__ import annotations

import argparse
import sqlite3
from contextlib import closing
from pathlib import Path

import scraper
from scraper import ahora_iso

AQUI = Path(__file__).resolve().parent


def registrar(con, tabla, registro, campo, antes, despues, motivo):
    con.execute("""INSERT INTO correcciones (fecha, tabla, registro, campo, valor_anterior, valor_nuevo, motivo)
                   VALUES (?,?,?,?,?,?,?)""", (ahora_iso(), tabla, registro, campo,
                                              None if antes is None else str(antes), None if despues is None else str(despues), motivo))


def comparar_con_original(con: sqlite3.Connection, original: Path) -> int:
    con.execute("ATTACH DATABASE ? AS orig", (str(original),))
    n = 0
    # (1) clasificación por anuncio: forma y subcategoría
    filas = con.execute("""
        SELECT a.comercio, a.sku_comercio, a.nombre_original, o.forma, n.forma, o.subcategoria_std, n.subcategoria_std
        FROM orig.clasificacion o JOIN orig.anuncios ao ON ao.anuncio_id = o.anuncio_id
        JOIN anuncios a ON a.comercio = ao.comercio AND a.sku_comercio = ao.sku_comercio
        JOIN clasificacion n ON n.anuncio_id = a.anuncio_id
        WHERE COALESCE(o.forma,'') <> COALESCE(n.forma,'') OR COALESCE(o.subcategoria_std,'') <> COALESCE(n.subcategoria_std,'')""").fetchall()
    for com, sku, nombre, f0, f1, s0, s1 in filas:
        reg = f"anuncios {com}/{sku} ({nombre})"
        if (f0 or "") != (f1 or ""):
            registrar(con, "clasificacion", reg, "forma", f0, f1,
                      "Forma oral ('líquido gel', cápsula líquida) clasificada como tópica solo por la palabra 'gel'.")
            n += 1
        if (s0 or "") != (s1 or ""):
            registrar(con, "clasificacion", reg, "subcategoria_std", s0, s1,
                      "Consecuencia de la corrección de forma: la subcategoría tópica no corresponde a una cápsula oral.")
            n += 1
    # (2) producto: subcategoría
    for pid, s0, s1 in con.execute("""SELECT p.producto_id, o.subcategoria_std, p.subcategoria_std FROM orig.productos o
            JOIN productos p ON p.producto_id = o.producto_id
            WHERE COALESCE(o.subcategoria_std,'') <> COALESCE(p.subcategoria_std,'')""").fetchall():
        registrar(con, "productos", pid, "subcategoria_std", s0, s1,
                  "La subcategoría de un producto es la más frecuente entre sus anuncios (antes: la del primer anuncio).")
        n += 1
    # (3) observaciones sin precio en el Taller 1
    for com, sku, nombre in con.execute("""SELECT ao.comercio, ao.sku_comercio, ao.nombre_original FROM orig.observaciones o
            JOIN orig.anuncios ao ON ao.anuncio_id = o.anuncio_id WHERE o.precio IS NULL""").fetchall():
        registrar(con, "observaciones", f"{com}/{sku} ({nombre})", "precio", None, "(no insertada)",
                  "El sitio no publicó precio. Regla de validación: precio numérico > 0; se registra en "
                  "observaciones_rechazadas y no se inventa ningún valor.")
        n += 1
    # (4) formato del producto_id
    registrar(con, "productos", "(todos)", "producto_id", "sufijo de contenido con formato variable (R: format() de un vector)",
              "sufijo fijo, p. ej. EAN...-16.0un",
              "El formato dependía de los demás valores del vector y podía cambiar entre ejecuciones; "
              "los ids de esta base coinciden con los del Taller 1.")
    n += 1
    con.commit()
    con.execute("DETACH DATABASE orig")
    return n


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--original", type=Path, help="base SQLite que produjo el código R (opcional)")
    ap.add_argument("--rehacer", action="store_true", help="borra la base actual y la vuelve a construir")
    a = ap.parse_args()
    ruta = AQUI / "comparador_precios.sqlite"
    if a.rehacer and ruta.exists():
        ruta.unlink()
    for ejec in sorted(scraper.ejecuciones_raw()):
        print(f"Reprocesando raw/ de la ejecución {ejec} ...")
        print(scraper.ejecutar_recoleccion(modo="offline", ejecucion_raw=ejec).to_string(index=False))
    if a.original:
        with closing(scraper.abrir_base()) as con:
            print(f"Correcciones registradas: {comparar_con_original(con, a.original)}")


if __name__ == "__main__":
    main()
