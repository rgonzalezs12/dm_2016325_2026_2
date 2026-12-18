"""
texto.py - Procesamiento de texto del comparador de precios (Taller 4).

Un solo módulo con todas las funciones de texto que usan la aplicación (app.py y paginas/),
el script de reconstrucción (construir_objetos.py) y el informe (taller_4.qmd), sin duplicar código:

  1. Limpieza y normalización ........ quitar_html, normalizar, tokenizar, analizador_palabras
  2. Extracción de atributos .......... construir_gazetteer, extraer_marca, extraer_presentacion,
                                         extraer_variante, codigos_modelo, extraer_atributos
  3. Corrección de la consulta ........ construir_vocabulario, corregir_consulta, expandir_sinonimos
  4. Vectorización y ranking .......... matriz_bm25, Buscador (TF-IDF coseno, BM25, híbrida)
  5. Emparejamiento entre comercios ... es_misma_presentacion, proponer_pares, evaluar_pares
  6. Temas ............................ coherencia_npmi, terminos_por_tema

Reglas: el texto original de la base nunca se modifica; las versiones procesadas se guardan
en tablas propias (ver construir_objetos.py). Las matrices son siempre dispersas (scipy.sparse).
Los identificadores (EAN, SKU, producto_id) NO entran a ninguna función de este módulo.
"""

import html
import math
import re
import unicodedata
from collections import Counter

import numpy as np
import pandas as pd
import scipy.sparse as sp
from nltk.stem.snowball import SpanishStemmer
from rapidfuzz import fuzz, process
from rapidfuzz.distance import DamerauLevenshtein

# =============================================================================
# 1. Limpieza y normalización
# =============================================================================
_RE_SCRIPT = re.compile(r"<(script|style)[^>]*>.*?</\1>", re.I | re.S)
_RE_TAG = re.compile(r"<[^>]+>")
_RE_EMOJI = re.compile("[\U0001F300-\U0001FAFF\U00002600-\U000027BF\U0001F000-\U0001F2FF\U0000FE0F]")
_RE_HTML = re.compile(r"<\s*/?\s*[a-zA-Z][^>]*>|&[a-zA-Z]+;|&#\d+;")


def tiene_html(texto):
    return bool(_RE_HTML.search(texto or ""))


def tiene_emoji(texto):
    return bool(_RE_EMOJI.search(texto or ""))


def quitar_html(texto):
    """Texto plano: quita <script>/<style>, etiquetas y entidades (&aacute;, &nbsp;...)."""
    t = _RE_SCRIPT.sub(" ", str(texto or ""))
    t = _RE_TAG.sub(" ", t)
    t = html.unescape(html.unescape(t))          # algunas descripciones vienen doblemente escapadas
    t = _RE_EMOJI.sub(" ", t)
    return re.sub(r"\s+", " ", t).strip()


def sin_tildes(texto):
    """NFKC (unifica anchos y ligaduras) + NFKD sin marcas diacríticas: 'Máquina' -> 'Maquina', 'ñ' -> 'n'."""
    t = unicodedata.normalize("NFKC", texto or "")
    t = unicodedata.normalize("NFKD", t)
    return "".join(ch for ch in t if not unicodedata.combining(ch))


# --- unidades -----------------------------------------------------------------
# Factor de conversión a la unidad base (mL, g o unidad). 1 oz = 29,5735 mL (onza líquida: en esta
# categoría las onzas aparecen en geles, espumas y lociones).
UNIDADES = {
    "ml": ("mL", 1), "mls": ("mL", 1), "cc": ("mL", 1), "l": ("mL", 1000), "lt": ("mL", 1000),
    "lts": ("mL", 1000), "litro": ("mL", 1000), "litros": ("mL", 1000), "oz": ("mL", 29.5735),
    "onzas": ("mL", 29.5735), "g": ("g", 1), "gr": ("g", 1), "grs": ("g", 1), "gramo": ("g", 1),
    "gramos": ("g", 1), "kg": ("g", 1000), "kilo": ("g", 1000), "kilos": ("g", 1000), "mg": ("g", 0.001),
}
_U = "|".join(sorted(UNIDADES, key=len, reverse=True))
_NUM = r"\d+(?:\.\d+)?"
# Palabras que cuentan unidades de un paquete ("4 cartuchos", "2 unidades"). Se excluyen a propósito
# "cuchillas", "hojas" y "máquinas": en esta categoría suelen describir el modelo ("3 hojas",
# "Prestobarba 3 Máquina de afeitar"), no el número de unidades del paquete.
_CONTEO = (r"unidades|unidad|unds?|uds?|unid|u|cartuchos?|repuestos?|rastrillos?|"
           r"tabletas?|capsulas?|bandas?|tiras?|piezas?|pzs?|hojillas?|laminas?|sobres?|pares?")


def _num(s):
    return float(s)


def _fmt(v):
    """Valor canónico para el token: entero si es entero, si no con un decimal."""
    v = round(v, 1)
    return str(int(v)) if float(v).is_integer() else f"{v:.1f}"


def preparar_numeros(t):
    """Unifica la escritura de los números antes de buscar presentaciones (texto en minúsculas sin tildes).
    '1.000 ml' -> '1000 ml' (separador de miles), '1,5 l' -> '1.5 l' (coma decimal), '200ml' -> '200 ml'."""
    t = re.sub(r"(?<![\d.,])(\d{1,3})[.](\d{3})(?![\d])", r"\1\2", t)        # 1.000 -> 1000
    t = re.sub(r"(\d),(\d)", r"\1.\2", t)                                     # 1,5 -> 1.5
    t = re.sub(rf"(\d)\s*({_U})\b", r"\1 \2", t)                              # 200ml -> 200 ml
    t = re.sub(rf"(\d)({_CONTEO})\b", r"\1 \2", t)                              # 2und -> 2 und
    return t


