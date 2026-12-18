"""
Módulo de texto del Taller 4 (clases 22 y 23).

Funciones de normalización, extracción de atributos con reglas, corrección de la
consulta, vectorización, ranking (BM25 y TF-IDF de n-gramas de caracteres),
emparejamiento de productos entre comercios y agrupación por temas.

La aplicación (app.py y paginas/), el script reconstruir_objetos.py y el documento
taller_4.qmd importan estas funciones; ninguno repite su lógica.
"""

from __future__ import annotations

import html
import re
import unicodedata
from collections import Counter
from dataclasses import dataclass, field
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

import numpy as np
import pandas as pd
from scipy import sparse

# =====================================================================
# 1. NORMALIZACIÓN Y TOKENIZACIÓN
# =====================================================================
_ETIQUETA_HTML = re.compile(r"<[^>]+>")
_ESPACIOS = re.compile(r"\s+")
_EMOJI = re.compile("[\U0001F300-\U0001FAFF\U00002600-\U000027BF\U0001F000-\U0001F2FF]")


def limpiar_html(texto: Optional[str]) -> str:
    """Quita etiquetas HTML y entidades (&ntilde; -> ñ) y compacta los espacios."""
    if not texto:
        return ""
    t = html.unescape(str(texto))
    t = _ETIQUETA_HTML.sub(" ", t)
    t = html.unescape(t)
    return _ESPACIOS.sub(" ", t).strip()


def tiene_html(texto: Optional[str]) -> bool:
    return bool(texto) and bool(_ETIQUETA_HTML.search(str(texto)) or re.search(r"&[a-z]+;", str(texto)))


def tiene_emoji(texto: Optional[str]) -> bool:
    return bool(texto) and bool(_EMOJI.search(str(texto)))


def quitar_tildes(texto: str) -> str:
    """Normalización Unicode NFKD y eliminación de marcas diacríticas (á -> a, ñ -> n, ° se elimina)."""
    t = unicodedata.normalize("NFKD", texto)
    return "".join(c for c in t if not unicodedata.combining(c))


# Unidades de contenido: forma escrita -> (factor, unidad normalizada)
UNIDADES = {
    "ml": (1.0, "ml"), "mls": (1.0, "ml"), "mililitro": (1.0, "ml"), "mililitros": (1.0, "ml"), "cc": (1.0, "ml"),
    "l": (1000.0, "ml"), "lt": (1000.0, "ml"), "lts": (1000.0, "ml"), "litro": (1000.0, "ml"), "litros": (1000.0, "ml"),
    "oz": (29.5735, "ml"),
    "g": (1.0, "g"), "gr": (1.0, "g"), "grs": (1.0, "g"), "gramo": (1.0, "g"), "gramos": (1.0, "g"),
    "gm": (1.0, "g"), "kg": (1000.0, "g"),
    "und": (1.0, "und"), "unds": (1.0, "und"), "un": (1.0, "und"), "unid": (1.0, "und"),
    "unidad": (1.0, "und"), "unidades": (1.0, "und"),
}
_PATRON_UNIDAD = "|".join(sorted(UNIDADES, key=len, reverse=True))

# Factor de protección solar escrito de muchas formas: "SPF 50+", "fps50", "F50", "50 FPS", "50Spf"
_FPS_ANTES = re.compile(r"\b(?:spf|fps|f)\s*\.?\s*(\d{1,3})\s*\+?")
_FPS_DESPUES = re.compile(r"\b(\d{1,3})\s*\+?\s*(?:spf|fps)\b")
_FPS_SOLO = re.compile(r"(?<![\d.])(\d{2,3})\s*\+(?!\d)")      # "Protector 50+" -> fps50

# Sinónimos y abreviaturas del dominio (se aplican a documentos y consultas por igual)
SINONIMOS = {
    "bloqueador": "protector", "bloqueadores": "protector", "fotoprotector": "protector",
    "fotoprotectores": "protector", "photoprotector": "protector", "sunscreen": "protector",
    "proteccion": "protector", "protectora": "protector",
    "spf": "fps",
    "kids": "infantil", "kid": "infantil", "ninos": "infantil", "nino": "infantil", "pediatrics": "infantil",
    "pediatrico": "infantil", "dermopediatrico": "infantil", "bebe": "infantil", "bebes": "infantil", "baby": "infantil",
    "stick": "barra",
    "bruma": "spray", "mist": "spray",
    "fluid": "fluido", "fluide": "fluido",
    "tinted": "color", "teinte": "color", "tinte": "color", "tono": "color",
    "medium": "medio", "media": "medio",
    "dark": "oscuro", "light": "ligero", "invisible": "transparente",
    "lotion": "locion", "cream": "crema", "creme": "crema",
    "body": "corporal", "corporal": "corporal",
}

