"""
texto.py — Procesamiento del texto de los anuncios (Taller 4).

Aquí está toda la lógica de texto del taller. La aplicación, el documento taller_4.qmd y el
script reconstruir_texto.py llaman a estas funciones; ninguno repite el código.

Partes del módulo:
  1. Lectura del corpus (un documento por anuncio, sin tocar el texto original de la base).
  2. Normalización y tokenización (cada paso se puede apagar para medir su efecto).
  3. Extracción de atributos con reglas: principio activo, marca o laboratorio (con un
     gazetteer sacado del corpus y unificado con Levenshtein), concentración, forma,
     unidades por empaque y contenido normalizado a mL, g o unidad.
  4. Corrección de la consulta con distancia de edición contra el vocabulario del corpus.
  5. Representaciones (TF-IDF de palabras, BM25 y TF-IDF de n-gramas de caracteres) y ranking.
  6. Emparejamiento automático de anuncios entre comercios (similitud + reglas).
  7. Agrupación por temas (LSA + K-means).

Este módulo no usa streamlit, así se puede importar desde las pruebas y desde el .qmd.

Restricción del enunciado (§6): el EAN, el registro INVIMA, el SKU, id_producto y la
correspondencia manual NUNCA entran a los métodos. Solo se usan en evaluar_* para medir.
"""
from __future__ import annotations

import html
import json
import math
import re
import unicodedata
from collections import Counter
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from rapidfuzz import process
from rapidfuzz.distance import Levenshtein
from scipy import sparse
from sklearn.cluster import KMeans
from sklearn.decomposition import TruncatedSVD
from sklearn.feature_extraction.text import CountVectorizer, TfidfVectorizer
from sklearn.metrics import silhouette_score
from sklearn.preprocessing import normalize

import categoria
import limpieza

BASE_DIR = Path(__file__).resolve().parent
CARPETA_OBJETOS = BASE_DIR / "objetos"
SEMILLA = 2026

# ---------------------------------------------------------------------------
# 1. Corpus
# ---------------------------------------------------------------------------
# Un documento por ANUNCIO (comercio + SKU), no por observación de precio. Los campos de
# texto salen de la tabla anuncios; la descripción sale del JSON guardado en la última
# observación de cada anuncio (columna texto_original).
SQL_CORPUS = """
    SELECT a.id_comercio || ':' || a.sku_comercio AS id_anuncio,
           a.id_comercio, a.sku_comercio, c.nombre_corto AS comercio,
           a.nombre_original, a.presentacion_original, a.marca_original,
           a.laboratorio_original, a.principio_activo_original, a.categoria_comercio,
           a.subcategoria, a.url_producto,
           a.ean, a.ean_valido, a.id_producto, a.comparable,
           o.texto_original
    FROM anuncios a
    JOIN comercios c ON c.id_comercio = a.id_comercio
    LEFT JOIN (
        SELECT id_comercio, sku_comercio, texto_original,
               ROW_NUMBER() OVER (PARTITION BY id_comercio, sku_comercio
                                  ORDER BY fecha_consulta DESC) AS orden
        FROM observaciones
    ) o ON o.id_comercio = a.id_comercio AND o.sku_comercio = a.sku_comercio AND o.orden = 1
    ORDER BY a.id_comercio, a.sku_comercio
"""

# Campos de identificación: sirven para evaluar, nunca como entrada de un método.
CAMPOS_REFERENCIA = ["ean", "ean_valido", "id_producto", "comparable", "sku_comercio"]


def leer_corpus(con) -> pd.DataFrame:
    """Anuncios de la categoría con su texto, la descripción limpia y el documento armado."""
    df = pd.read_sql_query(SQL_CORPUS, con)
    df["descripcion_original"] = [_descripcion_json(t) for t in df["texto_original"]]
    df["descripcion_limpia"] = [limpiar_descripcion(d) for d in df["descripcion_original"]]
    df["documento"] = [armar_documento(f) for _, f in df.iterrows()]
    df["texto_emparejamiento"] = [texto_para_emparejar(f) for _, f in df.iterrows()]
    return df.drop(columns=["texto_original"])


def _descripcion_json(texto_original) -> str:
    if not texto_original:
        return ""
    try:
        return json.loads(texto_original).get("descripcion") or ""
    except (ValueError, AttributeError):
        return ""


def _vacio(valor) -> bool:
    return valor is None or (isinstance(valor, float) and math.isnan(valor)) or str(valor).strip() == ""


def _presentacion_sin_repetir(nombre, presentacion) -> str:
    """Locatel escribe 'nombre | CAJA' en la presentación: quitamos el nombre repetido."""
    if _vacio(presentacion):
        return ""
    p = str(presentacion)
    if not _vacio(nombre) and p.lower().startswith(str(nombre).lower()):
        p = p[len(str(nombre)):].strip(" |")
    return p


def armar_documento(fila) -> str:
    """
    Texto que representa al anuncio: nombre, presentación y la ficha (marca, laboratorio y
    principio activo). La descripción no entra (ver limpiar_descripcion y el .qmd): solo
    Locatel la tiene con contenido y casi todo es plantilla o el registro INVIMA.
    """
    partes = [fila.get("nombre_original"),
              _presentacion_sin_repetir(fila.get("nombre_original"), fila.get("presentacion_original")),
              fila.get("marca_original"), fila.get("laboratorio_original"),
              fila.get("principio_activo_original")]
    partes = [str(p).strip() for p in partes if not _vacio(p)]
    # quitamos partes repetidas (en La Rebaja la marca a veces es igual al nombre)
    vistas, unicas = set(), []
    for p in partes:
        if p.lower() not in vistas:
            vistas.add(p.lower())
            unicas.append(p)
    return " | ".join(unicas)


def texto_para_emparejar(fila) -> str:
    """Para el emparejamiento solo usamos el nombre y la presentación (lo que ve el cliente)."""
    partes = [fila.get("nombre_original"),
              _presentacion_sin_repetir(fila.get("nombre_original"), fila.get("presentacion_original"))]
    return " | ".join(str(p) for p in partes if not _vacio(p))


# Frases de plantilla de Locatel y el registro sanitario (no se puede usar: es un identificador)
PLANTILLAS = [
    r"¡?no dejes que la mala salud limite tu vida!?",
    r"mejora tu bienestar con [^.]*\.",
    r"consulta con tu m[eé]dico antes de iniciar\s+el\s+tratamiento\.?",
    r"dosificaci[oó]n seg[uú]n criterio m[eé]dico\.?",
]
PATRON_REGISTRO = re.compile(r"(reg(istro)?\.?\s*san(itario)?\.?\s*)?invima\s*[\w-]+", re.I)


def quitar_html(texto) -> str:
    """Convierte entidades (&oacute;) y quita etiquetas (<p>, <img ...>)."""
    texto = html.unescape(str(texto or ""))
    return re.sub(r"<[^>]+>", " ", texto)


def limpiar_descripcion(descripcion) -> str:
    t = quitar_html(descripcion)
    t = unicodedata.normalize("NFKC", t)
    for patron in PLANTILLAS:
        t = re.sub(patron, " ", t, flags=re.I)
    t = PATRON_REGISTRO.sub(" ", t)
    t = re.sub(r"\breg\.?\s*san\.?", " ", t, flags=re.I)
    return re.sub(r"\s+", " ", t).strip()


# ---------------------------------------------------------------------------
# 2. Normalización y tokenización
# ---------------------------------------------------------------------------
# Stopwords en español revisadas a mano. NO están "sin", "con" ni "para": cambian el
# producto ("sin azúcar", "para niños"). La "x" sí sale porque "x 30" queda representado
# por el número y por los bigramas ("30 tableta").
STOPWORDS = {
    "a", "al", "ante", "bajo", "como", "cual", "de", "del", "desde", "e", "el", "en", "entre",
    "es", "esta", "este", "esto", "hacia", "hasta", "la", "las", "le", "lo", "los", "mas",
    "mi", "muy", "o", "otra", "otro", "pero", "por", "que", "se", "segun", "si", "sobre",
    "su", "sus", "tu", "un", "una", "uno", "unos", "unas", "y", "ya", "x",
    "s",   # resto de "S.A.S." y "S.A." en el campo laboratorio
}
PALABRAS_QUE_SE_QUEDAN = {"sin", "con", "para"}

# Abreviaturas y sinónimos del dominio (después de pasar a singular).
ABREVIATURAS = {
    "tab": "tableta", "tabs": "tableta", "tabl": "tableta", "comp": "tableta",
    "comprimido": "tableta", "gragea": "tableta",
    "cap": "capsula", "caps": "capsula",
    "susp": "suspension", "sus": "suspension", "suspencion": "suspension",
    "jbe": "jarabe", "iny": "inyectable", "inyeccion": "inyectable", "inyetable": "inyectable",
    "amp": "ampolla", "ampola": "ampolla", "und": "unidad", "unds": "unidad", "uds": "unidad",
    "pol": "polvo", "rec": "recubierta", "recubierto": "recubierta",
    "trimetoprim": "trimetoprima", "sulfa": "sulfametoxazol",
}

PASOS = ("html", "minusculas", "tildes", "numeros", "puntuacion", "abreviaturas",
         "singular", "stopwords")


def quitar_tildes(texto: str) -> str:
    t = unicodedata.normalize("NFD", texto)
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