def unidades_canonicas(t):
    """Reemplaza cada medida por un token canónico que sobrevive a la tokenización:
    '1.5 l' -> '1500ml', '200 g' -> '200g', 'pack x 3' / 'x3' -> 'x3', '3 unidades' -> 'x3'."""
    def medida(m):
        unidad, f = UNIDADES[m.group(2)]
        if unidad == "mL" and m.group(2) in ("oz", "onzas"):
            return f" {_fmt(round(_num(m.group(1)) * f))}ml "
        return f" {_fmt(_num(m.group(1)) * f)}{'ml' if unidad == 'mL' else 'g'} "
    t = re.sub(rf"(?<![\d.])({_NUM})\s*({_U})\b", medida, t)
    t = re.sub(r"\b(?:pack|paquete|caja|set|kit|bolsa)\s*(?:x|de|por)\s*(\d{1,3})\b", r" x\1 ", t)
    t = re.sub(r"(?<![\w.])x\s*(\d{1,3})\b(?![.]\d)", r" x\1 ", t)
    t = re.sub(rf"\b(\d{{1,3}})\s*(?:{_CONTEO})\b", r" x\1 ", t)
    return t


def normalizar(texto, unidades=True):
    """HTML -> texto plano -> Unicode y tildes -> minúsculas -> números y unidades canónicas ->
    puntuación. Devuelve una cadena de tokens separados por espacio."""
    t = sin_tildes(quitar_html(texto)).lower()
    t = preparar_numeros(t)
    if unidades:
        t = unidades_canonicas(t)
    t = re.sub(r"[^a-z0-9. ]", " ", t)
    t = re.sub(r"(?<!\d)\.|\.(?!\d)", " ", t)       # el punto solo se conserva como decimal
    return re.sub(r"\s+", " ", t).strip()


# --- palabras vacías ------------------------------------------------------------
# Lista propia (español + el poco inglés de los anuncios del marketplace). Se revisó contra la
# categoría: se CONSERVAN "sin" (sin alcohol, sin aroma: cambia el producto) y las palabras de
# género o tipo de piel ("mujer", "hombre", "sensible"), que no están en la lista.
STOPWORDS = set("""
a al algo ante antes como con contra cual cuando de del desde donde durante e el ella ellas ellos en
entre era es esa ese eso esta este esto estos estas fue ha han hasta hay la las le les lo los mas me
mi mis muy ni no nos o os otra otro para pero por porque que quien se ser si sobre su sus tambien te
tiene tu tus u un una unas uno unos y ya cada todo toda todos todas sera son esta estan puede pueden
ademas asi tanto tan cual cuales hace hacer usted ustedes nuestro nuestra vez veces mismo misma
the and of for with to in on by is it this that your you from or as at an be are
""".split()) - {"sin"}
PROTEGIDAS = {"sin"}

_stemmer = SpanishStemmer()


def _raiz(tok):
    """Stemming Snowball solo para palabras alfabéticas de más de 3 letras: los números, las
    presentaciones ('200ml', 'x3') y los códigos de modelo ('s6810') se dejan intactos."""
    return _stemmer.stem(tok) if tok.isalpha() and len(tok) > 3 else tok


def tokenizar(texto, quitar_vacias=True, stem=True, ya_normalizado=False):
    t = texto if ya_normalizado else normalizar(texto)
    toks = [w for w in t.split() if len(w) > 1 or w.isdigit()]
    if quitar_vacias:
        toks = [w for w in toks if w not in STOPWORDS]
    if stem:
        toks = [_raiz(w) for w in toks]
    return toks


def analizador_palabras(texto):
    """Analizador de los vectorizadores de palabras: unigramas + bigramas de los tokens procesados.
    Los bigramas conservan 'sin alcohol', 'piel sensibl', 'x3 200g'."""
    toks = tokenizar(texto, ya_normalizado=True)
    return toks + [f"{a} {b}" for a, b in zip(toks, toks[1:])]


def analizador_temas(texto):
    """Unigramas para los temas: sin números ni presentaciones (no describen el tipo de producto)."""
    return [w for w in tokenizar(texto, ya_normalizado=True) if not any(ch.isdigit() for ch in w)]


def documento_busqueda(nombre, marca, descripcion, n_palabras=40):
    """Documento del buscador: nombre + marca + las primeras `n_palabras` de la descripción en texto plano.
    La descripción se trunca porque en el marketplace de Carulla es larga y genérica (garantías,
    facturación, envío) y diluiría el nombre, que es lo que identifica el producto."""
    desc = " ".join(quitar_html(descripcion).split()[:n_palabras])
    return normalizar(f"{nombre or ''} {marca or ''} {desc}")


def documento_titulo(nombre, marca):
    """Documento corto (nombre + marca) para los n-gramas de caracteres, el emparejamiento y los temas."""
    return normalizar(f"{nombre or ''} {marca or ''}")


# =============================================================================
# 2. Extracción de atributos con reglas
# =============================================================================
GENERICAS = {"", "generico", "generica", "genericos", "otros", "otro", "sin marca", "importado",
             "importada", "varios", "na", "n a", "none", "null", "marca", "marca propia", "oem",
             "no aplica", "otras marcas", "universal",
             # vendedores, distribuidores y marcas de la tienda que aparecen en el campo marca (revisado en el
             # corpus): no son la marca del producto, así que la marca se busca en el nombre
             "omkarsy", "unimarc", "carulla", "exito", "exito marca propia", "procter gamble colombia",
             "procter gamble", "procter", "buy things", "tv novedades", "general", "ipl",
             "personal choice marca exclusiv", "personal choice marca exclusiva"}
# Variantes de escritura que la distancia de edición NO une sola (distancia grande o separación) y que
# se revisaron a mano en el corpus. El resto se une por similitud (ver UMBRAL_MARCA).
ALIAS_MARCAS = {"phillips": "philips", "philips norelco": "philips", "norelco": "philips",
                "gillete": "gillette", "gilette": "gillette", "guillette": "gillette",
                "venus": "gillette", "prestobarba": "gillette", "mach3": "gillette", "mach 3": "gillette",
                "fusion": "gillette", "fusion5": "gillette", "fusion 5": "gillette", "proshield": "gillette",
                "sensor": "gillette", "guard": "gillette", "quattro": "schick", "xtreme": "schick",
                "xtreme3": "schick", "hydro": "schick", "intuition": "schick",
                "l oreal": "loreal", "loreal paris": "loreal", "l oreal paris": "loreal",
                "nivea men": "nivea", "schick quattro": "schick", "bic comfort": "bic",
                "dorco pace": "dorco", "veet men": "veet", "remington products": "remington",
                "geemy": "gemei", "progemei": "gemei", "pro gemei": "gemei", "babylisspro": "babyliss pro"}
