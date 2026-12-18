"""scraper.py - Módulo de extracción (Taller 1 y 2, Minería de Datos, UNAL). Categoría 29: medicamentos para dolor e inflamación.

Comercios: La Rebaja (API pública de VTEX), Locatel (API pública de VTEX) y Cafam (HTML paginado con datos embebidos).

USO
    import scraper
    scraper.ejecutar_recoleccion()                                   # en línea, todos los comercios
    scraper.ejecutar_recoleccion(comercios=["cafam"])                # solo uno
    scraper.ejecutar_recoleccion(modo="offline")                     # reprocesa la última copia de raw/
    scraper.ejecutar_recoleccion(modo="offline", ejecucion_raw="20261008T123757")
    scraper.ejecutar_recoleccion(reanudar="20261008T123757")         # completa una ejecución parcial

Cada ejecución: respeta robots.txt (User-agent: *) y no consulta rutas prohibidas; guarda las respuestas
originales comprimidas en raw/<comercio>/<ejecucion>/ (más un indice.csv); valida cada observación ANTES de
insertarla (validacion.py); inserta en SQLite por comercio dentro de una transacción SIN sobrescribir
observaciones anteriores; y registra la corrida en `ejecuciones` (completa / parcial / fallida).
Si un comercio falla, se registra y se continúa con los demás.

Dependencias: requests, pandas (más esquema, validacion y procesamiento del proyecto).
"""
from __future__ import annotations

import csv
import os
import gzip
import json
import re
import sqlite3
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Callable, Optional

import pandas as pd

import esquema
import validacion

AQUI = Path(__file__).resolve().parent
TZ_COL = timezone(timedelta(hours=-5))          # Colombia no usa horario de verano

CFG = {
    "ruta_db": Path(os.environ.get("COMPARADOR_DB", AQUI / "comparador_precios.sqlite")),
    "dir_raw": AQUI / "raw",
    "pausa": 3.0,                  # segundos entre peticiones (los sitios se saturaron con 1.5)
    "timeout": (30, 120),          # (conexión, lectura) en segundos; la lectura se cuenta entre bytes recibidos
    "intentos": 3,                 # reintentos por petición, con espera exponencial
    "max_peticiones": 400,         # tope de peticiones por comercio en una ejecución (buena práctica)
    "user_agent": "TallerMineriaDatos-UNAL/1.0 (uso academico; contacto: ver README)",
}

# Columnas que TODA función de comercio devuelve, siempre en este orden
COLS = ["comercio", "producto_id", "sku_comercio", "ean", "referencia", "nombre_original", "marca_original",
        "descripcion_original", "categoria_origen", "categoria_consulta", "url", "precio", "precio_lista",
        "en_promocion", "disponible", "moneda", "texto_original", "fecha_hora", "raw_clave"]


# ---------------------------------------------------------------------------------------------
# Utilidades generales
# ---------------------------------------------------------------------------------------------
def ahora_iso() -> str:
    """Fecha y hora ISO 8601 con hora de Colombia, p. ej. 2026-10-08T11:35:00-05:00."""
    return datetime.now(TZ_COL).isoformat(timespec="seconds")


def limpiar_precio(texto) -> Optional[float]:
    """Convierte un precio en texto a número (COP). '$ 12.900' -> 12900; '12.900,50' -> 12900.5; sin dato -> None.

    Reglas: se quitan símbolos y letras; si hay coma y punto, el último que aparece es el decimal; un único
    separador seguido de exactamente 3 dígitos es de miles ('12.900'); en otro caso es decimal ('12,5')."""
    if texto is None or isinstance(texto, bool):
        return None
    if isinstance(texto, (int, float)):
        return None if texto != texto else float(texto)
    s = re.sub(r"[^0-9.,\-]", "", str(texto))
    if not re.search(r"\d", s):
        return None
    neg = s.startswith("-")
    s = s.lstrip("-").replace("-", "")
    if "," in s and "." in s:
        dec = "," if s.rfind(",") > s.rfind(".") else "."
        s = s.replace("." if dec == "," else ",", "").replace(dec, ".")
    elif "," in s or "." in s:
        sep = "," if "," in s else "."
        partes = s.split(sep)
        if len(partes) > 2 or (len(partes) == 2 and len(partes[1]) == 3 and len(partes[0]) <= 3 and partes[0] != "0"):
            s = "".join(partes)                      # separador de miles
        else:
            s = ".".join(partes)
    try:
        v = float(s)
    except ValueError:
        return None
    return -v if neg else v


def chr_(x) -> Optional[str]:
    """Primer valor como texto; None si falta o está vacío."""
    if isinstance(x, (list, tuple)):
        x = x[0] if x else None
    if x is None or (isinstance(x, float) and x != x):
        return None
    s = str(x)
    return s if s != "" else None