def arreglar_numeros(t: str) -> str:
    """
    Los números y las unidades definen la presentación, así que no se pierden:
    '1.000 ml' -> '1000 ml', '1,5 l' -> '1.5 l', '120.00 ml' -> '120 ml', '500mg' -> '500 mg',
    'x30' -> 'x 30' y 'caja con 30' -> 'caja x 30'. Las unidades escritas de varias formas
    quedan iguales (mililitros, cc -> ml; gramos, gr -> g).
    """
    t = re.sub(r"(?<![\d.,])[1-9]\d{0,2}(?:\.\d{3})+(?![\d,]|\.\d)",
               lambda m: m.group(0).replace(".", ""), t)
    t = re.sub(r"(\d),(\d)", r"\1.\2", t)
    t = re.sub(r"(\d+)\.0+(?![\d])", r"\1", t)
    t = re.sub(r"(\d)([a-z%])", r"\1 \2", t)
    t = re.sub(r"([a-z])(\d)", r"\1 \2", t)
    t = re.sub(r"\bmililitros?\b|\bcc\b", "ml", t)
    t = re.sub(r"\bmiligramos?\b", "mg", t)
    t = re.sub(r"\bgramos?\b|\bgrs?\b", "g", t)
    t = re.sub(r"\blitros?\b|\blts?\b", "l", t)
    t = re.sub(r"\bmicrogramos?\b", "mcg", t)
    t = re.sub(r"\bcon\s+(?=\d)", "x ", t)
    return t


def normalizar_basico(texto) -> str:
    """HTML, Unicode (NFKC), minúsculas, sin tildes y números arreglados. Conserva / y %."""
    t = quitar_html(texto)
    t = unicodedata.normalize("NFKC", t).lower()
    t = quitar_tildes(t)
    t = arreglar_numeros(t)
    return re.sub(r"\s+", " ", t).strip()


def normalizar(texto) -> str:
    """Texto normalizado legible (lo que se guarda en documentos_texto)."""
    return " ".join(tokenizar(texto, pasos=("html", "minusculas", "tildes", "numeros",
                                           "puntuacion")))


def singular(palabra: str) -> str:
    """Plural simple del español: capsulas -> capsula, viales -> vial, infecciones -> infeccion."""
    if len(palabra) < 5 or not palabra.isalpha():
        return palabra
    if palabra.endswith(("ones", "les", "res", "nes")) and len(palabra) > 5:
        return palabra[:-2]
    if palabra.endswith("s") and palabra[-2] in "aeo":
        return palabra[:-1]
    return palabra


# Un token es un número (con decimales o con barra: 875/125, 0.6), una palabra o el signo %
PATRON_TOKEN = re.compile(r"\d+(?:\.\d+)?(?:/\d+(?:\.\d+)?)*|[a-z]+|%")


def tokenizar(texto, pasos=PASOS) -> list[str]:
    """
    Tokens del texto. `pasos` dice qué operaciones se aplican (así el .qmd mide el efecto de
    cada una sobre el vocabulario con esta misma función).
    """
    t = str(texto or "")
    if "html" in pasos:
        t = quitar_html(t)
    if "minusculas" in pasos:
        t = unicodedata.normalize("NFKC", t).lower()
    if "tildes" in pasos:
        t = quitar_tildes(t)
    if "numeros" in pasos:
        t = arreglar_numeros(t)
    if "puntuacion" in pasos:
        tokens = PATRON_TOKEN.findall(t)
    else:
        tokens = t.split()
    if "singular" in pasos:
        tokens = [singular(w) for w in tokens]
    if "abreviaturas" in pasos:
        tokens = [ABREVIATURAS.get(w, w) for w in tokens]
    if "stopwords" in pasos:
        tokens = [w for w in tokens if w not in STOPWORDS or w in PALABRAS_QUE_SE_QUEDAN]
    return tokens


def terminos(texto) -> list[str]:
    """Analizador de las representaciones de palabras: unigramas y bigramas."""
    tokens = tokenizar(texto)
    return tokens + [f"{a} {b}" for a, b in zip(tokens, tokens[1:])]


# Para los temas no sirven los números, las unidades ni las palabras del empaque
PALABRAS_EMPAQUE = {"mg", "ml", "g", "l", "mcg", "ui", "mui", "%", "caja", "frasco", "blister",
                    "unidad", "sobre", "x", "con", "para", "sin", "kg"}


def terminos_temas(texto) -> list[str]:
    return [w for w in tokenizar(texto)
            if not any(ch.isdigit() for ch in w) and w not in PALABRAS_EMPAQUE and len(w) > 1]


# Con la forma farmacéutica, el sabor y el laboratorio los temas salían por laboratorio
# ("mk, tecnoquimicas") o por forma ("tableta, recubierta"), no por el uso del producto.
PALABRAS_FORMA = {"tableta", "capsula", "oral", "recubierta", "cubierta", "polvo", "suspension",
                  "inyectable", "vial", "gota", "dura", "blanda", "solucion", "jarabe", "ampolla",
                  "ampolleta", "granulado", "reconstituir", "liberacion", "prolongada",
                  "modificada", "sabor", "comprimido", "pediatrico", "nino", "adulto", "via",
                  "intramuscular", "intravenosa", "dispersable", "efervescente", "jeringa",
                  "dosificadora", "uso", "sas", "sa", "laboratorio", "ltda", "frambuesa", "fresa",
                  "naranja", "cereza", "tutti", "frutti", "polvo", "im", "iv", "od", "ud", "duo",
                  "forte", "junior", "plus", "limon", "bliester", "dur", "gra", "glt", "bla", "lpr",
                  # restos de los nombres de los laboratorios y sales del principio activo
                  "colombia", "product", "products", "limited", "private", "farmaceutica",
                  "farmaceutico", "pharmaceutical", "pharma", "locatel", "cafam", "rebaja",
                  "base", "equivalente", "trihidrato", "clorhidrato", "monohidrato", "sodica",
                  "sodico", "potasico", "compuesto", "one", "comfenalco", "international",
                  "internacional", "granulo", "laboratorios", "industria", "corporacion",
                  "foi", "esteril"}


class AnalizadorTemas:
    """Términos de los temas sin forma, sabor, marcas ni laboratorios (se puede guardar con joblib)."""

    def __init__(self, excluir=()):
        self.excluir = frozenset(excluir) | PALABRAS_FORMA

    def __call__(self, texto) -> list[str]:
        return [w for w in terminos_temas(texto) if w not in self.excluir]


def palabras_de_marcas(gazetteer: pd.DataFrame) -> set[str]:
    """Tokens de las marcas y laboratorios del gazetteer (con la misma normalización)."""
    palabras = set()
    for v in gazetteer["variante"]:
        palabras |= set(tokenizar(v))
    return palabras


def texto_caracteres(texto) -> str:
    """Preprocesador del TF-IDF de n-gramas de caracteres (palabras ya normalizadas)."""
    return " ".join(tokenizar(texto))


# ---------------------------------------------------------------------------
# 3. Extracción de atributos con reglas
# ---------------------------------------------------------------------------
# --- 3.1 Gazetteer de marcas y laboratorios --------------------------------
# Se construye con los valores de los campos marca y laboratorio de los tres comercios.
# Las variantes de escritura se unen con la similitud de Levenshtein normalizada.
UMBRAL_MARCAS = 0.85   # DECISIÓN: ver el .qmd (pares aceptados y rechazados cerca del umbral)
LARGO_MINIMO_FUZZY = 6  # con nombres cortos (MK, AG, Baten) solo se unen escrituras idénticas

PALABRAS_SOCIETARIAS = (r"\b(s\s?a\s?s|s\s?a|ltda|limitada|inc|gmbh|cia|de colombia|colombia|"
                        r"laboratorios?|lab|pharmaceuticals?|pharma|international|internacional|"
                        r"farmaceutica|products|limited|private|suc|argentina?|grupo|col|i c f|"
                        r"c\s?i|de)\b")
NO_SON_MARCAS = {"n/a", "na", "locatel", "cafam", "la rebaja", "comfenalco", "generico",
                 "varios", "farma", ""}

# Equivalencias que no salen de la escritura sino del conocimiento del sector: "MK" es la
# marca de genéricos de Tecnoquímicas y "AG" la de American Generics. Vienen de
# limpieza.ALIAS_LABORATORIO (Taller 2).
ALIAS_MARCAS = {"mk": "tecnoquimicas", "ag": "american generics", "a g": "american generics",
                "gef": "genfar", "colmed": "procaps", "glaxosmithkline": "gsk"}


def limpiar_marca(valor) -> str:
    if _vacio(valor):
        return ""
    t = normalizar_basico(valor)
    t = re.sub(r"[^a-z0-9& ]", " ", t)
    t = re.sub(PALABRAS_SOCIETARIAS, " ", t)
    t = re.sub(r"\s+", " ", t).strip()
    return ALIAS_MARCAS.get(t, t)


def _es_principio(valor: str) -> bool:
    return bool(categoria._buscar(categoria.PRINCIPIOS_SISTEMICOS, valor)
                or categoria._buscar(categoria.ACOMPANANTES, valor))


