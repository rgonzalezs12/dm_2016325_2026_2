"""Motor único y reproducible de texto del Taller 4.

La identidad de anuncio y la referencia manual se conservan únicamente como
metadatos. Los modelos reciben los campos originales permitidos por
``texto_documento``. No se usan los atributos corregidos del Taller 2.

No se hace stemming/lematización: en esta categoría corta puede confundir
variantes (original/originales, men/women) y marcas. Se conservan números,
unidades y modificadores críticos; TF-IDF de caracteres tolera variación.
"""
from __future__ import annotations

from collections import Counter, defaultdict
from html import unescape
from html.parser import HTMLParser
from pathlib import Path
import hashlib
import json
import math
import re
import sqlite3
import unicodedata

import numpy as np
from scipy import sparse
from sklearn.feature_extraction.text import CountVectorizer, TfidfVectorizer


SEMILLA = 42
STOPWORDS = frozenset("a al algo alguna algunas alguno algunos ante antes bajo cada como cual cuales cuando de del desde donde durante e el ella ellas ello ellos en entre era es esa esas ese esos esta estaba estas este esto estos fue ha hacia hasta hay la las le les lo los mas me mi mis mucho muy o otra otras otro otros pero por porque que quien se ser si su sus te tiene tu tus un una unas uno unos y ya".split())
MODIFICADORES_PROTEGIDOS = frozenset({"sin", "con", "para", "no"})
assert not STOPWORDS.intersection(MODIFICADORES_PROTEGIDOS)