# Palabras vacías: lista general del español SIN las que cambian el producto
STOPWORDS_BASE = {
    "a", "al", "ante", "bajo", "cada", "como", "con", "contra", "de", "del", "desde", "e", "el", "en", "entre",
    "es", "esta", "este", "esto", "hasta", "la", "las", "lo", "los", "mas", "muy", "ni", "no", "o", "para",
    "pero", "por", "que", "se", "sin", "sobre", "su", "sus", "tu", "u", "un", "una", "uno", "unos", "unas", "y",
    "ya", "x", "the", "and", "of", "by", "le",
}
# Se conservan porque definen el producto: "sin color", "con color", "para niños", "no lágrimas"
STOPWORDS_CONSERVADAS = {"sin", "con", "para", "no"}
STOPWORDS = STOPWORDS_BASE - STOPWORDS_CONSERVADAS


def normalizar_unidades(t: str) -> str:
    """
    Sobre texto en minúsculas y sin tildes: unifica números, unidades y FPS.
    "1.000 ml" -> "1000ml"; "1,5 l" -> "1500ml"; "x 50 gr" -> "50g"; "spf 50+" -> "fps50"; "x3" -> "x3".
    """
    t = re.sub(r"(?<=\d)\.(?=\d{3}(?!\d))", "", t)          # separador de miles 1.000 -> 1000
    t = re.sub(r"(?<=\d),(?=\d)", ".", t)                     # coma decimal 1,5 -> 1.5
    t = _FPS_ANTES.sub(lambda m: f" fps{int(m.group(1))} ", t)
    t = _FPS_DESPUES.sub(lambda m: f" fps{int(m.group(1))} ", t)
    t = _FPS_SOLO.sub(lambda m: f" fps{int(m.group(1))} ", t)

    def _unidad(m: re.Match) -> str:
        valor = float(m.group(1))
        factor, unidad = UNIDADES[m.group(2)]
        v = valor * factor
        v_txt = f"{v:.0f}" if abs(v - round(v)) < 1e-6 else f"{v:.1f}"
        return f" {v_txt}{unidad} "

    t = re.sub(r"\btono\s+(\d{1,3})\b", r"tono\1", t)          # "tono 10" -> "tono10" (no es cantidad)
    t = re.sub(r"\bx(?=\d)", "x ", t)                          # "x100ml" -> "x 100ml"
    t = re.sub(r"\b(\d+)\s*(?:unidades|unidad|unds|und)\s+de\b", r" x\1 ", t)   # "2 unidades de" -> "x2"
    t = re.sub(rf"(?<![a-z0-9.])(\d+(?:\.\d+)?)\s*({_PATRON_UNIDAD})\b", _unidad, t)
    t = re.sub(r"(?<![a-z\d.])([1-9]\d?)\s*x\s*(?=\d+(?:\.\d+)?(?:ml|g)\b)", r" x\1 ", t)   # "2 x 400ml" -> "x2 400ml"
    t = re.sub(r"\bx\s*(?=\d+(?:\.\d+)?(?:ml|g|und)\b)", " ", t)   # "x 50ml" -> "50ml"
    t = re.sub(r"\b(?:pack|paquete|caja|display)\s*x\s*(\d+)\b", r" x\1 ", t)   # "pack x 3" -> "x3"
    t = re.sub(r"\bx\s+(\d+)\b", r" x\1 ", t)                 # "x 3" -> "x3"
    return t


def normalizar(texto: Optional[str], unidades: bool = True) -> str:
    """HTML -> minúsculas -> sin tildes -> unidades y FPS -> sin puntuación (conserva el punto decimal)."""
    t = limpiar_html(texto).lower()
    t = quitar_tildes(t)
    t = t.replace("'", "").replace("’", "")                   # l'oreal -> loreal
    if unidades:
        t = normalizar_unidades(t)
    t = re.sub(r"[^a-z0-9.\s]", " ", t)
    t = re.sub(r"(?<!\d)\.|\.(?!\d)", " ", t)                 # puntos que no son decimales
    return _ESPACIOS.sub(" ", t).strip()


def singular(palabra: str) -> str:
    """Stemming ligero: plural a singular ("pieles" -> "piel", "adultos" -> "adulto"). No toca números."""
    if len(palabra) <= 4 or any(c.isdigit() for c in palabra) or palabra.endswith(("ss", "us", "is")):
        return palabra
    if palabra.endswith("es") and palabra[-3] in "lrndz":
        return palabra[:-2]
    if palabra.endswith("s"):
        return palabra[:-1]
    return palabra


def tokenizar(texto: Optional[str], sinonimos: bool = True, stopwords: bool = True,
              stemming: bool = True, ya_normalizado: bool = False) -> List[str]:
    """Tokens de palabras del texto normalizado, con sinónimos, palabras vacías y singular opcionales."""
    t = texto if ya_normalizado else normalizar(texto)
    tokens = t.split()
    salida = []
    for tok in tokens:
        if sinonimos:
            tok = SINONIMOS.get(tok, tok)
        if stopwords and tok in STOPWORDS:
            continue
        if stemming:
            tok = singular(tok)
            tok = SINONIMOS.get(tok, tok)
        if salida and salida[-1] == tok:     # "niños bebés" -> "infantil infantil" -> "infantil"
            continue
        salida.append(tok)
    return salida


def con_bigramas(tokens: Sequence[str]) -> List[str]:
    return list(tokens) + [f"{a}_{b}" for a, b in zip(tokens, tokens[1:])]


