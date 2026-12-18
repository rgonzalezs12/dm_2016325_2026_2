"""procesamiento.py - Limpieza, clasificación y correspondencia de productos (Taller 1, Minería de Datos, UNAL).

Categoría 29: analgésicos, antipiréticos y antiinflamatorios, incluidas presentaciones tópicas; excluye
combinaciones específicas para síntomas gripales.

Es la traducción a Python de `limpieza.R` (Taller 1). NO modifica el texto original: todo lo estandarizado
se guarda en tablas propias (`clasificacion`, `productos`, `correspondencia`, `obs_comparable`, `familias`).

Reglas (el detalle está en cada función):
  R-cat   La pertenencia a la categoría se decide por PRINCIPIO ACTIVO, no por la sección del sitio:
          1 = incluido, 0 = excluido (con motivo), NULL = revisar (no se clasifica a la fuerza).
  R1      Misma presentación en distintos comercios = mismo EAN Y mismo contenido.
  R2      Sin EAN: se asigna a un producto identificado por EAN solo si coinciden marca, principios
          activos, concentración y contenido y la coincidencia es única.
  Compar. Un producto es comparable si, en la MISMA ejecución, está en todos los comercios, pertenece a la
          categoría, no es paquete promocional, tiene precio y no tiene duplicados con precios distintos.

Cambios respecto del código R (se registran en la tabla `correcciones`, ver preparar_base.py):
  * el sufijo de contenido del `producto_id` tiene un formato fijo (`12.0un`); en R dependía de los demás
    valores del vector y podía cambiar de una ejecución a otra, rompiendo el historial de precios;
  * la subcategoría de un producto es la MÁS FRECUENTE entre sus anuncios (en R era la del primero).
"""
from __future__ import annotations

import math
import re
import sqlite3
from collections import Counter
from typing import Iterable, Optional

import pandas as pd

# ---------------------------------------------------------------------------------------------
# Texto
# ---------------------------------------------------------------------------------------------
_TILDES = str.maketrans("áéíóúüñÁÉÍÓÚÜÑ", "aeiouunAEIOUUN")
_RE = re.ASCII          # \b, \d y \s se comportan como en PCRE (R): solo ASCII


def _na(x) -> bool:
    return x is None or (isinstance(x, float) and math.isnan(x)) or x is pd.NA


def _a_objeto(d: pd.DataFrame) -> pd.DataFrame:
    """Vacíos como None (pandas 3 los convierte en NaN en columnas de texto)."""
    return d.astype(object).where(d.notna(), None)


def sin_tildes(x) -> Optional[str]:
    return None if _na(x) else str(x).translate(_TILDES)


def norm_txt(x) -> Optional[str]:
    """Mayúsculas, sin tildes y con espacios simples (para comparar, nunca para mostrar)."""
    s = sin_tildes(x)
    return None if s is None else re.sub(r"\s+", " ", s.upper().strip())


def get_spec(tn: Optional[str], campo: str) -> Optional[str]:
    """Valor de un campo de la ficha técnica dentro de texto_original ("Campo: valor | Campo2: ...")."""
    if tn is None:
        return None
    m = re.search(r"(?:^|\| )" + campo + r": ([^|]*)", tn)
    return m.group(1).strip() if m else None


def a_num(x) -> Optional[float]:
    if _na(x):
        return None
    try:
        return float(str(x).replace(",", "."))
    except ValueError:
        return None


def fmt_contenido(valor: float) -> str:
    """Formato FIJO del contenido dentro del producto_id: 12 -> '12.0', 2.5 -> '2.5', 0.25 -> '0.25'."""
    v = round(float(valor), 6)
    s = f"{v:.1f}" if abs(v * 10 - round(v * 10)) < 1e-9 else f"{v:.6f}".rstrip("0")
    return s