UMBRAL_MARCA = 88   # similitud de cadenas (fuzz.ratio, 0-100 = 1 - Levenshtein normalizada) para unir variantes
# Palabras del dominio que no pueden ser marca aunque algún vendedor las ponga en el campo marca.
NO_MARCA = {"afeitadora", "maquina", "gel", "espuma", "crema", "cera", "depiladora", "rasuradora",
            "recortadora", "kit", "set", "original", "profesional", "electrica", "hombre", "mujer",
            "men", "women", "pro", "care", "body", "beauty", "shaver", "trimmer", "hair", "clipper",
            "razor", "solo", "electric", "turbo", "unisex"}


def norm_marca(m):
    t = re.sub(r"[^a-z0-9 ]", " ", sin_tildes(str(m or "")).lower())
    t = re.sub(r"\s+", " ", t).strip()
    return ALIAS_MARCAS.get(t, t)


def construir_gazetteer(marcas_originales, umbral=UMBRAL_MARCA):
    """Gazetteer de marcas construido con el campo marca de los anuncios del corpus.
    1. normaliza (minúsculas, sin tildes ni puntuación) y descarta valores genéricos;
    2. agrupa variantes cuya similitud de Levenshtein normalizada (fuzz.ratio) >= `umbral`,
       comparando también la forma sin espacios ('l oreal' / 'loreal');
    3. la forma canónica es la variante más frecuente.
    Devuelve dict {variante_normalizada: canónica}."""
    cnt = Counter(norm_marca(m) for m in marcas_originales)
    cnt = Counter({m: n for m, n in cnt.items() if m not in GENERICAS and m not in NO_MARCA and len(m) >= 2})
    canon = {}
    representantes = []                       # canónicas ya creadas, de la más a la menos frecuente
    for m, _ in cnt.most_common():
        mejor = None
        for r in representantes:
            if abs(len(r) - len(m)) > 3:
                continue
            if fuzz.ratio(m, r) >= umbral or m.replace(" ", "") == r.replace(" ", ""):
                mejor = r
                break
        if mejor is None:
            representantes.append(m)
            mejor = m
        canon[m] = mejor
    for v, c in ALIAS_MARCAS.items():         # los alias manuales también son entradas del gazetteer
        canon.setdefault(v, canon.get(c, c))
    return canon


def _patron_gazetteer(gaz):
    """Expresión regular con todas las variantes (las más largas primero) para buscarlas en el nombre."""
    variantes = sorted((v for v in gaz if len(v) >= 3 and v not in NO_MARCA), key=len, reverse=True)
    if not variantes:
        return None
    return re.compile(r"\b(" + "|".join(re.escape(v) for v in variantes) + r")\b")


def extraer_marca(nombre, marca_original, gaz, patron=None):
    """Marca canónica. Regla: (1) el campo marca del sitio, si no es genérico y está en el gazetteer;
    (2) si no, la primera variante del gazetteer que aparezca en el nombre; (3) si no, None."""
    m = norm_marca(marca_original)
    if m and m not in GENERICAS and m not in NO_MARCA and m in gaz:
        return gaz[m]
    patron = patron or _patron_gazetteer(gaz)
    if patron is not None:
        t = re.sub(r"[^a-z0-9 ]", " ", sin_tildes(str(nombre or "")).lower())
        hit = patron.search(re.sub(r"\s+", " ", t))
        if hit:
            return gaz[hit.group(1)]
    return None


def extraer_presentacion(nombre):
    """(contenido_total, unidad, unidades_paquete) a partir del nombre del anuncio.
    unidad en {'mL', 'g', 'unidad'}; contenido_total ya multiplicado por las unidades del paquete.
      'Pack x 3 de 200 g'      -> (600, 'g', 3)
      '2 unidades de 400 g'    -> (800, 'g', 2)
      'Espuma 3 x 100 ml'      -> (300, 'mL', 3)
      'Repuestos x 4'          -> (4, 'unidad', 4)
      'Caja x 30 tabletas'     -> (30, 'unidad', 30)
      'Afeitadora Philips 6900'-> (None, None, 1)   sin presentación explícita
    """
    t = preparar_numeros(sin_tildes(quitar_html(nombre)).lower())
    t = re.sub(r"[^a-z0-9. ]", " ", t)
    t = re.sub(r"\s+", " ", t)
    medida = rf"(?<![\d.])({_NUM})\s*({_U})\b"
    # (a) N x medida: '3 x 100 ml'
    m = re.search(rf"\b(\d{{1,3}})\s*x\s*{medida}", t)
    if m:
        n, val, u = int(m.group(1)), _num(m.group(2)), m.group(3)
        return _convertir(val, u, n)
    # (b) pack/caja x N (unidades) de medida: 'pack x 3 de 200 g'
    m = re.search(rf"\b(?:pack|paquete|caja|set|kit|bolsa)\s*(?:x|de|por)?\s*(\d{{1,3}})\s*(?:{_CONTEO})?\s*(?:de|x|por)?\s*{medida}", t)
    if m:
        return _convertir(_num(m.group(2)), m.group(3), int(m.group(1)))
    # (c) N unidades de medida: '2 unidades de 400 g'
    m = re.search(rf"\b(\d{{1,3}})\s*(?:{_CONTEO})\s*(?:de|x|por)\s*{medida}", t)
    if m:
        return _convertir(_num(m.group(2)), m.group(3), int(m.group(1)))
    # (d) medida simple + conteo aparte ('espuma 300 ml x 2', 'gel 200 ml pack x 2')
    n = _conteo(t)
    m = re.search(medida, t)
    if m:
        return _convertir(_num(m.group(1)), m.group(2), n or 1)
    # (e) solo conteo: 'repuestos x 4', 'caja x 30 tabletas'
    if n:
        return float(n), "unidad", n
    return None, None, 1


def _conteo(t):
    """Número de unidades del paquete, si el nombre lo dice ('x 4', 'pack x 2', '4 cartuchos')."""
    m = (re.search(r"\b(?:pack|paquete|caja|set|kit|bolsa)\s*(?:x|de|por)\s*(\d{1,3})\b", t)
         or re.search(rf"(?<![\w.])x\s*(\d{{1,3}})\b(?![.]\d)(?!\s*(?:cm|mm|m|{_U})\b)", t)
         or re.search(rf"\b(\d{{1,3}})\s*(?:{_CONTEO})\b", t))
    if m:
        n = int(m.group(1))
        return n if 1 <= n <= 200 else None
    return None