# =====================================================================
# 2. DISTANCIA DE EDICIÓN
# =====================================================================
def levenshtein(a: str, b: str, maximo: Optional[int] = None) -> int:
    """Distancia de Levenshtein (inserciones, borrados y sustituciones de costo 1).
    Si se da `maximo`, corta en cuanto la distancia lo supera (devuelve maximo + 1)."""
    if a == b:
        return 0
    if len(a) < len(b):
        a, b = b, a
    if maximo is not None and len(a) - len(b) > maximo:
        return maximo + 1
    anterior = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        actual = [i]
        for j, cb in enumerate(b, 1):
            actual.append(min(anterior[j] + 1, actual[j - 1] + 1, anterior[j - 1] + (ca != cb)))
        if maximo is not None and min(actual) > maximo:
            return maximo + 1
        anterior = actual
    return anterior[-1]


def similitud_levenshtein(a: str, b: str) -> float:
    """1 - distancia / longitud de la cadena más larga (1 = idénticas)."""
    if not a and not b:
        return 1.0
    return 1 - levenshtein(a, b) / max(len(a), len(b))


# =====================================================================
# 3. GAZETTEER DE MARCAS
# =====================================================================
def clave_marca(marca: Optional[str]) -> str:
    """Forma compacta para comparar marcas: "L'Oréal Paris" -> "loreal paris"; "Sun-Pro" -> "sun pro"."""
    t = quitar_tildes(str(marca or "")).lower().replace("'", "").replace("’", "")
    t = re.sub(r"[^a-z0-9]+", " ", t)
    return _ESPACIOS.sub(" ", t).strip()


def _sin_espacios(s: str) -> str:
    return s.replace(" ", "")


UMBRAL_MARCAS = 0.80   # similitud de Levenshtein mínima para unir dos escrituras de una marca
# Palabras finales que no distinguen la marca ("loreal paris" = "loreal")
_SUFIJOS_MARCA = {"paris", "colombia", "laboratorios", "laboratorio", "lab", "sas", "sa", "co"}


def _nucleo_marca(clave: str) -> str:
    partes = [p for p in clave.split() if p not in _SUFIJOS_MARCA]
    return _sin_espacios(" ".join(partes) or clave)


@dataclass
class Gazetteer:
    """Diccionario de marcas construido a partir del corpus."""
    canonica: Dict[str, str] = field(default_factory=dict)      # clave escrita -> marca canónica
    nombres: Dict[str, str] = field(default_factory=dict)       # marca canónica -> nombre para mostrar
    laboratorios: set = field(default_factory=set)              # marcas originales que actúan como laboratorio
    uniones: List[Tuple[str, str, float]] = field(default_factory=list)

    def buscar(self, texto_normalizado: str) -> List[str]:
        """Marcas canónicas que aparecen en el texto (búsqueda por palabras completas, la más larga primero)."""
        t = f" {texto_normalizado} "
        palabras = texto_normalizado.split()
        # Escrituras pegadas o separadas ("sunpro" / "sun pro"): uniones de 1 a 3 palabras consecutivas
        uniones = {"".join(palabras[i:i + n]) for n in (1, 2, 3) for i in range(len(palabras) - n + 1)}
        halladas = []
        for clave in sorted(self.canonica, key=len, reverse=True):
            if f" {clave} " in t or (len(clave) >= 5 and _sin_espacios(clave) in uniones):
                c = self.canonica[clave]
                if c not in halladas:
                    halladas.append(c)
        return halladas


def construir_gazetteer(marcas_originales: Iterable[str], umbral: float = UMBRAL_MARCAS,
                        alias_manual: Optional[Dict[str, str]] = None) -> Gazetteer:
    """
    Une las variantes de escritura de una misma marca: primero por clave compacta
    (sin tildes, apóstrofes ni guiones) y luego por similitud de Levenshtein >= umbral
    entre los núcleos de las marcas (sin sufijos como "Paris" o "Colombia").
    """
    conteo = Counter(clave_marca(m) for m in marcas_originales if m and clave_marca(m))
    claves = sorted(conteo, key=lambda k: (-conteo[k], k))
    canonica: Dict[str, str] = {}
    representantes: List[str] = []
    uniones = []
    for k in claves:
        nk = _nucleo_marca(k)
        destino = None
        for r in representantes:
            nr = _nucleo_marca(r)
            s = similitud_levenshtein(nk, nr)
            if nk == nr or (s >= umbral and min(len(nk), len(nr)) >= 4):
                destino = r
                uniones.append((k, r, round(s, 3)))
                break
        if destino is None:
            representantes.append(k)
            destino = k
        canonica[k] = destino
    for k, destino in (alias_manual or {}).items():
        d = clave_marca(destino)
        d = canonica.get(d) or next((r for r in representantes if _nucleo_marca(r) == _nucleo_marca(d)), d)
        canonica[clave_marca(k)] = d
    nombres = {r: " ".join(p.capitalize() for p in r.split()) for r in set(canonica.values())}
    return Gazetteer(canonica=canonica, nombres=nombres, uniones=uniones)