def construir_gazetteer(corpus: pd.DataFrame, umbral: float = UMBRAL_MARCAS) -> pd.DataFrame:
    """
    Tabla variante -> marca canónica. Una variante es la marca o el laboratorio limpio
    (sin S.A.S., LTDA, 'laboratorios', 'de Colombia'). Dos variantes son la misma marca si
    su similitud de Levenshtein normalizada (sin espacios) es >= umbral.
    """
    valores = pd.concat([corpus["marca_original"], corpus["laboratorio_original"]])
    variantes = Counter(limpiar_marca(v) for v in valores)
    variantes = {v: n for v, n in variantes.items()
                 if v not in NO_SON_MARCAS and len(v) >= 2 and not _es_principio(v)}
    lista = sorted(variantes)

    # unión de variantes parecidas (union-find sencillo)
    padre = {v: v for v in lista}

    def raiz(v):
        while padre[v] != v:
            v = padre[v]
        return v

    similitudes = {}
    for i, a in enumerate(lista):
        for b in lista[i + 1:]:
            a2, b2 = a.replace(" ", ""), b.replace(" ", "")
            if min(len(a2), len(b2)) < LARGO_MINIMO_FUZZY:
                s = 1.0 if a2 == b2 else 0.0
            else:
                s = Levenshtein.normalized_similarity(a2, b2)
            if s >= umbral:
                padre[raiz(b)] = raiz(a)
                similitudes[(a, b)] = s

    grupos: dict[str, list[str]] = {}
    for v in lista:
        grupos.setdefault(raiz(v), []).append(v)
    filas = []
    for miembros in grupos.values():
        # la canónica es la variante más frecuente (si empatan, la más larga)
        canonica = max(miembros, key=lambda v: (variantes[v], len(v)))
        for v in miembros:
            s = 1.0 if v == canonica else Levenshtein.normalized_similarity(
                v.replace(" ", ""), canonica.replace(" ", ""))
            filas.append({"variante": v, "marca": canonica, "frecuencia": variantes[v],
                          "similitud": round(s, 3)})
    canonica_de = {f["variante"]: f["marca"] for f in filas}
    for alias, destino in ALIAS_MARCAS.items():
        if destino in canonica_de and alias not in canonica_de:
            filas.append({"variante": alias, "marca": canonica_de[destino], "frecuencia": 0,
                          "similitud": None})
    return pd.DataFrame(filas).sort_values(["marca", "variante"]).reset_index(drop=True)


def pares_cerca_del_umbral(gazetteer: pd.DataFrame, desde: float = 0.70) -> pd.DataFrame:
    """Pares de variantes con similitud >= desde, para justificar el umbral en el .qmd."""
    lista = sorted(gazetteer["variante"])
    filas = []
    for i, a in enumerate(lista):
        for b in lista[i + 1:]:
            a2, b2 = a.replace(" ", ""), b.replace(" ", "")
            s = Levenshtein.normalized_similarity(a2, b2)
            if s >= desde and a2 != b2:
                filas.append({"variante_1": a, "variante_2": b, "similitud": round(s, 3),
                              "se_unen": s >= UMBRAL_MARCAS and min(len(a2), len(b2)) >= LARGO_MINIMO_FUZZY})
    return pd.DataFrame(filas).sort_values("similitud", ascending=False).reset_index(drop=True)


def buscar_marca(texto, gazetteer: pd.DataFrame) -> str | None:
    """La marca del gazetteer que aparece PRIMERO en el texto (palabra completa)."""
    t = " " + re.sub(r"[^a-z0-9& ]", " ", normalizar_basico(texto)) + " "
    t = re.sub(r"\s+", " ", t)
    mejor, posicion = None, None
    for variante, marca in zip(gazetteer["variante"], gazetteer["marca"]):
        for forma in {variante, variante.replace(" ", "")}:
            i = t.find(" " + forma + " ")
            if i >= 0 and (posicion is None or i < posicion):
                mejor, posicion = marca, i
    # los alias cortos que se escriben con puntos ("A.G")
    if re.search(r"\ba\s?g\b", t) and (posicion is None):
        mejor = "american generics"
    return mejor


def marca_del_anuncio(nombre, marca_original, laboratorio_original, gazetteer) -> str | None:
    """
    En medicamentos la 'marca' es la marca comercial (Dalacin, Clavulin) o, en los genéricos,
    el laboratorio (MK = Tecnoquímicas, Genfar, La Santé). Regla: primero la marca que
    aparece en el nombre; si el nombre no trae ninguna, el campo marca y luego el laboratorio
    (pasados por el gazetteer para unificar la escritura).
    """
    m = buscar_marca(nombre, gazetteer)
    if m:
        return m
    tabla = dict(zip(gazetteer["variante"], gazetteer["marca"]))
    for campo in (marca_original, laboratorio_original):
        limpio = limpiar_marca(campo)
        if limpio in tabla:
            return tabla[limpio]
    return None


# --- 3.2 Contenido y unidades ----------------------------------------------
CONTABLES = (r"(?:tabletas?|tabs?|tabl|comprimidos?|comp|capsulas?|caps?|sobres?|unidades|unidad|"
             r"unds?|uds|un|sob|ovulos?|ampollas?|ampolas?|amp|vial(?:es)?|grageas?|jeringas?|parches?)")
ENVASES = r"(?:frascos?|sobres?|ampollas?|vial(?:es)?|unidades|unds?|bolsas?|tubos?|botellas?|latas?)"
RE_MULTIPLE = re.compile(
    r"\b(?:pack|paquete|kit|caja|x)\s*(?:x|de)?\s*(\d{1,3})\s*" + ENVASES + r"?\s*(?:de|x|por)\s*"
    r"(\d+(?:\.\d+)?)\s*(ml|l|g|kg)\b(?!\s*/)")
# aquí el envase va en plural ("2 unidades de 400 g"): así "Curam 600 frasco x 39 g" no se
# lee como 600 frascos (el 600 es la concentración)
ENVASES_PLURAL = r"(?:frascos|sobres|ampollas|viales|unidades|unds|bolsas|tubos|botellas|latas)"
RE_MULTIPLE_2 = re.compile(
    r"\b(\d{1,3})\s*" + ENVASES_PLURAL + r"\s*(?:de|x|por)\s*(\d+(?:\.\d+)?)\s*(ml|l|g|kg)\b(?!\s*/)")
RE_CONTABLE = [
    re.compile(r"\bx\s*(\d{1,3})\s*" + CONTABLES + r"\b"),
    re.compile(r"\bbli?e?ster\s*x\s*(\d{1,3})\b"),   # "BLIESTER X 10" (así lo escribe La Rebaja)
    re.compile(r"(?<![\d.])(\d{1,3})\s*" + CONTABLES + r"\b"),
]
RE_X_FINAL = re.compile(r"\bx\s*(\d{1,3})\b(?!\s*(?:ml|l|g|kg|mg|mcg|%|ui|/|\.\d))")
RE_FRASCOS = re.compile(r"\bx\s*(\d{1,2})\s*frascos?\b")
RE_CONCENTRACION_ML = re.compile(r"\d+(?:\.\d+)?(?:/\d+(?:\.\d+)?)?\s*(?:mg|g|mcg|ui|%)?\s*/\s*\d*(?:\.\d+)?\s*ml\b")
RE_VOLUMEN = re.compile(r"(?<![/\d.])(\d+(?:\.\d+)?)\s*(ml|l|g|kg)\b(?!\s*/)")
FACTOR = {"ml": (1, "mL"), "l": (1000, "mL"), "g": (1, "g"), "kg": (1000, "g")}


def extraer_contenido(texto) -> dict:
    """
    Unidades por empaque y contenido total normalizado a mL, g o unidad.
      'Pack x 3 de 200 g'            -> unidades 3, contenido 200 g, total 600 g
      'Caja x 30 tabletas'           -> unidades 30, total 30 unidad
      'Suspensión 250 mg/5 ml x 60 ml' -> unidades 1, total 60 mL (el '/5 ml' es concentración)
    Si el texto no dice el contenido, todo queda en None (no se inventa).
    """
    vacio = {"unidades": None, "contenido_unitario": None, "contenido_total": None, "unidad": None}
    t = normalizar_basico(texto)
    if not t:
        return vacio
    # a) paquete múltiple con volumen o peso: "pack x 3 de 200 g", "2 frascos x 60 ml"
    for patron in (RE_MULTIPLE, RE_MULTIPLE_2):
        m = patron.search(t)
        if m:
            n, valor, u = int(m.group(1)), float(m.group(2)), m.group(3)
            factor, unidad = FACTOR[u]
            if n > 0:
                return {"unidades": n, "contenido_unitario": valor * factor,
                        "contenido_total": n * valor * factor, "unidad": unidad}
    # b) cosas que se cuentan: tabletas, cápsulas, sobres, ampollas, viales
    for patron in RE_CONTABLE:
        m = patron.search(t)
        if m and int(m.group(1)) > 0:
            n = int(m.group(1))
            return {"unidades": n, "contenido_unitario": 1.0, "contenido_total": float(n),
                    "unidad": "unidad"}
    sin_concentracion = RE_CONCENTRACION_ML.sub(" ", t)
    volumenes = [u for _, u in RE_VOLUMEN.findall(sin_concentracion) if u in ("ml", "l")]
    if re.search(r"\b" + CONTABLES + r"\b|inyec|\bmui\b|\bui\b", t) and not volumenes:
        m = RE_X_FINAL.search(t)      # "atazanavir tabletas 300 mg x 30", "vial 1 g x 10"
        if m and int(m.group(1)) > 0:
            n = int(m.group(1))
            return {"unidades": n, "contenido_unitario": 1.0, "contenido_total": float(n),
                    "unidad": "unidad"}
    # c) un solo envase con volumen o peso: "frasco x 60 ml" (sin la concentración "/5 ml")
    valores = [(float(v), u) for v, u in RE_VOLUMEN.findall(sin_concentracion)]
    # en sólidos el "1 g" es la concentración del principio activo, no el contenido
    valores = [(v, u) for v, u in valores if u in ("ml", "l")] or \
              [(v, u) for v, u in valores if u in ("g", "kg") and
               re.search(r"\b(frasco|sobre|tubo|polvo|crema|gel|granulado)", t)]
    if valores:
        valor, u = max(valores, key=lambda x: x[0] * FACTOR[x[1]][0])
        factor, unidad = FACTOR[u]
        m = RE_FRASCOS.search(t)
        n = int(m.group(1)) if m else 1
        return {"unidades": n, "contenido_unitario": valor * factor,
                "contenido_total": n * valor * factor, "unidad": unidad}
    m = RE_FRASCOS.search(t)
    if m:
        return {**vacio, "unidades": int(m.group(1))}
    return vacio