# ---------------------------------------------------------------------------------------------
# Diccionarios de principios activos (texto normalizado: mayúsculas, sin tildes)
# ---------------------------------------------------------------------------------------------
ACT_A = {   # analgésicos / antipiréticos / antiinflamatorios (incluye tópicos): determinan la inclusión
    "ACETAMINOFEN": r"ACETAMINOF|ACETAMONIFEN|PARACETAMOL", "IBUPROFENO": r"IBUPROFEN|\bBUPROFEN",
    "NAPROXENO": r"NAPROXEN", "DICLOFENACO": r"DICLOFENAC", "DEXKETOPROFENO": r"DEXKETOPROFEN",
    "KETOPROFENO": r"(?<!DEX)KETOPROFEN", "KETOROLACO": r"KETOROLAC", "PIROXICAM": r"PIROXICAM",
    "MELOXICAM": r"MELOXICAM", "ETORICOXIB": r"ETORICOXIB", "CELECOXIB": r"CELECOXIB",
    "INDOMETACINA": r"INDOMETACIN", "NIMESULIDA": r"NIMESULID", "NABUMETONA": r"NABUMETON",
    "FLURBIPROFENO": r"FLURBIPROFEN", "ACIDO_MEFENAMICO": r"ACIDO MEFENAMICO", "CLONIXINATO": r"CLONIXIN",
    "ACIDO_ACETILSALICILICO": r"ACETILSALICILIC|ASPIRINA|\bASA\b",
    "DIPIRONA": r"DIPIRONA|METAMIZOL|NORAMIDOPIRINA", "TRAMADOL": r"TRAMADOL", "CODEINA": r"CODEINA",
    "HIDROCODONA": r"HIDROCODONA", "SALICILATO_METILO": r"SALICILATO DE METILO|METIL SALICILATO|SALICILATO METILO",
    "MENTOL": r"MENTOL", "ALCANFOR": r"ALCANFOR|CANFOR", "CAPSAICINA": r"CAPSAICIN",
    "BENCIDAMINA": r"BENCIDAMINA|BENZIDAMINA",
}
ACT_ADY = {   # adyuvantes: no determinan la inclusión por sí solos
    "CAFEINA": r"CAFEIN", "ISOMETEPTENO": r"ISOMETEPTEN", "HIOSCINA": r"HIOSCIN|BUTILBROMURO|BUTILESCOPOLAMIN",
    "RELAJANTE_MUSCULAR": r"ORFENADRIN|TIZANIDIN|CICLOBENZAPRIN|METOCARBAMOL|CARISOPRODOL|BACLOFEN",
}
ACT_GRIPAL = {   # antigripales/descongestionantes/antitusivos asociados a un analgésico
    "FENILEFRINA": r"FENILEFRIN", "PSEUDOEFEDRINA": r"PSEUDOEFEDRIN", "CLORFENIRAMINA": r"CLORFENIRAMIN|CLORFENAMIN",
    "DEXTROMETORFANO": r"DEXTROMETORFAN", "GUAIFENESINA": r"GUAIFENESIN", "AMBROXOL": r"AMBROXOL",
    "BROMHEXINA": r"BROMHEXIN", "LORATADINA": r"LORATADIN", "DIFENHIDRAMINA": r"DIFENHIDRAMIN",
    "FENILPROPANOLAMINA": r"FENILPROPANOLAMIN", "OXIMETAZOLINA": r"OXIMETAZOLIN",
}
PAL_GRIPAL = re.compile(r"\bGRIPA|GRIPAL|ANTIGRIP|RESFRIAD|DESCONGEST|CONGESTION NASAL", _RE)
ACT_REVISAR = {   # ambiguos: se marcan "revisar" (no se clasifican a la fuerza)
    "LIDOCAINA": r"LIDOCAIN", "SUMATRIPTAN": r"SUMATRIPTAN", "RIZATRIPTAN": r"RIZATRIPTAN",
    "ZOLMITRIPTAN": r"ZOLMITRIPTAN", "ERGOTAMINA": r"ERGOTAMIN", "PREGABALINA": r"PREGABALIN",
    "GABAPENTINA": r"GABAPENTIN",
}
_C = lambda dic: {k: re.compile(v, _RE) for k, v in dic.items()}       # noqa: E731
_ACT_A, _ACT_ADY, _ACT_GRIPAL, _ACT_REVISAR = _C(ACT_A), _C(ACT_ADY), _C(ACT_GRIPAL), _C(ACT_REVISAR)
ACT_DEBIL = {"MENTOL", "ALCANFOR", "CAPSAICINA"}      # solos no bastan (p. ej. mentol en pastillas)
PAL_DOLOR = re.compile(r"DOLOR|MUSCULAR|ARTICULAR|ANALGES|CONTRAIRRITANTE|ALIVIA|ALIVIO|SPORT|DEPORT|LINIMENTO|TRAUMA|CONTUSION", _RE)


def detectar(txt: Optional[str], dic: dict) -> str:
    if txt is None:
        return ""
    return "+".join(k for k, rx in dic.items() if rx.search(txt))