def num(x) -> Optional[float]:
    if isinstance(x, (list, tuple)):
        x = x[0] if x else None
    return limpiar_precio(x)


def _get(d, *claves):
    """Acceso seguro a diccionarios/listas anidados: _get(p, 'items', 0, 'sellers', 0)."""
    for k in claves:
        try:
            d = d[k]
        except (KeyError, IndexError, TypeError):
            return None
    return d


def unico_por_sku(df: pd.DataFrame) -> pd.DataFrame:
    return df.drop_duplicates(subset=["comercio", "sku_comercio"], keep="first").reset_index(drop=True)


def _precios(precio, lista):
    precio = None if precio is not None and precio <= 0 else precio      # 0 = sin precio, no es un precio
    lista = None if lista is not None and lista <= 0 else lista
    promo = int(lista > precio) if precio is not None and lista is not None else None
    return precio, lista, promo


# ---------------------------------------------------------------------------------------------
# robots.txt y petición HTTP
# ---------------------------------------------------------------------------------------------
def _requests():
    import requests            # se importa aquí: las pruebas y el modo sin conexión no lo necesitan
    return requests


def leer_robots(base: str) -> dict:
    vacio = {"reglas": [], "delay": None}
    try:
        r = _requests().get(base + "/robots.txt", headers={"User-Agent": CFG["user_agent"]}, timeout=30)
    except Exception:
        return vacio
    if r.status_code != 200:
        return vacio
    reglas, delay, grupo, prev_ua = [], None, False, False
    for l in (x.strip() for x in r.text.splitlines()):
        if re.match(r"(?i)^user-agent:", l):
            agente = re.sub(r"(?i)^user-agent:", "", l).strip()
            if not prev_ua:
                grupo = False
            grupo = grupo or agente == "*"
            prev_ua = True
        elif l:
            prev_ua = False
            if grupo and re.match(r"(?i)^disallow:", l):
                v = re.sub(r"(?i)^disallow:", "", l).strip()
                if v:
                    reglas.append(v)
            elif grupo and re.match(r"(?i)^crawl-delay:", l):
                try:
                    delay = float(re.sub(r"(?i)^crawl-delay:", "", l).strip())
                except ValueError:
                    pass
    return {"reglas": reglas, "delay": delay}


def regla_a_regex(regla: str) -> str:
    return "^" + re.escape(regla).replace(r"\*", ".*")


def permitido(reglas: list, ruta: str) -> bool:
    """Se ignoran las reglas Allow: criterio conservador (más estricto que el propio robots.txt)."""
    return not any(re.match(regla_a_regex(r), ruta) for r in reglas)


_ROBOTS: dict[str, dict] = {}


def reglas_robots(base: str) -> dict:
    if base not in _ROBOTS:
        _ROBOTS[base] = leer_robots(base)
    return _ROBOTS[base]


def get_con_reintentos(url: str, intentos: Optional[int] = None):
    """GET con espera exponencial y respeto de Retry-After. Un 400/401/403/404 NO se reintenta (no se intenta
    eludir bloqueos). El error final informa el motivo real del último intento."""
    intentos = intentos or CFG["intentos"]
    motivo = "sin respuesta"
    for i in range(1, intentos + 1):
        espera = CFG["pausa"] * 2 ** i * 2
        try:
            r = _requests().get(url, headers={"User-Agent": CFG["user_agent"], "Accept-Language": "es-CO,es;q=0.9"},
                                timeout=CFG["timeout"])
        except Exception as e:                      # noqa: BLE001 - cualquier error de red se reintenta
            motivo = f"error de conexión: {e}"
        else:
            if r.status_code in (200, 206):
                return r
            motivo = f"HTTP {r.status_code}"
            if r.status_code in (400, 401, 403, 404):
                raise RuntimeError(f"HTTP {r.status_code} en {url}")
            try:
                espera = max(espera, min(float(r.headers.get("retry-after", "")), 300))
            except ValueError:
                pass
        if i < intentos:
            time.sleep(espera)
    raise RuntimeError(f"No se pudo obtener tras {intentos} intentos ({motivo}): {url}")


# ---------------------------------------------------------------------------------------------
# Copias crudas (raw/) y obtención de páginas
# ---------------------------------------------------------------------------------------------
def guardar_raw(texto: str, archivo: Path) -> None:
    """Guarda el texto original comprimido (UTF-8 en bytes: no depende del sistema operativo)."""
    archivo.parent.mkdir(parents=True, exist_ok=True)
    with gzip.open(archivo, "wb") as f:
        f.write(texto.encode("utf-8"))


def leer_raw(archivo: Path) -> str:
    with gzip.open(archivo, "rb") as f:
        return f.read().decode("utf-8")