# --- 3.3 Concentración y forma ----------------------------------------------
RE_CONC = re.compile(
    r"(\d+(?:\.\d+)?(?:\s*/\s*\d+(?:\.\d+)?)*)\s*(mg|g|mcg|ui|mui|%)"
    r"(?:\s*/\s*(\d+(?:\.\d+)?)?\s*(ml))?")
RE_CONC_SIN_UNIDAD = re.compile(r"(?<![\d.])(\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)\s*ml\b")


def _numero_corto(x: float) -> str:
    return f"{x:.10g}"


def extraer_concentracion(texto) -> str | None:
    """
    Concentración del principio activo, en una sola escritura: '875/125 mg', '250 mg/5 ml',
    '1000 mg' (un '1 g' se pasa a mg para que sea comparable con '1000 mg'), '0.6 %'.
    """
    t = normalizar_basico(texto)
    # "875 mg / 125 mg" -> "875/125 mg"
    t = re.sub(r"(\d+(?:\.\d+)?)\s*(mg|g)\s*/\s*(\d+(?:\.\d+)?)\s*\2\b", r"\1/\3 \2", t)
    # "amoxicilina 600 / acido clavulanico 42.9 mg" -> "600/42.9 mg"
    t = re.sub(r"(\d+(?:\.\d+)?)\s*/\s*[a-z][a-z ]*?\s(\d)", r"\1/\2", t)
    m = RE_CONC.search(t)
    if m:
        valor, unidad, vol, ml = m.groups()
        numeros = [float(x) for x in re.split(r"\s*/\s*", valor)]
        if unidad == "g":
            numeros, unidad = [x * 1000 for x in numeros], "mg"
        if unidad == "mui":
            numeros, unidad = [x * 1_000_000 for x in numeros], "ui"
        texto_conc = "/".join(_numero_corto(x) for x in numeros) + f" {unidad}"
        if ml:
            texto_conc += f"/{_numero_corto(float(vol or 1))} ml"
        return texto_conc
    m = RE_CONC_SIN_UNIDAD.search(t)    # Locatel: "100/5ml" (los mg se dan por sentados)
    if m:
        return f"{_numero_corto(float(m.group(1)))} mg/{_numero_corto(float(m.group(2)))} ml"
    return None


def extraer_forma(*textos) -> str | None:
    """Forma farmacéutica con las reglas del Taller 2 (limpieza.FORMAS), sobre el texto."""
    return limpieza.forma_std(*[t for t in textos if not _vacio(t)])


# Para comparar dos anuncios agrupamos las formas: los comercios no se ponen de acuerdo entre
# tableta y cápsula (La Rebaja escribe "TAB" para casi todo) ni entre "polvo para suspensión"
# y "suspensión" (es el mismo frasco antes y después de agregarle el agua).
GRUPO_FORMA = {"TABLETA": "SOLIDO ORAL", "CAPSULA": "SOLIDO ORAL",
               "SUSPENSION ORAL": "LIQUIDO ORAL", "POLVO PARA SUSPENSION ORAL": "LIQUIDO ORAL",
               "JARABE": "LIQUIDO ORAL", "SOLUCION ORAL": "LIQUIDO ORAL"}


def grupo_forma(forma) -> str | None:
    return None if _vacio(forma) else GRUPO_FORMA.get(forma, forma)


def concentraciones_compatibles(a, b) -> str:
    """
    'igual', 'distinto' o 'desconocido'. Los comercios escriben la misma concentración de
    varias formas: '100 mg/5 ml' y '100 mg' (La Rebaja omite el volumen), '160/800 mg' y
    '160 mg' (solo el primer principio) o '875/125 mg' y '1000 mg' (la suma). Son compatibles
    si la unidad es la misma y los números de una son el comienzo de los de la otra o suman lo
    mismo; si las dos dicen el volumen, el volumen también debe ser igual.
    """
    if _vacio(a) or _vacio(b):
        return "desconocido"
    if a == b:
        return "igual"
    pa, pb = re.match(r"([\d./]+) (\w+|%)(?:/([\d.]+) ml)?", a), re.match(r"([\d./]+) (\w+|%)(?:/([\d.]+) ml)?", b)
    if not pa or not pb or pa.group(2) != pb.group(2):
        return "distinto"
    na = [float(x) for x in pa.group(1).split("/") if x]
    nb = [float(x) for x in pb.group(1).split("/") if x]
    if pa.group(3) and pb.group(3) and float(pa.group(3)) != float(pb.group(3)):
        return "distinto"
    corta, larga = sorted([na, nb], key=len)
    if all(x in larga for x in corta) or math.isclose(sum(na), sum(nb)):
        return "igual"
    return "distinto"


# --- 3.4 Principio activo y subcategoría -------------------------------------
def extraer_principio(nombre, presentacion=None, principio_original=None) -> tuple[str | None, str | None]:
    """Principio activo y subcategoría con el diccionario del Taller 1 (categoria.py)."""
    nombre = None if _vacio(nombre) else " ".join(tokenizar(nombre, pasos=(
        "html", "minusculas", "tildes", "numeros", "puntuacion", "abreviaturas")))
    presentacion = None if _vacio(presentacion) else presentacion
    r = categoria.clasificar(None if _vacio(principio_original) else principio_original, nombre,
                             presentacion)
    # la ficha del comercio a veces trae un solo principio de una combinación ("TRIMETOPRIM"
    # en "Trimetoprim Sulfa"): si el nombre dice más principios, se usa el nombre
    r_nombre = categoria.clasificar(None, nombre, presentacion)
    if (r_nombre["principio_activo_std"] and r["principio_activo_std"]
            and r_nombre["principio_activo_std"].count("+") > r["principio_activo_std"].count("+")):
        r = r_nombre
    return r["principio_activo_std"], r["subcategoria"]


# --- 3.5 Todo junto -----------------------------------------------------------
def extraer_atributos(fila, gazetteer: pd.DataFrame) -> dict:
    """Atributos de un anuncio. Usa solo texto (nunca EAN, SKU, INVIMA ni id_producto)."""
    nombre = fila.get("nombre_original")
    presentacion = _presentacion_sin_repetir(nombre, fila.get("presentacion_original"))
    principio, subcategoria = extraer_principio(nombre, presentacion, fila.get("principio_activo_original"))
    # contenido: primero el nombre; si no dice nada, la presentación (en Cafam la presentación
    # "Caja | 6 Blíster | 1 Unidad" engaña, por eso va de segunda)
    contenido = extraer_contenido(nombre)
    if contenido["contenido_total"] is None:
        otro = extraer_contenido(f"{nombre} | {presentacion}")
        if otro["contenido_total"] is not None or contenido["unidades"] is None:
            contenido = otro
    # la ficha del principio activo de Cafam trae a veces el total del frasco ("ALBENDAZOL 2g
    # SUS ORAL"), no la concentración: por eso solo se leen el nombre y la presentación
    concentracion = extraer_concentracion(nombre)
    if concentracion is None and not _vacio(presentacion) and "|" not in str(presentacion):
        concentracion = extraer_concentracion(presentacion)
    forma = extraer_forma(nombre, presentacion, fila.get("principio_activo_original"))
    marca = marca_del_anuncio(nombre, fila.get("marca_original"), fila.get("laboratorio_original"),
                              gazetteer)
    variante = " ".join(x for x in (concentracion, (forma or "").lower()) if x) or None
    return {"principio_activo": principio, "subcategoria_texto": subcategoria, "marca": marca,
            "concentracion": concentracion, "forma": forma, "forma_grupo": grupo_forma(forma),
            "variante": variante, **contenido}


def extraer_atributos_corpus(corpus: pd.DataFrame, gazetteer: pd.DataFrame) -> pd.DataFrame:
    filas = [extraer_atributos(f, gazetteer) for _, f in corpus.iterrows()]
    atributos = pd.DataFrame(filas)
    atributos.insert(0, "id_anuncio", corpus["id_anuncio"].values)
    atributos.insert(1, "id_comercio", corpus["id_comercio"].values)
    atributos["unidades"] = atributos["unidades"].astype("Int64")
    return atributos