# ---------------------------------------------------------------------------------------------
# Presentación: contenido, unidad y normalización
# ---------------------------------------------------------------------------------------------
RE_CONTEO = re.compile(r"(\d+)\s*(?:TABLETAS?|TABS?|COMPRIMIDOS?|COMP|CAPSULAS?|CAPS?|CAPLETAS?|GRAGEAS?|SOBRES?|"
                       r"SACHETS?|PARCHES?|AMPOLLAS?|UNIDADES?|UNDS?|SOFTGELS?|GELCAPS?|PASTILLAS?|SUPOSITORIOS?)\b", _RE)
RE_VOLPES = re.compile(r"(?<![/\d.,])(?<!\bEN )(\d+(?:[.,]\d+)?)\s*(ML|CC|GRS|GR|G|GRAMOS)\b", _RE)
RE_TOPICO = re.compile(r"\bGEL\b|CREMA|UNGUENTO|POMADA|SPRAY|AEROSOL|ROLL ?ON|LOCION|LINIMENTO|EMULGEL|JARABE|SUSPENSION|GOTAS", _RE)
# Formas ORALES que llevan "gel" o "líquido" en el nombre pero no son tópicas (p. ej. "cápsula líquida / líquido gel")
RE_ORAL_NOMBRE = re.compile(r"CAPSULA|SOFTGEL|GELCAP|TABLETA|COMPRIMIDO|CAPLETA|LIQUIDO GEL|LIQUIGEL|LIQUI GEL", _RE)

# Conversión a unidades base (Taller 2, §8.1): 1 L = 1000 mL; 1 kg = 1000 g; 1 g = 1000 mg
FACTORES_UNIDAD = {
    "ml": ("mL", 1.0), "cc": ("mL", 1.0), "l": ("mL", 1000.0), "lt": ("mL", 1000.0), "litro": ("mL", 1000.0),
    "g": ("g", 1.0), "gr": ("g", 1.0), "grs": ("g", 1.0), "gramos": ("g", 1.0), "kg": ("g", 1000.0), "mg": ("g", 0.001),
    "un": ("unidad", 1.0), "und": ("unidad", 1.0), "unidad": ("unidad", 1.0), "unidades": ("unidad", 1.0),
}


def normalizar_contenido(valor: Optional[float], unidad: Optional[str], paquetes: int = 1) -> tuple[Optional[float], Optional[str]]:
    """Contenido total en la unidad base (mL, g o unidad). `paquetes`: 2 envases de 200 mL -> 400 mL."""
    if valor is None or unidad is None or _na(valor) or _na(unidad):
        return None, None
    f = FACTORES_UNIDAD.get(str(unidad).strip().lower())
    if f is None:
        return None, None
    return round(float(valor) * max(int(paquetes), 1) * f[1], 6), f[0]


def contenido_desde_nombre(nombre_norm: Optional[str]) -> tuple[Optional[float], Optional[str]]:
    if nombre_norm is None:
        return None, None
    m = RE_CONTEO.search(nombre_norm)
    if m:
        return float(m.group(1)), "un"
    m = RE_VOLPES.search(nombre_norm)
    if m:
        return a_num(m.group(1)), ("ml" if m.group(2) in ("ML", "CC") else "g")
    return None, None


def contenido_larebaja(tn: Optional[str]) -> tuple[Optional[float], Optional[str]]:
    """La Rebaja trae la presentación estructurada ("Presentacionunidadmedida: BLISTER X 10", "Unidadmedida: ...")."""
    pu, um = get_spec(tn, "PRESENTACIONUNIDADMEDIDA"), get_spec(tn, "UNIDADMEDIDA")
    ct = a_num(get_spec(tn, "CANTIDADUNIDADESMEDIDA"))
    v = None
    if pu is not None:
        m = re.search(r"\bX\s*(\d+(?:[.,]\d+)?)", pu, _RE)
        if m:
            v = a_num(m.group(1))
    if v is None:
        v = ct
    if v is None or um is None:
        return None, None
    return v, ("g" if um in ("GRAMO", "G", "GR", "GRS") else "ml" if um in ("MILILITRO", "ML") else "un")


_RE_CONC = re.compile(r"(\d+(?:[.,]\d+)?)\s*(MG|MCG|UI|%)(?:\s*/\s*(\d+(?:[.,]\d+)?)\s*(ML|G))?", _RE)