def _anexar_indice(indice: Path, fila: dict) -> None:
    nuevo = not indice.exists()
    with open(indice, "a", newline="", encoding="utf-8") as f:
        w = csv.writer(f, quoting=csv.QUOTE_NONNUMERIC, lineterminator="\n")
        if nuevo:
            w.writerow(["clave", "url", "fecha_hora", "status", "extra"])
        w.writerow([fila["clave"], fila["url"], fila["fecha_hora"], int(fila["status"]), fila["extra"]])


def _leer_indice(indice: Path) -> dict[str, dict]:
    with open(indice, newline="", encoding="utf-8") as f:
        return {r["clave"]: r for r in csv.DictReader(f)}


class Contexto:
    """Parámetros de una ejecución: modo, identificador, carpeta de copias crudas, pausa y función de avance."""

    def __init__(self, modo="online", ejecucion_id=None, reanudar=False, dir_raw=None, pausa=None, progreso=None,
                 max_peticiones=None):
        self.modo = modo
        self.ejecucion_id = ejecucion_id or datetime.now(TZ_COL).strftime("%Y%m%dT%H%M%S")
        self.reanudar = reanudar
        self.dir_raw = Path(dir_raw or CFG["dir_raw"])
        self.pausa = CFG["pausa"] if pausa is None else pausa
        self.progreso = progreso or (lambda *a, **k: None)
        self.max_peticiones = max_peticiones or CFG["max_peticiones"]
        self.peticiones: dict[str, int] = {}


def fuente(ctx: Contexto, comercio: str, clave: str, url: str, ext: str = "json") -> Optional[dict]:
    """Devuelve {'texto', 'fecha_hora', 'extra', 'clave'} o None.

    - modo offline: lee raw/ (None si no hay más archivos).
    - modo online con ctx.reanudar: si la página ya está en raw/ de esa ejecución, la reutiliza sin tocar el sitio.
    """
    dir_run = ctx.dir_raw / comercio / ctx.ejecucion_id
    archivo, indice = dir_run / f"{clave}.{ext}.gz", dir_run / "indice.csv"
    hay_copia = archivo.exists() and indice.exists()
    if ctx.modo == "offline" and not hay_copia:
        return None
    if hay_copia and (ctx.modo == "offline" or ctx.reanudar):
        fila = _leer_indice(indice)[clave]
        return {"texto": leer_raw(archivo), "fecha_hora": fila["fecha_hora"], "extra": fila["extra"] or "",
                "clave": f"{clave}.{ext}"}

    base = re.sub(r"^(https?://[^/]+).*$", r"\1", url)
    ruta = re.sub(r"^https?://[^/]+", "", url)
    rb = reglas_robots(base)
    if rb["delay"] is not None and rb["delay"] > 30:
        raise RuntimeError(f"{base} pide Crawl-delay de {rb['delay']} s: no se consulta.")
    if not permitido(rb["reglas"], ruta):
        raise RuntimeError(f"robots.txt (User-agent: *) no permite la ruta: {ruta}")
    ctx.peticiones[comercio] = ctx.peticiones.get(comercio, 0) + 1
    if ctx.peticiones[comercio] > ctx.max_peticiones:
        raise RuntimeError(f"Se alcanzó el máximo de {ctx.max_peticiones} peticiones por ejecución")

    time.sleep(ctx.pausa)
    r = get_con_reintentos(url)
    fecha_hora = ahora_iso()
    texto = r.content.decode("utf-8", errors="replace")
    guardar_raw(texto, archivo)
    extra = r.headers.get("resources", "") or ""
    _anexar_indice(indice, {"clave": clave, "url": url, "fecha_hora": fecha_hora, "status": r.status_code, "extra": extra})
    return {"texto": texto, "fecha_hora": fecha_hora, "extra": extra, "clave": f"{clave}.{ext}"}