# Líneas de producto que funcionan como marca comercial en unos comercios y no en otros (revisado en el corpus)
ALIAS_MARCAS = {
    "anthelios": "la roche posay", "repaskin": "sesderma", "photoderm": "bioderma",
    "capital soleil": "vichy", "eryfotona": "isdin", "uveblock": "isispharma", "bariesun": "uriage",
    "heliocare 360": "heliocare", "sun face": "sunface", "sun glass": "sunglass", "sun pro": "sunpro",
    "afelius": "afelius", "sunaid": "sunaid", "videlen": "videlen", "darksun": "darksun",
    "episoleil": "episoleil",
}


def marcar_laboratorios(gaz: Gazetteer, df: pd.DataFrame, col_marca: str = "marca_original",
                        col_texto: str = "nombre_norm") -> Gazetteer:
    """
    Una marca original es un laboratorio (Novaderma, Dermasiegfried, Huden...) cuando en la
    mayoría de sus anuncios el nombre menciona otra marca del gazetteer. En ese caso se
    prefiere la marca comercial del nombre.
    """
    labs = set()
    for marca, grupo in df.groupby(df[col_marca].map(lambda m: gaz.canonica.get(clave_marca(m)))):
        if not marca:
            continue
        otras = grupo[col_texto].map(lambda t: any(c != marca for c in gaz.buscar(t)))
        if otras.mean() >= 0.5:
            labs.add(marca)
    gaz.laboratorios = labs
    return gaz


def extraer_marca(texto_normalizado: str, marca_original: Optional[str], gaz: Gazetteer) -> Optional[str]:
    """Marca original unificada; si es un laboratorio, la marca comercial que aparece en el nombre."""
    halladas = [m for m in gaz.buscar(texto_normalizado) if m not in gaz.laboratorios]
    original = gaz.canonica.get(clave_marca(marca_original)) if marca_original else None
    if original and original not in gaz.laboratorios:
        return original
    if halladas:
        return halladas[0]
    return original


# =====================================================================
# 4. EXTRACCIÓN DE ATRIBUTOS CON REGLAS
# =====================================================================
_CONTENIDO = re.compile(r"(?<![a-z0-9.])(\d+(?:\.\d+)?)(ml|g|und)\b")
_PACK = [
    re.compile(r"\bpague\s*\d+\s*lleve\s*(\d+)\b"),                         # "pague 1 lleve 2"
    re.compile(r"\b(\d+)\s*(?:unidades|unidad|und|unds|un)\s*de\b"),       # "2 unidades de 400g"
    re.compile(r"\b(?:pack|paquete|caja|display|duo|kit)\s*(?:x|de|por)?\s*(\d+)\b"),
    re.compile(r"\bx(\d+)\b(?!\s*(?:ml|g)\b)"),                            # "x3"
    re.compile(r"\b(\d+)\s*x\s*\d+(?:\.\d+)?(?:ml|g)\b"),                   # "2 x 400g"
]
_DUO = re.compile(r"\b(duo|dupla|2x1)\b")

TONOS = {
    "claro": "claro", "clair": "claro", "fair": "claro", "light": "claro",
    "medio": "medio", "medium": "medio", "media": "medio",
    "oscuro": "oscuro", "dark": "oscuro", "moreno": "oscuro", "tostado": "oscuro",
    "dorado": "dorado", "gold": "dorado", "golden": "dorado",
    "bronze": "bronce", "bronce": "bronce",
    "beige": "beige", "universal": "universal", "natural": "natural", "nude": None,
    "translucido": "translucido", "arena": "arena", "canela": "canela", "porcelana": "porcelana",
}
_TONO_NUM = re.compile(r"\btono\s*(\d{1,3})\b")
FORMATOS = {
    "gel": "gel", "fluido": "fluido", "fluid": "fluido", "crema": "crema", "cream": "crema",
    "locion": "locion", "lotion": "locion", "spray": "spray", "bruma": "spray", "aerosol": "spray",
    "barra": "barra", "stick": "barra", "polvo": "polvo", "powder": "polvo", "cushion": "cushion",
    "aceite": "aceite", "serum": "serum", "leche": "locion", "emulsion": "fluido", "mousse": "mousse",
}


def extraer_contenido(*textos_normalizados: str) -> Tuple[Optional[float], Optional[str], int, str]:
    """
    Contenido por unidad, unidad (ml, g o und), número de unidades y campo de origen.
    Se busca en el orden recibido (nombre, ficha técnica, presentación) y se usa el primer texto
    con un contenido. "pack x 3 de 200g" -> (200, "g", 3); "display x 6 und" -> (1, "und", 6).
    """
    for i, t in enumerate(textos_normalizados):
        if not t:
            continue
        unidades = _n_unidades(t)
        medidas = [m for m in _CONTENIDO.finditer(t) if m.group(2) in ("ml", "g") and float(m.group(1)) > 0]
        if medidas:
            m = medidas[0]
            return float(m.group(1)), m.group(2), unidades, f"texto{i}"
        und = [m for m in _CONTENIDO.finditer(t) if m.group(2) == "und" and float(m.group(1)) > 0]
        if und:                                 # "display x 6 und": 6 unidades
            return 1.0, "und", max(int(float(und[0].group(1))), unidades), f"texto{i}"
        if unidades > 1:                        # "caja x 30 tabletas"
            return 1.0, "und", unidades, f"texto{i}"
    return None, None, 1, ""