def _convertir(val, u, n):
    unidad, f = UNIDADES[u]
    total = val * f * n
    total = round(total) if unidad == "mL" and u in ("oz", "onzas") else round(total, 3)
    return float(total), unidad, int(n)


# Variantes: tipo -> {palabra normalizada: valor}. Se comparan por tipo en el emparejamiento.
VARIANTES = {
    "piel": {"sensible": "sensible", "sensitive": "sensible", "sensitiva": "sensible", "sensibles": "sensible",
             "seca": "seca", "grasa": "grasa", "normal": "normal", "normales": "normal",
             "delicada": "sensible", "delicadas": "sensible"},
    "aroma": {"aloe": "aloe", "mentol": "mentol", "menta": "menta", "lavanda": "lavanda", "coco": "coco",
              "karite": "karite", "avena": "avena", "manzanilla": "manzanilla", "eucalipto": "eucalipto",
              "citrus": "citrico", "citrico": "citrico", "limon": "citrico", "pepino": "pepino",
              "almendras": "almendras", "rosas": "rosas", "vainilla": "vainilla", "carbon": "carbon",
              "fresh": "fresh", "cool": "cool", "sport": "sport", "ocean": "ocean", "sandia": "sandia",
              "fresa": "fresa", "uva": "uva", "argan": "argan", "miel": "miel", "colageno": "colageno"},
    "genero": {"mujer": "mujer", "mujeres": "mujer", "women": "mujer", "woman": "mujer", "femenina": "mujer",
               "femenino": "mujer", "dama": "mujer", "hombre": "hombre", "hombres": "hombre", "men": "hombre",
               "man": "hombre", "masculino": "hombre", "caballero": "hombre"},
    "color": {"rosa": "rosado", "rosado": "rosado", "pink": "rosado", "azul": "azul", "blue": "azul",
              "negro": "negro", "negra": "negro", "black": "negro", "blanco": "blanco", "blanca": "blanco",
              "morado": "morado", "lila": "morado", "verde": "verde", "rojo": "rojo", "gris": "gris",
              "dorado": "dorado", "plateado": "plateado"},
    "etapa": {"bebe": "bebe", "nino": "nino", "ninos": "nino", "kids": "nino", "adulto": "adulto"},
}


# Familias y líneas de producto (revisadas en el corpus: Gillette, Schick, Veet, Nivea, Philips...).
# familia: la gama ("Venus", "Mach3"); línea: la sub-variante dentro de la gama ("Breeze", "Spa", "Carbono").
FAMILIAS = {"venus": "venus", "prestobarba": "prestobarba", "prestobarba3": "prestobarba", "mach": "mach3",
            "mach3": "mach3", "fusion": "fusion", "fusion5": "fusion",
            "quattro": "quattro", "xtreme": "xtreme", "xtreme3": "xtreme", "hydro": "hydro",
            "intuition": "intuition", "first": "first", "sensor": "sensor", "guard": "guard",
            "oneblade": "oneblade", "styler": "styler", "simply": "simply", "comfort3": "comfort3",
            "norelco": "norelco", "foamy": "foamy"}
LINEAS = {"proshield": "proshield", "breeze": "breeze", "spa": "spa", "intima": "intima", "tropical": "tropical", "suave": "suave",
          "titanium": "titanium", "deep": "deep", "silver": "silver", "pure": "pure", "body": "body",
          "aquagrip": "aquagrip", "turbo": "turbo", "protect": "protect", "sense": "sense", "beauty": "beauty",
          "raspberry": "raspberry", "hawaiian": "hawaiian", "swirl": "swirl", "embrace": "embrace",
          "carbono": "carbon", "carbon": "carbon", "fresh": "fresh", "cool": "cool", "sport": "sport",
          "power": "power", "deluxe": "deluxe", "platinum": "platinum", "clear": "clear", "chrome": "chrome"}
_RE_REPUESTO = re.compile(r"^(?:\w+\s+){0,2}(?:repuestos?|cartuchos?|recambios?)\b")


def extraer_variante(nombre):
    """Variante como cadena 'tipo:valor|tipo:valor' (vacía si no hay). Tipos:
    piel, aroma, genero, color, etapa, hojas (número de hojas), familia (gama), linea (sub-variante)
    y tipo:repuesto cuando el anuncio es un repuesto/cartucho y no la máquina."""
    t = normalizar(nombre, unidades=False)
    t = re.sub(r"\b(mach|fusion|xtreme|prestobarba|comfort)\s+([35])\b", r"\1\2", t)   # 'mach 3' -> 'mach3'
    toks = set(t.split())
    encontradas = set()
    for tipo, dic in VARIANTES.items():
        for w, v in dic.items():
            if w in toks:
                encontradas.add(f"{tipo}:{v}")
    encontradas |= {f"familia:{FAMILIAS[w]}" for w in toks if w in FAMILIAS}
    encontradas |= {f"linea:{LINEAS[w]}" for w in toks if w in LINEAS}
    if _RE_REPUESTO.search(t):
        encontradas.add("tipo:repuesto")
    m = re.search(r"\b(\d)\s*(?:hojas|hoja|cuchillas|filos)\b", t)
    hojas = {"doble": 2, "triple": 3}
    if m:
        encontradas.add(f"hojas:{m.group(1)}")
    else:
        m = re.search(r"\b(doble|triple)\s+(?:hoja|hojas|filo|cuchilla)\b", t)
        if m:
            encontradas.add(f"hojas:{hojas[m.group(1)]}")
    return "|".join(sorted(encontradas))


def codigos_modelo(nombre):
    """Códigos de modelo del nombre: tokens alfanuméricos con letras y dígitos ('s6810', 'km1977', 'mach3')
    o números de 3 a 6 cifras ('6900'). Se excluyen presentaciones ('200ml', 'x3') y voltajes/tiempos."""
    t = normalizar(nombre)
    cods = set()
    for w in t.split():
        if re.fullmatch(r"\d+(?:\.\d+)?(?:ml|g)", w) or re.fullmatch(r"x\d+", w):
            continue
        if re.fullmatch(r"\d+(?:v|w|h|mah|min|mins|rpm|cm|mm|hz|k)", w):
            continue
        if re.fullmatch(r"(?=.*\d)(?=.*[a-z])[a-z0-9]{3,}", w) or re.fullmatch(r"\d{3,6}", w):
            cods.add(w)
    return cods