def extraer_concentracion(txt: Optional[str]) -> Optional[str]:
    """"500 mg", "1 %", "160 mg/5ml": se estandariza sin modificar el texto original."""
    if txt is None:
        return None
    hallados = []
    for m in _RE_CONC.finditer(txt):
        h = re.sub(r"\s+", "", m.group(0)).replace(",", ".")
        h = re.sub(r"^(\d+(?:\.\d+)?)(MG|MCG|UI|%)", r"\1 \2", h, flags=_RE).lower()
        if h not in hallados:
            hallados.append(h)
    return " / ".join(hallados) if hallados else None


# ---------------------------------------------------------------------------------------------
# Carga y enriquecimiento
# ---------------------------------------------------------------------------------------------
def cargar_datos(con: sqlite3.Connection, ejecucion_id: str) -> pd.DataFrame:
    return pd.read_sql_query("""
        SELECT o.obs_id, a.anuncio_id, a.comercio, a.sku_comercio, a.ean, a.nombre_original, a.marca_original,
               a.descripcion_original, a.categoria_origen, a.categoria_consulta, a.texto_original,
               o.ejecucion_id, o.fecha_hora, o.precio, o.precio_lista, o.en_promocion, o.disponible,
               o.url AS url_obs
        FROM observaciones o JOIN anuncios a USING (anuncio_id)
        WHERE o.ejecucion_id = ? AND COALESCE(o.descartada, 0) = 0
        ORDER BY o.obs_id""", con, params=(ejecucion_id,))


def pa_util(pa: Optional[str]) -> bool:
    """¿El campo "Principio activo" del comercio trae información útil?"""
    return (not _na(pa) and pa != "" and
            not re.search(r"NO CODIFICADO|^(N/?A|NO APLICA|NINGUNO|NINGUNA|SIN INFORMACION|-+|0)$", pa))


def enriquecer(d: pd.DataFrame) -> pd.DataFrame:
    d = d.copy()
    d["nombre_norm"] = d["nombre_original"].map(norm_txt)
    tn = d["texto_original"].map(norm_txt)
    ean = d["ean"].map(lambda x: "" if _na(x) else re.sub(r"^0+", "", re.sub(r"[^0-9]", "", str(x))))
    d["ean_norm"] = ean.map(lambda e: e if len(e) >= 8 else None)
    d["pa_campo"] = tn.map(lambda t: get_spec(t, "PRINCIPIO ACTIVO"))
    desc_cafam = [norm_txt(x) if c == "cafam" else None for x, c in zip(d["descripcion_original"], d["comercio"])]
    d["texto_clave"] = [(f"{n or ''} | {p or ''} | {dc or ''}").strip()
                        for n, p, dc in zip(d["nombre_norm"], d["pa_campo"], desc_cafam)]

    vals, unis = [], []
    for c, n, t in zip(d["comercio"], d["nombre_norm"], tn):
        v, u = contenido_larebaja(t) if c == "larebaja" else contenido_desde_nombre(n)
        topico = n is not None and RE_TOPICO.search(n) is not None
        if topico and u == "un" and v == 1:           # "1 unidad" de una crema o un jarabe no es un contenido real
            v, u = None, None
        vals.append(v)
        unis.append(u)
    d["contenido_valor"], d["contenido_unidad"] = vals, unis
    topico_pal = d["nombre_norm"].map(lambda n: n is not None and RE_TOPICO.search(n) is not None)

    d["concentracion"] = [extraer_concentracion(f"{n or ''} {dc or ''}" if n is not None else None)
                          for n, dc in zip(d["nombre_norm"], desc_cafam)]
    mk = d["marca_original"].map(norm_txt)
    mk = mk.map(lambda m: "AG" if m in ("AMERICAN GENERICS", "AMERICAN GENERIC") else m)
    d["marca_std"] = mk.map(lambda m: None if m is None or m == "" else m)

    d["act_a"] = d["texto_clave"].map(lambda t: detectar(t, _ACT_A))
    d["act_ady"] = d["texto_clave"].map(lambda t: detectar(t, _ACT_ADY))
    d["act_grip"] = d["texto_clave"].map(lambda t: detectar(t, _ACT_GRIPAL))
    d["act_rev"] = d["texto_clave"].map(lambda t: detectar(t, _ACT_REVISAR))
    d["kw_gripal"] = d["nombre_norm"].map(lambda n: n is not None and PAL_GRIPAL.search(n) is not None)

    d["es_paquete_promo"] = d["nombre_norm"].map(lambda n: int(n is not None and re.search(
        r"OFERTA|PAGUE|LLEVE|PRECIO ESPECIAL|\b2 ?X ?1\b|\bKIT\b|COMBO|GRATIS|DISPLAY", n, _RE) is not None))
    d["pediatrico"] = d["nombre_norm"].map(lambda n: int(n is not None and re.search(
        r"NINO|PEDIATR|KIDS|CHILDREN|INFANTIL|JUNIOR|BEBE", n, _RE) is not None))
    rx, otc = tn.map(lambda t: get_spec(t, "PRODUCTO RX")), tn.map(lambda t: get_spec(t, "PRODUCTO OTC"))
    cat_o = d["categoria_origen"].map(norm_txt)
    d["venta"] = [("OTC" if o == "SI" else "Con formula medica" if r == "SI" else
                   "OTC" if (c is not None and "OTC" in c) else "No informado") for o, r, c in zip(otc, rx, cat_o)]

    def _forma(nombre, topico, unidad):
        if nombre is not None and re.search(r"PARCHE|EMPLASTO", nombre):
            return "parche"
        if topico and not (nombre is not None and re.search(r"JARABE|SUSPENSION|GOTAS", nombre)):
            return "topico (gel/crema/spray)"
        return "liquido oral" if unidad == "ml" else "solido oral" if unidad == "un" else None

    # Corrección C3: una forma ORAL ("cápsula líquida", "líquido gel") no es tópica aunque el nombre diga "gel"
    es_oral = d["nombre_norm"].map(lambda n: n is not None and RE_ORAL_NOMBRE.search(n) is not None
                                   and not re.search(r"\bCREMA\b|\bUNGUENTO\b|\bPOMADA\b|\bSPRAY\b|\bROLL", n))
    d["forma"] = [_forma(n, t and not o, u) for n, t, o, u in
                  zip(d["nombre_norm"], topico_pal, es_oral, d["contenido_unidad"])]
    return _a_objeto(d)