def _n_unidades(t: str) -> int:
    for patron in _PACK:
        m = patron.search(t)
        if m:
            n = int(m.group(1))
            if 1 < n <= 48:
                return n
    if _DUO.search(t):
        return 2
    return 1


def extraer_variante(texto_normalizado: str) -> Dict[str, Optional[str]]:
    """FPS, color (con/sin), tono y formato. Los valores ausentes quedan en None."""
    t = f" {texto_normalizado} "
    fps = re.findall(r"\bfps(\d{1,3})\b", t)
    fps_valor = max(int(f) for f in fps) if fps else None
    tono = None
    m = _TONO_NUM.search(t)
    if m:
        tono = f"tono {int(m.group(1))}"
    else:
        for palabra, valor in TONOS.items():
            if valor and re.search(rf"\b(?:tono|color|tinte|teinte|tinted)?\s*{palabra}\b", t) and \
                    re.search(rf"\b(?:tono|color|tinte|teinte|tinted)\s+{palabra}\b|\b{palabra}\b", t):
                if palabra in ("light", "natural", "media") and not re.search(rf"\b(?:tono|color)\s+{palabra}\b", t):
                    continue
                tono = valor
                break
    if re.search(r"\bsin color\b|\btransparente\b|\binvisible\b|\bincoloro\b", t):
        color = "sin color"
    elif tono or re.search(r"\bcon color\b|\bcolor\b|\btinted\b|\bteinte\b|\btinte\b|\bbb\b|\bcc\b", t):
        color = "con color"
    else:
        color = None
    formato = next((FORMATOS[p] for p in t.split() if p in FORMATOS), None)
    return {"fps": fps_valor, "color": color, "tono": tono, "formato": formato}


def texto_variante(v: Dict[str, Optional[str]]) -> Optional[str]:
    partes = [f"FPS {v['fps']}" if v.get("fps") else None, v.get("color"), v.get("tono")]
    partes = [p for p in partes if p]
    return ", ".join(partes) if partes else None


def presentacion_texto(valor: Optional[float], unidad: Optional[str], n: int) -> Optional[str]:
    if valor is None and n <= 1:
        return None
    nombres = {"ml": "mL", "g": "g", "und": "und"}
    base = f"{valor:g} {nombres.get(unidad, unidad)}" if valor is not None else ""
    if unidad == "und":
        return f"{n} und"
    return f"{n} x {base}" if n > 1 and base else (base or f"{n} unidades")


def extraer_atributos(nombre_norm: str, ficha_norm: str, presentacion_norm: str, marca_original: Optional[str],
                      gaz: Gazetteer) -> Dict[str, object]:
    """Aplica todas las reglas a un anuncio ya normalizado."""
    marca = extraer_marca(nombre_norm, marca_original, gaz)
    valor, unidad, n, origen = extraer_contenido(nombre_norm, ficha_norm, presentacion_norm)
    v = extraer_variante(" ".join([nombre_norm, ficha_norm]))
    total = valor * n if valor is not None else None
    return {
        "marca": gaz.nombres.get(marca, marca) if marca else None, "marca_clave": marca,
        "contenido_valor": valor, "contenido_unidad": unidad, "n_unidades": n,
        "contenido_total": total, "origen_contenido": {"texto0": "nombre", "texto1": "ficha", "texto2": "presentacion"}.get(origen),
        "fps": v["fps"], "color": v["color"], "tono": v["tono"], "formato": v["formato"],
        "variante": texto_variante(v),
        "presentacion": presentacion_texto(valor, unidad, n),
    }


# =====================================================================
# 5. CORRECCIÓN DE LA CONSULTA
# =====================================================================
@dataclass
class Corrector:
    """Corrige palabras de la consulta con la distancia de edición frente al vocabulario del corpus."""
    frecuencias: Dict[str, int]
    protegidas: set = field(default_factory=set)      # marcas y palabras que nunca se corrigen
    min_frecuencia: int = 2

    def distancia_maxima(self, palabra: str) -> int:
        """Palabras cortas: 1 edición; desde 8 letras: 2. Menos de 4 letras no se corrigen."""
        return 0 if len(palabra) < 4 else (1 if len(palabra) <= 7 else 2)

    def corregir_palabra(self, palabra: str) -> str:
        if (palabra in self.frecuencias or palabra in self.protegidas or palabra in STOPWORDS
                or palabra in SINONIMOS or palabra in STOPWORDS_CONSERVADAS or any(c.isdigit() for c in palabra)
                or not palabra.isalpha()):
            return palabra
        maximo = self.distancia_maxima(palabra)
        if maximo == 0:
            return palabra
        mejor, mejor_clave = palabra, None
        for cand, frec in self.frecuencias.items():
            if (frec < self.min_frecuencia or abs(len(cand) - len(palabra)) > maximo or not cand.isalpha()
                    or cand[0] != palabra[0]):      # se conserva la primera letra (errores de digitación típicos)
                continue
            d = levenshtein(palabra, cand, maximo)
            if d <= maximo:
                clave = (d, -frec, cand)
                if mejor_clave is None or clave < mejor_clave:
                    mejor, mejor_clave = cand, clave
        return mejor

    def corregir(self, consulta: str) -> Tuple[str, List[Tuple[str, str]]]:
        """Devuelve la consulta corregida (normalizada) y la lista de cambios (original, corregida)."""
        palabras = normalizar(consulta).split()
        cambios, salida = [], []
        for p in palabras:
            c = self.corregir_palabra(p)
            if c != p:
                cambios.append((p, c))
            salida.append(c)
        return " ".join(salida), cambios