def extraer_atributos(nombre, marca_original, gaz, patron=None):
    """Todos los atributos de un anuncio (diccionario)."""
    contenido, unidad, unidades = extraer_presentacion(nombre)
    return {"marca": extraer_marca(nombre, marca_original, gaz, patron),
            "contenido": contenido, "unidad": unidad, "unidades": unidades,
            "variante": extraer_variante(nombre),
            "codigos": " ".join(sorted(codigos_modelo(nombre)))}


# =============================================================================
# 3. Corrección de la consulta
# =============================================================================
SINONIMOS = {
    "rasuradora": ["afeitadora"], "rasuradoras": ["afeitadoras"], "rasurar": ["afeitar"],
    "rasurado": ["afeitado"], "maquinilla": ["maquina", "afeitar"], "maquinillas": ["maquinas", "afeitar"],
    "cuchillas": ["repuestos", "cartuchos"], "hojillas": ["repuestos", "cuchillas"],
    "repuestos": ["cartuchos"], "cartuchos": ["repuestos"], "recambios": ["repuestos", "cartuchos"],
    "aftershave": ["after", "shave", "locion"], "trimmer": ["recortadora"], "recortadora": ["trimmer"],
    "barbera": ["recortadora", "barba"], "patillera": ["recortadora"], "rastrillo": ["desechable", "maquina"],
    "rastrillos": ["desechables", "maquinas"], "desechable": ["rastrillo"], "foam": ["espuma"],
    "espuma": ["foam"], "depilatoria": ["depilacion"], "depiladora": ["depilacion"],
    "bloqueador": ["protector", "solar"], "champu": ["shampoo"], "shampoo": ["champu"],
    "tab": ["tabletas"], "tabs": ["tabletas"], "und": ["unidades"], "uds": ["unidades"],
    "locion": ["after", "shave"], "balsamo": ["after", "shave"], "electrica": ["recargable"],
}


def construir_vocabulario(textos_normalizados, min_frec=2):
    """Frecuencia de cada palabra (sin stemming) en el corpus; base de la corrección ortográfica.
    Se construye con nombres y descripciones COMPLETAS: una palabra que aparece al menos `min_frec`
    veces se considera válida y no se corrige (por ejemplo, 'solar' o 'etapa', aunque no estén en nombres)."""
    cnt = Counter(w for t in textos_normalizados for w in t.split() if w.isalpha() and len(w) > 1)
    return Counter({w: n for w, n in cnt.items() if n >= min_frec})


MIN_FREC_CANDIDATO = 3   # solo se corrige hacia palabras que aparecen al menos 3 veces en el corpus


def _distancia_maxima(tok):
    return 1 if len(tok) <= 5 else 2


_INICIAL = {"g": "gj", "j": "gj", "c": "cksqz", "k": "cksqz", "s": "cksqz", "q": "cksqz", "z": "cksqz",
            "b": "bv", "v": "bv", "y": "yil", "i": "yi", "l": "ly", "h": "h"}


def _misma_inicial(a, b):
    """Los errores de digitación rara vez cambian la primera letra, salvo por sonido (g/j, c/k/s/z, b/v, y/ll).
    Evita, por ejemplo, 'panales' -> 'canales'. Una 'h' inicial puede faltar ('afeitar' / 'hafeitar')."""
    if a[0] == b[0] or b[0] in _INICIAL.get(a[0], a[0]):
        return True
    return a[0] == "h" and a[1:2] == b[0] or b[0] == "h" and b[1:2] == a[0]


def corregir_consulta(consulta, vocab, marcas=(), protegidas=()):
    """Corrige cada palabra de la consulta con la distancia de Damerau-Levenshtein frente al vocabulario.
    NO se corrige una palabra si: tiene dígitos (números y presentaciones), está en el vocabulario,
    es una marca del gazetteer, es palabra vacía o sinónimo conocido, o tiene menos de 4 letras.
    Entre los candidatos a distancia <= 1 (palabras de 4-5 letras) o <= 2 (6 o más) gana el de menor
    distancia y, a igualdad, el más frecuente en el corpus.
    Devuelve (consulta_corregida, [(original, corregida), ...])."""
    q = normalizar(consulta, unidades=False)
    marcas_tok = {w for m in marcas for w in str(m).split()}
    keep = set(protegidas) | STOPWORDS | set(SINONIMOS) | marcas_tok
    palabras_vocab = [w for w, n in vocab.items() if n >= MIN_FREC_CANDIDATO]
    salida, cambios = [], []
    for tok in q.split():
        if (any(ch.isdigit() for ch in tok) or tok in vocab or tok in keep or len(tok) < 4
                or not tok.isalpha()):
            salida.append(tok)
            continue
        dmax = _distancia_maxima(tok)
        cands = process.extract(tok, palabras_vocab, scorer=DamerauLevenshtein.distance,
                                score_cutoff=dmax, limit=None)
        if not cands:
            salida.append(tok)
            continue
        cands = [c for c in cands if _misma_inicial(tok, c[0])]
        if not cands:
            salida.append(tok)
            continue
        # menor distancia; a igualdad, mayor similitud Indel (prefiere inserciones: 'solr' -> 'solar'),
        # y luego la palabra más frecuente
        mejor = min(cands, key=lambda c: (c[1], -fuzz.ratio(tok, c[0]), -vocab[c[0]], c[0]))[0]
        salida.append(mejor)
        cambios.append((tok, mejor))
    return " ".join(salida), cambios


def expandir_sinonimos(consulta_normalizada):
    """Agrega (no reemplaza) los sinónimos y la forma desarrollada de abreviaturas."""
    toks = consulta_normalizada.split()
    extra = [s for w in toks for s in SINONIMOS.get(w, []) if s not in toks]
    return " ".join(toks + extra)


# =============================================================================
# 4. Vectorización y ranking
# =============================================================================
def matriz_bm25(C, k1=1.5, b=0.75):
    """Pesos BM25 por documento y término a partir de la matriz dispersa de conteos C (docs x términos).
    w(d,t) = idf(t) * tf * (k1 + 1) / (tf + k1 * (1 - b + b * |d| / avgdl)),
    idf(t) = ln(1 + (N - df + 0.5) / (df + 0.5)). El puntaje de una consulta es la suma de w(d,t)
    sobre sus términos: se precalcula una vez y cada búsqueda es una suma de columnas dispersas."""
    C = sp.csr_matrix(C, dtype=np.float64)
    N = C.shape[0]
    df = np.bincount(C.indices, minlength=C.shape[1])
    idf = np.log1p((N - df + 0.5) / (df + 0.5))
    dl = np.asarray(C.sum(axis=1)).ravel()
    avgdl = dl.mean() if N else 1.0
    W = C.copy()
    filas = np.repeat(np.arange(N), np.diff(C.indptr))
    tf = W.data
    W.data = idf[W.indices] * tf * (k1 + 1) / (tf + k1 * (1 - b + b * dl[filas] / avgdl))
    return W.tocsc(), idf


