"""texto.py - Taller 4: procesamiento de texto, atributos, corrección de consultas, vectorización, ranking,
emparejamiento y temas.  Lo usan la aplicación (paginas/), el script `construir_objetos.py`, el documento
`taller_4.qmd` y las pruebas, sin duplicar código.  No importa Streamlit ni accede a la base (el SQL vive en db.py).

Secciones
  1. Limpieza y normalización (HTML, ruido, Unicode, números/unidades, sinónimos) y tokenización/stemming
  2. Atributos con reglas (marca, principio activo, forma, concentración, contenido, unidades, variante)
  3. Corrección ortográfica de la consulta (distancia de edición contra el vocabulario del corpus)
  4. Representaciones (TF-IDF de palabras, TF-IDF de caracteres, BM25, LSA) y estrategias de recuperación
  5. Emparejamiento automático entre comercios (similitud textual + reglas sobre atributos)
  6. Temas (K-means sobre LSA) y utilidades de evaluación
"""
from __future__ import annotations

import html as _html
import math
import re
import unicodedata
from dataclasses import dataclass, field
from typing import Iterable, Optional

import numpy as np
import pandas as pd
from rapidfuzz.distance import DamerauLevenshtein, Levenshtein
from scipy import sparse
from sklearn.feature_extraction.text import CountVectorizer, TfidfVectorizer
from sklearn.preprocessing import normalize as _l2

SEMILLA = 42

# =====================================================================================================
# 1. LIMPIEZA Y NORMALIZACIÓN
# =====================================================================================================
_RE_SCRIPT = re.compile(r"<(script|style)\b.*?</\1>", re.I | re.S)
_RE_TAG = re.compile(r"<[^>]+>")
_RE_URL = re.compile(r"(https?://|www\.)\S+|\S+@\S+\.\S+", re.I)
# El registro sanitario INVIMA, el EAN/SKU y similares NO se usan como entrada de ningún método (enunciado, sección 6):
_RE_REGISTRO = re.compile(
    r"(registro\s+sanitario|reg\.?\s*san\.?|invima|rs\s*:)\s*(n[º°o]\.?\s*)?[:\-]?\s*(invima\s*)?[A-Za-z0-9\-/\.]{5,}", re.I)
_RE_CODIGO_SANITARIO = re.compile(r"\b(\d{4}[mM]-?\d{4,8}(-?[rR]\d+)?|ns[a-z]{0,3}\d{4,}[\w\-]*|rs[a-z]{2,3}\d{4,}[\w\-]*)\b")
_RE_LARGO = re.compile(r"\b\d{8,}\b")                      # EAN, SKU, teléfonos
_RE_EMOJI = re.compile("[\U0001F300-\U0001FAFF☀-➿⬀-⯿️‍]")
_RE_PLANTILLA_LOCATEL = re.compile(r"¡?\s*no dejes que la mala salud limite tu vida\s*!?|mejora tu bienestar con\s+\S+(?:\s+\S+){0,2}", re.I)
_RE_IDKIT = re.compile(r"\b(idkit|ciudades exentas|dimensiones|vendedor|devoluciones)\b[^|]*", re.I)


def contiene_html(t) -> bool:
    return bool(t) and bool(re.search(r"<[a-zA-Z/][^>]*>|&[a-z]+;|&#\d+;", str(t)))


def contiene_emoji(t) -> bool:
    return bool(t) and bool(_RE_EMOJI.search(str(t)))


_ES = {"de", "la", "el", "en", "y", "con", "para", "los", "las", "que", "por", "una", "un", "del", "se", "al", "su"}
_EN = {"the", "and", "with", "for", "of", "is", "to", "in", "your", "this", "that", "you", "from", "use"}


def parece_ingles(t) -> bool:
    """Heurística simple: más palabras vacías del inglés que del español (textos en otro idioma)."""
    p = re.findall(r"[a-z]+", str(t or "").lower())
    return len(p) >= 6 and sum(w in _EN for w in p) > sum(w in _ES for w in p)


def limpiar_html(t) -> str:
    t = _html.unescape(str(t if t is not None else ""))
    t = _RE_SCRIPT.sub(" ", t)
    t = re.sub(r"</?(br|p|li|h\d|div|tr)\b[^>]*>", " ", t, flags=re.I)
    t = _RE_TAG.sub(" ", t)
    return _html.unescape(t)


def quitar_ruido(t: str) -> str:
    """URL, correos, registros sanitarios, códigos largos (EAN/SKU) y emojis."""
    t = _RE_URL.sub(" ", t)
    t = _RE_PLANTILLA_LOCATEL.sub(" ", t)
    t = _RE_REGISTRO.sub(" ", t)
    t = _RE_CODIGO_SANITARIO.sub(" ", t)
    t = _RE_LARGO.sub(" ", t)
    return _RE_EMOJI.sub(" ", t)


def sin_tildes(t: str) -> str:
    t = unicodedata.normalize("NFKD", t)
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


def _numeros(t: str) -> str:
    t = re.sub(r"(?<![\d.,])([1-9]\d{0,2})\.(\d{3})(?![\d])", r"\1\2", t)      # 1.000 -> 1000
    t = re.sub(r"(?<=\d),(?=\d)", ".", t)                                       # 2,5 -> 2.5
    return t


# Sinónimos y abreviaturas del dominio (se aplican a documentos y consultas por igual).
SINONIMOS = {
    "tab": "tableta", "tabs": "tableta", "tabl": "tableta", "tabletas": "tableta", "comprimido": "tableta",
    "comprimidos": "tableta", "comp": "tableta", "cubiertas": "", "recubiertas": "", "rec": "", "oral": "",
    "cap": "capsula", "caps": "capsula", "capsulas": "capsula", "capsule": "capsula",
    "jar": "jarabe", "jarabes": "jarabe", "sol": "solucion", "soluc": "solucion", "susp": "suspension",
    "inyec": "inyectable", "amp": "ampolla", "ampollas": "ampolla",
    "und": "unidad", "unds": "unidad", "unid": "unidad", "unidades": "unidad", "uds": "unidad", "ud": "unidad",
    "ung": "unguento", "ungüento": "unguento", "unguentos": "unguento", "cremas": "crema", "geles": "gel",
    "gr": "g", "grs": "g", "gramo": "g", "gramos": "g", "cc": "ml", "mls": "ml", "mgs": "mg",
    "lt": "l", "lts": "l", "litro": "l", "litros": "l", "mililitros": "ml",
    "paracetamol": "acetaminofen", "acetaminofeno": "acetaminofen", "ibuprofen": "ibuprofeno",
    "diclofenac": "diclofenaco", "naproxen": "naproxeno", "ketoprofen": "ketoprofeno", "meloxicán": "meloxicam",
    "ninos": "nino", "children": "nino", "child": "nino", "ninas": "nino", "nina": "nino", "infantil": "nino", "infantiles": "nino", "pediatrico": "nino",
    "pediatrica": "nino", "kids": "nino", "adultos": "adulto", "fuerte": "forte", "maximo": "max", "xtra": "extra",
    "bloqueador": "", "antiinflamatorios": "antiinflamatorio", "analgesicos": "analgesico",
}
# Palabras vacías: lista base del español MENOS las que cambian el producto ("sin", "con", "para" se conservan
# en la lista de protegidas) y MÁS ruido comercial propio del dominio.
STOPWORDS_BASE = {"de", "del", "la", "las", "el", "los", "un", "una", "unos", "unas", "y", "o", "e", "a", "al", "en",
                  "por", "que", "se", "su", "sus", "es", "lo", "le", "como", "mas", "muy", "este", "esta", "son", "ser", "tu", "tus", "te", "mi",
                  "nos", "ya", "si", "cada", "hasta", "sobre", "puede", "pueden", "debe", "ha", "han"}
STOPWORDS_COMERCIAL = {"oferta", "ofertas", "precio", "especial", "pague", "lleve", "nueva", "nuevo", "formula",
                       "caja", "frasco", "envase", "tubo", "cu", "c", "ref", "descuento", "promocion", "pack"}