def construir_corrector(textos_normalizados: Iterable[str], protegidas: Iterable[str] = ()) -> Corrector:
    frec = Counter()
    for t in textos_normalizados:
        frec.update(p for p in t.split() if p.isalpha())
    return Corrector(frecuencias=dict(frec), protegidas=set(protegidas))


# =====================================================================
# 6. REPRESENTACIÓN VECTORIAL Y RANKING
# =====================================================================
def analizador_palabras(texto: str) -> List[str]:
    """Analizador para vectorizar: tokens normalizados más bigramas."""
    return con_bigramas(tokenizar(texto))


def tokens_texto(texto: str) -> List[str]:
    return tokenizar(texto)


@dataclass
class IndiceBM25:
    """BM25 Okapi con la matriz documento-término de pesos precalculada (formato disperso)."""
    vocabulario: Dict[str, int]
    pesos: sparse.csr_matrix          # documentos x términos: idf * tf (k1 + 1) / (tf + k1 (1 - b + b dl/avgdl))
    k1: float = 1.5
    b: float = 0.75

    def puntajes(self, tokens_consulta: Sequence[str]) -> np.ndarray:
        cols = [self.vocabulario[t] for t in set(tokens_consulta) if t in self.vocabulario]
        if not cols:
            return np.zeros(self.pesos.shape[0])
        return np.asarray(self.pesos[:, cols].sum(axis=1)).ravel()


def construir_bm25(documentos_tokens: Sequence[Sequence[str]], k1: float = 1.5, b: float = 0.75) -> IndiceBM25:
    vocab: Dict[str, int] = {}
    filas, cols, vals = [], [], []
    for i, toks in enumerate(documentos_tokens):
        for t, f in Counter(toks).items():
            j = vocab.setdefault(t, len(vocab))
            filas.append(i)
            cols.append(j)
            vals.append(f)
    n = len(documentos_tokens)
    tf = sparse.csr_matrix((vals, (filas, cols)), shape=(n, len(vocab)), dtype=float)
    dl = np.array([len(t) for t in documentos_tokens], dtype=float)
    avgdl = dl.mean() if n else 1.0
    df = np.bincount(tf.indices, minlength=len(vocab))
    idf = np.log((n - df + 0.5) / (df + 0.5) + 1.0)                        # idf de BM25+ (siempre positiva)
    tf = tf.tocoo()
    norma = k1 * (1 - b + b * dl[tf.row] / avgdl)
    peso = idf[tf.col] * tf.data * (k1 + 1) / (tf.data + norma)
    pesos = sparse.csr_matrix((peso, (tf.row, tf.col)), shape=tf.shape)
    return IndiceBM25(vocabulario=vocab, pesos=pesos, k1=k1, b=b)


def preprocesar_caracteres(texto: str) -> str:
    """Texto normalizado con sinónimos y sin palabras vacías, sin stemming (para n-gramas de caracteres)."""
    return " ".join(tokenizar(texto, stemming=False))


def vectorizador_caracteres(min_df: int = 2):
    from sklearn.feature_extraction.text import TfidfVectorizer
    return TfidfVectorizer(analyzer="char_wb", ngram_range=(3, 5), min_df=min_df, sublinear_tf=True,
                           preprocessor=preprocesar_caracteres, dtype=np.float32)


def vectorizador_palabras(min_df: int = 2, max_df: float = 0.6):
    from sklearn.feature_extraction.text import TfidfVectorizer
    return TfidfVectorizer(analyzer=analizador_palabras, min_df=min_df, max_df=max_df, sublinear_tf=True,
                           dtype=np.float32)


def resumen_matriz(m: sparse.spmatrix) -> Dict[str, float]:
    return {"documentos": m.shape[0], "dimension": m.shape[1], "no_cero": int(m.nnz),
            "densidad": m.nnz / (m.shape[0] * m.shape[1]) if m.shape[0] and m.shape[1] else 0.0}


ESTRATEGIAS = {
    "bm25": "BM25 sobre palabras normalizadas",
    "tfidf_char": "TF-IDF de n-gramas de caracteres (coseno)",
}
# Puntaje mínimo para considerar un resultado (por debajo se informa que no hay resultados relevantes)
UMBRAL_RELEVANCIA = {"bm25": 1e-9, "tfidf_char": 0.25}   # BM25: algún término de la consulta en el anuncio