# ---------------------------------------------------------------------------------------------
# Pertenencia a la categoría
# ---------------------------------------------------------------------------------------------
def clasificar_categoria(d: pd.DataFrame) -> pd.DataFrame:
    d = _a_objeto(d.copy().reset_index(drop=True))
    n = len(d)
    cat: list = [None] * n
    motivo: list = [None] * n
    confianza = ["declarado"] * n
    act_a = list(d["act_a"])
    for i in range(n):
        activos = act_a[i].split("+") if act_a[i] else []
        fuertes = [a for a in dict.fromkeys(activos) if a not in ACT_DEBIL]
        solo_debil = len(activos) > 0 and len(fuertes) == 0
        pal_dolor = PAL_DOLOR.search(d["texto_clave"][i]) is not None
        tiene_a = len(fuertes) > 0 or (solo_debil and pal_dolor)
        grip = bool(d["act_grip"][i]) or bool(d["kw_gripal"][i])
        nombre, pa_campo = d["nombre_norm"][i] or "", d["pa_campo"][i]
        if tiene_a and grip:
            cat[i], motivo[i] = 0, "combinacion para sintomas gripales (excluida por el tema)"
        elif not tiene_a and d["kw_gripal"][i]:
            cat[i], motivo[i] = 0, "producto para sintomas gripales (excluido por el tema)"
        elif tiene_a:
            cat[i], motivo[i] = 1, "principio activo analgesico/antipiretico/antiinflamatorio: " + act_a[i]
        elif solo_debil:
            motivo[i] = "solo activos topicos debiles sin indicacion de dolor, revisar: " + act_a[i]
        elif d["act_rev"][i]:
            motivo[i] = "principio activo ambiguo, revisar: " + d["act_rev"][i]
        elif pa_util(pa_campo) and re.search(r"ANALGES|ANTIINFLAM", nombre):
            motivo[i] = "el nombre sugiere analgesico pero el principio activo declarado no es farmacologico, revisar"
        elif pa_util(pa_campo) or d["act_ady"][i] or d["act_grip"][i]:
            cat[i] = 0
            otros = pa_campo if pa_util(pa_campo) else "+".join(x for x in (d["act_ady"][i], d["act_grip"][i]) if x)
            motivo[i] = "principio activo fuera de la categoria: " + otros
        else:
            motivo[i] = "principio activo no identificable, revisar"

    # Herencia por EAN: el mismo código de barras es el mismo producto. Un anuncio sin clasificar hereda la
    # clasificación de otros con ese EAN solo si todos los clasificados coinciden.
    eans = list(d["ean_norm"])
    for e in dict.fromkeys(x for x, c in zip(eans, cat) if x is not None and c is None):
        ix = [i for i, x in enumerate(eans) if x == e]
        cl = list(dict.fromkeys(cat[i] for i in ix if cat[i] is not None))
        if len(cl) == 1:
            fuente = next(i for i in ix if cat[i] is not None)
            for i in ix:
                if cat[i] is None:
                    cat[i] = cl[0]
                    act_a[i] = act_a[fuente]
                    motivo[i] = f"heredada por EAN ({e}, clasificado {cl[0]} en {d['comercio'][fuente]}): {motivo[fuente]}"
                    confianza[i] = "heredado por EAN"
    d["act_a"] = act_a
    d["en_categoria"] = cat
    d["motivo_categoria"], d["confianza_categoria"] = motivo, confianza

    def _pa_std(a, ady, pa):
        base = a + (("+" + ady) if ady else "") if a else (pa if pa_util(pa) else None)
        return None if base is None else base.replace("++", "+")

    d["principio_activo_std"] = [_pa_std(a, y, p) for a, y, p in zip(d["act_a"], d["act_ady"], d["pa_campo"])]

    def _sub(c, forma, a, pa_std):
        if _na(c) or c == 0:
            return None
        if forma in ("topico (gel/crema/spray)", "parche") or re.search(r"SALICILATO|MENTOL|ALCANFOR|CAPSAICINA", a):
            return "Analgesico/antiinflamatorio topico"
        if "+" in a:
            return "Combinacion analgesica oral"
        if pa_std is not None and re.match(r"^ACETAMINOFEN(\+CAFEINA)?$", pa_std):
            return "Acetaminofen oral"
        if a == "ACIDO_ACETILSALICILICO":
            return "Acido acetilsalicilico oral"
        if a in ("TRAMADOL", "CODEINA", "HIDROCODONA"):
            return "Opioide oral (con formula)"
        return "AINE oral u otro analgesico oral"

    d["subcategoria_std"] = [_sub(c, f, a, p) for c, f, a, p in
                             zip(d["en_categoria"], d["forma"], d["act_a"], d["principio_activo_std"])]
    return _a_objeto(d)