# ---------------------------------------------------------------------------
# 4. Corrección de la consulta
# ---------------------------------------------------------------------------
def construir_vocabulario(documentos) -> Counter:
    """Palabras del corpus (normalizadas, sin pasar a singular) con su frecuencia."""
    vocabulario = Counter()
    for doc in documentos:
        vocabulario.update(w for w in tokenizar(doc, pasos=("html", "minusculas", "tildes",
                                                            "numeros", "puntuacion"))
                           if w.isalpha() and len(w) >= 3)
    for clave, valor in ABREVIATURAS.items():
        vocabulario[clave] += 0          # las abreviaturas conocidas son palabras válidas
        vocabulario[valor] += 0
    return vocabulario


def distancia_maxima(palabra: str) -> int:
    """Cuántos errores aceptamos según el largo: 0 si <= 3 letras, 1 hasta 5 y 2 desde 6."""
    if len(palabra) <= 3:
        return 0
    return 1 if len(palabra) <= 5 else 2


def corregir_consulta(consulta: str, vocabulario: Counter, protegidas=frozenset()) -> tuple[str, list]:
    """
    Corrige cada palabra que no está en el vocabulario del corpus por la palabra más cercana
    (distancia de Levenshtein), si está a distancia <= distancia_maxima; si hay empate, gana
    la más frecuente. No se corrigen:
      - los números ni las palabras con dígitos (500, 875/125, x30);
      - las palabras del vocabulario, las stopwords y las abreviaturas conocidas;
      - las marcas y laboratorios del gazetteer (`protegidas`);
      - las palabras de 3 letras o menos (mk, ag, ml, mg);
      - las palabras sin ningún candidato cercano (por ejemplo una marca que no está en el
        corpus): se dejan como las escribió el usuario.
    Devuelve el texto corregido y la lista de cambios (original, corregida).
    """
    palabras = tokenizar(consulta, pasos=("html", "minusculas", "tildes", "numeros", "puntuacion"))
    candidatas = [w for w in vocabulario if vocabulario[w] > 0]
    salida, cambios = [], []
    for w in palabras:
        if (any(ch.isdigit() for ch in w) or w in vocabulario or w in STOPWORDS
                or w in PALABRAS_QUE_SE_QUEDAN or w in protegidas or singular(w) in vocabulario
                or distancia_maxima(w) == 0):
            salida.append(w)
            continue
        limite = distancia_maxima(w)
        opciones = process.extract(w, candidatas, scorer=Levenshtein.distance,
                                   score_cutoff=limite, limit=10)
        if not opciones:
            salida.append(w)
            continue
        mejor_d = min(d for _, d, _ in opciones)
        mejores = [c for c, d, _ in opciones if d == mejor_d]
        elegida = max(mejores, key=lambda c: (vocabulario[c], -abs(len(c) - len(w))))
        salida.append(elegida)
        cambios.append((w, elegida))
    return " ".join(salida), cambios


# ---------------------------------------------------------------------------
# 5. Representaciones y ranking
# ---------------------------------------------------------------------------
BM25_K1, BM25_B = 1.5, 0.75


def construir_tfidf(documentos):
    """TF-IDF de palabras (unigramas y bigramas), tf sublineal y norma L2 (matriz dispersa)."""
    vectorizador = TfidfVectorizer(analyzer=terminos, sublinear_tf=True, norm="l2", min_df=1,
                                   dtype=np.float32)
    matriz = vectorizador.fit_transform(documentos)
    return vectorizador, matriz.tocsr()


def construir_bm25(documentos, k1: float = BM25_K1, b: float = BM25_B):
    """
    BM25 (Okapi) escrito a mano sobre la matriz de conteos dispersa. Se precalcula el peso de
    cada término en cada documento:
        w(t, d) = idf(t) * tf * (k1 + 1) / (tf + k1 * (1 - b + b * |d| / promedio|d|))
        idf(t)  = log(1 + (N - df + 0.5) / (df + 0.5))
    y el puntaje de una consulta es la suma de los pesos de sus términos.
    """
    contador = CountVectorizer(analyzer=terminos, min_df=1, dtype=np.float32)
    tf = contador.fit_transform(documentos).tocsr().astype(np.float32)
    n_docs = tf.shape[0]
    df = np.bincount(tf.indices, minlength=tf.shape[1])
    idf = np.log1p((n_docs - df + 0.5) / (df + 0.5)).astype(np.float32)
    largo = np.asarray(tf.sum(axis=1)).ravel()
    promedio = largo.mean()
    pesos = tf.copy()
    for i in range(n_docs):
        ini, fin = pesos.indptr[i], pesos.indptr[i + 1]
        f = tf.data[ini:fin]
        pesos.data[ini:fin] = idf[tf.indices[ini:fin]] * f * (k1 + 1) / (
            f + k1 * (1 - b + b * largo[i] / promedio))
    return contador, pesos.tocsr()


def construir_caracteres(textos):
    """TF-IDF de n-gramas de caracteres (3 a 5, dentro de cada palabra), para emparejar."""
    vectorizador = TfidfVectorizer(analyzer="char_wb", ngram_range=(3, 5), preprocessor=texto_caracteres,
                                   sublinear_tf=True, min_df=1, dtype=np.float32)
    matriz = vectorizador.fit_transform(textos)
    return vectorizador, matriz.tocsr()


def puntajes_tfidf(vectorizador, matriz, consulta: str) -> np.ndarray:
    q = vectorizador.transform([consulta])
    return np.asarray((matriz @ q.T).todense()).ravel()


def puntajes_bm25(contador, pesos, consulta: str) -> np.ndarray:
    q = contador.transform([consulta])
    q.data[:] = 1      # cada término de la consulta cuenta una vez
    return np.asarray((pesos @ q.T).todense()).ravel()


# Palabras de la consulta que piden una subcategoría (para la estrategia híbrida)
SUBCATEGORIAS_CONSULTA = {
    r"antibiotic|antibacterian": "Antibiótico",
    r"antivir": "Antiviral",
    r"antimicotic|antifungic|hongo": "Antimicótico sistémico",
    r"antiparasit|desparasit|parasit|lombri|amebi": "Antiparasitario",
}


def atributos_consulta(consulta: str, gazetteer: pd.DataFrame) -> dict:
    """Atributos de la consulta con las mismas reglas de los anuncios."""
    t = normalizar_basico(consulta)
    principio = categoria._buscar(categoria.PRINCIPIOS_SISTEMICOS, t)
    acompanantes = categoria._buscar(categoria.ACOMPANANTES, t)
    nombres = {n for n, _ in principio} | set(acompanantes)
    for marca_comercial, p in categoria.MARCAS_SISTEMICAS.items():
        if re.search(r"(?<![a-z])" + marca_comercial + r"(?![a-z])", t):
            nombres |= {n for n, _ in categoria._buscar(categoria.PRINCIPIOS_SISTEMICOS, p)}
    subcategoria = next((s for patron, s in SUBCATEGORIAS_CONSULTA.items() if re.search(patron, t)), None)
    contenido = extraer_contenido(consulta)
    return {"principios": nombres, "subcategoria": subcategoria,
            "marca": buscar_marca(consulta, gazetteer),
            "concentracion": extraer_concentracion(consulta),
            "forma": limpieza.forma_std(t) if re.search(r"[a-z]{3}", t) else None,
            "contenido_total": contenido["contenido_total"], "unidad": contenido["unidad"]}


def puntajes_atributos(consulta_attr: dict, atributos: pd.DataFrame) -> tuple[np.ndarray, int]:
    """
    Fracción de los atributos pedidos en la consulta que tiene cada anuncio (0 a 1) y cuántos
    atributos traía la consulta. Un principio activo cuenta 1 si coincide completo y 0,5 si
    el anuncio lo trae combinado con otro (amoxicilina frente a amoxicilina + clavulánico).
    """
    partes = []
    if consulta_attr["principios"]:
        pedidos = consulta_attr["principios"]
        valores = []
        for p in atributos["principio_activo"].fillna(""):
            tiene = set(x.strip() for x in p.split("+")) if p else set()
            valores.append(1.0 if tiene == pedidos else 0.5 if pedidos <= tiene else 0.0)
        partes.append(np.array(valores))
    if consulta_attr["subcategoria"]:
        partes.append(atributos["subcategoria_texto"].fillna("").str.contains(
            consulta_attr["subcategoria"], regex=False).to_numpy(float))
    if consulta_attr["marca"]:
        partes.append((atributos["marca"] == consulta_attr["marca"]).to_numpy(float))
    if consulta_attr["concentracion"]:
        partes.append((atributos["concentracion"] == consulta_attr["concentracion"]).to_numpy(float))
    if consulta_attr["forma"]:
        partes.append((atributos["forma"] == consulta_attr["forma"]).to_numpy(float))
    if consulta_attr["contenido_total"] is not None:
        igual = (np.isclose(atributos["contenido_total"].astype(float).fillna(-1),
                            consulta_attr["contenido_total"])
                 & (atributos["unidad"] == consulta_attr["unidad"]))
        partes.append(igual.to_numpy(float))
    if not partes:
        return np.zeros(len(atributos)), 0
    return np.mean(partes, axis=0), len(partes)


ESTRATEGIAS = {
    "tfidf": "TF-IDF de palabras (coseno)",
    "bm25": "BM25",
    "hibrida": "Híbrida (BM25 + atributos)",
}
PESO_ATRIBUTOS = 0.5
# Puntaje mínimo para considerar que un anuncio tiene algo que ver con la consulta
UMBRAL_RELEVANCIA = {"tfidf": 0.05, "bm25": 0.0, "hibrida": 0.05}