# ---------------------------------------------------------------------------------------------
# COMERCIOS VTEX CON API PÚBLICA: La Rebaja y Locatel
#   /api/catalog_system/pub/products/search?fq=C:/<ruta de ids>/&_from=0&_to=49
#   El total de la categoría viene en el header "resources" (p. ej. "0-49/280").
# ---------------------------------------------------------------------------------------------
def parsear_vtex_api(texto: str, comercio: str, fecha_hora: str, categoria_consulta: str, raw_clave: str = None):
    prods = json.loads(texto)
    filas = []
    for p in prods:
        espec = []
        for s in (p.get("allSpecifications") or []):
            v = p.get(s)
            vals = v if isinstance(v, list) else ([] if v is None else [v])
            espec.append(f"{s}: {', '.join(str(x) for x in vals)}")
        partes = [x for x in (p.get("productName"), p.get("description")) if x is not None] + espec
        cats = p.get("categories") or []
        for it in (p.get("items") or []):
            of = _get(it, "sellers", 0, "commertialOffer") or {}
            precio, lista, promo = _precios(num(of.get("Price")), num(of.get("ListPrice")))
            disp = num(of.get("AvailableQuantity"))
            filas.append({
                "comercio": comercio, "producto_id": chr_(p.get("productId")),
                "sku_comercio": chr_(it.get("itemId") if it.get("itemId") is not None else p.get("productId")),
                "ean": chr_(it.get("ean")), "referencia": chr_(p.get("productReference")),
                "nombre_original": chr_(p.get("productName")), "marca_original": chr_(p.get("brand")),
                "descripcion_original": chr_(p.get("description")),
                "categoria_origen": chr_(" || ".join(str(c) for c in cats)),
                "categoria_consulta": categoria_consulta, "url": chr_(p.get("link")),
                "precio": precio, "precio_lista": lista, "en_promocion": promo,
                "disponible": None if disp is None else int(disp > 0), "moneda": "COP",
                "texto_original": " | ".join(partes), "fecha_hora": fecha_hora, "raw_clave": raw_clave})
    return {"datos": filas, "n_productos": len(prods)}


def scrape_vtex_api(ctx: Contexto, comercio: str, base: str, categorias: list[str], tam: int = 50) -> dict:
    filas, notas, completo, total_sitio, cortado = [], [], True, 0, False
    for cat in categorias:
        if cortado:
            notas.append(f"categoría {cat}: no consultada (recolección detenida tras un fallo)")
            continue
        desde, total_cat, recibidos = 0, None, 0
        while True:
            ruta = f"/api/catalog_system/pub/products/search?fq=C:/{cat}/&_from={desde}&_to={desde + tam - 1}"
            clave = f"cat_{cat.replace('/', '-')}_{desde:05d}"
            try:
                res = fuente(ctx, comercio, clave, base + ruta, "json")
            except Exception as e:                       # noqa: BLE001
                notas.append(f"{clave} {e}")
                completo, cortado, res = False, True, None       # no se sigue pidiendo al sitio tras un fallo
            if res is None:
                break
            ctx.progreso(f"{comercio}: {clave}", comercio=comercio)
            if total_cat is None and res["extra"]:
                try:
                    total_cat = int(res["extra"].rsplit("/", 1)[-1])
                except ValueError:
                    pass
            pp = parsear_vtex_api(res["texto"], comercio, res["fecha_hora"], cat, res["clave"])
            if pp["n_productos"] == 0:
                break
            filas.extend(pp["datos"])
            recibidos += pp["n_productos"]
            desde += tam
            if total_cat is not None and desde >= total_cat:
                break
            if desde >= 2500:                            # límite de VTEX para el desplazamiento
                notas.append(f"categoría {cat}: límite de 2500 alcanzado")
                completo = False
                break
        if total_cat is None or recibidos != total_cat:
            completo = False
        if total_cat is not None:
            total_sitio += total_cat
        notas.append(f"categoría {cat}: sitio={'NA' if total_cat is None else total_cat}, recibidos={recibidos}")
    datos = unico_por_sku(pd.DataFrame(filas, columns=COLS)) if filas else None
    return {"datos": datos, "total_sitio": total_sitio, "completo": completo, "notas": notas}


def scrape_larebaja(ctx: Contexto) -> dict:
    """La Rebaja: Droguería > Dolor e Inflamación (9/50, con sus subcategorías) y los tres "Droga blanca > dolor"
    (9/51/253, 931, 932). Se excluyen Naturales/Homeopáticos, genéricos con fórmula (0 productos) y Mascotas."""
    return scrape_vtex_api(ctx, "larebaja", "https://www.larebajavirtual.com", ["9/50", "9/51/253", "9/51/931", "9/51/932"])


def scrape_locatel(ctx: Contexto) -> dict:
    """Locatel clasifica por sistema/aparato (no hay categoría "dolor"): se recolectan por completo estas cuatro
    categorías y la pertenencia a la categoría 29 se decide luego, por principio activo (procesamiento.py).
    4/25/165 Medicamentos>sistema-nervioso, 4/25/160 Medicamentos>aparato-locomotor,
    4/28/190 Medicamentos Otc>sistema-nervioso, 4/28/187 Medicamentos Otc>aparato-locomotor.
    Orden: primero OTC y aparato locomotor (las más relevantes); al final la más grande (sistema nervioso con receta)."""
    return scrape_vtex_api(ctx, "locatel", "https://www.locatelcolombia.com", ["4/28/190", "4/28/187", "4/25/160", "4/25/165"])