# ---------------------------------------------------------------------------------------------
# Correspondencia entre comercios
# ---------------------------------------------------------------------------------------------
def id_producto(ean_norm: str, valor: float, unidad: str) -> str:
    """Identificador común: EAN + contenido con formato fijo, p. ej. EAN7702132004330-16.0un."""
    return f"EAN{ean_norm}-{fmt_contenido(valor)}{unidad}"


def asignar_producto(d: pd.DataFrame) -> pd.DataFrame:
    d = d.copy()
    cont = [None if v is None or pd.isna(v) or u is None else f"{fmt_contenido(v)}{u}"
            for v, u in zip(d["contenido_valor"], d["contenido_unidad"])]
    pid, regla = [None] * len(d), [None] * len(d)
    ok1 = [e is not None and c is not None for e, c in zip(d["ean_norm"], cont)]
    for i, ok in enumerate(ok1):
        if ok:
            pid[i] = f"EAN{d['ean_norm'][i]}-{cont[i]}"
            regla[i] = "R1: mismo EAN y mismo contenido"
    kkey = [("|".join([m, a, c, ct]) if (m is not None and a and c is not None and ct is not None) else None)
            for m, a, c, ct in zip(d["marca_std"], d["act_a"], d["concentracion"], cont)]
    base: dict[str, set] = {}
    for i, k in enumerate(kkey):
        if k is not None and ok1[i]:
            base.setdefault(k, set()).add(pid[i])
    mapa = {k: next(iter(v)) for k, v in base.items() if len(v) == 1}
    for i, k in enumerate(kkey):
        if pid[i] is None and k is not None and k in mapa:
            pid[i] = mapa[k]
            regla[i] = "R2: sin EAN; coincide marca+activos+concentracion+contenido con un producto con EAN"
    d["producto_id"], d["regla"] = pid, regla
    return _a_objeto(d)