class _TextoHTML(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.partes = []
        self.ocultos = 0

    def handle_starttag(self, tag, attrs):
        if tag in {"script", "style", "noscript"}:
            self.ocultos += 1
        if tag in {"p", "div", "br", "li", "tr", "td", "h1", "h2", "h3"}:
            self.partes.append(" ")

    def handle_endtag(self, tag):
        if tag in {"script", "style", "noscript"}:
            self.ocultos = max(0, self.ocultos - 1)
        self.partes.append(" ")

    def handle_data(self, data):
        if not self.ocultos:
            self.partes.append(data)


def limpiar_html(valor) -> str:
    """Extrae texto visible; nunca evalúa HTML/JSON ni modifica el original."""
    if valor is None:
        return ""
    if isinstance(valor, (list, tuple)):
        return " ".join(limpiar_html(v) for v in valor if v is not None)
    if isinstance(valor, dict):
        return " ".join(limpiar_html(v) for v in valor.values())
    parser = _TextoHTML()
    parser.feed(unescape(str(valor)))
    return re.sub(r"\s+", " ", unescape("".join(parser.partes))).strip()


def _sin_tildes(texto: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFKD", str(texto)) if not unicodedata.combining(c)).casefold()


def normalizar_texto(texto: str) -> str:
    """HTML, Unicode, decimales, minúsculas y puntuación, en ese orden.

    1.000 ml -> 1000 ml; 1,5 L -> 1.5 l; 200g -> 200 g.
    Se conservan decimales y ``x3``; no se borran sin/con/para/no.
    """
    return _puntuacion(_medidas(_sin_tildes(limpiar_html(texto))))


def _medidas(value):
    value = re.sub(r"(?<=\d)[.](?=\d{3}(?:\D|$))", "", value)
    value = re.sub(r"(?<=\d),(?=\d)", ".", value)
    value = re.sub(r"(?<=\d)\s*(kilogramos?|gramos?|grs?|kg|mg|g|mililitros?|litros?|ml|l)\b", r" \1", value)
    value = re.sub(r"\bmililitros?\b", "ml", value)
    value = re.sub(r"\bkilogramos?\b", "kg", value)
    value = re.sub(r"\bgramos?\b|\bgrs?\b", "g", value)
    value = re.sub(r"\blitros?\b", "l", value)
    return value


def _puntuacion(value):
    value = re.sub(r"[^a-z0-9.\s%]", " ", value)
    value = re.sub(r"(?<!\d)\.|\.(?!\d)", " ", value)
    return " ".join(value.split())


def tokenizar(texto: str, quitar_stopwords: bool = True) -> list[str]:
    tokens = re.findall(r"x\d+|\d+(?:\.\d+)?%?|[a-z]+", normalizar_texto(texto))
    return [t for t in tokens if t not in STOPWORDS] if quitar_stopwords else tokens


def _clave(texto: str) -> str:
    return re.sub(r"[^a-z0-9]", "", _sin_tildes(str(texto)))


# Lista positiva: nunca se serializa la ficha completa al corpus. PUM,
# proveedores, IDs, códigos, EAN, registro sanitario/INVIMA y URLs se excluyen.
FICHA_PERMITIDA = frozenset(_clave(x) for x in [
    "Marca Comercial", "ML_Marca", "Marca", "Contenido", "Presentación",
    "Presentacion", "Presentacionunidadmedida", "PresentacionProducto",
    "DescripcionContenido", "tituloContenido", "ML_Titulo", "ML_Nombre",
    "Unidad de medida", "Cantidad por unidad de medida", "Unidadmedida",
    "Cantidadunidadesmedida", "Unidades por Empaque", "Unidades",
    "ML_UnidadesPorPack", "ML_ContenidoUnidad", "ML_UnidadesPorEnvase",
    "ML_PesoUnidad", "ML_VolumenUnidad", "ML_PesoNeto", "ML_VolumenNeto",
    "ML_TipoUnidad", "ML_PresentacionProducto", "ML_Linea", "ML_Color",
    "Tipo de Producto", "Tipo de Piel", "Concentración", "Principio activo",
    "Género", "Talla", "Aroma", "Fragancia", "Sabor", "Color", "Variante",
])
FICHA_MARCAS = frozenset({_clave(k) for k in ["Marca", "Marca Comercial", "ML_Marca"]})


def _original(row: dict) -> dict:
    try:
        value = json.loads(row.get("texto_original") or "{}")
        return value if isinstance(value, dict) else {}
    except (ValueError, TypeError):
        return {}


def _sanear_identificadores(texto: str) -> str:
    texto = limpiar_html(texto)
    texto = re.sub(r"https?://\S+|www\.\S+", " ", texto, flags=re.I)
    texto = re.sub(r"\b(?:EAN|GTIN|SKU|INVIMA|NSOC|C[ÓO]DIGO(?:\s+DE\s+BARRAS)?|REGISTRO\s+SANITARIO)\s*[:#=-]?\s*[A-Z0-9][A-Z0-9./_-]*", " ", texto, flags=re.I)
    # Ninguna presentación razonable requiere 7 dígitos consecutivos.
    texto = re.sub(r"\b\d{7,}\b|\b(?:NSOC|INVIMA)[A-Z0-9-]+\b", " ", texto, flags=re.I)
    return re.sub(r"\s+", " ", texto).strip()


def texto_documento(row: dict) -> str:
    """Texto original permitido, independiente de marcas/atributos manuales.

    Los saltos de línea separan fuentes para que el extractor no multiplique
    contenido de una descripción con un número de paquete ajeno.
    """
    original = _original(row)
    partes = []
    for field in ("nombre_original", "presentacion_original", "descripcion_original", "descripcion_adicional"):
        value = _sanear_identificadores(row.get(field) or "")
        if value and value not in partes:
            partes.append(value)
    # Se excluye nombre_sku completo, incluso cuando parece un nombre comercial.
    for field in ("nombre", "descripcion"):
        value = _sanear_identificadores(original.get(field) or "")
        if value and value not in partes:
            partes.append(value)
    ficha = original.get("ficha") or {}
    if isinstance(ficha, dict):
        for key, value in ficha.items():
            if _clave(key) in FICHA_PERMITIDA:
                clean = _sanear_identificadores(value)
                if clean and normalizar_texto(clean) not in {"no aplica", "n a", "n", "0", "sin informacion"}:
                    partes.append(f"{key}: {clean}")
    return "\n".join(dict.fromkeys(partes))


def _conectar_lectura(db_path):
    return sqlite3.connect(Path(db_path).resolve().as_uri() + "?mode=ro", uri=True)


def cargar_corpus(db_path) -> list[dict]:
    """Una fila por comercio/SKU: última observación válida y no excluida.

    Regla conservadora auditada: si cualquier captura de un anuncio estuvo
    excluida o descartada, ese anuncio completo no entra al corpus.
    """
    with _conectar_lectura(db_path) as con:
        con.row_factory = sqlite3.Row
        rows = con.execute("""
            WITH excluidos AS (
                SELECT DISTINCT comercio,sku FROM observaciones
                WHERE incluido=0 OR descartada=1
            ), candidatos AS (
                SELECT o.*, c.nombre comercio_nombre,
                ROW_NUMBER() OVER (PARTITION BY o.comercio,o.sku ORDER BY o.fecha_hora DESC,o.id DESC) orden
                FROM observaciones o JOIN comercios c ON c.id=o.comercio
                WHERE o.incluido=1 AND o.descartada=0 AND o.precio>0
                AND NOT EXISTS (SELECT 1 FROM excluidos e WHERE e.comercio=o.comercio AND e.sku=o.sku)
            ) SELECT * FROM candidatos WHERE orden=1 ORDER BY comercio,sku
        """).fetchall()
    resultado = []
    # Lista explícita: no heredar marca/contenido/unidad ni nombre_limpio.
    fields = ["id", "archivo_raw", "comercio", "comercio_nombre", "sku", "ean", "producto_comun", "comparable",
              "nombre_original", "presentacion_original", "descripcion_original", "descripcion_adicional",
              "texto_original", "precio", "fecha_hora", "url", "subcategoria", "ejecucion",
              "disponible", "disponibilidad", "promocion"]
    for row in rows:
        data = {k: row[k] for k in fields}
        data["id_anuncio"] = hashlib.sha256((str(row["comercio"]) + "|" + str(row["sku"])).encode()).hexdigest()[:20]
        resultado.append(data)
    return resultado


def estadisticas_base(db_path) -> dict:
    with _conectar_lectura(db_path) as con:
        total = con.execute("SELECT COUNT(*) FROM observaciones").fetchone()[0]
        anuncios = con.execute("SELECT COUNT(*) FROM (SELECT comercio,sku FROM observaciones GROUP BY comercio,sku)").fetchone()[0]
        excluidos = con.execute("SELECT COUNT(*) FROM (SELECT comercio,sku FROM observaciones WHERE incluido=0 OR descartada=1 GROUP BY comercio,sku)").fetchone()[0]
        descartadas = con.execute("SELECT COUNT(*) FROM observaciones WHERE descartada=1").fetchone()[0]
        por_motivo = [dict(zip(["motivo", "anuncios"], r)) for r in con.execute("SELECT COALESCE(motivo_exclusion,'Observación descartada'),COUNT(DISTINCT comercio||'|'||sku) FROM observaciones WHERE incluido=0 OR descartada=1 GROUP BY 1")]
    return {"observaciones": total, "anuncios_originales": anuncios, "anuncios_excluidos": excluidos,
            "observaciones_descartadas": descartadas, "motivos_exclusion": por_motivo}


def distancia_levenshtein(a: str, b: str, max_dist: int | None = None) -> int:
    """Distancia de edición con memoria O(min(m,n)) y corte opcional."""
    if a == b:
        return 0
    if len(a) > len(b):
        a, b = b, a
    if max_dist is not None and len(b) - len(a) > max_dist:
        return max_dist + 1
    previo = list(range(len(a) + 1))
    for i, cb in enumerate(b, 1):
        actual = [i]
        for j, ca in enumerate(a, 1):
            actual.append(min(actual[-1] + 1, previo[j] + 1, previo[j - 1] + (ca != cb)))
        if max_dist is not None and min(actual) > max_dist:
            return max_dist + 1
        previo = actual
    return previo[-1]


_GENERICOS_MARCA = set("desodorante desodorantes jabon jabones antitranspirante antitranspirantes talco talcos gel barra barras crema locion corporal liquido liquida aerosol spray original natural hombre mujer men women antibacterial antiperspirant roll on clinical clasico clasica blanco blanca herbal avena de para con sin no the pack tripack sixpack duo oferta promocion barra frasco pote topica antibacterial multiproteccion cuidado proteccion control invisible total intensive antibacterial antiseptico antibacterial antibacterial".split()) | STOPWORDS


def construir_gazetteer(rows: list[dict]) -> list[str]:
    """Marcas desde fichas originales y candidatos repetidos de los nombres.

    Alias: misma forma sin espacios/puntuación, o distancia <=1, longitud
    >=5 y distancia relativa <=0.20. Se conserva la grafía más frecuente.
    No consulta row['marca'], productos ni correspondencias manuales.
    """
    frecuencia = Counter()
    for row in rows:
        ficha = _original(row).get("ficha") or {}
        if isinstance(ficha, dict):
            for key, value in ficha.items():
                if _clave(key) in FICHA_MARCAS:
                    brand = normalizar_texto(limpiar_html(value))
                    if brand and brand not in {"no aplica", "generico", "sin marca", "otras"} and len(brand) <= 50:
                        frecuencia[brand] += 1
    # Solo candidatos de posición temprana, presentes en >=3 nombres y
    # al menos dos comercios, para evitar convertir variantes en marcas.
    candidatos = Counter()
    tiendas = defaultdict(set)
    for row in rows:
        name = tokenizar(row.get("nombre_original", ""), quitar_stopwords=False)
        first = next((t for t in name[:5] if t not in _GENERICOS_MARCA and t.isalpha() and len(t) >= 3), None)
        if first:
            candidatos[first] += 1
            tiendas[first].add(row.get("comercio"))
    for token, count in candidatos.items():
        if count >= 3 and len(tiendas[token]) >= 2 and not any(token in b.split() for b in frecuencia):
            frecuencia[token] += count
    canonicos = []
    for brand in sorted(frecuencia, key=lambda b: (-frecuencia[b], b)):
        compact = _clave(brand)
        duplicate = False
        for canonical in canonicos:
            other = _clave(canonical)
            distance = distancia_levenshtein(compact, other, 1)
            if compact == other or (min(len(compact), len(other)) >= 5 and distance <= 1 and distance / max(len(compact), len(other)) <= .2):
                duplicate = True
                break
        if not duplicate:
            canonicos.append(brand)
    return sorted(canonicos)


def _extraer_marca(texto: str, gazetteer: list[str]) -> str | None:
    normalized = normalizar_texto(texto)
    words = normalized.split()
    exact = []
    for brand in gazetteer:
        pattern = r"\b" + r"\s*".join(re.escape(t) for t in brand.split()) + r"\b"
        match = re.search(pattern, normalized)
        if match:
            exact.append((match.start(), -len(brand), brand))
    if exact:
        # La primera mención corresponde al nombre antes de instrucciones de
        # uso; en la misma posición se prefiere Lady Speed Stick a Lady.
        return min(exact)[2]
    candidates = []
    for brand in gazetteer:
        compact = _clave(brand)
        if len(compact) < 5:
            continue
        n = len(brand.split())
        for i in range(max(0, len(words) - n + 1)):
            fragment = "".join(words[i:i + n])
            if abs(len(fragment) - len(compact)) <= 1:
                distance = distancia_levenshtein(fragment, compact, 1)
                if distance <= 1 and distance / max(len(fragment), len(compact)) <= .2:
                    candidates.append((distance, i, brand))
    return min(candidates)[2] if candidates else None


_UNIT_PATTERN = r"(kg|mg|g|ml|l|unidades?|unds?|und|un|u)\b"
_NUMBER_PATTERN = r"(\d+(?:\.\d+)?)"
_VARIANTES = (
    "sin fragancia", "sin perfume", "sin alcohol", "sin aluminio", "con alcohol", "no mancha",
    "sport strength", "classic clean", "cool wave", "cool wade", "power rush", "powder dry",
    "creme care", "extra fresh", "fresh active", "dry impact", "original", "clasico", "classic",
    "herbal", "avena", "aloe", "coco", "almendra", "almendras", "miel", "leche", "limon",
    "lavanda", "rosas", "rosa", "vanilla", "vainilla", "menta", "antibacterial", "anticaspa",
    "clinical", "sport", "sensitive", "sensible", "invisible", "aclarante", "whitening",
    "antimanchas", "antibacterial", "antitranspirante", "exfoliante", "relajante", "humectante",
    "nutritivo", "neutro", "balance", "active", "fresh", "intense", "intensive", "cool", "dry",
    "women", "woman", "men", "hombre", "mujer", "femenino", "masculino", "blanco", "blanca",
    "negro", "negra", "blue", "azul", "verde", "rojo", "roja", "purple", "silver", "gold",
    "barra", "aerosol", "spray", "roll on", "rollon", "gel", "crema", "liquido", "polvo",
    "tono uniforme", "tono natural", "aclarado natural", "aclarado", "carbon", "bamboo",
    "black", "white", "deep", "powder", "xtreme", "extreme", "ice chill", "night",
    "dermo", "satin", "dark temptation", "xtracool", "control", "detox", "macadamia",
    "oliva", "granada", "calendula", "azucar", "ultra", "protect", "expert", "clean",
    "total control", "derma control", "strong", "comfort", "limpieza profunda", "omega3",
    "adventure", "vip", "sandia", "lichee", "pitahaya", "cereza", "complete", "extra dry",
    "practitubo", "stress", "energy", "cashmere", "hair minimizer", "double defense",
    "natural", "normal", "mini", "clear", "seco", "specialized", "protect care",
)


def _contenido_linea(linea: str):
    value = normalizar_texto(linea)
    matches = list(re.finditer(_NUMBER_PATTERN + r"\s*" + _UNIT_PATTERN, value))
    mass = [m for m in matches if m[2] in {"kg", "mg", "g", "ml", "l"}]
    selected = mass if mass else matches
    if not selected:
        return None
    amounts = []
    for match in selected:
        amount, unit = float(match[1]), match[2]
        if amount <= 0:
            continue
        if unit == "kg": amount, unit = amount * 1000, "g"
        elif unit == "mg": amount, unit = amount / 1000, "g"
        elif unit == "l": amount, unit = amount * 1000, "mL"
        elif unit == "ml": unit = "mL"
        elif unit not in {"g", "mL"}: unit = "unidad"
        before, after = value[:match.start()], value[match.end():]
        patterns = [r"(?:pack\s*)?x\s*(\d+)\s*(?:de\s*)?$", r"(\d+)\s*(?:uni|unds?|unidades?|barras?)?\s*x\s*$", r"(\d+)\s*(?:u|uni|unds?)\s*$",
                    r"(\d+)\s*(?:barras?|unidades?|unds?|frascos?|tubos?|piezas?)\s*(?:de\s*)?$",]
        multipack = next((m for pattern in patterns if (m := re.search(pattern, before))), None)
        if multipack is None:
            multipack = re.search(r"^\s*x\s*(\d+)\b", after)
        count = int(multipack[1]) if multipack else 1
        # "Tripack x 270 g" anuncia total; no volver a multiplicarlo por 3.
        explicit_total = bool(re.search(r"\btotal\b|\btripack\b|\bsixpack\b", before)) and multipack is None
        if explicit_total:
            count = 3 if "tripack" in before else 6 if "sixpack" in before else 1
        total = amount if explicit_total or unit == "unidad" else amount * count
        if unit == "unidad": count = int(amount)
        amounts.append((total, unit, count))
    unique = list(dict.fromkeys(amounts))
    if len(unique) == 1:
        return unique[0]
    # Dos tamaños o regalos en la misma fuente no definen una presentación
    # exacta de forma segura. No se convierte el primer número en certeza.
    return None


def extraer_atributos(texto: str, gazetteer: list[str] | None = None) -> dict:
    gazetteer = gazetteer or []
    lines = [line.strip() for line in str(texto).splitlines() if line.strip()]
    if not lines:
        lines = [str(texto)]
    marca = _extraer_marca("\n".join(lines), gazetteer)
    # Nombre, presentación y contenido declarados preceden descripciones.
    preferred = lines[:1] + [line for line in lines[1:] if re.match(r"(?i)^(?:contenido|presentaci[oó]n|ml_peso|ml_volumen|ml_contenido)", line)] + lines[1:]
    # Diferenciar el conteo de barras del peso por barra. Tomar una declaración
    # explícita N x peso al inicio de una descripción antes de un peso aislado.
    found = None
    for line in preferred:
        value = _contenido_linea(line[:180])
        if not value:
            continue
        if found is None or (found[1] == "unidad" and value[1] != "unidad"):
            found = value
        if value[1] != "unidad" and value[2] > 1:
            found = value
            break
    amount, unit, count = found if found else (None, None, None)
    first = normalizar_texto(lines[0])
    # La ficha puede declarar cantidad de unidades sin peso; solo inferir
    # empaque al tener una señal explícita, conservando el total del nombre.
    pack = re.search(r"\b(?:pack\s*)?x\s*(\d+)\b(?!\s*(?:g|ml|kg|l)\b)|\b(\d+)\s*(?:barras?|unidades?|unds?|frascos?)\b", first)
    count_name = int(next(g for g in pack.groups() if g)) if pack else (3 if "tripack" in first else 6 if "sixpack" in first else None)
    if found and count == 1 and count_name and count_name > 1:
        # Contenido obtenido de ficha suele ser por unidad; si el nombre no
        # tiene cantidad de masa/volumen y sí paquete, multiplicar ficha.
        nombre_medida = _contenido_linea(lines[0])
        if (not nombre_medida or nombre_medida[1] == "unidad") and unit != "unidad" and any(
                re.match(r"(?i)^contenido\s*:", ln) and _contenido_linea(ln) == found for ln in lines):
            amount *= count_name
        count = count_name
    if unit == "unidad" and count_name and count_name > amount:
        amount = count = count_name
    oferta = re.search(r"\b(?:lleve|pack|duo)\s*(\d+)\b|\b(\d+)\s*(?:x\s*1|precio especial)\b", first)
    if oferta and count == 1:
        unidades = int(oferta.group(1) or oferta.group(2))
        if 1 < unidades <= 20:
            count = unidades
            # Una oferta 2x1 puede declarar el tamaño de una unidad o el total.
            # Sin desglose se omite la magnitud en vez de inventar el peso.
            amount = unit = None
    if "+" in lines[0] and len(re.findall(r"\d+\s*(?:g|ml)\b", first)) < 2:
        amount = unit = count = None
    variante_text = first
    # Se agregan solo campos específicos, nunca todos los beneficios de una
    # descripción: "no usar con ..." no es una variante del producto.
    for line in lines[1:]:
        if re.match(r"(?i)^(?:variante|sabor|fragancia|aroma|color|ml_color|concentraci[oó]n|talla|ml_linea)\s*:", line):
            variante_text += " " + normalizar_texto(line.split(":", 1)[1])
    variante_text = re.sub(r"\bstrenght\b", "strength", variante_text)
    variante_text = re.sub(r"\bsports\b", "sport", variante_text)
    variants = []
    for variant in _VARIANTES:
        if re.search(r"\b" + re.escape(variant) + r"\b", variante_text):
            variants.append(variant)
    aliases = {"woman":"women", "mujer":"women", "femenino":"women", "hombre":"men", "masculino":"men",
               "blanca":"blanco", "negra":"negro", "roja":"rojo", "clasico":"classic", "cool wade":"cool wave",
               "sensible":"sensitive", "vainilla":"vanilla", "almendras":"almendra"}
    aliases.update({"rollon":"roll on","extreme":"xtreme","spray":"aerosol"})
    variants = {aliases.get(v, v) for v in variants}
    # Separar la línea o fragancia de los descriptores genéricos de formato.
    # Cuando hay una variante específica, el formato se contrasta aparte.
    genericos = {"barra", "crema", "antitranspirante", "antibacterial", "humectante"}
    if variants - genericos:
        variants -= genericos
    if "sport" in variants:
        variants.discard("active")
    variants = sorted(variants)
    # Frases largas absorben sus componentes, p.ej. sport strength vs sport.
    variants = [v for v in variants if not any(v != other and re.search(r"\b"+re.escape(v)+r"\b", other) for other in variants)]
    concentrations = re.findall(r"\b\d+(?:\.\d+)?\s*%", variante_text)
    variants.extend(sorted(set(concentrations)))
    return {"marca": marca, "contenido_total": amount, "unidad": unit,
            "unidades_empaque": count, "variante": " | ".join(variants) or None}


def preparar_corpus(rows: list[dict]):
    docs = [texto_documento(row) for row in rows]
    gazetteer = construir_gazetteer(rows)
    attrs = [{"id_anuncio": row["id_anuncio"], **extraer_atributos(doc, gazetteer)} for row, doc in zip(rows, docs)]
    return docs, attrs, gazetteer


class IndiceBusqueda:
    """TF-IDF coseno y BM25(k1=1.5,b=.75), ambos sobre CSR.

    Ajuste una sola vez durante build_artifacts.py; serialización joblib.
    TF-IDF usa unigramas/bigramas, min_df=1, max_df=1, sublinear_tf=True.
    No se usan EAN, SKU ni metadatos de identidad en ningún vectorizador.
    """
    def __init__(self, docs: list[str], rows: list[dict] | None = None):
        self.docs = list(docs)
        self.rows = rows if rows is not None else [{"id_anuncio": str(i)} for i in range(len(docs))]
        if len(self.rows) != len(docs):
            raise ValueError("docs y rows deben tener la misma longitud")
        if not docs or not any(tokenizar(d) for d in docs):
            raise ValueError("El corpus no contiene términos indexables")
        self.vectorizador = TfidfVectorizer(tokenizer=tokenizar, token_pattern=None, lowercase=False,
                                           ngram_range=(1, 2), min_df=1, max_df=1.0, sublinear_tf=True, dtype=np.float32)
        self.matriz = self.vectorizador.fit_transform(self.docs).tocsr()
        self.vectorizador_caracteres = TfidfVectorizer(preprocessor=normalizar_texto, analyzer="char_wb",
                                                      ngram_range=(3, 5), min_df=2 if len(docs) >= 5 else 1,
                                                      sublinear_tf=True, dtype=np.float32)
        self.matriz_caracteres = self.vectorizador_caracteres.fit_transform(self.docs).tocsr()
        self.vectorizador_conteos = CountVectorizer(tokenizer=tokenizar, token_pattern=None, lowercase=False,
                                                   ngram_range=(1, 1), dtype=np.float32)
        conteos = self.vectorizador_conteos.fit_transform(self.docs).tocsr()
        self.vocabulario = set(self.vectorizador_conteos.vocabulary_)
        self.frecuencias = dict(zip(self.vectorizador_conteos.get_feature_names_out(), np.asarray(conteos.sum(axis=0)).ravel().tolist()))
        self._por_longitud = defaultdict(list)
        for word in sorted(self.vocabulario):
            self._por_longitud[len(word)].append(word)
        lengths = np.asarray(conteos.sum(axis=1)).ravel()
        avg = float(lengths.mean()) or 1.0
        n = conteos.shape[0]
        df = np.bincount(conteos.indices, minlength=conteos.shape[1])
        idf = np.log(1 + (n - df + .5) / (df + .5)).astype(np.float32)
        bm = conteos.copy()
        filas = np.repeat(np.arange(n), np.diff(bm.indptr))
        norm = 1.5 * (1 - .75 + .75 * lengths[filas] / avg)
        bm.data = (idf[bm.indices] * bm.data * 2.5 / (bm.data + norm)).astype(np.float32)
        self.matriz_bm25 = bm
        # Una fila por término, con los anuncios y pesos en los que aparece.
        self.invertidos = {"tfidf": self.matriz.T.tocsr(), "bm25": bm.T.tocsr()}
        self.parametros = {"tfidf": {"ngram_range": [1,2], "min_df": 1, "max_df": 1.0, "sublinear_tf": True},
                           "bm25": {"k1": 1.5, "b": .75, "ngram_range": [1,1]},
                           "caracteres": {"ngram_range": [3,5], "min_df": 2 if len(docs)>=5 else 1}}

    def _consulta(self, consulta, estrategia):
        strategy = estrategia.casefold().replace("-", "").replace("_", "")
        if strategy in {"tfidf", "coseno", "tfidfcoseno"}:
            return "tfidf", self.vectorizador, self.vectorizador.transform([consulta])
        if strategy == "bm25":
            query = self.vectorizador_conteos.transform([consulta])
            query.data[:] = 1  # términos repetidos no amplifican la consulta
            return "bm25", self.vectorizador_conteos, query
        raise ValueError("Estrategia no reconocida. Usa tfidf o bm25.")

    def buscar(self, consulta: str, estrategia: str = "tfidf", k: int = 5, indices=None) -> list[dict]:
        if k <= 0 or not tokenizar(consulta):
            return []
        nombre, _, query = self._consulta(consulta, estrategia)
        allowed = None if indices is None else set(map(int, indices))
        if allowed and (min(allowed) < 0 or max(allowed) >= len(self.docs)):
            raise IndexError("Índice de anuncio fuera del corpus")
        # q e índice son CSR. Solo se recorren listas de términos presentes en q.
        scores = (query @ self.invertidos[nombre]).tocsr()
        candidatos = [(int(i), float(v)) for i, v in zip(scores.indices, scores.data)
                      if v > 0 and np.isfinite(v) and (allowed is None or i in allowed)]
        ranked = sorted(candidatos, key=lambda p: (-p[1], str(self.rows[p[0]].get("id_anuncio", p[0]))))[:int(k)]
        return [{"id_anuncio": self.rows[i].get("id_anuncio", str(i)), "indice": i, "puntaje": v} for i, v in ranked]

    def explicar(self, consulta, estrategia, indice):
        """Descompone el puntaje, incluyendo términos sin coincidencia o fuera del índice."""
        if not 0 <= indice < len(self.docs):
            raise IndexError("Índice de anuncio fuera del corpus")
        nombre, vec, query = self._consulta(consulta, estrategia)
        pesos = dict(zip(query.indices, query.data))
        invertido = self.invertidos[nombre]
        ficha = self.matriz if nombre == "tfidf" else self.matriz_bm25
        pesos_doc = dict(zip(ficha[indice].indices, ficha[indice].data))
        partes = []
        for termino in dict.fromkeys(vec.build_analyzer()(consulta)):
            j = vec.vocabulary_.get(termino)
            df = int(invertido.indptr[j+1]-invertido.indptr[j]) if j is not None else 0
            peso_q, peso_d = float(pesos.get(j, 0)), float(pesos_doc.get(j, 0))
            partes.append({"término": termino, "anuncios": df, "peso consulta": peso_q,
                           "peso anuncio": peso_d, "aporte": peso_q*peso_d})
        return sorted(partes, key=lambda p: -p["aporte"])

    def diagnostico_frecuencia(self, minimos=(1, 2, 3, 5)):
        """Simula la poda del vocabulario sin modificar el índice."""
        inv = self.invertidos["tfidf"]
        nombres = self.vectorizador.get_feature_names_out()
        df = np.diff(inv.indptr)
        return [{"min_df": minimo, "rasgos": int((df >= minimo).sum()),
                 "descartados": int((df < minimo).sum()),
                 "unigramas_perdidos": sum(1 for t in nombres[df < minimo] if " " not in t),
                 "entradas_no_nulas": int(df[df >= minimo].sum())} for minimo in minimos]

    def corregir(self, consulta: str, gazetteer: list[str] | None = None) -> str:
        """Distancia <=1 en 4–6 letras y <=2 en >=7; desempate por frecuencia.

        No cambia términos válidos, marcas, stopwords, números o unidades.
        Requiere distancia relativa <=.30 y un candidato único con mejor
        (distancia, frecuencia). Ambigüedades empatadas quedan intactas.
        """
        protected = STOPWORDS | MODIFICADORES_PROTEGIDOS | {"g", "kg", "mg", "ml", "l", "x", "unidad", "unidades"}
        brands = {w for brand in gazetteer or [] for w in tokenizar(brand, False)}
        def fix(match):
            original = match[0]
            word = _sin_tildes(original)
            if word in self.vocabulario or word in protected or word in brands or len(word) < 4 or not word.isalpha():
                return original
            # Una única inversión contigua (rexnoa) se considera una edición.
            transpuestas = {word[:i]+word[i+1]+word[i]+word[i+2:] for i in range(len(word)-1)}
            limit = 1 if len(word) < 7 else 2
            candidates = []
            for length in range(len(word)-limit, len(word)+limit+1):
                for candidate in self._por_longitud.get(length, []):
                    if not candidate.isalpha():
                        continue
                    distance = 1 if candidate in transpuestas else distancia_levenshtein(word, candidate, limit)
                    if distance <= limit and distance / max(len(word),len(candidate)) <= .30:
                        candidates.append((distance, -self.frecuencias[candidate], candidate))
            candidates.sort()
            if not candidates or (len(candidates)>1 and candidates[0][:2]==candidates[1][:2]):
                return original
            replacement = candidates[0][2]
            return replacement.upper() if original.isupper() else replacement.capitalize() if original.istitle() else replacement
        return re.sub(r"[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+", fix, str(consulta))

    def estadisticas(self) -> dict:
        def stats(matrix):
            size = matrix.shape[0] * matrix.shape[1]
            return {"anuncios": matrix.shape[0], "dimension": matrix.shape[1], "vocabulario": matrix.shape[1],
                    "nnz": matrix.nnz, "proporcion_no_cero": matrix.nnz / size if size else 0,
                    "bytes_csr": int(matrix.data.nbytes+matrix.indices.nbytes+matrix.indptr.nbytes)}
        return {"tfidf": stats(self.matriz), "bm25": stats(self.matriz_bm25),
                "caracteres": stats(self.matriz_caracteres), "parametros": self.parametros}


def impacto_vocabulario(rows: list[dict]) -> list[dict]:
    originales = [" ".join(str(r.get(k) or "") for k in ("nombre_original", "presentacion_original", "descripcion_original", "descripcion_adicional")) for r in rows]
    permitidos = [texto_documento(r) for r in rows]
    result = []
    def registrar(paso, secuencias):
        vocab, cantidad = set(), 0
        for palabras in secuencias:
            vocab.update(palabras)
            cantidad += len(palabras)
        previo = result[-1]["vocabulario"] if result else len(vocab)
        result.append({"paso": paso, "vocabulario": len(vocab), "cambio": len(vocab)-previo, "tokens": cantidad})
    registrar("1. Campos originales sin ficha", (x.split() for x in originales))
    registrar("2. HTML a texto visible", (limpiar_html(x).split() for x in originales))
    registrar("3. Ficha permitida, sin códigos ni repeticiones", (x.split() for x in permitidos))
    valores = permitidos
    for paso, transformar in [
        ("4. Unicode NFKD", lambda x: unicodedata.normalize("NFKD",x)),
        ("5. Sin tildes", lambda x: "".join(c for c in x if not unicodedata.combining(c))),
        ("6. Minúsculas", str.casefold),
        ("7. Decimales y unidades", _medidas),
        ("8. Puntuación", _puntuacion),
    ]:
        valores = [transformar(x) for x in valores]
        registrar(paso, (x.split() for x in valores))
    registrar("9. Tokenización", (tokenizar(x, False) for x in permitidos))
    unigrams = [tokenizar(x) for x in permitidos]
    registrar("10. Stopwords revisadas", unigrams)
    registrar("11. Unigramas y bigramas", (t + [" ".join(p) for p in zip(t,t[1:])] for t in unigrams))
    return result


def estadisticas_corpus(rows: list[dict], docs: list[str] | None = None) -> dict:
    docs = docs if docs is not None else [texto_documento(r) for r in rows]
    lengths = [len(tokenizar(doc, False)) for doc in docs]
    raw = [" ".join(str(row.get(k) or "") for k in ["nombre_original", "descripcion_original", "descripcion_adicional", "texto_original"]) for row in rows]
    duplicates = Counter(normalizar_texto(row.get("nombre_original", "")) for row in rows)
    english = re.compile(r"\b(?:body wash|for men|for women|shower|fresh|cool|sport|dry|skin|stick|strength)\b", re.I)
    return {"anuncios": len(rows), "por_comercio": dict(Counter(r["comercio"] for r in rows)),
            "sin_descripcion": sum(not limpiar_html(r.get("descripcion_original")) and not limpiar_html(r.get("descripcion_adicional")) for r in rows),
            "texto_muy_corto_menos_5_tokens": sum(n<5 for n in lengths),
            "con_html": sum(bool(re.search(r"<[^>]+>", x)) for x in raw),
            "con_emoji": sum(any(ord(c)>=0x1F300 for c in x) for x in raw),
            "con_indicios_ingles": sum(bool(english.search(x)) for x in docs),
            "criterio_idioma": "Indicador léxico, no identificación automática de idioma; nombres comerciales ingleses cuentan.",
            "nombres_duplicados_grupos": sum(v>1 for v in duplicates.values()),
            "anuncios_con_nombre_duplicado": sum(v for v in duplicates.values() if v>1),
            "vocabulario": len({t for d in docs for t in tokenizar(d)}),
            "longitudes_tokens": lengths,
            "longitud_percentiles": {str(p):float(np.percentile(lengths,p)) if lengths else 0 for p in [0,25,50,75,95,100]},
            "campos_texto": ["nombre_original", "presentacion_original", "descripcion_original", "descripcion_adicional", "ficha con lista positiva"],
            "procesamiento": "HTML visible; Unicode sin tildes; minúsculas; decimales/unidades; stopwords sin quitar sin/con/para/no; unigramas/bigramas. Sin stemming ni lematización."}


# Emparejamiento, temas y evaluación.
import csv as _csv
import math as _math
import re as _re
from collections import Counter as _Counter, defaultdict as _defaultdict
from itertools import combinations as _combinations
from pathlib import Path as _Path
import numpy as _np
from sklearn.cluster import KMeans as _KMeans
from sklearn.feature_extraction.text import TfidfVectorizer as _TfidfVectorizer


def _registros_revision(filas):
    if isinstance(filas, (str, _Path)):
        with open(filas, encoding="utf-8-sig", newline="") as entrada:
            return list(_csv.DictReader(entrada))
    if hasattr(filas, "to_dict"):
        return filas.to_dict(orient="records")
    return [dict(fila) for fila in filas]


def _faltante_revision(valor):
    return valor is None or (isinstance(valor, (float, _np.floating)) and _math.isnan(valor)) or str(valor).strip() == ""


def _clave_par(a, b):
    return tuple(sorted((str(a), str(b))))


def _texto_para_modelo(texto):
    """Normalización común y defensa adicional ante identificadores en las fichas.

    Los identificadores se usan para enlazar salidas, nunca para representar texto.
    Se eliminan códigos etiquetados y secuencias de 8 o más dígitos antes de TF-IDF.
    """
    texto = str(texto or "")
    texto = _re.sub(
        r"(?i)\b(?:ean|gtin|sku|upc|codigo\s+de\s+barras|código\s+de\s+barras|"
        r"invima|registro\s+sanitario)\s*[:#=-]?\s*[A-Za-z0-9.-]+", " ", texto
    )
    texto = _re.sub(r"(?<!\d)\d{8,}(?!\d)", " ", texto)
    return normalizar_texto(texto)


def _firma_atributos(atributos):
    """Una firma incompleta no demuestra igualdad: se abstiene de proponer un par."""
    marca = atributos.get("marca")
    variante = atributos.get("variante")
    unidad = atributos.get("unidad")
    cantidad = atributos.get("contenido_total")
    empaque = atributos.get("unidades_empaque")
    if any(_faltante_revision(v) for v in (marca, variante, unidad, cantidad, empaque)):
        return None
    try:
        cantidad, empaque = float(cantidad), float(empaque)
    except (ValueError, TypeError):
        return None
    if not (_math.isfinite(cantidad) and cantidad > 0 and _math.isfinite(empaque) and empaque > 0 and empaque.is_integer()):
        return None
    # Las unidades deben venir ya normalizadas por extraer_atributos.
    unidad = {"ml": "mL", "g": "g", "unidad": "unidad"}.get(str(unidad).lower())
    if unidad is None:
        return None
    return (normalizar_texto(str(marca)), normalizar_texto(str(variante)),
            round(cantidad, 6), unidad, int(empaque))


def proponer_pares(rows, docs, attrs, umbral=0.65):
    """TF-IDF de caracteres (3..5) + igualdad estricta de atributos extraídos.

    Bloquea candidatos por marca, variante, contenido, unidad y empaque; solo
    compara comercios diferentes. Cada producto matriz-vector permanece disperso.
    Con umbral=0 devuelve todos los candidatos, incluidos los de coseno cero,
    para que la evaluación de umbrales no pierda candidatos antes de medir.
    Ni EAN, SKU ni producto_comun se leen en esta función.
    """
    if not 0 <= float(umbral) <= 1:
        raise ValueError("El umbral debe estar entre 0 y 1.")
    rows, docs, attrs = list(rows), list(docs), list(attrs)
    if not (len(rows) == len(docs) == len(attrs)):
        raise ValueError("rows, docs y attrs deben tener la misma longitud.")
    if not rows:
        return []
    ids = [str(r["id_anuncio"]) for r in rows]
    if len(set(ids)) != len(ids):
        raise ValueError("El corpus debe contener un documento por anuncio.")
    por_id = {str(a["id_anuncio"]): a for a in attrs}
    if set(por_id) != set(ids):
        raise ValueError("Los atributos deben corresponder a los anuncios del corpus.")
    # Los encabezados de las fichas y el texto promocional compartido por
    # una tienda reducen la comparabilidad. Para la similitud se usa el
    # título, con formato y unidades normalizados. Las reglas usan la ficha.
    textos = [_texto_para_modelo(str(doc).split("\n", 1)[0]) for doc in docs]
    if not any(textos):
        return []
    vectorizador = _TfidfVectorizer(analyzer="char_wb", ngram_range=(3, 5),
                                  min_df=1, max_features=50000, norm="l2", dtype=_np.float32)
    try:
        matriz = vectorizador.fit_transform(textos).tocsr()
    except ValueError as error:
        if "empty vocabulary" in str(error):
            return []
        raise
    bloques = _defaultdict(list)
    for i, anuncio in enumerate(rows):
        firma = _firma_atributos(por_id[ids[i]])
        if firma is not None and not _faltante_revision(anuncio.get("comercio")):
            bloques[firma].append(i)
    pares = []
    for indices in bloques.values():
        for offset, i in enumerate(indices):
            candidatos = [j for j in indices[offset + 1:] if rows[j]["comercio"] != rows[i]["comercio"]]
            if not candidatos:
                continue
            similitudes = (matriz[candidatos] @ matriz[i].T).tocoo()
            puntajes = {int(fila): float(valor) for fila, valor in zip(similitudes.row, similitudes.data)}
            for posicion, j in enumerate(candidatos):
                formas = [set(_re.findall(r"\b(?:aerosol|spray|gel|roll ?on|liquido|barra|crema)\b", textos[z])) for z in (i,j)]
                formas = [{s.replace("spray","aerosol").replace("rollon","roll on") for s in f} for f in formas]
                if all(formas) and formas[0].isdisjoint(formas[1]):
                    continue
                puntaje = max(0.0, min(1.0, puntajes.get(posicion, 0.0)))
                if puntaje + 1e-7 >= umbral:
                    a, b = _clave_par(ids[i], ids[j])
                    pares.append({"id_anuncio_a": a, "id_anuncio_b": b,
                                  "puntaje": puntaje,
                                  "metodo": "tfidf_char_3_5_coseno_atributos_estrictos",
                                  "estado": "propuesta"})
    return sorted(pares, key=lambda p: (-p["puntaje"], p["id_anuncio_a"], p["id_anuncio_b"]))


def _ean_referencia(valor):
    if _faltante_revision(valor):
        return None
    codigo = _re.sub(r"[\s-]", "", str(valor).strip())
    if len(codigo) == 11 and codigo.isdigit():
        codigo = "0" + codigo
    if not codigo.isdigit() or len(codigo) not in (8, 12, 13, 14) or not codigo.strip("0"):
        return None
    suma = sum(int(c) * (3 if i % 2 == 0 else 1) for i, c in enumerate(reversed(codigo[:-1])))
    return codigo.zfill(14) if (-suma) % 10 == int(codigo[-1]) else None


def referencia_emparejamiento(rows):
    """Referencia separada del modelo; EAN es evidencia secundaria, no verdad automática.

    Los pares positivos/negativos principales solo incluyen anuncios comparables
    con producto_comun conocido en ambos lados y pertenecientes a distintos
    comercios. Los demás pares son desconocidos, nunca negativos por omisión.
    """
    rows = list(rows)
    comparables = [r for r in rows if not _faltante_revision(r.get("producto_comun"))]
    positivos, negativos, inconsistencias = [], [], []
    for a, b in _combinations(comparables, 2):
        if a.get("comercio") == b.get("comercio"):
            continue
        par = dict(zip(("id_anuncio_a", "id_anuncio_b"), _clave_par(a["id_anuncio"], b["id_anuncio"])))
        igual = str(a["producto_comun"]) == str(b["producto_comun"])
        (positivos if igual else negativos).append({**par, "fuente": "comparables_previos"})
        ea, eb = _ean_referencia(a.get("ean")), _ean_referencia(b.get("ean"))
        if ea and eb and ((igual and ea != eb) or (not igual and ea == eb)):
            inconsistencias.append({**par, "motivo": "EAN contradice la correspondencia previa", "ean_a": ea, "ean_b": eb})
    por_ean = _defaultdict(list)
    invalidos = []
    for row in rows:
        ean = _ean_referencia(row.get("ean"))
        if ean:
            por_ean[ean].append(row)
        elif not _faltante_revision(row.get("ean")):
            invalidos.append({"id_anuncio": str(row["id_anuncio"]), "ean": str(row["ean"]),
                              "motivo": "Formato o dígito de control GTIN inválido; requiere revisión"})
    ean_positivos = []
    for ean, anuncios in por_ean.items():
        for a, b in _combinations(anuncios, 2):
            if a.get("comercio") == b.get("comercio"):
                continue
            par = dict(zip(("id_anuncio_a", "id_anuncio_b"), _clave_par(a["id_anuncio"], b["id_anuncio"])))
            contradiccion = (not _faltante_revision(a.get("producto_comun")) and
                            not _faltante_revision(b.get("producto_comun")) and
                            str(a["producto_comun"]) != str(b["producto_comun"]))
            if not contradiccion:
                ean_positivos.append({**par, "ean": ean, "fuente": "EAN_secundario_por_revisar"})
    return {"positivos": positivos, "negativos": negativos, "ean_positivos": ean_positivos,
            "inconsistencias": inconsistencias, "ean_invalidos": invalidos,
            "n_productos_comparables": len({str(r["producto_comun"]) for r in comparables}),
            "advertencia": "Los comparables son una referencia previa; revisar sus correspondencias. EAN es evidencia secundaria por revisar, no etiqueta humana nueva."}


def evaluar_emparejamiento(pares, rows, umbrales=(0.3, 0.4, 0.5, 0.6, 0.65, 0.7, 0.8, 0.9)):
    """Mide sobre comparables conocidos; la curva es exploratoria, no test independiente."""
    referencia = referencia_emparejamiento(rows)
    positivos = {_clave_par(p["id_anuncio_a"], p["id_anuncio_b"]) for p in referencia["positivos"]}
    negativos = {_clave_par(p["id_anuncio_a"], p["id_anuncio_b"]) for p in referencia["negativos"]}
    universo = positivos | negativos
    puntajes = {}
    for par in pares:
        clave = _clave_par(par["id_anuncio_a"], par["id_anuncio_b"])
        puntajes[clave] = max(float(par["puntaje"]), puntajes.get(clave, -1.0))
    salida = []
    for umbral in umbrales:
        if not 0 <= float(umbral) <= 1:
            raise ValueError("Los umbrales deben estar entre 0 y 1.")
        propuestos = {par for par, valor in puntajes.items() if valor + 1e-7 >= umbral}
        tp, fp = len(propuestos & positivos), len(propuestos & negativos)
        fn, tn = len(positivos - propuestos), len(negativos - propuestos)
        salida.append({"umbral": float(umbral), "precision": tp / (tp + fp) if tp + fp else None,
                       "recall": tp / (tp + fn) if tp + fn else None,
                       "f1": 2 * tp / (2 * tp + fp + fn) if 2 * tp + fp + fn else None,
                       "tp": tp, "fp": fp, "fn": fn, "tn": tn,
                       "positivos_referencia": len(positivos), "negativos_referencia": len(negativos),
                       "pares_evaluados": len(universo), "propuestas": len(propuestos),
                       "propuestas_sin_etiqueta": len(propuestos - universo),
                       "evaluacion": "exploratoria_sobre_comparables_previos"})
    return salida


def elegir_umbral(curva):
    """Maximizar F1, después precisión y por último el umbral."""
    validos = [r for r in curva if r["positivos_referencia"] and r["f1"] is not None]
    return float(max(validos, key=lambda r: (r["f1"], r["precision"] or 0, r["umbral"]))["umbral"]) if validos else .65


def validar_umbral_por_producto(pares, rows, umbrales):
    """Validar solo la selección del umbral con una referencia por fuera.

    Cada par se asigna al producto del anuncio de la primera tienda en orden
    alfabético. Así cada negativo se cuenta una vez. El ajuste omite cualquier
    par con el producto reservado, independientemente de la tienda.
    """
    comparables = [r for r in rows if not _faltante_revision(r.get("producto_comun"))]
    d = {str(r["id_anuncio"]): r for r in comparables}
    scores = {_clave_par(p["id_anuncio_a"],p["id_anuncio_b"]): float(p["puntaje"]) for p in pares}
    referencia = referencia_emparejamiento(comparables)
    por_producto = _defaultdict(list)
    for clase in ("positivos", "negativos"):
        for p in referencia[clase]:
            a,b = _clave_par(p["id_anuncio_a"],p["id_anuncio_b"])
            origen = min((d[a],d[b]), key=lambda r:str(r["comercio"]))
            por_producto[str(origen["producto_comun"])].append((clase=="positivos",scores.get((a,b),-1)))
    pliegues = []
    def metricas(tp,fp,fn,tn):
        return dict(tp=tp,fp=fp,fn=fn,tn=tn,
                    precision=tp/(tp+fp) if tp+fp else None,
                    recall=tp/(tp+fn) if tp+fn else None,
                    f1=2*tp/(2*tp+fp+fn) if 2*tp+fp+fn else None)
    for producto, casos in sorted(por_producto.items()):
        ajuste = [r for r in comparables if str(r["producto_comun"]) != producto]
        umbral = elegir_umbral(evaluar_emparejamiento(pares, ajuste, umbrales))
        conteo = _Counter((real, s+1e-7 >= umbral) for real,s in casos)
        pliegues.append(dict(reservado=producto, umbral=umbral, **metricas(
            conteo[True,True], conteo[False,True], conteo[True,False], conteo[False,False])))
    return {"pliegues": pliegues, "global": metricas(*(sum(p[k] for p in pliegues) for k in ("tp","fp","fn","tn")))}


def curva_ean(pares, rows, umbrales):
    """Análisis secundario. Solo pares intertienda con dos GTIN verificables.

    Las discrepancias de GTIN se tratan como negativos provisionales. Se
    publica la curva aparte porque diferencias de registro pueden ser errores.
    """
    codigos = {r['id_anuncio']: _ean_referencia(r.get('ean')) for r in rows}
    positivos = {_clave_par(p['id_anuncio_a'], p['id_anuncio_b'])
                 for p in referencia_emparejamiento(rows)['ean_positivos']}
    salida = []
    for u in umbrales:
        estimados = {_clave_par(p['id_anuncio_a'], p['id_anuncio_b']) for p in pares
                     if p['puntaje'] >= u and codigos[p['id_anuncio_a']] and codigos[p['id_anuncio_b']]}
        tp = len(positivos & estimados)
        salida.append(dict(umbral=u, positivos=len(positivos), predichos=len(estimados), tp=tp,
                           fp=len(estimados - positivos), fn=len(positivos - estimados),
                           precision=tp/len(estimados) if estimados else None,
                           recall=tp/len(positivos) if positivos else None,
                           f1=2*tp/(len(positivos)+len(estimados)) if positivos or estimados else None))
    return salida


def resumir_cobertura_emparejamiento(pares, rows, estado=None):
    """Cuenta componentes candidatos; una conexión automática no equivale a validación."""
    anuncios = {str(r["id_anuncio"]): r for r in rows}
    comercios = {r["comercio"] for r in anuncios.values()}
    vecinos = _defaultdict(set)
    for par in pares:
        if estado is not None and par.get("estado") != estado:
            continue
        a, b = str(par["id_anuncio_a"]), str(par["id_anuncio_b"])
        if a in anuncios and b in anuncios and par.get("estado") != "rechazada":
            vecinos[a].add(b)
            vecinos[b].add(a)
    visitados, grupos = set(), []
    for inicio in sorted(vecinos):
        if inicio in visitados:
            continue
        pila, componente = [inicio], set()
        while pila:
            actual = pila.pop()
            if actual in componente:
                continue
            componente.add(actual)
            pila.extend(vecinos[actual] - componente)
        visitados |= componente
        tiendas = {anuncios[i]["comercio"] for i in componente}
        triangulo = any(len({anuncios[x]["comercio"] for x in trio}) == 3 and
                        all(b in vecinos[a] for a,b in _combinations(trio,2))
                        for trio in _combinations(componente,3))
        grupos.append({"id_grupo": len(grupos), "anuncios": sorted(componente), "comercios": sorted(tiendas),
                       "n_comercios": len(tiendas), "en_todos": tiendas == comercios and triangulo,
                       "fuera_comparables": not any(not _faltante_revision(anuncios[i].get("producto_comun")) for i in componente),
                       "multiples_anuncios_por_comercio": len(componente) != len(tiendas)})
    nuevos = [g for g in grupos if g["fuera_comparables"]]
    return {"grupos": grupos, "nuevos_en_todos": sum(g["en_todos"] for g in nuevos),
            "nuevos_en_al_menos_dos": sum(g["n_comercios"] >= 2 for g in nuevos),
            "estado_filtro": estado or "propuesta_o_validada",
            "interpretacion": "Cada componente cuenta una vez. En tres comercios se exige un triángulo completo. Las propuestas requieren validación."}


def silueta_coseno(matriz, etiquetas):
    """Silueta exacta en filas L2 con productos contra sumas de grupo.

    Suma de distancias de i a G = |G| - x_i · sum(x_j, j en G).
    Para el grupo propio se descuenta la diagonal, incluso en filas vacías.
    Se conserva una sola columna de distancias a la vez.
    """
    x = matriz.astype(np.float64).tocsr()
    etiquetas = np.asarray(etiquetas)
    n = x.shape[0]
    grupos = np.unique(etiquetas)
    if not 1 < len(grupos) < n:
        return None
    normas = np.sqrt(np.asarray(x.multiply(x).sum(axis=1)).ravel())
    x = sparse.diags(1/np.where(normas > 0, normas, 1)) @ x
    a, b = np.zeros(n), np.full(n, np.inf)
    suficientes = np.zeros(n, dtype=bool)
    for grupo in grupos:
        propia = etiquetas == grupo
        m = int(propia.sum())
        suma = np.asarray(x[propia].sum(axis=0)).ravel()
        distancia = np.maximum(m - x @ suma, 0)
        b[~propia] = np.minimum(b[~propia], distancia[~propia]/m)
        if m > 1:
            suficientes[propia] = True
            a[propia] = np.maximum(distancia[propia] - (normas[propia]==0), 0)/(m-1)
    denom = np.maximum(a,b)
    return float(np.divide(b-a, denom, out=np.zeros(n), where=suficientes & (denom>1e-12)).mean())


def _coocurrencia(centro, terminos, csc):
    """Media de Jaccard entre conjuntos de títulos de los cinco unigramas principales."""
    top = [j for j in np.argsort(-centro) if centro[j]>0 and " " not in terminos[j]][:5]
    conjuntos = [set(csc.indices[csc.indptr[j]:csc.indptr[j+1]]) for j in top]
    valores = [len(a & b)/len(a | b) for a,b in _combinations(conjuntos,2) if a or b]
    return float(np.mean(valores)) if valores else None


def temas_corpus(rows, docs, k_values=tuple(range(3, 11))):
    """K-means sobre TF-IDF disperso. K maximiza la silueta coseno.

    Las subcategorías y precios solo se leen después del ajuste para describir
    grupos y construir la tabla cruzada. Los centros K x vocabulario son pequeños;
    la matriz documentos x vocabulario nunca se convierte a densa.
    """
    rows, docs = list(rows), list(docs)
    if len(rows) != len(docs):
        raise ValueError("rows y docs deben tener la misma longitud.")
    if len(rows) < 3:
        return {"asignaciones": [], "grupos": [], "seleccion_k": [], "cruce": [],
                "k_elegido": None, "estado": "Se requieren al menos tres anuncios."}
    vectorizador = _TfidfVectorizer(tokenizer=tokenizar, token_pattern=None,
                                  lowercase=False, ngram_range=(1, 2), min_df=1,
                                  max_features=20000, dtype=_np.float32)
    try:
        # Solo títulos. Eliminar cantidades y términos comerciales repetidos
        # evita que el estilo de la ficha de cada tienda defina los grupos.
        nombres_limpios = []
        for doc in docs:
            titulo = _texto_para_modelo(str(doc).split("\n", 1)[0])
            nombres_limpios.append(" ".join(t for t in tokenizar(titulo)
                if t.isalpha() and len(t) > 1 and t not in {
                    "ml", "gr", "und", "unds", "uni", "oferta", "precio", "especial", "lleve",
                    "pague", "frasco", "frascos", "caja", "pote", "envase", "topica"}))
        matriz = vectorizador.fit_transform(nombres_limpios).tocsr()
    except ValueError as error:
        if "empty vocabulary" not in str(error):
            raise
        return {"asignaciones": [], "grupos": [], "seleccion_k": [], "cruce": [],
                "k_elegido": None, "estado": "No hay vocabulario suficiente."}
    opciones = sorted({int(k) for k in k_values if 2 <= int(k) < len(rows)})
    if not opciones:
        opciones = [2]
    seleccion, modelos = [], {}
    terminos = vectorizador.get_feature_names_out()
    csc = matriz.tocsc()
    for k in opciones:
        modelo = _KMeans(n_clusters=k, random_state=42, n_init=10, max_iter=300)
        etiquetas = modelo.fit_predict(matriz)
        grupos_reales = len(set(map(int, etiquetas)))
        silueta = silueta_coseno(matriz, etiquetas)
        coherencias = [_coocurrencia(c, terminos, csc) for c in modelo.cluster_centers_]
        validos = [v for v in coherencias if v is not None]
        seleccion.append({"k": k, "grupos_reales": grupos_reales, "silueta": silueta,
                          "jaccard_medio": float(np.mean(validos)) if validos else None,
                          "inercia": float(modelo.inertia_), "anuncios_evaluados": len(rows)})
        modelos[k] = (modelo, etiquetas, coherencias)
    validas = [r for r in seleccion if r["silueta"] is not None]
    k_elegido = max(validas, key=lambda r: (r["silueta"], -r["k"]))["k"] if validas else opciones[0]
    modelo, etiquetas, coherencias = modelos[k_elegido]
    grupos, asignaciones, cruce_contador = [], [], _Counter()
    nombres = {}
    for tema in sorted(set(map(int, etiquetas))):
        posiciones = _np.flatnonzero(etiquetas == tema)
        top = _np.argsort(modelo.cluster_centers_[tema])[::-1]
        palabras = [str(terminos[i]) for i in top if modelo.cluster_centers_[tema, i] > 0][:10]
        elegidos = []
        for palabra in palabras:
            if not any(palabra in otra or otra in palabra for otra in elegidos):
                elegidos.append(palabra)
            if len(elegidos) == 3:
                break
        nombre = " / ".join(elegidos).capitalize() or f"Tema {tema + 1}"
        # Etiquetas interpretativas a partir de términos del centroide, sin
        # consultar las secciones de las tiendas ni asignar grupos por marca.
        for ancla, etiqueta in (("talco","Talcos corporales y para pies"),
                                ("balance","Balance Clinical y cremas"),
                                ("dove","Dove y desodorantes roll-on"),
                                ("nivea","Nivea y tono natural"),
                                ("speed stick","Speed Stick y Lady Speed Stick"),
                                ("jabon","Jabones líquidos y en barra"),
                                ("yodora","Yodora y Total Control"),
                                ("arden","Antitranspirantes y líneas For Men"),
                                ("rexona","Rexona y línea Clinical"),
                                ("spray","Desodorantes en spray, gel y otros")):
            if ancla in palabras[:6]:
                nombre = etiqueta
                break
        if nombre in nombres.values():
            nombre = f"{nombre} · grupo {tema+1}"
        nombres[tema] = nombre
        precios = []
        por_comercio = _defaultdict(list)
        for i in posiciones:
            precio = rows[int(i)].get("precio")
            if not _faltante_revision(precio):
                try:
                    precio = float(precio)
                    if _math.isfinite(precio) and precio > 0:
                        precios.append(precio)
                        por_comercio[str(rows[int(i)]["comercio"])].append(precio)
                except (ValueError, TypeError):
                    pass
        grupos.append({"tema": tema, "nombre_tema": nombre, "terminos": palabras, "jaccard": coherencias[tema],
                       "n_anuncios": len(posiciones), "precio_mediano": float(_np.median(precios)) if precios else None,
                       "comercios": dict(_Counter(str(rows[int(i)]["comercio"]) for i in posiciones)),
                       "precios_por_comercio": {c: float(_np.median(p)) for c, p in por_comercio.items()},
                       "ejemplos": [{"id_anuncio": str(rows[int(i)]["id_anuncio"]),
                                     "nombre_original": rows[int(i)].get("nombre_original", ""),
                                     "comercio": rows[int(i)]["comercio"]} for i in posiciones[_np.argsort(
                                         -(matriz[posiciones] @ modelo.cluster_centers_[tema]))[:3]]]})
    for row, etiqueta in zip(rows, etiquetas):
        tema = int(etiqueta)
        asignaciones.append({"id_anuncio": str(row["id_anuncio"]), "tema": tema, "nombre_tema": nombres[tema]})
        cruce_contador[(tema, str(row["comercio"]), str(row.get("subcategoria") or "Sin subcategoría"))] += 1
    cruce = [{"tema": tema, "nombre_tema": nombres[tema], "comercio": comercio,
              "subcategoria": subcategoria, "n_anuncios": cantidad}
             for (tema, comercio, subcategoria), cantidad in sorted(cruce_contador.items())]
    return {"asignaciones": asignaciones, "grupos": grupos, "seleccion_k": seleccion, "cruce": cruce,
            "k_elegido": k_elegido, "estado": "calculado", "dimension": list(matriz.shape),
            "nnz": int(matriz.nnz), "densidad": matriz.nnz / max(1, matriz.shape[0] * matriz.shape[1]),
            "criterio": "Mayor silueta coseno en todo el corpus. En empate se elige el menor K. El Jaccard medio describe la coocurrencia de los cinco unigramas principales por grupo."}


def _etiqueta_binaria(valor):
    if _faltante_revision(valor):
        return None
    if str(valor).strip().lower() in ("validada", "validado"):
        return 1
    if str(valor).strip().lower() in ("rechazada", "rechazado"):
        return 0
    try:
        numero = float(valor)
    except (TypeError, ValueError) as error:
        raise ValueError(f"La etiqueta debe ser 0, 1 o quedar vacía: {valor!r}") from error
    if numero not in (0, 1):
        raise ValueError(f"La etiqueta debe ser 0, 1 o quedar vacía: {valor!r}")
    return int(numero)


def metricas_busqueda(filas):
    """P@5 y RR@5 por consulta; MRR@5 como media, solo con revisión completa.

    Si una consulta recupera menos de cinco anuncios, P@5 conserva denominador 5.
    Una fila sin id_anuncio y sin posición representa explícitamente cero resultados.
    No se imputan etiquetas ni se omiten consultas pendientes del promedio final.
    """
    grupos = _defaultdict(list)
    for fila in _registros_revision(filas):
        grupos[(str(fila["consulta"]), str(fila["estrategia"]))].append(fila)
    # El ranking ideal se comparte entre estrategias y se limita a los
    # anuncios juzgados en la unión de sus cinco primeros resultados.
    pool, incompletas, contradictorias = _defaultdict(dict), set(), set()
    por_consulta = []
    for (consulta, estrategia), resultados in sorted(grupos.items()):
        resultados_validos, posiciones = [], set()
        for fila in resultados:
            if _faltante_revision(fila.get("id_anuncio")):
                continue
            try:
                posicion_float = float(fila["posicion"])
                posicion = int(posicion_float)
            except (ValueError, TypeError, KeyError) as error:
                raise ValueError("Cada resultado requiere una posición entera.") from error
            if posicion != posicion_float or posicion < 1:
                raise ValueError("Las posiciones deben ser enteros positivos.")
            if posicion > 5:
                continue
            if posicion in posiciones:
                raise ValueError("Hay posiciones duplicadas para una consulta y estrategia.")
            posiciones.add(posicion)
            etiqueta = _etiqueta_binaria(fila.get("relevante"))
            anuncio = str(fila["id_anuncio"])
            if etiqueta is None:
                incompletas.add(consulta)
            elif anuncio in pool[consulta] and pool[consulta][anuncio] != etiqueta:
                contradictorias.add(consulta)
            else:
                pool[consulta][anuncio] = etiqueta
            resultados_validos.append((posicion, etiqueta))
        pendientes = sum(etiqueta is None for _, etiqueta in resultados_validos)
        relevantes = [pos for pos, etiqueta in resultados_validos if etiqueta == 1]
        por_consulta.append({"consulta": consulta, "estrategia": estrategia,
                             "_dcg": sum(1/math.log2(p+1) for p in relevantes),
                             "precision_at_5": None if pendientes else len(relevantes) / 5,
                             "rr_at_5": None if pendientes else (1 / min(relevantes) if relevantes else 0.0),
                             "mrr_at_5": None if pendientes else (1 / min(relevantes) if relevantes else 0.0),
                             "recuperados": len(resultados_validos),
                             "revisados": len(resultados_validos) - pendientes, "pendientes": pendientes,
                             "estado": "pendiente_revision" if pendientes else "completa"})
    for registro in por_consulta:
        q = registro["consulta"]
        ganancia = registro.pop("_dcg")
        ideal = sum(1/math.log2(p+1) for p in range(1, min(5,sum(pool[q].values()))+1))
        registro["ndcg_at_5"] = None if q in incompletas or q in contradictorias else (ganancia/ideal if ideal else 0.0)
    resumen = []
    for estrategia in sorted({r["estrategia"] for r in por_consulta}):
        resultados = [r for r in por_consulta if r["estrategia"] == estrategia]
        completas = all(r["estado"] == "completa" for r in resultados)
        resumen.append({"estrategia": estrategia, "n_consultas": len(resultados),
                        "consultas_pendientes": sum(r["estado"] != "completa" for r in resultados),
                        "precision_at_5": float(_np.mean([r["precision_at_5"] for r in resultados])) if completas else None,
                        "mrr_at_5": float(_np.mean([r["rr_at_5"] for r in resultados])) if completas else None,
                        "ndcg_at_5": float(_np.mean([r["ndcg_at_5"] for r in resultados])) if all(r["ndcg_at_5"] is not None for r in resultados) else None,
                        "estado": "completa" if completas else "pendiente_revision"})
    return {"por_consulta": por_consulta, "resumen": resumen, "contradicciones": sorted(contradictorias),
            "estado": "completa" if resumen and all(r["estado"] == "completa" for r in resumen) else "pendiente_revision"}


def evaluar_atributos_manual(filas, atributos=("marca", "contenido_total", "unidad", "unidades_empaque", "variante")):
    """Esquema CSV: atributo_predicho, atributo_real (referencia humana).

    La referencia vacía queda pendiente. Usar __AUSENTE__ para marcar ausencia
    revisada. Una cifra de exactitud solo describe los campos efectivamente revisados.
    """
    filas = _registros_revision(filas)
    resumen, errores = [], []
    for atributo in atributos:
        aciertos = revisados = 0
        for fila in filas:
            esperado = fila.get(atributo + "_real", fila.get(atributo + "_manual", fila.get(atributo + "_referencia")))
            if _faltante_revision(esperado):
                continue
            revisados += 1
            predicho = fila.get(atributo + "_predicho", fila.get(atributo, fila.get("pred_" + atributo)))
            if str(esperado).strip() == "__AUSENTE__":
                igual = _faltante_revision(predicho)
            elif atributo in ("contenido_total", "unidades_empaque"):
                try:
                    igual = _math.isclose(float(predicho), float(esperado), rel_tol=1e-6, abs_tol=1e-6)
                except (ValueError, TypeError):
                    igual = False
            else:
                igual = not _faltante_revision(predicho) and normalizar_texto(str(predicho)) == normalizar_texto(str(esperado))
            aciertos += int(igual)
            if not igual:
                errores.append({"id_anuncio": str(fila.get("id_anuncio", "")), "atributo": atributo,
                                "predicho": predicho, "referencia_manual": esperado})
        resumen.append({"atributo": atributo, "total": len(filas), "revisados": revisados,
                        "pendientes": len(filas) - revisados, "aciertos": aciertos,
                        "exactitud": aciertos / revisados if revisados else None,
                        "estado": "completa" if filas and revisados == len(filas) else "pendiente_revision"})
    return {"por_atributo": resumen, "errores": errores,
            "estado": "completa" if resumen and all(r["estado"] == "completa" for r in resumen) else "pendiente_revision"}


def evaluar_pares_manual(filas):
    """Precisión de la muestra revisada; usa columna equivalente (0/1)."""
    filas = _registros_revision(filas)
    revisados, aciertos, errores = 0, 0, []
    for fila in filas:
        valor = fila.get("equivalente", fila.get("correcto", fila.get("relevante")))
        if _faltante_revision(valor) and fila.get("estado") in ("validada", "rechazada"):
            valor = fila["estado"]
        etiqueta = _etiqueta_binaria(valor)
        if etiqueta is None:
            continue
        revisados += 1
        aciertos += etiqueta
        if etiqueta == 0:
            errores.append(fila)
    return {"total": len(filas), "revisados": revisados, "pendientes": len(filas) - revisados,
            "aciertos": aciertos, "precision": aciertos / revisados if revisados else None,
            "errores": errores, "estado": "completa" if filas and revisados == len(filas) else "pendiente_revision",
            "advertencia": "Muestra estratificada por puntaje: su precisión no es una estimación aleatoria insesgada de toda la categoría."}