# ---------------------------------------------------------------------------------------------
# CAFAM: HTML de categoría con ?page=N. Los datos están en el propio HTML:
#   - window.__STATE__ = {...}  (caché de VTEX IO)  -> fuente principal
#   - <script type="application/ld+json"> ItemList  -> respaldo
#   - "recordsFiltered":N                           -> total de la categoría
# ---------------------------------------------------------------------------------------------
def extraer_state(html: str) -> Optional[dict]:
    m = re.search(r"__STATE__\s*=\s*\{", html)
    if not m:
        return None
    try:
        obj, _ = json.JSONDecoder().raw_decode(html, m.end() - 1)
    except ValueError:
        return None
    return obj if isinstance(obj, dict) else None


def resolver(x, st: dict, prof: int = 0):
    """Reemplaza las referencias {"type":"id","id":"..."} del caché por sus nodos."""
    if prof > 8 or x is None:
        return x
    if isinstance(x, dict):
        if x.get("type") == "id" and x.get("id") is not None:
            return resolver(st.get(x["id"]), st, prof + 1)
        if x.get("type") == "json" and x.get("json") is not None:
            return x["json"]
        return {k: resolver(v, st, prof + 1) for k, v in x.items()}
    if isinstance(x, list):
        return [resolver(v, st, prof + 1) for v in x]
    return x


def campo(x, prefijo: str):
    """Campos con argumentos, p. ej. items({"filter":"ALL"})."""
    if not isinstance(x, dict):
        return None
    for k, v in x.items():
        if k.startswith(prefijo):
            return v
    return None


def productos_desde_state(st: dict, base: str, fecha_hora: str, categoria_consulta: str, raw_clave: str = None) -> list[dict]:
    filas = []
    for k in [k for k in st if re.match(r"^Product:[^.]+$", k)]:
        p = resolver(st[k], st)
        items = campo(p, "items")
        it = items[0] if items else None
        of = _get(it, "sellers", 0, "commertialOffer") or {}
        precio = num(_get(p, "priceRange", "sellingPrice", "lowPrice"))
        lista = num(_get(p, "priceRange", "listPrice", "lowPrice"))
        precio = num(of.get("Price")) if precio is None else precio
        lista = num(of.get("ListPrice")) if lista is None else lista
        precio, lista, promo = _precios(precio, lista)
        disp = num(of.get("AvailableQuantity"))
        url = chr_(p.get("link"))
        if url is None and chr_(p.get("linkText")):
            url = f"{base}/{p['linkText']}/p"
        partes = [x for x in (p.get("productName"), p.get("description")) if x is not None]
        iid = (it or {}).get("itemId")
        filas.append({
            "comercio": "cafam", "producto_id": chr_(p.get("productId")),
            "sku_comercio": chr_(iid if iid is not None else p.get("productId")),
            "ean": chr_((it or {}).get("ean")), "referencia": chr_(p.get("productReference")),
            "nombre_original": chr_(p.get("productName")), "marca_original": chr_(p.get("brand")),
            "descripcion_original": chr_(p.get("description")),
            "categoria_origen": chr_(" || ".join(str(c) for c in (p.get("categories") or []))),
            "categoria_consulta": categoria_consulta, "url": url, "precio": precio, "precio_lista": lista,
            "en_promocion": promo, "disponible": None if disp is None else int(disp > 0), "moneda": "COP",
            "texto_original": " | ".join(partes), "fecha_hora": fecha_hora, "raw_clave": raw_clave})
    return filas


def productos_desde_ldjson(html: str, fecha_hora: str, categoria_consulta: str, raw_clave: str = None) -> list[dict]:
    filas = []
    for b in re.findall(r'<script type="application/ld\+json"[^>]*>(.*?)</script>', html, flags=re.S):
        try:
            obj = json.loads(b)
        except ValueError:
            continue
        if not isinstance(obj, dict) or obj.get("@type") != "ItemList":
            continue
        for el in obj.get("itemListElement", []):
            it = el.get("item") or {}
            ofe = it.get("offers") or {}
            precio = num(ofe.get("lowPrice") if ofe.get("lowPrice") is not None else ofe.get("price"))
            if precio is None:
                precio = num(_get(ofe, "offers", 0, "price"))
            precio = None if precio is not None and precio <= 0 else precio
            ident = chr_(it.get("@id"))
            partes = [x for x in (it.get("name"), it.get("description")) if x is not None]
            filas.append({
                "comercio": "cafam", "producto_id": None,
                "sku_comercio": chr_(it.get("sku") if it.get("sku") is not None else ident),
                "ean": chr_(it.get("gtin13") if it.get("gtin13") is not None else it.get("gtin")), "referencia": None,
                "nombre_original": chr_(it.get("name")), "marca_original": chr_((it.get("brand") or {}).get("name")),
                "descripcion_original": chr_(it.get("description")), "categoria_origen": None,
                "categoria_consulta": categoria_consulta, "url": ident, "precio": precio, "precio_lista": None,
                "en_promocion": None, "disponible": None, "moneda": "COP", "texto_original": " | ".join(partes),
                "fecha_hora": fecha_hora, "raw_clave": raw_clave})
    return filas