def construir_representaciones(textos_busqueda, textos_titulo, min_df=2, max_df=0.5, char_ngram=(3, 5)):
    """Representaciones del buscador (todas dispersas):
      - TF-IDF de palabras (unigramas + bigramas procesados, tf sublineal, norma L2) sobre el documento de búsqueda;
      - pesos BM25 con el MISMO vocabulario (conteos -> matriz_bm25);
      - TF-IDF de n-gramas de caracteres (char_wb) sobre el nombre + marca.
    Devuelve dict con vec_palabras, X_palabras, vocab_bm25, W_bm25, vec_char, X_char."""
    from sklearn.feature_extraction.text import CountVectorizer, TfidfVectorizer
    vec_p = TfidfVectorizer(analyzer=analizador_palabras, min_df=min_df, max_df=max_df, sublinear_tf=True, norm="l2")
    X_p = vec_p.fit_transform(textos_busqueda).tocsr()
    vec_c = CountVectorizer(analyzer=analizador_palabras, vocabulary=vec_p.vocabulary_)
    W_bm25, _ = matriz_bm25(vec_c.transform(textos_busqueda))
    vec_ch = TfidfVectorizer(analyzer="char_wb", ngram_range=char_ngram, min_df=min_df, sublinear_tf=True, norm="l2")
    X_ch = vec_ch.fit_transform(textos_titulo).tocsr()
    return {"vec_palabras": vec_p, "X_palabras": X_p, "vocab_bm25": vec_p.vocabulary_, "W_bm25": W_bm25,
            "vec_char": vec_ch, "X_char": X_ch}


ESTRATEGIAS = {
    "bm25": "BM25 (palabras)",
    "tfidf": "TF-IDF de palabras + coseno",
    "hibrida": "Híbrida: TF-IDF de n-gramas de caracteres + atributos",
}
# Umbral mínimo de puntaje para considerar que hay algún anuncio relevante (calibrado en el informe con
# la consulta fuera de la categoría y las consultas de evaluación).
UMBRAL_RELEVANCIA = {"bm25": 4.0, "tfidf": 0.12, "hibrida": 0.30}
COBERTURA_MINIMA = 0.5
PESO_ATRIBUTOS = 0.3


class Buscador:
    """Ranking sobre representaciones PRECALCULADAS (construir_objetos.py). No reconstruye nada al buscar.

    objs: dict con
      ids (np.array de anuncio_id), vec_palabras (TfidfVectorizer), X_palabras (csr, L2),
      vocab_bm25 (dict término -> columna), W_bm25 (csc), vec_char (TfidfVectorizer char_wb), X_char (csr),
      atributos (DataFrame indexado como ids: marca, contenido, unidad), vocab_correccion (Counter),
      gazetteer (dict)
    """

    def __init__(self, objs):
        self.o = objs
        self.ids = np.asarray(objs["ids"])
        self.pos = {int(a): i for i, a in enumerate(self.ids)}
        self.patron = _patron_gazetteer(objs["gazetteer"])
        self.marcas = set(objs["gazetteer"])

    # --- consulta -------------------------------------------------------------
    def preparar(self, consulta, corregir=True):
        """Consulta normalizada, corregida y expandida. Devuelve dict con los pasos (para mostrarlos)."""
        original = (consulta or "").strip()
        if corregir:
            corregida, cambios = corregir_consulta(original, self.o["vocab_correccion"], self.marcas)
        else:
            corregida, cambios = normalizar(original, unidades=False), []
        expandida = expandir_sinonimos(corregida)
        return {"original": original, "corregida": corregida, "cambios": cambios,
                "expandida": expandida, "normalizada": normalizar(expandida)}

    def atributos_consulta(self, consulta_normalizada):
        contenido, unidad, _ = extraer_presentacion(consulta_normalizada)
        marca = extraer_marca(consulta_normalizada, None, self.o["gazetteer"], self.patron)
        return marca, contenido, unidad

    # --- puntajes ---------------------------------------------------------------
    def puntajes(self, consulta, estrategia="bm25", corregir=True):
        """Vector de puntajes (uno por anuncio, en el orden de self.ids) y la consulta preparada."""
        p = self.preparar(consulta, corregir)
        texto = p["normalizada"]
        n = len(self.ids)
        if not texto:
            return np.zeros(n), p
        if estrategia == "tfidf":
            q = self.o["vec_palabras"].transform([texto])
            s = np.asarray((self.o["X_palabras"] @ q.T).todense()).ravel()
        elif estrategia == "bm25":
            terms = analizador_palabras(texto)
            cols = sorted({self.o["vocab_bm25"][t] for t in terms if t in self.o["vocab_bm25"]})
            s = (np.asarray(self.o["W_bm25"][:, cols].sum(axis=1)).ravel() if cols else np.zeros(n))
        elif estrategia == "hibrida":
            q = self.o["vec_char"].transform([normalizar(p["corregida"])])
            s = np.asarray((self.o["X_char"] @ q.T).todense()).ravel()
            marca, contenido, unidad = self.atributos_consulta(p["corregida"])
            comps = []
            at = self.o["atributos"]
            if marca:
                comps.append((at["marca"].values == marca).astype(float))
            if contenido and unidad:
                ok = (at["unidad"].values == unidad) & np.isclose(at["contenido"].fillna(-1).values, contenido, rtol=0.02)
                comps.append(ok.astype(float))
            if comps:
                s = (1 - PESO_ATRIBUTOS) * s + PESO_ATRIBUTOS * np.mean(comps, axis=0)
        else:
            raise ValueError(f"Estrategia desconocida: {estrategia}")
        return s, p

    def buscar(self, consulta, estrategia="bm25", k=10, permitidos=None, corregir=True):
        """Top-k anuncios: DataFrame (posicion, anuncio_id, puntaje) + consulta preparada.
        `permitidos`: conjunto de anuncio_id que pasan los filtros del panel lateral (None = todos)."""
        s, p = self.puntajes(consulta, estrategia, corregir)
        if permitidos is not None:
            mask = np.isin(self.ids, np.fromiter(permitidos, dtype=np.int64))
            s = np.where(mask, s, 0.0)
        cand = np.flatnonzero(s > 0)
        if cand.size == 0:
            return pd.DataFrame(columns=["posicion", "anuncio_id", "puntaje"]), p
        top = cand[np.argsort(-s[cand], kind="stable")][:k]
        df = pd.DataFrame({"posicion": np.arange(1, len(top) + 1), "anuncio_id": self.ids[top].astype(int),
                           "puntaje": s[top]})
        return df, p

    def cobertura(self, anuncio_id, consulta_preparada):
        """Proporción de las palabras de la consulta (raíces, sin vacías ni sinónimos agregados) que están
        en el documento del anuncio."""
        q = {t for t in tokenizar(normalizar(consulta_preparada["corregida"]), ya_normalizado=True)}
        if not q:
            return 0.0
        voc = self.o["vec_palabras"].vocabulary_
        fila = self.o["X_palabras"][self.pos[int(anuncio_id)]]
        doc = set(fila.indices)
        return sum(voc.get(t, -1) in doc for t in q) / len(q)

    def hay_relevantes(self, resultados, estrategia, consulta_preparada=None):
        """Regla de 'ningún anuncio relevante': BM25 y TF-IDF exigen que el primer resultado contenga al menos
        la mitad de las palabras de la consulta (su escala depende de la consulta); la híbrida, un coseno
        mínimo de n-gramas de caracteres (UMBRAL_RELEVANCIA)."""
        if resultados.empty:
            return False
        if estrategia == "hibrida" or consulta_preparada is None:
            return resultados["puntaje"].max() >= UMBRAL_RELEVANCIA[estrategia]
        return self.cobertura(resultados["anuncio_id"].iloc[0], consulta_preparada) >= COBERTURA_MINIMA