def marcar_comparables(d: pd.DataFrame, comercios: Iterable[str]) -> pd.DataFrame:
    d = _a_objeto(d.copy().reset_index(drop=True))
    comercios = list(comercios)
    en_cat = d["en_categoria"].map(lambda x: not _na(x) and int(x) == 1)
    d["elegible"] = en_cat & (d["es_paquete_promo"].astype(int) == 0) & d["precio"].notna() & d["producto_id"].notna()
    n_dup = [1] * len(d)
    conflicto = [0] * len(d)
    grupos: dict[tuple, list[int]] = {}
    for i, (c, p) in enumerate(zip(d["comercio"], d["producto_id"])):
        if p is not None and not _na(p):
            grupos.setdefault((c, p), []).append(i)
    for ix in grupos.values():
        for i in ix:
            n_dup[i] = len(ix)
        if len(ix) > 1 and len({None if pd.isna(d["precio"][i]) else d["precio"][i] for i in ix}) > 1:
            for i in ix:
                conflicto[i] = 1
    d["n_dup"], d["dup_conflicto"] = n_dup, conflicto
    d["usable"] = d["elegible"] & (d["dup_conflicto"] == 0)
    cobertura = d[d["usable"].astype(bool)].groupby("producto_id")["comercio"].nunique()
    ok = set(cobertura[cobertura == len(comercios)].index)
    d["comparable"] = (d["usable"].astype(bool) & d["producto_id"].isin(ok)).astype(int)
    d["precio_unidad"] = [p / v if (pd.notna(p) and pd.notna(v) and v > 0) else None
                          for p, v in zip(d["precio"], d["contenido_valor"])]
    return d


def procesar_ejecucion(con: sqlite3.Connection, ejecucion_id: str, comercios: Optional[Iterable[str]] = None) -> pd.DataFrame:
    """Lee SQLite, limpia, clasifica y empareja una ejecución (no escribe nada)."""
    d = cargar_datos(con, ejecucion_id)
    if d.empty:
        raise ValueError(f"No hay observaciones para la ejecucion {ejecucion_id}")
    comercios = list(comercios) if comercios else sorted(d["comercio"].unique())
    d = enriquecer(d)
    d = clasificar_categoria(d)
    d = asignar_producto(d)
    return marcar_comparables(d, comercios)


# ---------------------------------------------------------------------------------------------
# Familias: mismo producto en distintos tamaños
# ---------------------------------------------------------------------------------------------
# La "línea" no se puede leer del texto de forma fiable; se declara a mano por EAN SOLO cuando dos líneas
# comparten todo lo demás (validado revisando los nombres originales).
LINEA_MANUAL = {"7703363006094": "ACTIVGEL", "7703363006100": "ACTIVGEL",    # Dolex Activgel: cápsulas líquidas
                "7707172688939": "AVANZADO", "7707397791490": "AVANZADO"}    # Dolex Avanzado: tabletas


def moda(valores: Iterable) -> Optional[str]:
    v = [x for x in valores if x is not None and not _na(x) and x != ""]
    if not v:
        return None
    c = Counter(v)
    return sorted(c, key=lambda k: (-c[k], k))[0]


def construir_familias(con: sqlite3.Connection) -> pd.DataFrame:
    p = pd.read_sql_query("""SELECT producto_id, marca_std, principio_activo_std, concentracion, contenido_valor,
                             contenido_unidad FROM productos WHERE comparable = 1""", con)
    if p.empty:
        return pd.DataFrame(columns=["producto_id", "familia", "n_tamanos"])
    ean = p["producto_id"].str.replace(r"^EAN([0-9]+)-.*$", r"\1", regex=True)

    def _conc(c):                       # primer valor numérico + su unidad ("250 mg / 65 mg" -> "250mg")
        c = ("" if _na(c) else str(c)).lower()
        m = re.match(r"^[ ]*([0-9.]+ *(?:mg|mcg|g|%))", c)
        return m.group(1).replace(" ", "") if m else ""

    p["familia"] = [" ".join(str(x) for x in (m, a, _conc(c), LINEA_MANUAL.get(e, ""), f"[{u}]") if str(x) not in ("", "None")).strip()
                    for m, a, c, e, u in zip(p["marca_std"], p["principio_activo_std"], p["concentracion"], ean, p["contenido_unidad"])]
    p["n_tamanos"] = p.groupby("familia")["contenido_valor"].transform("nunique")
    return p.sort_values(["familia", "contenido_valor"])[["producto_id", "familia", "n_tamanos"]]


# ---------------------------------------------------------------------------------------------
# Persistencia en SQLite
# ---------------------------------------------------------------------------------------------
def _v(x):
    """Valor Python nativo para SQLite (NaN/NA -> None)."""
    if _na(x):
        return None
    return x.item() if hasattr(x, "item") else x