PROTEGIDAS = {"sin", "con", "para", "x"}                      # NO son stopwords: «sin azúcar», «con cafeína», «para niños»
STOPWORDS = (STOPWORDS_BASE | STOPWORDS_COMERCIAL) - PROTEGIDAS

_UNIDADES_PEGAR = {"mg", "mcg", "g", "ml", "l", "ui", "%", "tableta", "capsula", "unidad", "sobre", "ampolla", "parche",
                   "dosis", "sachet", "gragea", "supositorio", "kg"}


def tokens_planos(t, sinonimos: bool = True) -> list[str]:
    """Texto -> lista de tokens normalizados (minúsculas, sin tildes, números y unidades separados, sinónimos).
    Conserva '/', '+' y '%' porque definen concentraciones (160 mg / 5 ml) y combinaciones (a + b)."""
    t = limpiar_html(t)
    t = quitar_ruido(t)
    t = sin_tildes(t.lower())
    t = _numeros(t)
    t = re.sub(r"\bextra\s*fuerte\b", "extraforte", t)               # «extra fuerte» y «extrafuerte» son la misma línea
    t = re.sub(r"\bactiv\s*gel\b", "activgel", t)
    t = re.sub(r"\brapid[oa]\s+accion\b", "rapidaaccion", t)
    t = re.sub(r"\bliquid[oa]s?\s+gels?\b", "capsula liquida", t)            # «Apronax liquid gels» = cápsula líquida
    toks = re.findall(r"[a-z]+|\d+(?:\.\d+)?|[/+%]", t)
    if sinonimos:
        out = []
        for w in toks:
            w = SINONIMOS.get(w, w)
            if w:
                out.append(w)
        toks = out
    return toks


def forma_plana(t) -> str:
    return " ".join(tokens_planos(t))


def _pegar_unidades(toks: list[str]) -> list[str]:
    """«500 mg» -> «500mg»; «x 10» -> «x10»: el número y la unidad definen la presentación y no se separan."""
    out, i = [], 0
    while i < len(toks):
        w = toks[i]
        if re.fullmatch(r"\d+(?:\.\d+)?", w) and i + 1 < len(toks) and toks[i + 1] in _UNIDADES_PEGAR:
            out.append(w + toks[i + 1]); i += 2
        elif w == "x" and i + 1 < len(toks) and re.fullmatch(r"\d+(?:\.\d+)?", toks[i + 1]) and not (
                i + 2 < len(toks) and toks[i + 2] in _UNIDADES_PEGAR - {"tableta", "capsula", "unidad", "sobre", "ampolla"}):
            out.append("x" + toks[i + 1]); i += 2
        else:
            out.append(w); i += 1
    return out


def stem(w: str) -> str:
    """Stemmer muy ligero para español (plurales). No toca números, unidades ni palabras cortas."""
    if len(w) <= 4 or any(c.isdigit() for c in w):
        return w
    if w.endswith("ciones"):
        return w[:-6] + "cion"
    if w.endswith("es") and len(w) > 5 and w[-3] in "lrndzj":
        return w[:-2]
    if w.endswith("s") and not w.endswith(("ss", "us", "is")):
        return w[:-1]
    return w


def tokenizar(t, usar_stopwords: bool = True, usar_stem: bool = True) -> list[str]:
    toks = _pegar_unidades(tokens_planos(t))
    toks = [w for w in toks if w not in ("/", "+")]
    if usar_stopwords:
        toks = [w for w in toks if w not in STOPWORDS]
    if usar_stem:
        toks = [stem(w) for w in toks]
    return toks


def normalizar(t) -> str:
    """Texto normalizado listo para vectorizar (tokens separados por espacio)."""
    return " ".join(tokenizar(t))


def efecto_pasos_vocabulario(textos: Iterable) -> pd.DataFrame:
    """Tamaño del vocabulario después de cada paso del procesamiento (para el informe)."""
    textos = ["" if t is None else str(t) for t in textos]
    pasos = [
        ("1. Texto crudo (separado por espacios)", lambda t: t.split()),
        ("2. + quitar HTML y entidades", lambda t: limpiar_html(t).split()),
        ("3. + quitar URL, registros sanitarios, códigos largos y emojis", lambda t: quitar_ruido(limpiar_html(t)).split()),
        ("4. + minúsculas y sin tildes", lambda t: sin_tildes(quitar_ruido(limpiar_html(t)).lower()).split()),
        ("5. + puntuación fuera, número y unidad separados", lambda t: tokens_planos(t, sinonimos=False)),
        ("6. + sinónimos y abreviaturas", lambda t: tokens_planos(t)),
        ("7. + número y unidad unidos (500mg, x10)", lambda t: _pegar_unidades(tokens_planos(t))),
        ("8. + stopwords revisadas", lambda t: tokenizar(t, True, False)),
        ("9. + stemming ligero de plurales", lambda t: tokenizar(t, True, True)),
    ]
    filas, previo = [], None
    for nombre, f in pasos:
        voc = set()
        n_tok = 0
        for t in textos:
            tk = f(t)
            voc.update(tk)
            n_tok += len(tk)
        filas.append({"paso": nombre, "vocabulario": len(voc), "tokens": n_tok,
                      "cambio_vocab": None if previo is None else len(voc) - previo})
        previo = len(voc)
    return pd.DataFrame(filas)


def bigramas(toks: list[str]) -> list[str]:
    return [a + "_" + b for a, b in zip(toks, toks[1:])]


# ---- Texto de cada anuncio: campos y limpieza ------------------------------------------------------
def extraer_ficha(texto_original) -> dict:
    """La Rebaja guarda una ficha 'Clave: valor | Clave: valor'. Solo se usan campos descriptivos del producto."""
    out = {}
    for clave in ("Principio activo", "Contenido", "Presentacion", "Unidadmedida", "Cantidadunidadesmedida",
                  "Presentacionunidadmedida"):
        m = re.search(rf"(?:^|\|)\s*{clave}\s*:\s*([^|]*)", str(texto_original or ""), re.I)
        if m:
            out[clave.lower()] = m.group(1).strip()
    return out


def texto_documento(nombre, descripcion, ficha: Optional[dict] = None, max_desc: int = 300) -> str:
    """Documento = nombre (peso doble) + principio activo de la ficha + inicio de la descripción ya limpia.
    La descripción puede traer cientos de palabras de advertencias legales; se limita para que no domine."""
    d = limpiar_html(descripcion)
    d = quitar_ruido(d)
    d = re.sub(r"\s+", " ", d).strip()
    d = d[:max_desc]
    partes = [str(nombre or ""), str(nombre or "")]
    if ficha and ficha.get("principio activo"):
        partes.append(ficha["principio activo"])
    partes.append(d)
    return " . ".join(p for p in partes if p)


def _frases(t: str) -> list[str]:
    return [re.sub(r"\s+", " ", f).strip() for f in re.split(r"[.!?¡¿\n]+", t) if len(f.strip()) >= 25]


def frases_repetidas(descripciones: Iterable, min_anuncios: int = 6) -> set:
    """Frases (≥25 caracteres, ya sin HTML) que se repiten en `min_anuncios` o más descripciones: son plantillas del
    comercio («¡No dejes que la mala salud limite tu vida!...») y no describen el producto."""
    cont: dict[str, int] = {}
    for d in descripciones:
        for f in set(_frases(sin_tildes(quitar_ruido(limpiar_html(d)).lower()))):
            cont[f] = cont.get(f, 0) + 1
    return {f for f, c in cont.items() if c >= min_anuncios}


def quitar_plantillas(descripcion, plantillas: set) -> str:
    t = quitar_ruido(limpiar_html(descripcion))
    if not plantillas:
        return t
    partes = re.split(r"([.!?¡¿\n]+)", t)
    return "".join("" if sin_tildes(re.sub(r"\s+", " ", p).strip().lower()) in plantillas else p for p in partes)