def parsear_cafam_html(html: str, fecha_hora: str, base: str, categoria_consulta: str, raw_clave: str = None) -> dict:
    st = extraer_state(html)
    datos = productos_desde_state(st, base, fecha_hora, categoria_consulta, raw_clave) if st else []
    origen = "state"
    if not datos:
        datos, origen = productos_desde_ldjson(html, fecha_hora, categoria_consulta, raw_clave), "ld+json (respaldo)"
    return {"datos": datos, "origen": origen if datos else "ninguno"}


def scrape_cafam(ctx: Contexto) -> dict:
    base, ruta, cat_consulta = "https://www.drogueriascafam.com.co", "/salud-y-medicamentos/dolor-y-malestar", "1/10"
    filas, total, completo, notas, pagina = [], None, True, [], 1
    while True:
        ruta_p = ruta if pagina == 1 else f"{ruta}?page={pagina}"
        try:
            res = fuente(ctx, "cafam", f"pag_{pagina:03d}", base + ruta_p, "html")
        except Exception as e:                           # noqa: BLE001
            notas.append(f"pág.{pagina} {e}")
            completo, res = False, None
        if res is None:
            break
        ctx.progreso(f"cafam: página {pagina}", comercio="cafam")
        if total is None:
            m = re.search(r'"recordsFiltered"\s*:\s*([0-9]+)', res["texto"])
            if m:
                total = int(m.group(1))
        pp = parsear_cafam_html(res["texto"], res["fecha_hora"], base, cat_consulta, res["clave"])
        notas.append(f"pág.{pagina}: {len(pp['datos'])} filas desde {pp['origen']}")
        if not pp["datos"]:
            break
        filas.extend(pp["datos"])
        acumulado = len({f["sku_comercio"] for f in filas})
        if total is not None and acumulado >= total:
            break
        pagina += 1
        if pagina > 60:
            notas.append("Máximo de 60 páginas alcanzado")
            completo = False
            break
    datos = unico_por_sku(pd.DataFrame(filas, columns=COLS)) if filas else None
    if datos is None or total is None or len(datos) < total:
        completo = False
    notas.append(f"Cafam: total del sitio={'NA' if total is None else total}, productos obtenidos={0 if datos is None else len(datos)}")
    return {"datos": datos, "total_sitio": total, "completo": completo, "notas": notas}


COMERCIOS = {
    "larebaja": {"nombre": "La Rebaja", "base_url": "https://www.larebajavirtual.com", "funcion": scrape_larebaja},
    "cafam": {"nombre": "Droguerías Cafam", "base_url": "https://www.drogueriascafam.com.co", "funcion": scrape_cafam},
    "locatel": {"nombre": "Locatel Colombia", "base_url": "https://www.locatelcolombia.com", "funcion": scrape_locatel},
}


def recolectar_comercio(comercio: str, ctx: Optional[Contexto] = None) -> dict:
    """Recolecta UN comercio y devuelve {'datos': DataFrame con COLS | None, 'total_sitio', 'completo', 'notas'}.
    Nunca lanza: un fallo se devuelve como estado `fallida` con el motivo en las notas."""
    ctx = ctx or Contexto()
    try:
        return COMERCIOS[comercio]["funcion"](ctx)
    except Exception as e:                               # noqa: BLE001 - un comercio caído no detiene a los demás
        return {"datos": None, "total_sitio": None, "completo": False, "notas": [f"ERROR: {e}"]}


# ---------------------------------------------------------------------------------------------
# BASE DE DATOS: abrir, insertar validando, registrar la ejecución
# ---------------------------------------------------------------------------------------------
def abrir_base(ruta_db=None) -> sqlite3.Connection:
    con = sqlite3.connect(str(ruta_db or CFG["ruta_db"]))
    con.execute("PRAGMA foreign_keys = ON")
    esquema.crear_esquema(con)
    return con