@dataclass
class Buscador:
    """Objetos precalculados del buscador (se cargan una vez, no se reconstruyen en cada búsqueda)."""
    claves: pd.DataFrame                         # comercio, id_producto_comercio en el orden de las filas
    bm25: IndiceBM25
    vectorizador_char: object
    matriz_char: sparse.csr_matrix
    corrector: Corrector

    def buscar(self, consulta: str, estrategia: str = "bm25", k: int = 10,
               permitidos: Optional[np.ndarray] = None, corregir: bool = True) -> Dict[str, object]:
        """Ranking de los k anuncios más parecidos. `permitidos` es una máscara booleana (filtros del panel)."""
        consulta = (consulta or "").strip()
        if not normalizar(consulta):
            return {"resultados": pd.DataFrame(), "consulta_usada": "", "cambios": [], "mensaje": "vacia"}
        if corregir:
            usada, cambios = self.corrector.corregir(consulta)
        else:
            usada, cambios = normalizar(consulta), []
        if estrategia == "bm25":
            s = self.bm25.puntajes(tokenizar(usada, ya_normalizado=True))
        elif estrategia == "tfidf_char":
            q = self.vectorizador_char.transform([usada])
            s = np.asarray((self.matriz_char @ q.T).todense()).ravel()
        else:
            raise ValueError(f"Estrategia desconocida: {estrategia}")
        if permitidos is not None:
            s = np.where(permitidos, s, -np.inf)
        orden = np.argsort(-s, kind="stable")
        orden = [i for i in orden if np.isfinite(s[i]) and s[i] >= UMBRAL_RELEVANCIA[estrategia]][:k]
        res = self.claves.iloc[orden].copy()
        res.insert(0, "posicion", range(1, len(res) + 1))
        res["puntaje"] = s[orden]
        return {"resultados": res.reset_index(drop=True), "consulta_usada": usada, "cambios": cambios,
                "mensaje": "ok" if len(res) else "sin_resultados"}


def mas_barato_por_unidad(resultados: pd.DataFrame, col_precio_unidad: str = "precio_por_unidad",
                          col_unidad: str = "contenido_unidad") -> pd.Series:
    """Marca, por cada unidad (mL, g, und), el resultado con menor precio por unidad (sin mezclar unidades)."""
    marca = pd.Series(False, index=resultados.index)
    if resultados.empty:
        return marca
    validos = resultados.dropna(subset=[col_precio_unidad, col_unidad])
    for _, grupo in validos.groupby(col_unidad):
        marca.loc[grupo[col_precio_unidad].idxmin()] = True
    return marca


# =====================================================================
# 7. EMPAREJAMIENTO ENTRE COMERCIOS
# =====================================================================
TOLERANCIA_CONTENIDO = 0.02   # diferencia relativa máxima del contenido total
UMBRAL_EMPAREJAMIENTO = 0.35  # similitud coseno mínima (TF-IDF de n-gramas de caracteres del nombre)


def compatibles(a: Dict[str, object], b: Dict[str, object]) -> Tuple[bool, str]:
    """Reglas de la misma presentación: misma marca y mismo contenido (ambos conocidos); el número de unidades,
    el FPS, el color y el tono deben coincidir cuando los dos anuncios los informan."""
    if not _conocido(a.get("marca_clave")) or not _conocido(b.get("marca_clave")) or a["marca_clave"] != b["marca_clave"]:
        return False, "marca distinta o desconocida"
    ca, cb = a.get("contenido_total"), b.get("contenido_total")
    ua, ub = a.get("contenido_unidad"), b.get("contenido_unidad")
    if not (_conocido(ca) and _conocido(cb)):
        return False, "contenido desconocido"
    if ua != ub and not ({ua, ub} <= {"ml", "g"}):
        return False, "unidad distinta"
    if abs(ca - cb) > TOLERANCIA_CONTENIDO * max(ca, cb):
        return False, "contenido distinto"
    if int(a.get("n_unidades") or 1) != int(b.get("n_unidades") or 1):
        return False, "número de unidades distinto"
    fa, fb = a.get("fps"), b.get("fps")
    if _conocido(fa) and _conocido(fb) and int(fa) != int(fb):
        return False, "FPS distinto"
    if _conocido(a.get("color")) and _conocido(b.get("color")) and a["color"] != b["color"]:
        return False, "color distinto"
    if _conocido(a.get("tono")) and _conocido(b.get("tono")) and a["tono"] != b["tono"]:
        return False, "tono distinto"
    return True, ""


def _conocido(x) -> bool:
    return x is not None and not (isinstance(x, float) and np.isnan(x)) and x != ""


def candidatos_emparejamiento(atributos: pd.DataFrame, matriz: sparse.csr_matrix,
                              umbral: float = 0.0) -> pd.DataFrame:
    """
    Pares de anuncios de comercios distintos con su similitud coseno (filas de `matriz` en el mismo
    orden que `atributos`) y el resultado de las reglas. No usa EAN, INVIMA, SKU ni la correspondencia manual.
    """
    sim = (matriz @ matriz.T).tocoo()
    com = atributos["comercio"].to_numpy()
    filas = []
    registros = atributos.to_dict("records")
    for i, j, s in zip(sim.row, sim.col, sim.data):
        if i >= j or com[i] == com[j] or s < umbral:
            continue
        ok, motivo = compatibles(registros[i], registros[j])
        filas.append((i, j, float(s), ok, motivo))
    return pd.DataFrame(filas, columns=["i", "j", "similitud", "compatible", "motivo_rechazo"])