class Buscador:
    """
    Carga los objetos precalculados (vocabulario, matrices y atributos) UNA vez; después
    cada búsqueda es una multiplicación de una matriz dispersa por el vector de la consulta.
    """

    def __init__(self, carpeta: Path | str = CARPETA_OBJETOS):
        carpeta = Path(carpeta)
        self.tfidf = joblib.load(carpeta / "vectorizador_tfidf.joblib")
        self.matriz_tfidf = sparse.load_npz(carpeta / "matriz_tfidf.npz").tocsr()
        self.contador_bm25 = joblib.load(carpeta / "vectorizador_bm25.joblib")
        self.pesos_bm25 = sparse.load_npz(carpeta / "pesos_bm25.npz").tocsr()
        datos = joblib.load(carpeta / "datos_buscador.joblib")
        self.ids = datos["ids"]
        self.atributos = datos["atributos"]
        self.gazetteer = datos["gazetteer"]
        self.vocabulario = datos["vocabulario"]
        self.protegidas = frozenset(datos["protegidas"])

    @classmethod
    def desde_corpus(cls, corpus: pd.DataFrame, atributos: pd.DataFrame, gazetteer: pd.DataFrame):
        """Buscador construido en memoria (para las pruebas y el .qmd, sin archivos)."""
        b = cls.__new__(cls)
        b.tfidf, b.matriz_tfidf = construir_tfidf(corpus["documento"])
        b.contador_bm25, b.pesos_bm25 = construir_bm25(corpus["documento"])
        b.ids = corpus["id_anuncio"].tolist()
        b.atributos = atributos.reset_index(drop=True)
        b.gazetteer = gazetteer
        b.vocabulario = construir_vocabulario(corpus["documento"])
        b.protegidas = frozenset(palabras_protegidas(gazetteer))
        return b

    def guardar(self, carpeta: Path | str = CARPETA_OBJETOS) -> None:
        """Guarda los objetos que necesita __init__ (las matrices en formato disperso .npz)."""
        carpeta = Path(carpeta)
        carpeta.mkdir(exist_ok=True)
        joblib.dump(self.tfidf, carpeta / "vectorizador_tfidf.joblib")
        sparse.save_npz(carpeta / "matriz_tfidf.npz", self.matriz_tfidf.tocsr())
        joblib.dump(self.contador_bm25, carpeta / "vectorizador_bm25.joblib")
        sparse.save_npz(carpeta / "pesos_bm25.npz", self.pesos_bm25.tocsr())
        joblib.dump({"ids": self.ids, "atributos": self.atributos, "gazetteer": self.gazetteer,
                     "vocabulario": self.vocabulario, "protegidas": sorted(self.protegidas)},
                    carpeta / "datos_buscador.joblib")

    def corregir(self, consulta: str) -> tuple[str, list]:
        return corregir_consulta(consulta, self.vocabulario, self.protegidas)

    def puntajes(self, consulta: str, estrategia: str) -> np.ndarray:
        if estrategia == "tfidf":
            return puntajes_tfidf(self.tfidf, self.matriz_tfidf, consulta)
        bm25 = puntajes_bm25(self.contador_bm25, self.pesos_bm25, consulta)
        if estrategia == "bm25":
            return bm25
        if estrategia == "hibrida":
            texto = bm25 / bm25.max() if bm25.max() > 0 else bm25
            attr, n = puntajes_atributos(atributos_consulta(consulta, self.gazetteer), self.atributos)
            if n == 0:
                return texto
            return (1 - PESO_ATRIBUTOS) * texto + PESO_ATRIBUTOS * attr
        raise ValueError(f"Estrategia desconocida: {estrategia}")

    def buscar(self, consulta: str, estrategia: str = "bm25", k: int | None = 10,
               corregir: bool = True, permitidos=None) -> tuple[pd.DataFrame, dict]:
        """
        Ranking de anuncios para la consulta. `permitidos` es un conjunto de id_anuncio (los
        que pasan los filtros de la barra lateral). Devuelve la tabla (posicion, id_anuncio,
        puntaje) y la información de la corrección.
        """
        consulta = (consulta or "").strip()
        info = {"consulta": consulta, "consulta_usada": consulta, "cambios": []}
        if not consulta or not tokenizar(consulta):
            return pd.DataFrame(columns=["posicion", "id_anuncio", "puntaje"]), info
        if corregir:
            info["consulta_usada"], info["cambios"] = self.corregir(consulta)
        # Si ninguna palabra de la consulta está en el catálogo y no se reconoce ningún
        # principio, subcategoría o marca, no se devuelve nada: sin esta regla, "acetaminofen
        # 500 mg" devolvía cualquier anuncio de 500 mg solo por el número.
        palabras = palabras_de_la_consulta(info["consulta_usada"])
        info["palabras_desconocidas"] = [w for w in palabras
                                         if w not in self.vocabulario and w not in self.protegidas]
        attr = atributos_consulta(info["consulta_usada"], self.gazetteer)
        reconocida = bool(attr["principios"] or attr["subcategoria"] or attr["marca"])
        if palabras and len(info["palabras_desconocidas"]) == len(palabras) and not reconocida:
            info["fuera_del_catalogo"] = True
            return pd.DataFrame(columns=["posicion", "id_anuncio", "puntaje"]), info
        p = self.puntajes(info["consulta_usada"], estrategia)
        tabla = pd.DataFrame({"id_anuncio": self.ids, "puntaje": p})
        tabla = tabla[tabla["puntaje"] > UMBRAL_RELEVANCIA[estrategia]]
        if permitidos is not None:
            tabla = tabla[tabla["id_anuncio"].isin(permitidos)]
        tabla = tabla.sort_values(["puntaje", "id_anuncio"], ascending=[False, True])
        if k:
            tabla = tabla.head(k)
        tabla.insert(0, "posicion", range(1, len(tabla) + 1))
        return tabla.reset_index(drop=True), info


def palabras_de_la_consulta(consulta: str) -> list[str]:
    """Palabras de la consulta que deberían estar en el catálogo (sin números, unidades ni palabras vacías)."""
    pasos = ("html", "minusculas", "tildes", "numeros", "puntuacion")
    return [w for w in tokenizar(consulta, pasos=pasos)
            if w.isalpha() and len(w) >= 3 and w not in STOPWORDS and w not in PALABRAS_EMPAQUE]


def palabras_protegidas(gazetteer: pd.DataFrame) -> set[str]:
    """Palabras de las marcas y laboratorios: la corrección no las toca."""
    palabras = set()
    for v in gazetteer["variante"]:
        palabras |= set(v.split())
        palabras.add(v.replace(" ", ""))
    return palabras


def mas_barato_por_unidad(resultados: pd.DataFrame) -> pd.Series:
    """
    Marca, dentro de cada unidad (mL, g o unidad), el anuncio disponible con el menor precio
    por unidad. Nunca compara precios por mL con precios por tableta.
    """
    marca = pd.Series("", index=resultados.index)
    validos = resultados.dropna(subset=["precio_unitario", "unidad"])
    if "disponibilidad" in validos:
        validos = validos[validos["disponibilidad"] == "disponible"]
    for unidad, grupo in validos.groupby("unidad"):
        minimo = grupo["precio_unitario"].min()
        marca.loc[grupo.index[grupo["precio_unitario"] == minimo]] = f"Más barato por {unidad}"
    return marca


# ---------------------------------------------------------------------------
# 6. Emparejamiento entre comercios
# ---------------------------------------------------------------------------
METODO_EMPAREJAMIENTO = "coseno n-gramas de caracteres + reglas de atributos (mejor par mutuo)"
UMBRAL_EMPAREJAMIENTO = 0.30   # DECISIÓN: se elige con la curva P/R/F1 (ver el .qmd)
CAMPOS_REGLAS = ("principio_activo", "concentracion", "forma_grupo", "contenido", "marca")


def comparar_campo(a: dict, b: dict, campo: str) -> str:
    """'igual', 'distinto' o 'desconocido' (si a alguno de los dos le falta el dato)."""
    if campo == "contenido":
        ta, tb = a.get("contenido_total"), b.get("contenido_total")
        if ta is None or tb is None or pd.isna(ta) or pd.isna(tb):
            return "desconocido"
        if a.get("unidad") != b.get("unidad"):
            return "desconocido"        # p. ej. "1 ampolla" frente a "ampolla x 2 ml"
        return "igual" if math.isclose(float(ta), float(tb), rel_tol=0.01) else "distinto"
    va, vb = a.get(campo), b.get(campo)
    if campo == "concentracion":
        return concentraciones_compatibles(va, vb)
    if _vacio(va) or _vacio(vb):
        return "desconocido"
    if campo == "marca" and min(len(va), len(vb)) >= 4 and (va.startswith(vb) or vb.startswith(va)):
        return "igual"                  # "fuzol" y "fuzolpauly"
    return "igual" if va == vb else "distinto"