def construir_corpus(df: pd.DataFrame, min_anuncios_plantilla: int = 6) -> pd.DataFrame:
    """df con anuncio_id, comercio, nombre_original, descripcion_original, texto_original -> columnas de texto."""
    d = df.copy()
    d["ficha"] = d.texto_original.map(extraer_ficha)
    plantillas = frases_repetidas(d.descripcion_original, min_anuncios_plantilla)
    d["n_plantillas"] = [sum(1 for f in _frases(sin_tildes(quitar_ruido(limpiar_html(x)).lower())) if f in plantillas)
                         for x in d.descripcion_original]
    d["desc_limpia"] = [quitar_plantillas(x, plantillas) for x in d.descripcion_original]
    d["doc_texto"] = [texto_documento(n, desc, f) for n, desc, f in zip(d.nombre_original, d.desc_limpia, d.ficha)]
    d["doc_tokens"] = d.doc_texto.map(tokenizar)
    d["nom_tokens"] = d.nombre_original.map(tokenizar)
    d["doc_norm"] = d.doc_tokens.map(" ".join)
    d["nom_norm"] = d.nom_tokens.map(" ".join)
    return d


# =====================================================================================================
# 2. ATRIBUTOS CON REGLAS
# =====================================================================================================
NUM = r"\d+(?:\.\d+)?"
ITEMS = {"tableta", "capsula", "sobre", "ampolla", "parche", "supositorio", "gragea", "sachet", "ovulo", "jeringa", "dosis"}
CONTENEDORES = {"blister", "display", "caja", "cajas", "frasco", "tubo", "pack", "paquete", "estuche", "kit"}
FORMAS = {
    "inyectable": {"inyectable", "ampolla", "jeringa"},
    "oral_solido": {"tableta", "capsula", "gragea", "sobre", "sachet"},
    "liquido_oral": {"jarabe", "suspension", "solucion", "gotas", "elixir"},
    "topico": {"gel", "crema", "unguento", "pomada", "spray", "emulgel", "parche", "locion", "roll", "balsamo", "linimento",
               "aerosol", "ovulo", "supositorio"},
}
ACTIVOS = {   # gazetteer de principios activos del corpus (analgésicos, antipiréticos, antiinflamatorios y asociados)
    "acetaminofen": "acetaminofen", "ibuprofeno": "ibuprofeno", "diclofenaco": "diclofenaco", "naproxeno": "naproxeno",
    "ketoprofeno": "ketoprofeno", "meloxicam": "meloxicam", "piroxicam": "piroxicam", "celecoxib": "celecoxib",
    "etoricoxib": "etoricoxib", "aspirina": "aspirina", "acetilsalicilico": "aspirina", "dipirona": "dipirona",
    "metamizol": "dipirona", "hioscina": "hioscina", "butilbromuro": "hioscina", "tramadol": "tramadol",
    "cafeina": "cafeina", "codeina": "codeina", "hidrocodona": "hidrocodona", "orfenadrina": "orfenadrina",
    "carisoprodol": "carisoprodol", "metocarbamol": "metocarbamol", "ciclobenzaprina": "ciclobenzaprina",
    "mentol": "mentol", "salicilato": "salicilato", "indometacina": "indometacina", "nimesulida": "nimesulida",
    "dexketoprofeno": "dexketoprofeno", "asa": "aspirina", "clonixinato": "clonixinato", "lidocaina": "lidocaina", "alcanfor": "alcanfor",
    "ketorolaco": "ketorolaco", "pregabalina": "pregabalina", "gabapentina": "gabapentina", "etodolaco": "etodolaco",
    "nabumetona": "nabumetona", "fenilefrina": "fenilefrina", "clorfeniramina": "clorfeniramina", "loratadina": "loratadina",
    "diclofenac": "diclofenaco", "betametasona": "betametasona", "complejo": "complejo b", "tiamina": "complejo b",
}
SABORES = {"fresa", "frambuesa", "uva", "naranja", "limon", "miel", "menta", "cereza", "mora", "tutti", "frutti", "frutos",
           "rojos", "manzana", "banano", "frutas", "fruta", "chicle", "eucalipto", "cola", "sandia", "durazno", "mandarina", "lulo"}
LINEAS = {"forte", "max", "ultra", "plus", "rapidaaccion", "avanzado", "advance", "extra", "extraforte", "fem",
          "migran", "express", "flash", "dual", "compuesto", "cold", "gripa", "sensitive", "noche", "dia", "rapid", "mini",
          "retard", "sport", "menthol", "intensive", "caliente", "frio", "calor", "mujer", "activgel", "unigel", "soft"}
ETAPAS = {"nino", "adulto"}
VARIANTES_LEX = SABORES | LINEAS | ETAPAS     # la forma (liquidas, blandas, gel...) NO es variante: cada comercio la escribe distinto
QUIMICOS = {"acido", "sodico", "sodica", "potasico", "polvo", "dietilamonio", "clorhidrato", "bitartrato", "base", "sal",
            "hidroxido", "sulfato", "fosfato"}
GENERICOS = {"generico", "sin marca"}
SUFIJOS_EMPRESA = re.compile(r"\b(s\.?\s?a\.?\s?s?\.?|ltda|colombiana|colombia|lab(?:oratorios?)?|legrand|s\.?a\.?)\b")
ALIAS_MARCA = {   # alias documentados (siglas y nombres de laboratorio): se construyeron mirando el corpus, ver informe
    "ag": "american generics", "tecnoquimicas": "mk", "tecnoquimicas sa": "mk", "x ray dol": "x ray", "xray": "x ray",
    "atletic s": "atletics", "atletic": "atletics", "boehringer": "boehringer",
}


def _compacto(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s)


def normalizar_marca(m) -> str:
    s = sin_tildes(str(m or "").lower())
    s = re.sub(r"[^a-z0-9 ]", " ", s)
    s = SUFIJOS_EMPRESA.sub(" ", s)
    s = re.sub(r"\s+", " ", s).strip()
    s = ALIAS_MARCA.get(s, s)
    p = s.split()
    while len(p) > 1 and (p[-1] in VARIANTES_LEX or p[-1].isdigit()):        # «dolofen forte» -> «dolofen» (la variante va aparte)
        p.pop()
    s = " ".join(p)
    return ALIAS_MARCA.get(s, s)


@dataclass
class Gazetteer:
    """Marcas/laboratorios del corpus. `canon` mapea cada variante de escritura a su forma canónica."""
    canon: dict = field(default_factory=dict)
    umbral: float = 0.85                                  # similitud de Levenshtein normalizada (1 = idéntico)

    def entradas(self) -> list[str]:
        return sorted(set(self.canon.values()))

    def resolver(self, m) -> Optional[str]:
        """Forma canónica de una marca; si no está, la entrada más parecida (Levenshtein >= umbral) o None."""
        n = normalizar_marca(m)
        if not n:
            return None
        if n in self.canon:
            return self.canon[n]
        mejor = max(self.entradas(), key=lambda a: Levenshtein.normalized_similarity(_compacto(n), _compacto(a)), default=None)
        if mejor and Levenshtein.normalized_similarity(_compacto(n), _compacto(mejor)) >= self.umbral:
            return mejor
        return None


def construir_gazetteer(marcas: Iterable, nombres: Iterable, umbral: float = 0.85, min_frec: int = 2) -> Gazetteer:
    """Gazetteer a partir del corpus: 1) marcas escritas por los comercios (campo `marca_original`), 2) las que
    aparecen literalmente en los nombres, 3) variantes de escritura unificadas con Levenshtein (compacto, sin espacios)."""
    marcas_n = [normalizar_marca(m) for m in marcas]
    cont = pd.Series([m for m in marcas_n if m]).value_counts()
    nombres_n = [sin_tildes(str(n).lower()) for n in nombres]
    candidatas = [m for m, c in cont.items() if (c >= min_frec or any(m in n for n in nombres_n))
                  and m not in ACTIVOS and not m[:1].isdigit() and m not in ("green", "ryan", "eveready", "ung almentol")]
    canon: dict[str, str] = {}
    aceptadas: list[str] = []
    for m in candidatas:                                  # de la más frecuente a la menos frecuente
        elegida = None
        for a in aceptadas:
            if Levenshtein.normalized_similarity(_compacto(m), _compacto(a)) >= umbral:
                elegida = a
                break
        if elegida is None:
            aceptadas.append(m)
            elegida = m
        canon[m] = elegida
    for m in set(marcas_n) - set(canon) - {""}:           # marcas raras: también se resuelven por similitud
        mejor = max(aceptadas, key=lambda a: Levenshtein.normalized_similarity(_compacto(m), _compacto(a)), default=None)
        if mejor and Levenshtein.normalized_similarity(_compacto(m), _compacto(mejor)) >= umbral:
            canon[m] = mejor
        else:
            canon[m] = m
    for basura in ("green", "ryan", "eveready", "ung almentol", "mentol", "2 alcanfor"):
        canon.pop(basura, None)
    return Gazetteer(canon=canon, umbral=umbral)