def guardar_resultados(con: sqlite3.Connection, datos: pd.DataFrame, ctx: Contexto, comercio: str) -> dict:
    """Valida e inserta las observaciones de un comercio en UNA transacción; si algo falla, no queda nada a medias.
    Devuelve {'insertados', 'rechazados', 'anuncios_nuevos', 'motivos'}. Insertar dos veces lo mismo no duplica."""
    validas, rechazadas = validacion.validar_observaciones(datos[COLS])
    ahora = ahora_iso()
    with con:                                            # transacción: commit si todo sale bien, rollback si falla
        con.execute("""INSERT OR IGNORE INTO ejecuciones (ejecucion_id, comercio, inicio, estado)
                       VALUES (?,?,?, 'parcial')""", (ctx.ejecucion_id, comercio,
                                                     validas["fecha_hora"].min() if len(validas) else ahora))
        antes_anuncios = con.total_changes
        con.executemany("""INSERT OR IGNORE INTO anuncios
            (comercio, producto_id, sku_comercio, ean, referencia, nombre_original, marca_original,
             descripcion_original, categoria_origen, categoria_consulta, url, texto_original, primera_ejecucion)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                        [(r.comercio, r.producto_id, r.sku_comercio, r.ean, r.referencia, r.nombre_original,
                          r.marca_original, r.descripcion_original, r.categoria_origen, r.categoria_consulta, r.url,
                          r.texto_original, ctx.ejecucion_id) for r in validas.itertuples(index=False)])
        nuevos = con.total_changes - antes_anuncios
        ids = dict(con.execute("SELECT sku_comercio, anuncio_id FROM anuncios WHERE comercio = ?", (comercio,)).fetchall())
        antes = con.total_changes
        con.executemany("""INSERT OR IGNORE INTO observaciones
            (ejecucion_id, comercio, anuncio_id, fecha_hora, precio, precio_lista, en_promocion, disponible, moneda,
             url, raw_clave) VALUES (?,?,?,?,?,?,?,?,?,?,?)""",
                        [(ctx.ejecucion_id, comercio, ids[r.sku_comercio], r.fecha_hora, float(r.precio),
                          None if pd.isna(r.precio_lista) else float(r.precio_lista),
                          None if pd.isna(r.en_promocion) else int(r.en_promocion),
                          None if pd.isna(r.disponible) else int(r.disponible), r.moneda or "COP", r.url, r.raw_clave)
                         for r in validas.itertuples(index=False)])
        insertados = con.total_changes - antes
        con.executemany("""INSERT OR IGNORE INTO observaciones_rechazadas
            (ejecucion_id, comercio, sku_comercio, nombre_original, url, fecha_hora, precio, disponible, raw_clave,
             motivo, registrado) VALUES (?,?,?,?,?,?,?,?,?,?,?)""",
                        [(ctx.ejecucion_id, comercio, r.sku_comercio, r.nombre_original, r.url,
                          None if pd.isna(r.fecha_hora) else r.fecha_hora,
                          None if pd.isna(r.precio) else float(r.precio),
                          None if pd.isna(r.disponible) else int(r.disponible), r.raw_clave, r.motivo, ahora)
                         for r in rechazadas.itertuples(index=False)])
    return {"insertados": insertados, "rechazados": len(rechazadas), "anuncios_nuevos": nuevos,
            "motivos": rechazadas["motivo"].value_counts().to_dict() if len(rechazadas) else {}}


def registrar_ejecucion(con: sqlite3.Connection, ctx: Contexto, comercio: str, inicio: str, fin: str, n: int,
                        n_prod: int, total: Optional[int], estado: str, notas: str) -> None:
    with con:
        con.execute("""INSERT INTO ejecuciones (ejecucion_id, comercio, inicio, fin, modo, n_registros, n_productos,
                         total_sitio, estado, notas) VALUES (?,?,?,?,?,?,?,?,?,?)
                       ON CONFLICT(ejecucion_id, comercio) DO UPDATE SET inicio = excluded.inicio, fin = excluded.fin,
                         modo = excluded.modo, n_registros = excluded.n_registros, n_productos = excluded.n_productos,
                         total_sitio = excluded.total_sitio, estado = excluded.estado, notas = excluded.notas""",
                    (ctx.ejecucion_id, comercio, inicio, fin, ctx.modo, int(n), int(n_prod),
                     None if total is None else int(total), estado, notas))


def ultima_ejecucion_raw(comercios, dir_raw=None) -> str:
    dir_raw = Path(dir_raw or CFG["dir_raw"])
    ids = [d.name for c in comercios if (dir_raw / c).is_dir() for d in (dir_raw / c).iterdir() if d.is_dir()]
    if not ids:
        raise FileNotFoundError(f"No hay copias en {dir_raw}/ para reprocesar.")
    return max(ids)


def ejecuciones_raw(dir_raw=None) -> list[str]:
    dir_raw = Path(dir_raw or CFG["dir_raw"])
    return sorted({d.name for c in COMERCIOS if (dir_raw / c).is_dir() for d in (dir_raw / c).iterdir() if d.is_dir()},
                  reverse=True)


# ---------------------------------------------------------------------------------------------
# FUNCIÓN GENERAL: recolección completa -> validación -> inserción -> procesamiento -> resumen
# ---------------------------------------------------------------------------------------------
def ejecutar_recoleccion(comercios: Optional[list[str]] = None, modo: str = "online", ejecucion_raw: Optional[str] = None,
                         ruta_db=None, dir_raw=None, reanudar=None, pausa: Optional[float] = None,
                         progreso: Optional[Callable] = None, procesar: bool = True) -> pd.DataFrame:
    """Ejecuta la recolección de los comercios indicados y devuelve un resumen por comercio.

    modo "online": consulta los sitios y AÑADE una ejecución nueva (no toca las anteriores).
    modo "offline": reprocesa las copias de raw/ (sin consultar ningún sitio); por defecto, la última.
    reanudar: ID de una ejecución previa (o True = la última) para completarla reutilizando raw/.
    progreso(mensaje, **datos): función opcional para informar el avance (la usa la aplicación).
    """
    comercios = list(comercios or COMERCIOS)
    if modo not in ("online", "offline"):
        raise ValueError("modo debe ser 'online' u 'offline'")
    if reanudar and modo != "online":
        raise ValueError("`reanudar` solo aplica en modo online.")
    dir_raw = Path(dir_raw or CFG["dir_raw"])
    if modo == "offline" and ejecucion_raw is None:
        ejecucion_raw = ultima_ejecucion_raw(comercios, dir_raw)
    if reanudar is True:
        reanudar = ultima_ejecucion_raw(comercios, dir_raw)
    ejecucion_id = reanudar or (ejecucion_raw if modo == "offline" else None)
    ctx = Contexto(modo=modo, ejecucion_id=ejecucion_id, reanudar=bool(reanudar), dir_raw=dir_raw, pausa=pausa,
                   progreso=progreso)
    avisar = ctx.progreso

    with closing(abrir_base(ruta_db)) as con:
        resumen = []
        for nm in comercios:
            avisar(f"[{ctx.ejecucion_id} | {modo}] {COMERCIOS[nm]['nombre']} ...", comercio=nm, etapa="inicio")
            inicio = ahora_iso()
            res = recolectar_comercio(nm, ctx)
            datos = res["datos"]
            n = 0 if datos is None else len(datos)
            estado = "fallida" if n == 0 else ("completa" if res["completo"] else "parcial")
            ins = {"insertados": 0, "rechazados": 0, "anuncios_nuevos": 0, "motivos": {}}
            extra = []
            if n:
                if modo == "offline":
                    inicio = str(datos["fecha_hora"].min())
                try:
                    ins = guardar_resultados(con, datos, ctx, nm)
                except Exception as e:                   # noqa: BLE001 - la transacción ya hizo rollback
                    estado, extra = "fallida", [f"ERROR al insertar (sin cambios en la base): {e}"]
                if ins["rechazados"]:
                    extra.append(f"rechazados={ins['rechazados']} ({'; '.join(f'{k}: {v}' for k, v in ins['motivos'].items())})")
            registrar_ejecucion(con, ctx, nm, inicio, ahora_iso(), n,
                                0 if datos is None else datos["producto_id"].fillna(datos["sku_comercio"]).nunique(),
                                res.get("total_sitio"), estado,
                                " | ".join([f"insertados={ins['insertados']}"] + extra + list(res["notas"])))
            resumen.append({"ejecucion": ctx.ejecucion_id, "comercio": nm, "registros": n,
                            "total_sitio": res.get("total_sitio"), "estado": estado,
                            "insertados": ins["insertados"], "rechazados": ins["rechazados"],
                            "motivo": (res["notas"][-1] if estado == "fallida" and res["notas"] else "")})
            avisar(f"   -> {COMERCIOS[nm]['nombre']}: {n} registros, estado {estado}, insertados {ins['insertados']}",
                   comercio=nm, etapa="fin", estado=estado)

        if procesar and any(r["insertados"] or r["registros"] for r in resumen):
            import procesamiento
            avisar("Limpiando y emparejando productos...", etapa="procesamiento")
            previos = validacion.comparables_de_referencia(con, ctx.ejecucion_id)
            try:
                procesamiento.procesar_y_guardar(con, ctx.ejecucion_id, list(COMERCIOS))
            except ValueError:
                pass
            cob = validacion.cobertura_comparables(con, ctx.ejecucion_id, previos)
            for r in resumen:
                falt = cob["faltantes"].get(r["comercio"], [])
                if falt and r["estado"] == "completa" and not cob["cumple"].get(r["comercio"], True):
                    r["estado"] = "parcial"
                if r["estado"] != "fallida" and cob["n_referencia"]:
                    nota = (f"comparables de referencia presentes: {cob['n_referencia'] - len(falt)}/{cob['n_referencia']}"
                            + (f"; faltan {len(falt)}" if falt else ""))
                    with con:
                        con.execute("""UPDATE ejecuciones SET estado = ?, notas = notas || ' | ' || ?
                                       WHERE ejecucion_id = ? AND comercio = ?""",
                                    (r["estado"], nota, ctx.ejecucion_id, r["comercio"]))
    return pd.DataFrame(resumen)


ejecutar_scraping = ejecutar_recoleccion          # nombre usado en el Taller 1 (versión en R)