def misma_presentacion(a: dict, b: dict) -> tuple[bool, str]:
    """
    Reglas sobre los atributos: la misma presentación exige el mismo principio activo, la
    misma concentración y forma (la 'variante' en medicamentos), el mismo contenido y número
    de unidades, y la misma marca o laboratorio. Un dato desconocido no descarta el par; un
    dato distinto sí. El principio activo es obligatorio.
    """
    if comparar_campo(a, b, "principio_activo") != "igual":
        return False, "distinto principio activo"
    for campo in CAMPOS_REGLAS[1:]:
        if comparar_campo(a, b, campo) == "distinto":
            return False, f"distinto {campo}"
    if a.get("unidades") is not None and b.get("unidades") is not None \
            and not pd.isna(a.get("unidades")) and not pd.isna(b.get("unidades")) \
            and int(a["unidades"]) != int(b["unidades"]):
        return False, "distinto número de unidades"
    return True, "cumple las reglas"


def candidatos_emparejamiento(atributos: pd.DataFrame, matriz_caracteres) -> pd.DataFrame:
    """
    Todos los pares de anuncios de comercios distintos con el mismo principio activo (bloqueo),
    con su similitud textual y el resultado de las reglas.
    """
    atributos = atributos.reset_index(drop=True)
    registros = atributos.to_dict("records")
    filas = []
    for principio, grupo in atributos.groupby("principio_activo"):
        indices = grupo.index.to_numpy()
        if len(indices) < 2:
            continue
        sub = matriz_caracteres[indices]
        sim = (sub @ sub.T).toarray()
        for x, i in enumerate(indices):
            for y in range(x + 1, len(indices)):
                j = indices[y]
                if registros[i]["id_comercio"] == registros[j]["id_comercio"]:
                    continue
                ok, motivo = misma_presentacion(registros[i], registros[j])
                a, b = (i, j) if registros[i]["id_anuncio"] < registros[j]["id_anuncio"] else (j, i)
                filas.append({"id_anuncio_a": registros[a]["id_anuncio"],
                              "id_anuncio_b": registros[b]["id_anuncio"],
                              "comercio_a": registros[a]["id_comercio"],
                              "comercio_b": registros[b]["id_comercio"],
                              "similitud": float(sim[x, y]), "cumple_reglas": ok, "motivo": motivo})
    return pd.DataFrame(filas)


def elegir_pares(candidatos: pd.DataFrame, umbral: float = UMBRAL_EMPAREJAMIENTO) -> pd.DataFrame:
    """
    Para cada anuncio y cada uno de los otros comercios se queda con el candidato de mayor
    similitud que cumple las reglas, y el par se propone solo si es el mejor en las dos
    direcciones (mejor par mutuo) y su similitud es >= umbral.
    """
    validos = candidatos[candidatos["cumple_reglas"] & (candidatos["similitud"] >= umbral)].copy()
    if validos.empty:
        return validos.assign(puntaje=[])
    # mejor de a en el comercio de b, y mejor de b en el comercio de a
    mejor_a = validos.sort_values("similitud", ascending=False).drop_duplicates(["id_anuncio_a", "comercio_b"])
    mejor_b = validos.sort_values("similitud", ascending=False).drop_duplicates(["id_anuncio_b", "comercio_a"])
    clave = ["id_anuncio_a", "id_anuncio_b"]
    pares = mejor_a.merge(mejor_b[clave], on=clave)
    pares["puntaje"] = pares["similitud"].round(4)
    return pares.sort_values(["puntaje", "id_anuncio_a"], ascending=[False, True]).reset_index(drop=True)


def pares_referencia(corpus: pd.DataFrame) -> pd.DataFrame:
    """
    Pares positivos de referencia (solo para evaluar): los comparables P01–P10 de la
    correspondencia manual y los anuncios de comercios distintos con el mismo EAN válido.
    """
    filas = []
    for columna, fuente in (("id_producto", "comparables"), ("ean", "EAN")):
        datos = corpus.dropna(subset=[columna])
        if columna == "ean":
            datos = datos[datos["ean_valido"] == 1]
        for valor, grupo in datos.groupby(columna):
            ids = grupo[["id_anuncio", "id_comercio"]].to_numpy()
            for x in range(len(ids)):
                for y in range(x + 1, len(ids)):
                    if ids[x][1] != ids[y][1]:
                        a, b = sorted([ids[x][0], ids[y][0]])
                        filas.append({"id_anuncio_a": a, "id_anuncio_b": b, "fuente": fuente,
                                      "clave": str(valor)})
    ref = pd.DataFrame(filas)
    # un par puede venir de las dos fuentes
    return (ref.groupby(["id_anuncio_a", "id_anuncio_b"], as_index=False)
               .agg(fuente=("fuente", lambda s: " + ".join(sorted(set(s)))), clave=("clave", "first")))


def evaluar_emparejamiento(pares: pd.DataFrame, referencia: pd.DataFrame, corpus: pd.DataFrame) -> dict:
    """
    Precisión: de los pares propuestos cuya verdad se conoce (los dos anuncios tienen EAN válido
    o son comparables), cuántos están en la referencia. Exhaustividad (recall): de los pares de
    la referencia, cuántos se propusieron.
    """
    conocidos = set(corpus.loc[(corpus["ean_valido"] == 1) | corpus["id_producto"].notna(), "id_anuncio"])
    ref = set(zip(referencia["id_anuncio_a"], referencia["id_anuncio_b"]))
    prop = set(zip(pares["id_anuncio_a"], pares["id_anuncio_b"]))
    evaluables = {p for p in prop if p[0] in conocidos and p[1] in conocidos}
    vp = len(evaluables & ref)
    precision = vp / len(evaluables) if evaluables else float("nan")
    recall = vp / len(ref) if ref else float("nan")
    f1 = 2 * precision * recall / (precision + recall) if precision + recall > 0 else 0.0
    return {"propuestos": len(prop), "evaluables": len(evaluables), "verdaderos_positivos": vp,
            "referencia": len(ref), "precision": precision, "recall": recall, "f1": f1}


def curva_umbral(candidatos, referencia, corpus, umbrales=None) -> pd.DataFrame:
    umbrales = np.round(np.arange(0.0, 1.0, 0.05), 2) if umbrales is None else umbrales
    return pd.DataFrame([{"umbral": u, **evaluar_emparejamiento(elegir_pares(candidatos, u), referencia, corpus)}
                         for u in umbrales])


def grupos_de_pares(pares: pd.DataFrame, atributos: pd.DataFrame) -> pd.DataFrame:
    """
    Une los pares en grupos (componentes conexas): cada grupo es un 'producto' vendido en
    varios comercios. Un grupo es consistente si tiene a lo sumo un anuncio por comercio.
    """
    padre = {}

    def raiz(x):
        padre.setdefault(x, x)
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x

    for a, b in zip(pares["id_anuncio_a"], pares["id_anuncio_b"]):
        padre[raiz(a)] = raiz(b)
    filas = [{"id_anuncio": x, "raiz": raiz(x)} for x in list(padre)]
    if not filas:
        return pd.DataFrame(columns=["id_grupo", "id_anuncio", "id_comercio", "comercios", "consistente"])
    g = pd.DataFrame(filas).merge(atributos[["id_anuncio", "id_comercio"]], on="id_anuncio")
    resumen = g.groupby("raiz").agg(comercios=("id_comercio", "nunique"), anuncios=("id_anuncio", "size"))
    resumen["consistente"] = resumen["comercios"] == resumen["anuncios"]
    resumen = resumen.sort_index()
    resumen["id_grupo"] = [f"G{i:03d}" for i in range(1, len(resumen) + 1)]
    g = g.merge(resumen, left_on="raiz", right_index=True)
    return g[["id_grupo", "id_anuncio", "id_comercio", "comercios", "consistente"]].sort_values(
        ["id_grupo", "id_comercio"]).reset_index(drop=True)


# ---------------------------------------------------------------------------
# 7. Temas (LSA + K-means)
# ---------------------------------------------------------------------------
DIMENSIONES_LSA = 100


def construir_temas_base(documentos, excluir=()):
    """
    TF-IDF para temas (sin números, unidades, empaque, forma, marcas ni laboratorios) y su
    LSA normalizada (TruncatedSVD trabaja sobre la matriz dispersa, sin volverla densa).
    """
    vectorizador = TfidfVectorizer(analyzer=AnalizadorTemas(excluir), sublinear_tf=True, min_df=2,
                                   dtype=np.float32)
    x = vectorizador.fit_transform(documentos)
    svd = TruncatedSVD(n_components=min(DIMENSIONES_LSA, x.shape[1] - 1), random_state=SEMILLA)
    z = normalize(svd.fit_transform(x))
    return vectorizador, x.tocsr(), svd, z


def elegir_numero_temas(z, valores_k=range(4, 21)) -> pd.DataFrame:
    filas = []
    for k in valores_k:
        km = KMeans(n_clusters=k, n_init=10, random_state=SEMILLA).fit(z)
        filas.append({"k": k, "silueta": silhouette_score(z, km.labels_, random_state=SEMILLA),
                      "inercia": km.inertia_})
    return pd.DataFrame(filas)


def agrupar(z, k: int):
    return KMeans(n_clusters=k, n_init=10, random_state=SEMILLA).fit(z)


def terminos_por_tema(x, etiquetas, vectorizador, n: int = 8) -> dict[int, list[str]]:
    """Términos con mayor TF-IDF promedio dentro de cada grupo."""
    nombres = np.array(vectorizador.get_feature_names_out())
    salida = {}
    for tema in sorted(set(etiquetas)):
        filas = x[np.asarray(etiquetas) == tema]
        promedio = np.asarray(filas.mean(axis=0)).ravel()
        orden = [i for i in np.argsort(-promedio)[:n] if promedio[i] > 0.01]
        salida[int(tema)] = nombres[orden].tolist()
    return salida