def extraer_marca(tokens_nombre: list[str], marca_original, gaz: Gazetteer) -> tuple[str, str]:
    """(marca, fuente). Prioridad: 1) entrada del gazetteer que aparece en el NOMBRE (la más larga; también variantes con
    espacio distinto como «x ray»/«xray»), 2) primera palabra del nombre si parece una marca (no principio activo, forma,
    descriptor ni palabra comercial), 3) marca escrita por el comercio, 4) «generico»."""
    toks = [t for t in tokens_nombre if t not in ("/", "+")]
    s_comp = " " + " ".join(toks) + " "
    mejor = None
    for e in gaz.entradas():
        if len(e) >= 2 and (" " + e + " ") in s_comp and (mejor is None or len(e) > len(mejor)):
            mejor = e
    if mejor:
        return mejor, "nombre"
    cand = set(toks) | {a + b for a, b in zip(toks, toks[1:])}
    for e in gaz.entradas():
        if len(_compacto(e)) >= 4 and _compacto(e) in cand:
            return e, "nombre"
    formas = {w for f in FORMAS.values() for w in f} | set(SINONIMOS.values())
    for t in toks:
        if t in STOPWORDS or t in formas or t in ("x", "sin", "con", "para") or t.isdigit():
            continue
        if t.isalpha() and len(t) >= 4 and t not in ACTIVOS and t not in VARIANTES_LEX and t not in QUIMICOS:
            return (gaz.resolver(t) or t), "primera_palabra"
        break
    mo = gaz.resolver(marca_original)
    if mo and mo not in GENERICOS and mo not in QUIMICOS and mo not in ACTIVOS:
        return mo, "marca_comercio"
    return "generico", "ninguna"


@dataclass
class Atributos:
    marca: str = "generico"
    marca_fuente: str = "ninguna"
    principio_activo: str = ""
    activo_fuente: str = ""                    # nombre | ficha | descripcion
    forma: str = ""
    concentracion: str = ""
    conc_fuente: str = ""                      # nombre | descripcion | ficha
    variante: str = ""                         # línea del producto (max, ultra, forte...)
    sabor_etapa: str = ""                      # sabor o etapa (niños, adulto, cereza...)
    contenido_valor: float = float("nan")      # contenido de UNA presentación (ml, g o unidades)
    contenido_unidad: str = ""                 # ml | g | unidad
    n_paquete: int = 1                         # presentaciones en el paquete (pack x 3, 2 unidades de 400 g...)
    contenido_total: float = float("nan")      # contenido_valor * n_paquete
    fuente_contenido: str = "ninguna"          # nombre | descripcion | ficha | ninguna


def _zona_activo(desc: str) -> list[str]:
    """Palabras que siguen a «principio/componente activo» (si la descripción es larga y trae esa etiqueta)."""
    m = re.search(r"(principio|componente|principo)\s+activo\s*:?(.{0,90})", sin_tildes(desc.lower()))
    return tokens_planos(m.group(2)) if m else []


def _forma(toks: list[str]) -> str:
    for forma, palabras in FORMAS.items():
        if forma == "topico":
            continue
        if any(t in palabras for t in toks):
            if forma == "oral_solido" and any(t in FORMAS["topico"] for t in toks if t not in ("parche",)):
                pass
            else:
                return forma
    if any(t in FORMAS["topico"] for t in toks):
        return "topico"
    for forma, palabras in FORMAS.items():
        if any(t in palabras for t in toks):
            return forma
    return ""


def _concentracion(s: str) -> tuple[str, str]:
    """(concentración normalizada, texto sin esas partes)."""
    partes = []
    def _frac(m):
        partes.append(f"{m.group(1)}{m.group(2)}/{(m.group(3) or '').strip()}{m.group(4)}")
        return " FRAC "
    s = re.sub(rf"({NUM}) (mg|mcg|g|ui) / ({NUM} )?(ml|g|dosis)\b", _frac, s)
    def _simple(m):
        partes.append(f"{m.group(1)}{m.group(2)}")
        return " CONC "
    s = re.sub(rf"({NUM}) (mg|mcg|ui|%)(?![a-z])", _simple, s)
    return "+".join(sorted(partes)), s


def extraer_atributos(nombre, descripcion=None, ficha: Optional[dict] = None, marca_original=None,
                      gaz: Optional[Gazetteer] = None) -> Atributos:
    gaz = gaz or Gazetteer()
    a = Atributos()
    toks_n = tokens_planos(nombre)
    a.marca, a.marca_fuente = extraer_marca(tokenizar(nombre, usar_stem=False), marca_original, gaz)
    # fuentes de texto en orden de confianza
    d_limpia = re.sub(r"\s+", " ", quitar_ruido(limpiar_html(descripcion)))[:400]
    fuentes = [("nombre", " ".join(toks_n))]
    if d_limpia and sin_tildes(d_limpia.lower()).strip() != sin_tildes(str(nombre or "").lower()).strip():
        fuentes.append(("descripcion", forma_plana(d_limpia)))
    if ficha:
        extra = " ".join(str(ficha.get(k, "")) for k in ("presentacionunidadmedida",) if ficha.get(k))
        if extra:
            fuentes.append(("ficha", forma_plana(extra)))
    # principio activo y forma (nombre > ficha > descripción)
    activos, fuente_activo = [], "nombre"
    for t in toks_n:
        if t in ACTIVOS and ACTIVOS[t] not in activos:
            activos.append(ACTIVOS[t])
    if not activos:
        fuente_activo = "ficha"
    if not activos and ficha and ficha.get("principio activo"):
        for t in tokens_planos(ficha["principio activo"]):
            if t in ACTIVOS and ACTIVOS[t] not in activos:
                activos.append(ACTIVOS[t])
    if not activos:
        fuente_activo = "descripcion"
        corta = len(d_limpia) <= 120
        dtoks = tokens_planos(d_limpia)
        zona = dtoks if corta else _zona_activo(d_limpia)
        for t in zona:
            if t in ACTIVOS and ACTIVOS[t] not in activos:
                activos.append(ACTIVOS[t])
                if not corta and not zona is dtoks:
                    pass
        if not activos and not corta:
            for t in dtoks[:60]:
                if t in ACTIVOS:
                    activos.append(ACTIVOS[t])
                    break
    a.principio_activo = "+".join(sorted(activos))
    a.activo_fuente = fuente_activo if activos else ""
    a.forma = _forma(toks_n) or _forma(tokens_planos(d_limpia)[:40]) or (
        _forma(tokens_planos(ficha.get("contenido", "") + " " + ficha.get("unidadmedida", ""))) if ficha else "")
    # variante: descriptores y sabores del NOMBRE (no del texto largo), sin las formas que ya se compararán aparte
    a.variante = " ".join(sorted({t for t in toks_n if t in LINEAS}))
    a.sabor_etapa = " ".join(sorted({t for t in toks_n if t in SABORES | ETAPAS}))
    # concentración (nombre; si no hay, descripción/ficha)
    for fuente_c, s in fuentes:
        conc, _ = _concentracion(s)
        if conc:
            a.concentracion, a.conc_fuente = conc, fuente_c
            break
    # contenido y paquete
    for fuente, s in fuentes:
        _, s2 = _concentracion(s)
        r = _contenido(s2, a.forma)
        if r is not None:
            a.contenido_valor, a.contenido_unidad, a.n_paquete = r
            a.fuente_contenido = fuente
            break
    if math.isnan(a.contenido_valor) and ficha and ficha.get("cantidadunidadesmedida"):
        try:
            v = float(ficha["cantidadunidadesmedida"].replace(",", "."))
            um = sin_tildes(ficha.get("unidadmedida", "").lower())
            u = "ml" if "mili" in um or um == "ml" else "g" if "gram" in um else "unidad"
            if v > 0:
                a.contenido_valor, a.contenido_unidad, a.n_paquete, a.fuente_contenido = v, u, 1, "ficha"
        except ValueError:
            pass
    if not math.isnan(a.contenido_valor):
        a.contenido_total = a.contenido_valor * a.n_paquete
    return a