# =============================================================================
# 5. Emparejamiento entre comercios
# =============================================================================
TOL_CONTENIDO = 0.02    # 2 %: absorbe redondeos de conversión (onzas, litros)
VARIANTES_ESTRICTAS = ("linea",)  # tipos que deben estar en ambos o en ninguno (comparación de opciones en el informe)


def _variantes(v):
    d = {}
    for par in filter(None, str(v or "").split("|")):
        tipo, val = par.split(":", 1)
        d.setdefault(tipo, set()).add(val)
    return d


def es_misma_presentacion(a, b):
    """Reglas de 'misma presentación' entre dos anuncios (dicts con marca, contenido, unidad, unidades,
    variante, codigos). Devuelve (bool, motivo)."""
    if not a.get("marca") or not b.get("marca"):
        return False, "marca desconocida"
    if a["marca"] != b["marca"]:
        return False, "marca distinta"
    ca, cb = a.get("contenido"), b.get("contenido")
    ca = None if ca is None or (isinstance(ca, float) and math.isnan(ca)) else ca
    cb = None if cb is None or (isinstance(cb, float) and math.isnan(cb)) else cb
    if (ca is None) != (cb is None):
        return False, "presentación solo en uno"
    if ca is not None:
        if a.get("unidad") != b.get("unidad"):
            return False, "unidad distinta"
        if abs(ca - cb) > TOL_CONTENIDO * max(ca, cb):
            return False, "contenido distinto"
    if int(a.get("unidades") or 1) != int(b.get("unidades") or 1):
        return False, "unidades distintas"
    va, vb = _variantes(a.get("variante")), _variantes(b.get("variante"))
    if ("tipo" in va) != ("tipo" in vb):
        return False, "repuesto frente a máquina"
    for tipo in set(va) & set(vb):
        if tipo in ("familia", "linea"):
            if not (va[tipo] & vb[tipo]):           # gamas o líneas sin nada en común
                return False, f"{tipo} distinta"
        elif va[tipo] != vb[tipo]:
            return False, f"variante distinta ({tipo})"
    for tipo in VARIANTES_ESTRICTAS:              # presente en uno y ausente en el otro
        if (tipo in va) != (tipo in vb):
            return False, f"variante solo en uno ({tipo})"
    ka, kb = set(str(a.get("codigos") or "").split()), set(str(b.get("codigos") or "").split())
    if ka and kb and not (ka & kb):
        return False, "modelo distinto"
    return True, "ok"


def proponer_pares(atributos, X, umbral_min=0.3, k=15, bloque=400):
    """Para cada anuncio y cada OTRO comercio, propone el anuncio más parecido (coseno sobre X, una fila por
    anuncio en el orden de `atributos`) que cumpla es_misma_presentacion. Se revisan los k más parecidos.
    atributos: DataFrame con anuncio_id, comercio, marca, contenido, unidad, unidades, variante, codigos.
    Devuelve DataFrame de pares únicos (anuncio_a < anuncio_b) con el puntaje y si el emparejamiento es mutuo."""
    at = atributos.reset_index(drop=True)
    recs = at.to_dict("records")
    comercios = at["comercio"].values
    X = sp.csr_matrix(X)
    propuestas = {}
    for ini in range(0, X.shape[0], bloque):
        S = (X[ini:ini + bloque] @ X.T).toarray()
        for r in range(S.shape[0]):
            i = ini + r
            fila = S[r]
            for c in np.unique(comercios):
                if c == comercios[i]:
                    continue
                idx = np.flatnonzero((comercios == c) & (fila >= umbral_min))
                if idx.size == 0:
                    continue
                idx = idx[np.argsort(-fila[idx], kind="stable")][:k]
                for j in idx:
                    ok, _ = es_misma_presentacion(recs[i], recs[j])
                    if ok:
                        propuestas[(i, c)] = (j, float(fila[j]))
                        break
    pares = {}
    for (i, c), (j, s) in propuestas.items():
        a, b = sorted((int(recs[i]["anuncio_id"]), int(recs[j]["anuncio_id"])))
        mutuo = propuestas.get((j, comercios[i]), (None,))[0] == i
        prev = pares.get((a, b))
        if prev is None or s > prev["puntaje"]:
            pares[(a, b)] = {"anuncio_a": a, "anuncio_b": b, "puntaje": s, "mutuo": bool(mutuo or (prev or {}).get("mutuo"))}
        elif mutuo:
            prev["mutuo"] = True
    df = pd.DataFrame(list(pares.values()), columns=["anuncio_a", "anuncio_b", "puntaje", "mutuo"])
    com = dict(zip(at["anuncio_id"].astype(int), at["comercio"]))
    df["comercio_a"] = df["anuncio_a"].map(com)
    df["comercio_b"] = df["anuncio_b"].map(com)
    return df.sort_values("puntaje", ascending=False).reset_index(drop=True)