def nombrar_temas(etiquetas, atributos: pd.DataFrame, terminos: dict[int, list[str]]) -> dict[int, str]:
    """
    Nombre de cada grupo: la subcategoría (según el texto) más común del grupo y sus tres
    términos más representativos, por ejemplo 'Antiparasitario: albendazol, ivermectina, ...'.
    """
    tabla = pd.DataFrame({"tema": np.asarray(etiquetas),
                          "subcategoria": atributos["subcategoria_texto"].fillna("Sin subcategoría").to_numpy()})
    nombres = {}
    for tema, grupo in tabla.groupby("tema"):
        if int(tema) == SIN_TEMA:
            nombres[SIN_TEMA] = "Sin términos de tema (solo marca o laboratorio)"
            continue
        conteo = grupo["subcategoria"].value_counts(normalize=True)
        sub = conteo.index[0] if conteo.iloc[0] >= 0.6 else "Mixto"
        nombres[int(tema)] = f"{sub}: " + ", ".join(terminos.get(int(tema), [])[:3])
    return nombres


SIN_TEMA = -1


def temas_del_corpus(x, z, k: int | None = None, valores_k=range(4, 21)):
    """
    Agrupa solo los documentos que tienen términos de tema; los demás (el nombre es solo la
    marca) quedan en el grupo SIN_TEMA. k se elige con la silueta si no se da.
    """
    con_terminos = np.asarray(x.getnnz(axis=1) > 0)
    siluetas = elegir_numero_temas(z[con_terminos], valores_k)
    k = k or int(siluetas.loc[siluetas["silueta"].idxmax(), "k"])
    modelo = agrupar(z[con_terminos], k)
    etiquetas = np.full(x.shape[0], SIN_TEMA)
    etiquetas[con_terminos] = modelo.labels_
    return etiquetas, modelo, siluetas, k


# ---------------------------------------------------------------------------
# 8. Evaluación (las marcas de relevancia y las referencias las pone una persona)
# ---------------------------------------------------------------------------
def metricas_consultas(resultados: pd.DataFrame, relevancia: pd.DataFrame, k: int = 5) -> pd.DataFrame:
    """
    P@k y MRR@k por consulta y estrategia. `resultados` tiene id_consulta, estrategia,
    posicion e id_anuncio (vacío si la consulta no devolvió nada); `relevancia` tiene
    id_consulta, id_anuncio y relevante (1/0). Si una consulta no devuelve nada, P@k = 0
    y MRR@k = 0, salvo que la consulta no tenga ningún anuncio relevante en la base (fuera de
    la categoría): ahí no devolver nada es lo correcto y se reporta aparte (acierto_vacio).
    """
    rel = relevancia.assign(relevante=relevancia["relevante"].astype(float))
    # para nDCG: cuántos relevantes se conocen por consulta (los que marcó la revisión, de
    # todas las estrategias juntas)
    conocidos = rel.groupby("id_consulta")["relevante"].sum()
    datos = resultados.merge(rel[["id_consulta", "id_anuncio", "relevante"]],
                             on=["id_consulta", "id_anuncio"], how="left")
    filas = []
    for (consulta, estrategia), g in datos.groupby(["id_consulta", "estrategia"], sort=False):
        g = g.dropna(subset=["id_anuncio"]).sort_values("posicion").head(k)
        marcas = g["relevante"].fillna(0).to_numpy()
        primera = next((i + 1 for i, m in enumerate(marcas) if m == 1), None)
        dcg = sum(m / np.log2(i + 2) for i, m in enumerate(marcas))
        ideal = sum(1 / np.log2(i + 2) for i in range(int(min(k, conocidos.get(consulta, 0)))))
        filas.append({"id_consulta": consulta, "estrategia": estrategia, "devueltos": len(g),
                      "relevantes": int(marcas.sum()), f"p_at_{k}": marcas.sum() / k,
                      f"mrr_at_{k}": 1 / primera if primera else 0.0,
                      f"ndcg_at_{k}": dcg / ideal if ideal > 0 else 0.0})
    return pd.DataFrame(filas)


CAMPOS_ATRIBUTOS = ["principio_activo", "marca", "concentracion", "forma", "unidades", "contenido"]


def _iguales(campo: str, extraido: dict, ref: dict) -> bool:
    """¿El atributo extraído coincide con la referencia? (dos vacíos cuentan como acierto)."""
    if campo == "contenido":
        e, r = extraido.get("contenido_total"), ref.get("contenido_total_ref")
        if _vacio(e) and _vacio(r):
            return True
        if _vacio(e) or _vacio(r):
            return False
        return extraido.get("unidad") == ref.get("unidad_ref") and math.isclose(float(e), float(r), rel_tol=0.01)
    e, r = extraido.get(campo), ref.get(f"{campo}_ref")
    if _vacio(e) and _vacio(r):
        return True
    if _vacio(e) or _vacio(r):
        return False
    if campo == "principio_activo":
        return {x.strip() for x in str(e).split("+")} == {x.strip() for x in str(r).split("+")}
    if campo == "marca":
        r = ALIAS_MARCAS.get(limpiar_marca(r), limpiar_marca(r))
        return e == r or e.startswith(r) or r.startswith(e)
    if campo == "concentracion":
        return concentraciones_compatibles(str(e), str(r)) == "igual"
    if campo == "unidades":
        return int(float(e)) == int(float(r))
    return e == r


def evaluar_atributos(referencia: pd.DataFrame, atributos: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """
    Exactitud de cada atributo frente a la referencia revisada a mano, por grupo de la muestra
    (comparables y aleatoria). Devuelve el resumen y el detalle de cada anuncio y campo.
    """
    attr = atributos.set_index("id_anuncio")
    filas = []
    for _, ref in referencia.iterrows():
        extraido = attr.loc[ref["id_anuncio"]].to_dict()
        for campo in CAMPOS_ATRIBUTOS:
            filas.append({"id_anuncio": ref["id_anuncio"], "grupo_muestra": ref["grupo_muestra"],
                          "campo": campo, "acierto": _iguales(campo, extraido, ref.to_dict()),
                          "extraido": (f"{extraido.get('contenido_total')} {extraido.get('unidad')}"
                                       if campo == "contenido" else extraido.get(campo)),
                          "referencia": (f"{ref.get('contenido_total_ref')} {ref.get('unidad_ref')}"
                                         if campo == "contenido" else ref.get(f"{campo}_ref"))})
    detalle = pd.DataFrame(filas)
    resumen = (detalle.groupby(["campo", "grupo_muestra"])["acierto"].mean().unstack()
               .assign(total=detalle.groupby("campo")["acierto"].mean()).reindex(CAMPOS_ATRIBUTOS))
    return resumen, detalle


def referencia_corregida(referencia: pd.DataFrame, revisados: pd.DataFrame) -> pd.DataFrame:
    """
    Referencia con la revisión manual: se quitan los pares con el mismo EAN que la revisión dice
    que NO son la misma presentación (EAN mal registrado) y se agregan los que dice que sí.
    """
    rev = revisados.assign(mismo=revisados["mismo_producto"].str.strip().str.lower())
    quitar = set(zip(rev.loc[rev["mismo"] == "no", "id_anuncio_a"], rev.loc[rev["mismo"] == "no", "id_anuncio_b"]))
    agregar = rev.loc[rev["mismo"].isin(["si", "sí"]), ["id_anuncio_a", "id_anuncio_b"]]
    base = referencia[[(a, b) not in quitar for a, b in zip(referencia["id_anuncio_a"], referencia["id_anuncio_b"])]]
    nuevos = agregar.merge(base[["id_anuncio_a", "id_anuncio_b"]], how="left", indicator=True)
    nuevos = nuevos[nuevos["_merge"] == "left_only"].drop(columns="_merge").assign(fuente="revisión manual", clave=None)
    return pd.concat([base, nuevos], ignore_index=True)


def evaluar_con_revision(pares: pd.DataFrame, referencia: pd.DataFrame, revisados: pd.DataFrame,
                         corpus: pd.DataFrame) -> dict:
    """
    P/R/F1 con la referencia corregida. Un par revisado a mano cuenta como 'conocido' aunque
    sus anuncios no tengan EAN.
    """
    ref = referencia_corregida(referencia, revisados)
    revisado = set(zip(revisados["id_anuncio_a"], revisados["id_anuncio_b"]))
    conocidos = set(corpus.loc[(corpus["ean_valido"] == 1) | corpus["id_producto"].notna(), "id_anuncio"])
    prop = set(zip(pares["id_anuncio_a"], pares["id_anuncio_b"]))
    evaluables = {p for p in prop if (p[0] in conocidos and p[1] in conocidos) or p in revisado}
    refset = set(zip(ref["id_anuncio_a"], ref["id_anuncio_b"]))
    vp = len(evaluables & refset)
    precision = vp / len(evaluables) if evaluables else float("nan")
    recall = vp / len(refset) if refset else float("nan")
    f1 = 2 * precision * recall / (precision + recall) if precision + recall > 0 else 0.0
    return {"propuestos": len(prop), "evaluables": len(evaluables), "verdaderos_positivos": vp,
            "referencia": len(refset), "precision": precision, "recall": recall, "f1": f1}