def _contenido(s: str, forma: str):
    """(contenido por presentación, unidad, n_paquete) o None. `s` ya sin concentraciones."""
    toks = s.split()
    # a) «pague 18 lleve 24 unidades»: se lleva el segundo número
    m = re.search(rf"pague ({NUM})(?: [a-z]+)? lleve ({NUM})", s)
    if m:
        return float(m.group(2)), "unidad", 1
    m = re.search(rf"({NUM}) (?:{'|'.join(sorted(ITEMS))}) \+ ({NUM}) (?:{'|'.join(sorted(ITEMS))})", s)
    if m:                                                                # «8 tab + 16 tab»
        return float(m.group(1)) + float(m.group(2)), "unidad", 1
    # b) «2 unidades de 400 g», «3 x 200 g», «pack x 3 de 200 g»
    m = re.search(rf"(?:pack x |paquete x |x )?({NUM})\s*(?:unidad|pack|caja|frasco|tubo)?\s*(?:de|x)\s+({NUM}) (ml|g|l|kg)\b", s)
    if m and float(m.group(1)) >= 2 and float(m.group(1)) == int(float(m.group(1))):
        v, u = float(m.group(2)), m.group(3)
        v, u = (v * 1000, "ml" if u == "l" else "g") if u in ("l", "kg") else (v, u)
        return v, u, int(float(m.group(1)))
    # c) volumen/peso explícito
    vols = re.findall(rf"({NUM}) (ml|g|l|kg)\b", s)
    multi = _multiplicador(s)
    if vols and forma in ("", "topico", "liquido_oral", "inyectable"):
        v, u = float(vols[-1][0]) if forma != "inyectable" else float(vols[0][0]), vols[-1][1]
        if u in ("l", "kg"):
            v, u = v * 1000, ("ml" if u == "l" else "g")
        if v > 0:
            return v, u, multi
    # d) conteo de unidades
    items = [(float(n), w) for n, w in re.findall(rf"({NUM}) ({'|'.join(sorted(ITEMS))})\b", s)]
    contenedores = [(float(n), w) for n, w in re.findall(rf"({NUM}) ({'|'.join(sorted(CONTENEDORES))})\b", s)]
    unidades = [float(n) for n in re.findall(rf"({NUM}) unidad\b", s)]
    base = None
    if items:
        base = items[0][0]
        mult = multi
        if contenedores and len(items) >= 1 and contenedores[0][0] > 1 and re.search(r"(blister|display|cajas?)\s+(de|con|x)", s):
            mult = int(max(mult, contenedores[0][0]))
        if unidades and unidades[-1] > 1:
            mult = int(max(mult, unidades[-1]))
        return base, "unidad", mult
    if unidades:
        return unidades[0], "unidad", multi
    m = re.search(rf"\bx ({NUM})\b(?! (?:mg|mcg|ml|g|l|ui|%))", s)
    if m and forma in ("oral_solido", "", "topico") and float(m.group(1)) >= 1:
        return float(m.group(1)), "unidad", multi
    if vols:
        v, u = float(vols[-1][0]), vols[-1][1]
        return (v * 1000 if u in ("l", "kg") else v), {"l": "ml", "kg": "g"}.get(u, u), multi
    return None


def _multiplicador(s: str) -> int:
    m = re.search(rf"(?:pack|paquete)\s+x\s+({NUM})", s) or re.search(rf"\b({NUM}) pack\b", s)
    return int(float(m.group(1))) if m else 1


def atributos_corpus(df: pd.DataFrame, gaz: Gazetteer) -> pd.DataFrame:
    """Aplica las reglas a todo el corpus (df con columnas de `construir_corpus`)."""
    filas = []
    for r in df.itertuples():
        a = extraer_atributos(r.nombre_original, r.descripcion_original, r.ficha, r.marca_original, gaz)
        filas.append({"anuncio_id": r.anuncio_id, **a.__dict__})
    return pd.DataFrame(filas)


# =====================================================================================================
# 3. CORRECCIÓN DE LA CONSULTA
# =====================================================================================================
@dataclass
class Vocabulario:
    frec: dict                 # palabra -> nº de anuncios en los que aparece
    protegidas: set            # marcas, principios activos, unidades y variantes: nunca se «corrigen»

    def __contains__(self, w):
        return w in self.frec


def construir_vocabulario(tokens_docs: Iterable[list[str]], gaz: Gazetteer) -> Vocabulario:
    frec: dict[str, int] = {}
    for toks in tokens_docs:
        for w in set(toks):
            frec[w] = frec.get(w, 0) + 1
    prot = {w for e in gaz.entradas() for w in e.split()} | set(ACTIVOS) | _UNIDADES_PEGAR | VARIANTES_LEX | PROTEGIDAS
    return Vocabulario(frec=frec, protegidas=prot)


def _max_dist(w: str) -> int:
    return 1 if len(w) <= 5 else 2


def corregir_palabra(w: str, voc: Vocabulario) -> tuple[str, bool]:
    """Corrige `w` si parece un error de escritura. Se considera válida (no se toca) si es número, marca/activo/unidad o
    aparece en 3 o más anuncios. Si es rara o no existe, se busca en el vocabulario una palabra a distancia de
    Damerau-Levenshtein ≤ 1 (≤ 2 si tiene más de 5 letras) y similitud ≥ 0,80 que sea al menos 3 veces más frecuente.
    Entre candidatas gana la de menor distancia y, en empate, la más frecuente en el corpus."""
    f_w = max(voc.frec.get(w, 0), voc.frec.get(stem(w), 0))
    if len(w) < 4 or any(c.isdigit() for c in w) or w in voc.protegidas or f_w >= 3:
        return w, False
    mejor, mejor_d, mejor_f = None, 99, -1
    for c, f in voc.frec.items():
        if abs(len(c) - len(w)) > 2 or any(ch.isdigit() for ch in c) or len(c) < 4 or f < max(3, 3 * f_w):
            continue
        d = DamerauLevenshtein.distance(w, c, score_cutoff=_max_dist(w))
        if d <= _max_dist(w) and Levenshtein.normalized_similarity(w, c) >= 0.80 and (d < mejor_d or (d == mejor_d and f > mejor_f)):
            mejor, mejor_d, mejor_f = c, d, f
    return (mejor, True) if mejor else (w, False)


def corregir_consulta(q: str, voc: Vocabulario) -> tuple[str, list[tuple[str, str]]]:
    """Devuelve (consulta corregida en forma normalizada, lista de cambios [(original, corregida)])."""
    toks = _pegar_unidades(tokens_planos(q))
    toks = [t for t in toks if t not in ("/", "+")]
    out, cambios = [], []
    for t in toks:
        t_s = stem(t)
        if t in STOPWORDS:
            continue
        nuevo, cambio = corregir_palabra(t, voc)
        if cambio:
            cambios.append((t, nuevo))
        out.append(nuevo)
    return " ".join(out), cambios


# =====================================================================================================
# 4. REPRESENTACIONES Y ESTRATEGIAS DE RECUPERACIÓN
# =====================================================================================================
ESTRATEGIAS = {
    "tfidf_palabras": "TF-IDF de palabras (1-2 gramas) + coseno",
    "bm25": "BM25 sobre palabras",
    "tfidf_caracteres": "TF-IDF de n-gramas de caracteres (3-5) + coseno",
    "hibrida": "Híbrida: BM25 + coincidencia de atributos (marca, activo, concentración, contenido)",
}
UMBRAL_RELEVANCIA = {"tfidf_palabras": 0.12, "bm25": 0.22, "tfidf_caracteres": 0.22, "hibrida": 0.28}