def evaluar_pares(propuestos, referencia, umbral, solo_mutuos=False):
    """Precisión, exhaustividad y F1 de los pares propuestos con puntaje >= umbral frente a la referencia.
    Se evalúa en el universo de anuncios que están en la referencia: un par propuesto cuenta si al menos
    uno de sus anuncios está en la referencia (los demás no tienen etiqueta)."""
    ref = {tuple(sorted(map(int, p))) for p in referencia}
    universo = {a for p in ref for a in p}
    sel = propuestos[propuestos["puntaje"] >= umbral]
    if solo_mutuos:
        sel = sel[sel["mutuo"]]
    prop = {(int(a), int(b)) for a, b in zip(sel["anuncio_a"], sel["anuncio_b"])
            if a in universo or b in universo}
    tp = len(prop & ref)
    fp = len(prop - ref)
    fn = len(ref - prop)
    p = tp / (tp + fp) if tp + fp else float("nan")
    r = tp / (tp + fn) if tp + fn else float("nan")
    f1 = 2 * p * r / (p + r) if p and r and not (math.isnan(p) or math.isnan(r)) else 0.0
    return {"umbral": umbral, "tp": tp, "fp": fp, "fn": fn, "precision": p, "recall": r, "f1": f1}


def grupos_conectados(pares):
    """Componentes conexas (union-find) de una lista de pares (a, b) -> dict anuncio_id: grupo."""
    padre = {}

    def raiz(x):
        padre.setdefault(x, x)
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x
    for a, b in pares:
        ra, rb = raiz(int(a)), raiz(int(b))
        if ra != rb:
            padre[max(ra, rb)] = min(ra, rb)
    return {x: raiz(x) for x in list(padre)}


# =============================================================================
# 6. Temas
# =============================================================================
def coherencia_npmi(top_terminos, X_binaria, vocab_idx):
    """Coherencia NPMI promedio de los pares de términos de cada tema, con co-ocurrencia por documento.
    top_terminos: lista (por tema) de listas de términos; X_binaria: csr docs x términos (0/1)."""
    N = X_binaria.shape[0]
    Xc = sp.csc_matrix(X_binaria)
    res = []
    for terms in top_terminos:
        cols = [vocab_idx[t] for t in terms if t in vocab_idx]
        vals = []
        for i in range(len(cols)):
            for j in range(i + 1, len(cols)):
                a, b = Xc[:, cols[i]], Xc[:, cols[j]]
                pa, pb = a.sum() / N, b.sum() / N
                pab = a.multiply(b).sum() / N
                if pab == 0:
                    vals.append(-1.0)
                else:
                    vals.append(math.log(pab / (pa * pb)) / -math.log(pab))
        res.append(float(np.mean(vals)) if vals else float("nan"))
    return res


def terminos_por_tema(H, terminos, n=10):
    """Los n términos de mayor peso de cada fila de H (temas x términos)."""
    return [[terminos[j] for j in np.argsort(-fila)[:n]] for fila in H]


# =============================================================================
# 7. Evaluación de la extracción contra la referencia revisada a mano
# =============================================================================
def _vacio(v):
    return v is None or (isinstance(v, float) and math.isnan(v)) or str(v).strip() in ("", "nan", "None")


def _valor_variante(variante, tipo):
    d = _variantes(variante)
    return d.get(tipo, set())


def comparar_atributos(ref, pred):
    """ref: filas de referencia/atributos_referencia.csv; pred: atributos_texto (mismo anuncio_id).
    Devuelve un DataFrame con una columna booleana de acierto por atributo y anuncio:
      marca (forma normalizada; ambos vacíos = acierto), contenido (±2 %, con la misma unidad; ambos vacíos =
      acierto), unidad, unidades, y la variante desagregada en familia, piel, genero y es_repuesto.
      variante = acierto simultáneo de familia, piel, genero y es_repuesto."""
    m = ref.merge(pred, on="anuncio_id", suffixes=("_ref", "_pred"))
    out = pd.DataFrame({"anuncio_id": m["anuncio_id"]})
    out["marca"] = [(_vacio(r) and _vacio(p)) or (not _vacio(r) and not _vacio(p) and norm_marca(r) == norm_marca(p))
                    for r, p in zip(m["marca_ref"], m["marca_pred"])]
    out["unidad"] = [(_vacio(r) and _vacio(p)) or (str(r) == str(p)) for r, p in zip(m["unidad_ref"], m["unidad_pred"])]
    out["contenido"] = [(_vacio(r) and _vacio(p)) or (not _vacio(r) and not _vacio(p) and ur == up
                                                       and abs(float(r) - float(p)) <= TOL_CONTENIDO * max(float(r), float(p)))
                        for r, p, ur, up in zip(m["contenido_ref"], m["contenido_pred"], m["unidad_ref"], m["unidad_pred"])]
    out["unidades"] = [int(r if not _vacio(r) else 1) == int(p if not _vacio(p) else 1)
                       for r, p in zip(m["unidades_ref"], m["unidades_pred"])]
    fam = {k: v for k, v in FAMILIAS.items()}
    out["familia"] = [({fam.get(str(r).replace(" ", ""), str(r))} if not _vacio(r) else set()) == _valor_variante(v, "familia")
                      for r, v in zip(m["familia"], m["variante"])]
    out["piel"] = [({str(r)} if not _vacio(r) else set()) == _valor_variante(v, "piel") for r, v in zip(m["piel"], m["variante"])]
    out["genero"] = [({str(r)} if not _vacio(r) else set()) == _valor_variante(v, "genero") for r, v in zip(m["genero"], m["variante"])]
    out["es_repuesto"] = [int(r if not _vacio(r) else 0) == int("tipo:repuesto" in str(v or ""))
                          for r, v in zip(m["es_repuesto"], m["variante"])]
    out["variante"] = out[["familia", "piel", "genero", "es_repuesto"]].all(axis=1)
    out["grupo_muestra"] = m["grupo_muestra"].values
    return out