def proponer_emparejamientos(atributos: pd.DataFrame, candidatos: pd.DataFrame, umbral: float) -> pd.DataFrame:
    """
    Para cada anuncio y cada otro comercio, el par compatible de mayor similitud si supera el umbral.
    Se exige que la elección sea mutua (el mejor de A en B y el mejor de B en A) para no repetir anuncios.
    """
    c = candidatos[candidatos["compatible"] & (candidatos["similitud"] >= umbral)].copy()
    if c.empty:
        return c.assign(comercio_i=[], comercio_j=[])
    com = atributos["comercio"].to_numpy()
    c["comercio_i"], c["comercio_j"] = com[c["i"]], com[c["j"]]
    mejor_i = c.sort_values("similitud", ascending=False).drop_duplicates(["i", "comercio_j"])
    mejor_j = c.sort_values("similitud", ascending=False).drop_duplicates(["j", "comercio_i"])
    mutuos = mejor_i.merge(mejor_j[["i", "j"]], on=["i", "j"])
    return mutuos.sort_values("similitud", ascending=False).reset_index(drop=True)


def evaluar_emparejamiento(propuestos: pd.DataFrame, referencia: pd.DataFrame, claves: pd.Series) -> Dict[str, float]:
    """
    Precisión, exhaustividad y F1 frente a la referencia (pares de claves 'comercio|id').
    Solo cuentan como errores los pares propuestos en los que algún anuncio tiene pareja de
    referencia en el otro comercio; los demás no se pueden juzgar con la referencia.
    """
    ref = {frozenset((a, b)) for a, b in zip(referencia["clave_a"], referencia["clave_b"])}
    con_ref = {}
    for a, b in zip(referencia["clave_a"], referencia["clave_b"]):
        con_ref[(a, b.split("|")[0])] = b
        con_ref[(b, a.split("|")[0])] = a
    tp = fp = 0
    for i, j in zip(propuestos["i"], propuestos["j"]):
        a, b = claves.iloc[i], claves.iloc[j]
        par = frozenset((a, b))
        if par in ref:
            tp += 1
        elif (a, b.split("|")[0]) in con_ref or (b, a.split("|")[0]) in con_ref:
            fp += 1
    fn = len(ref) - tp
    p = tp / (tp + fp) if tp + fp else 0.0
    r = tp / (tp + fn) if tp + fn else 0.0
    f1 = 2 * p * r / (p + r) if p + r else 0.0
    return {"vp": tp, "fp": fp, "fn": fn, "precision": p, "recall": r, "f1": f1}


def grupos_de_pares(pares: Iterable[Tuple[str, str]]) -> List[set]:
    """Componentes conexas de los pares (cada grupo es un producto presente en varios comercios)."""
    padre: Dict[str, str] = {}

    def raiz(x):
        padre.setdefault(x, x)
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x

    for a, b in pares:
        ra, rb = raiz(a), raiz(b)
        if ra != rb:
            padre[ra] = rb
    grupos: Dict[str, set] = {}
    for x in list(padre):
        grupos.setdefault(raiz(x), set()).add(x)
    return list(grupos.values())


# =====================================================================
# 8. AGRUPACIÓN POR TEMAS
# =====================================================================
def terminos_por_grupo(matriz: sparse.csr_matrix, etiquetas: np.ndarray, vocabulario: Sequence[str],
                       n: int = 8) -> Dict[int, List[str]]:
    """Términos con mayor peso TF-IDF promedio en cada grupo."""
    vocab = np.asarray(vocabulario)
    salida = {}
    for g in np.unique(etiquetas):
        media = np.asarray(matriz[etiquetas == g].mean(axis=0)).ravel()
        salida[int(g)] = [vocab[k].replace("_", " ") for k in np.argsort(-media)[:n]]
    return salida


# Palabras que no describen el tipo de producto: envases, unidades y términos presentes en casi todo el corpus
PALABRAS_NO_TEMATICAS = {
    "frasco", "caja", "tubo", "pote", "tarro", "mililitro", "gramo", "otra", "unidad", "und", "sobre", "display",
    "sachet", "protector", "solar", "oferta", "con", "para", "sin", "uv", "uva", "uvb", "ultra", "plus", "max",
}


@dataclass
class AnalizadorTemas:
    """Tokens para descubrir temas: sin números, unidades, envases ni marcas (se buscan temas, no marcas)."""
    palabras_marca: set

    def __call__(self, texto: str) -> List[str]:
        toks = [w for w in tokenizar(texto) if not any(ch.isdigit() for ch in w) and len(w) > 2
                and w not in PALABRAS_NO_TEMATICAS and w not in self.palabras_marca]
        return con_bigramas(toks)


def palabras_de_marcas(gaz: Gazetteer) -> set:
    salida = set()
    for clave in set(gaz.canonica) | set(gaz.canonica.values()):
        salida |= set(tokenizar(clave))
    return salida