class BM25:
    """BM25 (Okapi) sobre matriz dispersa. Los pesos de los documentos se precalculan una sola vez."""

    def __init__(self, k1: float = 1.5, b: float = 0.75):
        self.k1, self.b = k1, b

    def fit(self, textos: list[str]):
        self.cv = CountVectorizer(tokenizer=str.split, preprocessor=None, token_pattern=None, lowercase=False,
                                  dtype=np.float32)
        tf = self.cv.fit_transform(textos).tocsr()
        n = tf.shape[0]
        df = np.asarray((tf > 0).sum(axis=0)).ravel()
        self.idf = np.log((n - df + 0.5) / (df + 0.5) + 1.0).astype(np.float32)
        dl = np.asarray(tf.sum(axis=1)).ravel()
        avg = dl.mean() if dl.size else 1.0
        w = tf.copy()
        filas = np.repeat(np.arange(n), np.diff(w.indptr))
        denom = w.data + self.k1 * (1 - self.b + self.b * dl[filas] / avg)
        w.data = (w.data * (self.k1 + 1) / denom * self.idf[w.indices]).astype(np.float32)
        self.W = w.tocsr()
        return self

    def consulta(self, q_norm: str) -> sparse.csr_matrix:
        terms = [t for t in q_norm.split() if t in self.cv.vocabulary_]
        v = np.zeros(len(self.cv.vocabulary_), dtype=np.float32)
        for t in terms:
            v[self.cv.vocabulary_[t]] = 1.0
        return sparse.csr_matrix(v)

    def puntajes(self, q_norm: str) -> tuple[np.ndarray, float]:
        qv = self.consulta(q_norm)
        s = np.asarray((self.W @ qv.T).todense()).ravel()
        maximo = float((qv.multiply(self.idf) .sum()) * (self.k1 + 1))       # cota teórica (todas las palabras, tf alto)
        return s, maximo


@dataclass
class Indice:
    """Todo lo precalculado del corpus. Se guarda con joblib (`objetos/indice.joblib`)."""
    anuncio_id: np.ndarray
    comercio: np.ndarray
    doc_norm: list
    nom_norm: list
    vec_pal: TfidfVectorizer
    X_pal: sparse.csr_matrix
    vec_car: TfidfVectorizer
    X_car: sparse.csr_matrix
    bm25: BM25
    vocab: Vocabulario
    gaz: Gazetteer
    atributos: pd.DataFrame
    lsa_svd: object = None
    X_lsa: Optional[np.ndarray] = None
    config: dict = field(default_factory=dict)


def construir_indice(corpus: pd.DataFrame, atributos: pd.DataFrame, gaz: Gazetteer, lsa_dim: int = 60,
                     min_df: int = 1) -> Indice:
    from sklearn.decomposition import TruncatedSVD
    vec_pal = TfidfVectorizer(tokenizer=str.split, preprocessor=None, token_pattern=None, lowercase=False,
                              ngram_range=(1, 2), sublinear_tf=True, min_df=min_df, dtype=np.float32)
    X_pal = vec_pal.fit_transform(corpus.doc_norm)
    vec_car = TfidfVectorizer(analyzer="char_wb", ngram_range=(3, 5), sublinear_tf=True, min_df=min_df, lowercase=False,
                              dtype=np.float32)
    X_car = vec_car.fit_transform(corpus.nom_norm)
    bm = BM25().fit(list(corpus.doc_norm))
    vocab = construir_vocabulario(corpus.doc_tokens, gaz)
    svd = TruncatedSVD(n_components=min(lsa_dim, X_pal.shape[1] - 1, X_pal.shape[0] - 1), random_state=SEMILLA)
    X_lsa = _l2(svd.fit_transform(X_pal))
    return Indice(anuncio_id=corpus.anuncio_id.to_numpy(), comercio=corpus.comercio.to_numpy(),
                  doc_norm=list(corpus.doc_norm), nom_norm=list(corpus.nom_norm), vec_pal=vec_pal, X_pal=X_pal.tocsr(),
                  vec_car=vec_car, X_car=X_car.tocsr(), bm25=bm, vocab=vocab, gaz=gaz,
                  atributos=atributos.set_index("anuncio_id", drop=False), lsa_svd=svd, X_lsa=X_lsa,
                  config={"min_df": min_df, "tfidf_palabras": "ngram (1,2), sublinear_tf", "tfidf_caracteres": "char_wb (3,5)",
                          "bm25": "k1=1.5, b=0.75", "lsa_dim": int(svd.n_components)})


def atributos_de_consulta(q_norm: str, indice: Indice) -> dict:
    """Atributos mencionados en la consulta (con las mismas reglas que los anuncios)."""
    a = extraer_atributos(q_norm, None, None, None, indice.gaz)
    toks = q_norm.split()
    marca = next((e for e in indice.gaz.entradas() if (" " + e + " ") in (" " + " ".join(toks) + " ")), None)
    act = "+".join(sorted({ACTIVOS[t] for t in toks if t in ACTIVOS}))
    return {"marca": marca, "principio_activo": act, "concentracion": a.concentracion,
            "contenido_total": None if math.isnan(a.contenido_total) else a.contenido_total,
            "contenido_unidad": a.contenido_unidad, "forma": a.forma}


def _bonus_atributos(qa: dict, atr: pd.DataFrame) -> tuple[np.ndarray, int]:
    """Fracción de atributos pedidos en la consulta que cumple cada anuncio (0..1) y cuántos se pidieron."""
    pedidos, puntos = 0, np.zeros(len(atr))
    if qa["marca"]:
        pedidos += 1; puntos += (atr.marca.to_numpy() == qa["marca"])
    if qa["principio_activo"]:
        pedidos += 1; puntos += (atr.principio_activo.to_numpy() == qa["principio_activo"])
    if qa["concentracion"]:
        pedidos += 1; puntos += (atr.concentracion.to_numpy() == qa["concentracion"])
    if qa["contenido_total"]:
        pedidos += 1
        puntos += ((atr.contenido_unidad.to_numpy() == qa["contenido_unidad"]) &
                   np.isclose(atr.contenido_total.to_numpy(dtype=float), qa["contenido_total"]))
    if qa["forma"]:
        pedidos += 1; puntos += (atr.forma.to_numpy() == qa["forma"])
    return (puntos / pedidos if pedidos else puntos), pedidos


def puntajes(indice: Indice, consulta_norm: str, estrategia: str) -> np.ndarray:
    """Puntaje de relevancia de TODOS los anuncios (0..1 aprox.) para una consulta ya normalizada/corregida."""
    if not consulta_norm.strip():
        return np.zeros(len(indice.anuncio_id))
    if estrategia == "tfidf_palabras":
        q = indice.vec_pal.transform([consulta_norm])
        return np.asarray((indice.X_pal @ q.T).todense()).ravel()
    if estrategia == "tfidf_caracteres":
        q = indice.vec_car.transform([consulta_norm])
        return np.asarray((indice.X_car @ q.T).todense()).ravel()
    if estrategia in ("bm25", "hibrida"):
        s, mx = indice.bm25.puntajes(consulta_norm)
        base = s / mx if mx > 0 else s
        if estrategia == "bm25":
            return base
        qa = atributos_de_consulta(consulta_norm, indice)
        bonus, pedidos = _bonus_atributos(qa, indice.atributos.loc[indice.anuncio_id])
        if pedidos == 0:
            return base
        return np.where(base > 0, 0.6 * base + 0.4 * bonus * np.minimum(1.0, base * 3), 0.0)
    raise ValueError(f"Estrategia desconocida: {estrategia}")