def guardar_procesamiento(con: sqlite3.Connection, d: pd.DataFrame) -> None:
    """Escribe clasificación, productos, correspondencia y comparabilidad de UNA ejecución (upsert; no borra)."""
    ejecuciones = d["ejecucion_id"].unique()
    assert len(ejecuciones) == 1, "guardar_procesamiento procesa una ejecución a la vez"
    with con:
        for r in d.itertuples(index=False):
            cu, vu = normalizar_contenido(_v(r.contenido_valor), _v(r.contenido_unidad))
            con.execute("""INSERT OR REPLACE INTO clasificacion
                (anuncio_id, en_categoria, motivo_categoria, confianza_categoria, principio_activo_std, forma, venta,
                 es_paquete_promo, pediatrico, ean_norm, marca_std, subcategoria_std, concentracion,
                 contenido_valor, contenido_unidad, contenido_total, unidad_base, n_dup_en_comercio, dup_conflicto)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                        (int(r.anuncio_id), _v(r.en_categoria), r.motivo_categoria, r.confianza_categoria,
                         _v(r.principio_activo_std), _v(r.forma), r.venta, int(r.es_paquete_promo), int(r.pediatrico),
                         _v(r.ean_norm), _v(r.marca_std), _v(r.subcategoria_std), _v(r.concentracion),
                         _v(r.contenido_valor), _v(r.contenido_unidad), cu, vu, int(r.n_dup), int(r.dup_conflicto)))
        u = d[d["producto_id"].notna()]
        for pid, g in u.groupby("producto_id", sort=True):
            cv, cun = _v(g["contenido_valor"].iloc[0]), _v(g["contenido_unidad"].iloc[0])
            ct, ub = normalizar_contenido(cv, cun)
            pas = sorted({a for x in g["principio_activo_std"].dropna() for a in x.split("+")})
            descr = g["nombre_original"].iloc[g["nombre_original"].str.len().to_numpy().argmax()]
            conc = next((x for x in g["concentracion"] if not _na(x)), None)
            con.execute("""INSERT INTO productos (producto_id, descripcion, marca_std, principio_activo_std, subcategoria_std,
                    contenido_valor, contenido_unidad, contenido_total, unidad_base, unidades_empaque, concentracion, comparable)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(producto_id) DO UPDATE SET descripcion=excluded.descripcion, marca_std=excluded.marca_std,
                    principio_activo_std=excluded.principio_activo_std, subcategoria_std=excluded.subcategoria_std,
                    contenido_valor=excluded.contenido_valor, contenido_unidad=excluded.contenido_unidad,
                    contenido_total=excluded.contenido_total, unidad_base=excluded.unidad_base,
                    unidades_empaque=excluded.unidades_empaque, concentracion=excluded.concentracion,
                    comparable=MAX(productos.comparable, excluded.comparable)""",
                        (pid, descr, moda(g["marca_std"]), "+".join(pas) if pas else None,
                         moda(g["subcategoria_std"]), cv, cun, ct, ub,
                         int(cv) if cun == "un" and cv is not None else 1, conc, int(g["comparable"].max())))
        for r in u.itertuples(index=False):
            con.execute("""INSERT INTO correspondencia (anuncio_id, producto_id, comparable, regla) VALUES (?,?,?,?)
                ON CONFLICT(anuncio_id) DO UPDATE SET producto_id=excluded.producto_id,
                    comparable=excluded.comparable, regla=excluded.regla""",
                        (int(r.anuncio_id), r.producto_id, int(r.comparable), r.regla))
        sin = [int(a) for a in d.loc[d["producto_id"].isna(), "anuncio_id"]]
        for a in sin:                      # cambió la regla: se quita la fila vieja
            con.execute("DELETE FROM correspondencia WHERE anuncio_id = ?", (a,))
        for r in d.itertuples(index=False):
            con.execute("INSERT OR REPLACE INTO obs_comparable (obs_id, ejecucion_id, comparable) VALUES (?,?,?)",
                        (int(r.obs_id), r.ejecucion_id, int(r.comparable)))
        fam = construir_familias(con)
        con.execute("DELETE FROM familias")
        con.executemany("INSERT INTO familias (producto_id, familia, n_tamanos) VALUES (?,?,?)",
                        [(a, b, int(c)) for a, b, c in fam.itertuples(index=False)])


def procesar_y_guardar(con: sqlite3.Connection, ejecucion_id: str, comercios: Optional[Iterable[str]] = None) -> pd.DataFrame:
    d = procesar_ejecucion(con, ejecucion_id, comercios)
    guardar_procesamiento(con, d)
    return d