def buscar(indice: Indice, consulta: str, estrategia: str = "hibrida", k: int = 10, corregir: bool = True,
           permitidos: Optional[Iterable] = None, umbral: Optional[float] = None) -> dict:
    """Ranking de anuncios. `permitidos`: anuncio_id que pasan los filtros del panel lateral."""
    q_norm = normalizar(consulta)
    cambios = []
    if corregir and q_norm:
        q_norm, cambios = corregir_consulta(consulta, indice.vocab)
    s = puntajes(indice, q_norm, estrategia)
    if permitidos is not None:
        mask = np.isin(indice.anuncio_id, list(permitidos))
        s = np.where(mask, s, -1.0)
    umbral = UMBRAL_RELEVANCIA[estrategia] if umbral is None else umbral
    orden = np.argsort(-s, kind="stable")
    orden = [i for i in orden if s[i] >= umbral][:k]
    res = pd.DataFrame({"posicion": np.arange(1, len(orden) + 1), "anuncio_id": indice.anuncio_id[orden],
                        "puntaje": s[orden].round(4)})
    return {"resultados": res, "consulta_normalizada": q_norm, "cambios": cambios, "estrategia": estrategia,
            "vacia": not normalizar(consulta)}


# =====================================================================================================
# 5. EMPAREJAMIENTO AUTOMÁTICO ENTRE COMERCIOS
# =====================================================================================================
def _cmp(a, b) -> Optional[bool]:
    """None si alguno no se conoce; True/False si ambos se conocen."""
    if a in ("", None) or b in ("", None) or (isinstance(a, float) and math.isnan(a)) or (isinstance(b, float) and math.isnan(b)):
        return None
    return a == b


def _es_subconjunto(a: str, b: str) -> bool:
    x, y = set(a.split()), set(b.split())
    return x <= y or y <= x


def _conc_clave(c: str) -> frozenset:
    """«160mg/5ml» -> {160mg}; «500mg+65mg» -> {500mg, 65mg}: solo importa cuánto principio activo hay."""
    return frozenset(re.sub(r"/.*$", "", p) for p in c.split("+") if p)


def _conc_compatible(ai, aj) -> Optional[bool]:
    """La concentración solo se compara si ambos anuncios la dicen en el NOMBRE; la que sale de la descripción o la
    ficha (por dosis, por 100 ml...) no es comparable entre comercios."""
    if not ai.concentracion or not aj.concentracion or ai.conc_fuente != "nombre" or aj.conc_fuente != "nombre":
        return None
    return _conc_clave(ai.concentracion) == _conc_clave(aj.concentracion)


def _subconjunto(a: str, b: str) -> Optional[bool]:
    x, y = set(a.split()), set(b.split())
    if not x or not y:
        return None if (x or y) else True
    return x <= y or y <= x


def _activo_compatible(ai, aj) -> Optional[bool]:
    a, b = set(filter(None, ai.principio_activo.split("+"))), set(filter(None, aj.principio_activo.split("+")))
    if not a or not b:
        return None
    if a == b:
        return True
    if (ai.activo_fuente != "nombre" or aj.activo_fuente != "nombre") and (a <= b or b <= a):
        return True                                    # el activo viene de la ficha/descripción: puede estar incompleto
    return False


def reglas_par(ai: pd.Series, aj: pd.Series) -> dict:
    """Reglas de «misma presentación»: misma marca, variante, contenido y nº de unidades (+ activo y concentración)."""
    r = {
        "marca": _cmp(ai.marca if ai.marca != "generico" else "", aj.marca if aj.marca != "generico" else "") if (ai.marca != "generico" or aj.marca != "generico") else True,
        "activo": _activo_compatible(ai, aj),
        "concentracion": _conc_compatible(ai, aj),
        "variante": True if ai.variante == aj.variante else (None if (not ai.variante or not aj.variante) else
                                                              (True if _es_subconjunto(ai.variante, aj.variante) else False)),
        "sabor_etapa": _subconjunto(ai.sabor_etapa, aj.sabor_etapa),
        "forma": _cmp(ai.forma, aj.forma),
        "contenido": None, "paquete": None,
    }
    if _cmp(ai.contenido_unidad, aj.contenido_unidad) is not None and not (
            math.isnan(ai.contenido_total) or math.isnan(aj.contenido_total)):
        r["contenido"] = bool(ai.contenido_unidad == aj.contenido_unidad and math.isclose(ai.contenido_total, aj.contenido_total, rel_tol=1e-6))
    if ai.marca == "generico" and aj.marca == "generico":
        r["marca"] = True
    # el nº de unidades del paquete solo discrimina cuando el contenido total no se pudo comparar
    # (24 = 12 x 2 = «pague 18 lleve 24» describen el mismo total escrito de formas distintas)
    r["paquete"] = True if r["contenido"] is not None else (
        bool(ai.n_paquete == aj.n_paquete) if (ai.n_paquete > 1 or aj.n_paquete > 1) else True)
    return r


def compatibles(r: dict, estricto: bool = False) -> bool:
    """Un par es compatible si ninguna regla se contradice (False). Los campos desconocidos (None) se aceptan salvo
    que `estricto` exija conocer el contenido y la línea (variante) en ambos anuncios."""
    for k in ("marca", "activo", "concentracion", "variante", "sabor_etapa", "forma", "contenido", "paquete"):
        if r[k] is False:
            return False
    if estricto and (r["contenido"] is None or r["variante"] is None):
        return False
    return True


def similitud_textual(indice: Indice) -> np.ndarray:
    """Matriz N×N de similitud entre anuncios: promedio del coseno TF-IDF de caracteres (nombre) y de palabras (documento)."""
    sc = (indice.X_car @ indice.X_car.T).toarray()
    sp = (indice.X_pal @ indice.X_pal.T).toarray()
    return 0.5 * sc + 0.5 * sp


def emparejar(indice: Indice, umbral: float = 0.55, usar_reglas: bool = True, estricto: bool = False,
              sim: Optional[np.ndarray] = None) -> pd.DataFrame:
    """Para cada anuncio y cada OTRO comercio: el mejor candidato compatible con puntaje >= umbral.
    Devuelve pares no dirigidos únicos (a < b) con puntaje, reglas y método."""
    sim = similitud_textual(indice) if sim is None else sim
    atr = indice.atributos.loc[indice.anuncio_id]
    com = indice.comercio
    ids = indice.anuncio_id
    filas = {}
    for i in range(len(ids)):
        for c in np.unique(com):
            if c == com[i]:
                continue
            cand = np.where(com == c)[0]
            sc = sim[i, cand]
            for j in cand[np.argsort(-sc)][:5]:                      # solo se miran los 5 más parecidos
                s = float(sim[i, j])
                if s < umbral:
                    break
                r = reglas_par(atr.iloc[i], atr.iloc[j])
                if usar_reglas and not compatibles(r, estricto):
                    continue
                a, b = sorted((int(ids[i]), int(ids[j])))
                filas.setdefault((a, b), {"anuncio_a": a, "anuncio_b": b, "puntaje": round(s, 4),
                                          "metodo": "texto+reglas" if usar_reglas else "texto",
                                          "contenido_verificado": bool(r["contenido"]), "reglas": r})
                break                                                # solo el mejor compatible por comercio
    return pd.DataFrame(list(filas.values()))


def curva_umbral(indice: Indice, referencia: set, umbrales: Iterable[float], usar_reglas: bool = True,
                 estricto: bool = False) -> pd.DataFrame:
    """Precisión, exhaustividad y F1 del emparejamiento frente a la referencia (conjunto de pares (a,b) con a<b)."""
    sim = similitud_textual(indice)
    filas = []
    for u in umbrales:
        p = emparejar(indice, u, usar_reglas, estricto, sim)
        pred = set(zip(p.anuncio_a, p.anuncio_b)) if len(p) else set()
        tp = len(pred & referencia)
        prec = tp / len(pred) if pred else float("nan")
        rec = tp / len(referencia) if referencia else float("nan")
        f1 = 2 * prec * rec / (prec + rec) if tp else 0.0
        filas.append({"umbral": u, "reglas": usar_reglas, "pares_propuestos": len(pred), "tp": tp,
                      "precision": prec, "recall": rec, "f1": f1})
    return pd.DataFrame(filas)


def grupos_equivalentes(pares: pd.DataFrame, comercio_de: dict, estados: Optional[dict] = None) -> pd.DataFrame:
    """Une los pares en grupos (componentes conexas). Un grupo es «completo» si tiene los 3 comercios.
    Un componente que contenga dos anuncios del mismo comercio se marca `conflicto` (revisar a mano)."""
    padre: dict = {}

    def f(x):
        padre.setdefault(x, x)
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x

    for a, b in zip(pares.anuncio_a, pares.anuncio_b):
        if estados and estados.get((a, b)) == "rechazada":
            continue
        padre[f(a)] = f(b)
    comp: dict = {}
    for x in list(padre):
        comp.setdefault(f(x), []).append(x)
    filas = []
    for gid, (raiz, miembros) in enumerate(sorted(comp.items(), key=lambda kv: min(kv[1])), start=1):
        coms = [comercio_de[m] for m in miembros]
        for m in miembros:
            filas.append({"grupo_id": gid, "anuncio_id": m, "comercio": comercio_de[m],
                          "n_comercios": len(set(coms)), "conflicto": len(coms) != len(set(coms))})
    return pd.DataFrame(filas)


# =====================================================================================================
# 6. TEMAS (K-means sobre LSA) Y MÉTRICAS DE EVALUACIÓN DEL BUSCADOR
# =====================================================================================================
def elegir_k(X_lsa: np.ndarray, ks: Iterable[int] = range(3, 16)) -> pd.DataFrame:
    from sklearn.cluster import KMeans
    from sklearn.metrics import silhouette_score
    filas = []
    for k in ks:
        km = KMeans(n_clusters=k, n_init=10, random_state=SEMILLA).fit(X_lsa)
        filas.append({"k": k, "silueta": float(silhouette_score(X_lsa, km.labels_, metric="cosine")),
                      "inercia": float(km.inertia_), "tam_min": int(np.bincount(km.labels_).min())})
    return pd.DataFrame(filas)


def temas_kmeans(indice: Indice, k: int, n_terminos: int = 8) -> tuple[np.ndarray, pd.DataFrame]:
    """K-means (coseno, vectores LSA normalizados). Términos representativos = mayor peso del centroide en TF-IDF."""
    from sklearn.cluster import KMeans
    km = KMeans(n_clusters=k, n_init=20, random_state=SEMILLA).fit(indice.X_lsa)
    etiquetas = km.labels_
    vocab = np.array(indice.vec_pal.get_feature_names_out())
    filas = []
    for t in range(k):
        m = etiquetas == t
        centro = np.asarray(indice.X_pal[m].mean(axis=0)).ravel()
        top = [vocab[i] for i in np.argsort(-centro)[:n_terminos] if "_" not in vocab[i]][:n_terminos]
        filas.append({"tema": t, "n_anuncios": int(m.sum()), "terminos": ", ".join(top)})
    return etiquetas, pd.DataFrame(filas)


def precision_at_k(rel: list[int], k: int = 5) -> float:
    return sum(rel[:k]) / k


def mrr_at_k(rel: list[int], k: int = 5) -> float:
    for i, r in enumerate(rel[:k], start=1):
        if r:
            return 1.0 / i
    return 0.0


def ndcg_at_k(rel: list[int], k: int = 5) -> float:
    dcg = sum(r / math.log2(i + 1) for i, r in enumerate(rel[:k], start=1))
    ideal = sorted(rel, reverse=True)[:k]
    idcg = sum(r / math.log2(i + 1) for i, r in enumerate(ideal, start=1))
    return dcg / idcg if idcg else 0.0


# =====================================================================================================
# 7. EVALUACIÓN DE LA EXTRACCIÓN (contra la referencia revisada a mano)
# =====================================================================================================
def _misma_marca(a, b, umbral: float = 0.85) -> bool:
    return Levenshtein.normalized_similarity(_compacto(str(a)), _compacto(str(b))) >= umbral


def exactitud_atributos(extraidos: pd.DataFrame, ref: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Compara los atributos extraídos con la referencia. '?' en la referencia = no se evalúa ese campo.
    Devuelve (exactitud por atributo, detalle por anuncio con aciertos para analizar los errores)."""
    m = ref.merge(extraidos, on="anuncio_id", suffixes=("_ref", ""))
    det = pd.DataFrame({"anuncio_id": m.anuncio_id, "origen": m.origen})
    det["marca_ok"] = [None if r == "?" else _misma_marca(r, e) for r, e in zip(m.marca_ref, m.marca)]
    det["activo_ok"] = [None if r == "?" else (set(str(r).split("+")) == set(filter(None, str(e).split("+")))) for r, e in
                        zip(m.principio_activo_ref, m.principio_activo)]
    def cont(r):
        if str(r.unidad_base) in ("nan", ""):
            return None
        return bool(r.contenido_unidad == r.unidad_base and not math.isnan(r.contenido_valor) and
                    math.isclose(float(r.contenido_total_ref), r.contenido_total, rel_tol=1e-6))
    det["contenido_ok"] = [cont(r) for r in m.itertuples()]
    det["paquete_ok"] = (m.n_paquete_ref == m.n_paquete).to_numpy()
    det["variante_ok"] = [set(str(a).split()) == set(str(b).split()) for a, b in zip(m.variante_ref.fillna(""), m.variante)]
    det["sabor_etapa_ok"] = [set(str(a).split()) == set(str(b).split()) for a, b in zip(m.sabor_etapa_ref.fillna(""), m.sabor_etapa)]
    det["nombre"] = m.get("nombre_original", "")
    filas = []
    for col, nom in [("marca_ok", "marca/laboratorio"), ("activo_ok", "principio activo"), ("contenido_ok", "contenido y unidad"),
                     ("paquete_ok", "nº de unidades del paquete"), ("variante_ok", "variante (línea)"),
                     ("sabor_etapa_ok", "sabor o etapa")]:
        for grupo, g in [("comparables (129)", det[det.origen == "comparable"]), ("aleatoria 1 (30, usada para ajustar)", det[det.origen == "aleatorio"]), ("aleatoria 2 (30, SIN ajustar)", det[det.origen == "holdout"]),
                         ("todos", det)]:
            v = g[col].dropna().astype(bool)
            filas.append({"atributo": nom, "conjunto": grupo, "evaluados": len(v), "aciertos": int(v.sum()),
                          "exactitud": float(v.mean()) if len(v) else float("nan")})
    return pd.DataFrame(filas), det


# =====================================================================================================
# 8. NOMBRES DE LOS TEMAS (reglas sobre los términos representativos; se revisaron a mano en el informe)
# =====================================================================================================
_REGLAS_TEMAS = [   # (términos, modo, nombre): modo «todos» exige todos los términos; «alguno», al menos uno
    (("nino",), "alguno", "Niños: jarabes, gotas y suspensiones"),
    (("meloxicam",), "alguno", "Tabletas de venta con fórmula (meloxicam, tramadol, etoricoxib...)"),
    (("acetilsalicilico", "aspirina"), "alguno", "Aspirina y ácido acetilsalicílico"),
    (("naproxeno",), "alguno", "Naproxeno y sus combinaciones (Lumbal, Movidol, Apronax)"),
    (("gel", "diclofenaco"), "todos", "Geles de diclofenaco"),
    (("advil", "ibuflash"), "alguno", "Ibuprofeno (Advil, Ibuflash, Calmidol)"),
    (("dolex", "acetaminofen"), "todos", "Acetaminofén para adultos (Dolex, MK, genéricos)"),
    (("voltaren", "forz"), "alguno", "Tópicos y otros antiinflamatorios (Voltaren, Forz, inyectables)"),
]


def nombrar_temas(tabla_temas: pd.DataFrame) -> pd.Series:
    """Nombre legible de cada tema según sus términos representativos; cada regla se usa una sola vez.
    Si ninguna aplica el tema queda como «Tema N: términos». Los nombres se revisaron a mano (informe, sección 6)."""
    usados, nombres = set(), {}
    for fila in tabla_temas.itertuples():
        terminos = set(fila.terminos.replace(",", " ").split())
        for i, (claves, modo, nombre) in enumerate(_REGLAS_TEMAS):
            ok = all(c in terminos for c in claves) if modo == "todos" else any(c in terminos for c in claves)
            if i not in usados and ok:
                usados.add(i)
                nombres[fila.tema] = nombre
                break
        else:
            nombres[fila.tema] = f"Tema {fila.tema}: " + ", ".join(fila.terminos.split(", ")[:3])
    return pd.Series(nombres)
