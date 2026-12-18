"""
Funciones de texto del comparador: construcción del corpus de anuncios,
normalización, extracción de atributos, corrección de consultas,
representación vectorial, ranking y emparejamiento.

La aplicación, el script de reconstrucción y el documento del taller usan
estas mismas funciones. Ninguna lee el EAN, el SKU ni el producto comparable
de un anuncio: esos campos solo sirven para evaluar.
"""

import re
import unicodedata
from pathlib import Path

import pandas as pd
from bs4 import BeautifulSoup
from nltk.stem.snowball import SnowballStemmer
from rapidfuzz.distance import Levenshtein

CARPETA = Path(__file__).resolve().parent


# Corpus

# La Rebaja agrega al final del nombre su código interno ("... XL SKU157455",
# "... TALLA M KIT156411"). Es un identificador del artículo, no texto del
# producto, así que se quita del documento.
PATRON_CODIGO_INTERNO = re.compile(r"\b(?:SKU|KIT)\d+\b", re.IGNORECASE)

# Párrafo que Éxito pone al inicio de algunas descripciones y que solo dice
# quién suministró el contenido ("Contenido suministrado a Almacenes Éxito
# directamente por TECNOQUIMICAS SA").
PATRON_ENCABEZADO_PROVEEDOR = re.compile(r"Contenido suministrado a Almacenes", re.IGNORECASE)

PATRON_HTML = re.compile(r"<[a-zA-Z/!][^>]*>")
PATRON_EMOJI = re.compile("[\U0001F300-\U0001FAFF☀-➿️]")

# Palabras en inglés de las líneas comerciales ("TENA for men", "pants
# discreet black"). Sirven para contar cuántos anuncios mezclan idiomas.
PALABRAS_INGLES = {"pants", "for", "men", "discreet", "black", "night", "protect",
                   "classic", "comfort", "lady", "wipes", "cream", "large",
                   "medium", "small", "advanced", "pad", "pads", "day"}

# Un documento con menos palabras que esto se considera muy corto.
MINIMO_PALABRAS = 5


def html_a_texto(texto):
    """Convierte una descripción guardada como HTML en texto plano."""
    if texto is None or not str(texto).strip():
        return ""
    sopa = BeautifulSoup(str(texto), "html.parser")
    for nodo in sopa.find_all(string=PATRON_ENCABEZADO_PROVEEDOR):
        if nodo.parent is not None:
            nodo.parent.decompose()
    plano = sopa.get_text(" ")
    plano = plano.replace("\xa0", " ")
    return re.sub(r"\s+", " ", plano).strip()


def quitar_codigos_internos(texto):
    """Quita los códigos internos (SKU, KIT) que algunas tiendas meten en el nombre."""
    if texto is None:
        return ""
    texto = PATRON_CODIGO_INTERNO.sub(" ", str(texto))
    return re.sub(r"\s+", " ", texto).strip()


def clave_comparacion(texto):
    """
    Forma mínima para comparar dos campos de texto: minúsculas, sin tildes,
    solo letras y números. Sirve para saber si la descripción repite el nombre.
    """
    texto = unicodedata.normalize("NFKD", str(texto).lower())
    texto = texto.encode("ascii", "ignore").decode()
    texto = re.sub(r"[^a-z0-9]+", " ", texto)
    return texto.strip()


def descripcion_aporta(nombre, presentacion, descripcion):
    """
    True si la descripción dice algo que no está ya en el nombre ni en la
    presentación. En La Rebaja la descripción es el mismo nombre y en Olímpica
    suele ser la segunda mitad del nombre; agregarla duplicaría las palabras.
    """
    clave_descripcion = clave_comparacion(descripcion)
    if not clave_descripcion:
        return False
    clave_nombre = clave_comparacion(f"{nombre} {presentacion}")
    return clave_descripcion not in clave_nombre


def contar_palabras(texto):
    return len(re.findall(r"\w+", str(texto)))


def construir_corpus(anuncios):
    """
    Un documento por anuncio de la categoría. Recibe la tabla anuncios con el
    nombre del comercio y devuelve el corpus con los campos de texto usados.
    El texto original de la base no se modifica.
    """
    dentro = anuncios[anuncios["en_categoria"] == 1].copy()

    corpus = pd.DataFrame({
        "anuncio_id": dentro["anuncio_id"],
        "comercio": dentro["comercio"],
        "nombre_texto": dentro["nombre_original"].apply(quitar_codigos_internos),
        "presentacion_texto": dentro["presentacion_original"].fillna("").str.strip(),
        "descripcion_texto": dentro["descripcion_original"].apply(html_a_texto),
    })
    corpus["usa_descripcion"] = [
        int(descripcion_aporta(n, p, d))
        for n, p, d in zip(corpus["nombre_texto"], corpus["presentacion_texto"],
                           corpus["descripcion_texto"])
    ]

    partes = []
    campos = []
    for _, fila in corpus.iterrows():
        piezas = [fila["nombre_texto"]]
        usados = ["nombre"]
        if fila["presentacion_texto"]:
            piezas.append(fila["presentacion_texto"])
            usados.append("presentación")
        if fila["usa_descripcion"]:
            piezas.append(fila["descripcion_texto"])
            usados.append("descripción")
        partes.append(" ".join(piezas))
        campos.append(" + ".join(usados))
    corpus["campos"] = campos
    corpus["documento"] = partes
    corpus["n_palabras"] = corpus["documento"].apply(contar_palabras)
    corpus["n_palabras_nombre"] = corpus["nombre_texto"].apply(contar_palabras)
    return corpus.reset_index(drop=True)


def describir_corpus(anuncios, corpus):
    """
    Tablas que describen el corpus: anuncios por comercio, campos usados,
    calidad del texto, longitud de los documentos y vocabulario.
    """
    resumen = (anuncios.groupby("comercio")
               .agg(anuncios=("anuncio_id", "size"),
                    en_categoria=("en_categoria", "sum"))
               .assign(excluidos=lambda t: t["anuncios"] - t["en_categoria"]))

    dentro = anuncios[anuncios["en_categoria"] == 1]
    texto_original = (dentro["nombre_original"].fillna("") + " "
                      + dentro["descripcion_original"].fillna(""))
    calidad = pd.DataFrame({
        "comercio": dentro["comercio"].values,
        "con_presentacion": (dentro["presentacion_original"].fillna("").str.strip() != "").values,
        "con_descripcion": (dentro["descripcion_original"].fillna("").str.strip() != "").values,
        "descripcion_en_html": dentro["descripcion_original"].fillna("").str.contains(PATRON_HTML).values,
        "codigo_interno_en_nombre": dentro["nombre_original"].fillna("").str.contains(PATRON_CODIGO_INTERNO).values,
        "con_emojis": texto_original.str.contains(PATRON_EMOJI).values,
    })
    calidad["descripcion_aporta"] = corpus["usa_descripcion"].astype(bool).values
    calidad["muy_corto"] = (corpus["n_palabras"] < MINIMO_PALABRAS).values
    calidad["palabras_en_ingles"] = corpus["documento"].apply(
        lambda t: bool(set(re.findall(r"[a-z]+", t.lower())) & PALABRAS_INGLES)).values
    calidad["documento_repetido"] = corpus.duplicated(
        subset=["comercio", "documento"], keep=False).values
    calidad["nombre_repetido"] = corpus.assign(
        clave=corpus["nombre_texto"].apply(clave_comparacion)).duplicated(
        subset=["comercio", "clave"], keep=False).values
    tabla_calidad = calidad.groupby("comercio").sum().T
    tabla_calidad["Total"] = tabla_calidad.sum(axis=1)

    campos = pd.crosstab(corpus["campos"], corpus["comercio"], margins=True,
                         margins_name="Total")

    longitud = (corpus.groupby("comercio")["n_palabras"]
                .describe(percentiles=[0.25, 0.5, 0.75])
                .round(1))
    longitud.loc["Total"] = corpus["n_palabras"].describe(
        percentiles=[0.25, 0.5, 0.75]).round(1)

    vocabulario = {}
    for comercio, grupo in corpus.groupby("comercio"):
        vocabulario[comercio] = len(set(re.findall(r"\w+", " ".join(grupo["documento"]).lower())))
    vocabulario["Total"] = len(set(re.findall(r"\w+", " ".join(corpus["documento"]).lower())))
    vocabulario = pd.Series(vocabulario, name="palabras_distintas").to_frame()

    return {"resumen": resumen, "campos": campos, "calidad": tabla_calidad,
            "longitud": longitud, "vocabulario": vocabulario}


def documentos_repetidos(corpus):
    """Grupos de anuncios del mismo comercio con exactamente el mismo documento."""
    repetidos = corpus[corpus.duplicated(subset=["comercio", "documento"], keep=False)]
    return repetidos.sort_values(["comercio", "documento"])[
        ["comercio", "anuncio_id", "documento"]]


# Normalización

# Formas en que los anuncios escriben cada unidad, y la forma única que se usa.
UNIDADES = {
    "ml": "ml", "mililitro": "ml", "mililitros": "ml", "cc": "ml",
    "l": "l", "lt": "l", "lts": "l", "litro": "l", "litros": "l",
    "g": "g", "gr": "g", "grs": "g", "gramo": "g", "gramos": "g",
    "kg": "kg", "kilo": "kg", "kilos": "kg",
    "und": "und", "unds": "und", "unidad": "und", "unidades": "und", "un": "und",
    "u": "und", "ud": "und", "uds": "und", "unid": "und",
}
_UNIDADES_REGEX = "|".join(sorted(UNIDADES, key=len, reverse=True))
PATRON_NUMERO_UNIDAD = re.compile(rf"(\d+(?:\.\d+)?)\s*({_UNIDADES_REGEX})\b")
# "x 30", "x30" o "X60" sin unidad: en esta categoría es el número de unidades.
PATRON_POR_CANTIDAD = re.compile(r"(?<![a-z0-9])x\s*(\d+)(?![\d.]|[a-z])")
# Talla pegada a la cantidad: "lx30", "mx20".
PATRON_TALLA_PEGADA = re.compile(r"\b(xs|s|m|l|xl|xxl)x(\d+)")
PATRON_TOKEN = re.compile(r"\d+(?:\.\d+)?[a-z]*|[a-z]+(?:/[a-z]+)?")

STEMMER = SnowballStemmer("spanish")


def leer_lista(ruta):
    """Lee un archivo de una palabra por línea; ignora las líneas que empiezan con #."""
    with open(ruta, encoding="utf-8") as archivo:
        return {linea.strip() for linea in archivo
                if linea.strip() and not linea.startswith("#")}


STOPWORDS = leer_lista(CARPETA / "recursos" / "stopwords_es.txt")


def quitar_tildes(texto):
    """Minúsculas sin tildes: "Pañal Húmedo" -> "panal humedo"."""
    texto = unicodedata.normalize("NFKD", str(texto).lower())
    return texto.encode("ascii", "ignore").decode()


def unir_numeros_y_unidades(texto):
    """
    Deja la presentación en un solo token: "400 ml" -> "400ml", "1,5 L" -> "1.5l",
    "(20 und)" y "X 20 Unds" -> "20und", "Lx30" -> "l 30und".
    Recibe texto ya en minúsculas y sin tildes.
    """
    texto = re.sub(r"(\d),(\d)", r"\1.\2", texto)
    texto = PATRON_TALLA_PEGADA.sub(r"\1 x\2", texto)
    texto = PATRON_NUMERO_UNIDAD.sub(lambda m: f" {m.group(1)}{UNIDADES[m.group(2)]} ", texto)
    texto = PATRON_POR_CANTIDAD.sub(r" \1und ", texto)
    # La "x" que queda antes de una cantidad ya unida ("x 21und") no aporta.
    texto = re.sub(r"(?<![a-z0-9])x\s+(?=\d)", " ", texto)
    return texto


def tokenizar(texto):
    """Palabras, números con su unidad ("400ml") y tallas como "g/xg"."""
    return PATRON_TOKEN.findall(texto)


def raiz(token, protegidas=frozenset()):
    """Stemming en español, salvo números, palabras protegidas (marcas) y tokens de una letra."""
    if token in protegidas or token[0].isdigit() or len(token) <= 2:
        return token
    return STEMMER.stem(token)


def normalizar(texto, protegidas=frozenset(), quitar_vacias=True, usar_raices=True):
    """
    Texto del anuncio o de la consulta -> lista de tokens normalizados.
    Los pasos son los mismos para el corpus y para la consulta del buscador.
    """
    texto = unir_numeros_y_unidades(quitar_tildes(texto))
    tokens = tokenizar(texto)
    if quitar_vacias:
        tokens = [t for t in tokens if t not in STOPWORDS]
    if usar_raices:
        tokens = [raiz(t, protegidas) for t in tokens]
    return tokens


def efecto_normalizacion(documentos, protegidas=frozenset()):
    """
    Tamaño del vocabulario y número de tokens después de cada paso, aplicados
    en orden, sobre la lista de documentos.
    """
    pasos = [
        ("Texto plano (separado por espacios)", lambda d: str(d).split()),
        ("Minúsculas", lambda d: str(d).lower().split()),
        ("Sin tildes", lambda d: quitar_tildes(d).split()),
        ("Números unidos a su unidad", lambda d: unir_numeros_y_unidades(quitar_tildes(d)).split()),
        ("Sin puntuación (tokenización)", lambda d: tokenizar(unir_numeros_y_unidades(quitar_tildes(d)))),
        ("Sin palabras vacías", lambda d: normalizar(d, protegidas, usar_raices=False)),
        ("Raíces (stemming)", lambda d: normalizar(d, protegidas)),
    ]
    filas = []
    for nombre, funcion in pasos:
        tokens = [funcion(d) for d in documentos]
        vocabulario = {t for lista in tokens for t in lista}
        filas.append({"paso": nombre,
                      "vocabulario": len(vocabulario),
                      "tokens": sum(len(lista) for lista in tokens)})
    tabla = pd.DataFrame(filas)
    tabla["cambio_vocabulario"] = tabla["vocabulario"].diff().fillna(0).astype(int)
    return tabla


# Gazetteer de marcas

# Lo que algunas tiendas agregan al campo de marca y no es parte del nombre.
PATRON_SUFIJO_MARCA = re.compile(r"\bmarca exclusiva?\b")

# Distancia de Levenshtein normalizada (0 = iguales, 1 = nada en común) por
# debajo de la cual dos marcas candidatas se consideran la misma.
UMBRAL_MARCAS = 0.2


def limpiar_marca(marca):
    """"PERSONAL CHOICE MARCA EXCLUSIV" -> "personal choice"; "Tena" -> "tena"."""
    clave = clave_comparacion(marca)
    clave = PATRON_SUFIJO_MARCA.sub(" ", clave + " ")
    clave = re.sub(r"\bmarca exclusiv\b", " ", clave)
    return re.sub(r"\s+", " ", clave).strip()


def contiene_palabras(texto, frase):
    """True si la frase aparece en el texto como palabras completas."""
    return re.search(rf"\b{re.escape(frase)}\b", texto) is not None


def construir_gazetteer_marcas(anuncios, umbral=UMBRAL_MARCAS):
    """
    Lista de marcas construida con el corpus, a partir del campo de marca que
    publica cada tienda. Primero se unifican las variantes de escritura:

    - dos marcas se unen si su distancia de Levenshtein normalizada es menor o
      igual al umbral ("plenitud" y "plenitut");
    - una marca de varias palabras que contiene a otra marca se une a ella
      ("rely expert" -> "rely", "lights tena" -> "tena").

    Después se conservan solo las marcas que aparecen escritas en el nombre de
    algún anuncio: el campo a veces trae el vendedor ("mundo bebe") o el
    fabricante ("productos familia sa"), que no sirven para leer la marca en el
    texto. Devuelve una fila por variante.
    """
    dentro = anuncios[anuncios["en_categoria"] == 1]
    nombres = [clave_comparacion(quitar_codigos_internos(n)) for n in dentro["nombre_original"]]
    conteo = dentro["marca"].fillna("").apply(limpiar_marca).value_counts()
    conteo = conteo[conteo.index != ""]

    # Las más cortas primero: así "rely" ya existe cuando llega "rely expert".
    variantes = sorted(conteo.index, key=lambda m: (len(m.split()), len(m)))
    unificada = {}
    canonicas = []
    for marca in variantes:
        destino = None
        for canonica in canonicas:
            parecidas = Levenshtein.normalized_distance(marca, canonica) <= umbral
            contenida = len(marca.split()) > 1 and contiene_palabras(marca, canonica)
            if parecidas or contenida:
                destino = canonica
                break
        if destino is None:
            canonicas.append(marca)
            destino = marca
        unificada[marca] = destino

    gazetteer = pd.DataFrame({
        "variante": variantes,
        "marca_unificada": [unificada[v] for v in variantes],
        "anuncios_campo_marca": [int(conteo[v]) for v in variantes],
        "anuncios_con_variante_en_nombre": [sum(contiene_palabras(n, v) for n in nombres)
                                            for v in variantes],
    })
    en_nombre = gazetteer.groupby("marca_unificada")["anuncios_con_variante_en_nombre"].transform("sum")
    gazetteer["en_gazetteer"] = en_nombre > 0
    return gazetteer.sort_values(["en_gazetteer", "anuncios_campo_marca"],
                                 ascending=False).reset_index(drop=True)


def palabras_de_marcas(gazetteer):
    """Palabras que forman las marcas del gazetteer: no se les aplica stemming."""
    marcas = gazetteer.loc[gazetteer["en_gazetteer"], "marca_unificada"].unique()
    return frozenset(p for m in marcas for p in m.split())


# Extracción de atributos
#
# Cada atributo se busca primero en el nombre del anuncio y, solo si no
# aparece allí, en el encabezado de la descripción: la primera frase, antes de
# "Características", que en Éxito suele repetir el producto ("PAÑAL CONTENT
# (9 und)" tiene como descripción "Pañal Ultrasec Talla L Características ...").
# El resto de la descripción habla de otras cosas y no se usa.

PATRON_FIN_ENCABEZADO = re.compile(
    r"caracteristicas(?: del producto)?|descripcion|beneficios|producto\s*:|modo de uso")
MAXIMO_PALABRAS_ENCABEZADO = 25


def texto_para_reglas(texto):
    """Minúsculas, sin tildes ni códigos internos y con un espacio entre palabras."""
    texto = quitar_tildes(quitar_codigos_internos(texto))
    return re.sub(r"\s+", " ", texto).strip()


def encabezado_descripcion(descripcion):
    """Primera frase de la descripción, hasta "Características" o 25 palabras."""
    texto = texto_para_reglas(descripcion)
    # Si la descripción empieza con un rótulo ("Descripción Pañal Tena Slip
    # Talla L x 44 Und ...", "Producto: Absorbente ..."), se quita el rótulo
    # para no quedarse con un encabezado vacío.
    while (inicio := PATRON_FIN_ENCABEZADO.match(texto)):
        texto = texto[inicio.end():].lstrip(" :.-")
    corte = PATRON_FIN_ENCABEZADO.search(texto)
    if corte:
        texto = texto[:corte.start()]
    return " ".join(texto.split()[:MAXIMO_PALABRAS_ENCABEZADO])


def fuentes_de_texto(doc):
    """Textos en los que se buscan los atributos de un documento del corpus, en orden."""
    descripcion = doc.descripcion_texto if doc.usa_descripcion else ""
    return [("nombre", texto_para_reglas(doc.nombre_texto)),
            ("descripcion", encabezado_descripcion(descripcion))]


def primera_fuente(fuentes, funcion):
    """Aplica la función a cada fuente en orden y devuelve (valor, nombre de la fuente)."""
    for nombre, texto in fuentes:
        if texto:
            valor = funcion(texto)
            if valor is not None:
                return valor, nombre
    return None, None


def variantes_de_marca(gazetteer):
    """Variante escrita -> marca unificada, solo para las marcas del gazetteer."""
    dentro = gazetteer[gazetteer["en_gazetteer"]]
    return dict(zip(dentro["variante"], dentro["marca_unificada"]))


def extraer_marca(texto, variantes):
    """
    Marca unificada: la variante del gazetteer que aparece primero en el texto
    (si dos empiezan en el mismo lugar, la más larga). None si no hay ninguna.
    """
    texto = clave_comparacion(texto)
    mejor = None
    for variante, unificada in variantes.items():
        m = re.search(rf"\b{re.escape(variante)}\b", texto)
        if m and (mejor is None or (m.start(), -len(variante)) < mejor[0]):
            mejor = ((m.start(), -len(variante)), unificada)
    return mejor[1] if mejor else None


# Cantidad: contenido, unidad y paquetes
#
# En esta categoría el contenido casi siempre es un número de unidades
# (pañales, toallas); las cremas vienen en mL. Los patrones se prueban en este
# orden y gana el primero que coincide, así "x 20 ml" es contenido en mL y no
# 20 unidades.
PATRONES_CANTIDAD = [
    ("N ml", re.compile(r"(\d+(?:\.\d+)?)\s*(?:ml|cc)\b"), "mL", 1),
    ("N litros", re.compile(r"(\d+(?:\.\d+)?)\s*(?:l|lt|litros?)\b"), "mL", 1000),
    ("N gramos", re.compile(r"(\d+(?:\.\d+)?)\s*(?:g|gr|grs|gramos?)\b"), "g", 1),
    ("(N und)", re.compile(r"\(\s*(\d+)\s*und\s*\)"), "unidad", 1),
    ("N und", re.compile(r"(\d+)\s*(?:und|unds|unidades|unidad|unid|un|u)\b"), "unidad", 1),
    ("x N", re.compile(r"(?:\b|(?<=[a-z]))x\s*(\d+)\b"), "unidad", 1),
    ("por N", re.compile(r"\bpor\s+(\d+)\b"), "unidad", 1),
    ("caja de N", re.compile(r"\b(?:box of|caja de)\s+(\d+)\b"), "unidad", 1),
    # "Pañal Tena Slip Talla L 21"; no aplica a "3 en 1" de las toallas húmedas.
    ("N al final del nombre", re.compile(r"(?<!en )\b(\d+)$"), "unidad", 1),
]

# Paquetes que se venden juntos: "se envian 3 pacas cada una de 30u",
# "dos paquetes de 30". Se buscan en todo el texto del anuncio, porque Éxito
# lo dice al final de la descripción.
NUMEROS_ESCRITOS = {"una": 1, "uno": 1, "dos": 2, "tres": 3, "cuatro": 4,
                    "cinco": 5, "seis": 6}
PATRON_PAQUETES = re.compile(
    r"\b(\d+|una|uno|dos|tres|cuatro|cinco|seis)\s+(?:pacas?|paquetes?)\b")

# "Pack x 3 de 200 g", "paquete x 2 de 30 und": número de paquetes y contenido
# de cada uno escritos juntos.
PATRON_PACK = re.compile(
    r"\b(?:pack|paquete|kit)\s*(?:x|de|por)?\s*(\d+)\s*(?:de|x)\s*(\d+(?:\.\d+)?\s*[a-z]+)")
# "2 unidades de 400 g": solo con peso o volumen, para no leer "21 unidades de
# 9" como paquetes.
PATRON_N_DE = re.compile(
    r"\b(\d+)\s*(?:unidades|unidad|unds?|paquetes|packs?)\s+de\s+"
    r"(\d+(?:[.,]\d+)?\s*(?:ml|cc|g|gr|grs|gramos|l|lt|litros?)\b)")


def extraer_cantidad(texto):
    """(cantidad, unidad, regla) leídas del texto, o (None, None, None)."""
    texto = re.sub(r"(\d)\.(\d{3})(?!\d)", r"\1\2", texto)     # "1.000 ml": punto de miles
    texto = re.sub(r"(\d),(\d)", r"\1.\2", texto)                # "1,5 l": coma decimal
    for regla, patron, unidad, factor in PATRONES_CANTIDAD:
        m = patron.search(texto)
        if m:
            return float(m.group(1)) * factor, unidad, regla
    return None, None, None


def extraer_pack(texto):
    """(paquetes, contenido de cada uno, unidad) de "Pack x 3 de 200 g" o "2 unidades de 400 g", o None."""
    m = PATRON_PACK.search(texto) or PATRON_N_DE.search(texto)
    if not m:
        return None
    contenido, unidad, _ = extraer_cantidad(m.group(2))
    if contenido is None:
        return None
    return int(m.group(1)), contenido, unidad


def cantidad_del_anuncio(nombre, presentacion="", encabezado="", descripcion=""):
    """
    Contenido de cada paquete, unidad, número de paquetes, contenido total,
    fuente, regla y frase de los paquetes. Busca en el nombre, luego en la
    presentación y luego en el encabezado de la descripción.

    "Pack x 3 de 200 g" da 3 paquetes de 200 g, es decir 600 g. Si el anuncio
    dice aparte que se envían varios paquetes ("se envian 2 pacas de 30") y el
    total se divide exacto entre ellos, el contenido es el de cada paquete.
    """
    fuentes = [("nombre", texto_para_reglas(nombre)),
               ("presentacion", texto_para_reglas(presentacion)),
               ("descripcion", texto_para_reglas(encabezado))]
    for nombre_fuente, texto in fuentes:
        pack = extraer_pack(texto) if texto else None
        if pack:
            paquetes, contenido, unidad = pack
            return {"contenido": contenido, "unidad": unidad, "paquetes": paquetes,
                    "contenido_total": contenido * paquetes,
                    "fuente_cantidad": nombre_fuente, "regla_cantidad": "pack N de M",
                    "frase_paquetes": texto}

    total, unidad, regla, fuente_cantidad = None, None, None, None
    for nombre_fuente, texto in fuentes:
        if texto:
            total, unidad, regla = extraer_cantidad(texto)
            if total is not None:
                fuente_cantidad = nombre_fuente
                break

    paquetes, frase_paquetes = extraer_paquetes(
        " ".join([fuentes[0][1], fuentes[1][1], texto_para_reglas(descripcion)]))
    if total is None or paquetes <= 1 or total % paquetes != 0:
        paquetes = 1
    return {"contenido": total / paquetes if total is not None else None,
            "unidad": unidad, "paquetes": paquetes, "contenido_total": total,
            "fuente_cantidad": fuente_cantidad, "regla_cantidad": regla,
            "frase_paquetes": frase_paquetes}


def extraer_paquetes(texto):
    """(número de paquetes, frase que lo dice). (1, None) si el texto no lo dice."""
    m = PATRON_PAQUETES.search(texto)
    if not m:
        return 1, None
    valor = m.group(1)
    numero = int(valor) if valor.isdigit() else NUMEROS_ESCRITOS[valor]
    inicio = max(0, m.start() - 30)
    return numero, texto[inicio:m.end() + 30].strip()


# Tipo de producto, talla, línea y absorción

# Tipo de producto. El orden importa: "Pañal TENA pants" es ropa interior
# absorbente, no pañal de cinta, y "Toallas húmedas" no es toalla higiénica.
TIPOS = [
    (r"\bhumedas?\b|toallit|\bwipes\b", "Toallitas húmedas"),
    (r"sabanilla|protector de cama", "Protector de cama"),
    (r"\bcrema\b|\bzinc\b", "Cuidado de la piel"),
    (r"\bpants\b|\bpantis\b|ropa interior|\binterior\b|pantalon absorbente", "Ropa interior absorbente"),
    (r"panal|\bpan adulto\b|\bslip\b|diaper|ultrasec", "Pañal"),
    (r"toalla|protector", "Toalla o protector"),
]
TIPOS_SIN_TALLA = {"Toallitas húmedas", "Protector de cama", "Cuidado de la piel",
                   "Toalla o protector"}

# Formas de escribir la talla y su forma estándar. Las de la escala P/M/G/XG
# se dejan como están escritas.
TALLAS = {
    "xs": "XS", "s": "S", "small": "S",
    "m": "M", "medium": "M", "mediano": "M", "mediana": "M",
    "l": "L", "large": "L", "grande": "L", "larga": "L",
    "xl": "XL", "xxl": "XXL",
    "p/m": "P/M", "g": "G", "g/xg": "G/XG",
}

# Equivalencia de la escala P/M/G/XG (pequeña, mediana, grande, extragrande)
# con S/M/L/XL. La talla escrita se conserva en su propia columna; esta sirve
# para que una búsqueda de "talla L" encuentre también los G/XG.
TALLAS_EQUIVALENTES = {"P/M": "S/M", "G": "L", "G/XG": "L/XL"}

# Línea del producto. Decide el primer patrón que coincide. Los sinónimos
# salen de la revisión de variantes del Taller 2 ("pants comfort" de La Rebaja
# = "pants clásicos" de Éxito = "Pants Classic" de Olímpica; "Slip Comfort" =
# "TENA BASIC") y de las descripciones ("TENA Discreet Mini ... Antes TENA
# Mujer Mini").
LINEAS = [
    (r"nocturn", "nocturno"),
    (r"discreet|\bmujer\b", "discreet"),
    (r"ultrasec", "ultrasec"),
    (r"\bultra\b", "ultra"),
    (r"advanced|\badv\b", "advanced"),
    (r"medical", "medical"),
    (r"clasic|classic|comfort|confort|\bbasic", "clasico"),
    (r"protect plus", "protect plus"),
    (r"\blights\b", "lights"),
    # En singular: "para hombres y mujeres" describe a quién sirve, no la línea.
    (r"\bmen\b|masculin|\bhombre\b", "men"),
    (r"3 en 1", "3 en 1"),
]

# Nivel de absorción de toallas y protectores; se guardan todos los que
# aparecen ("maxi noche").
ABSORCIONES = [
    (r"\bmini\b", "mini"),
    (r"\bnormal\b", "normal"),
    (r"\bmedium\b", "medium"),
    (r"\bmaxi\b", "maxi"),
    (r"\bsuper\b", "super"),
    (r"extra ?largos?", "extralargo"),
    (r"(?<!extra)(?<!extra )\blargos?\b", "largo"),
    (r"\bnight\b|\bnoche\b|nocturn", "noche"),
    (r"\bdia\b", "dia"),
]

# Otros rasgos que distinguen presentaciones: color y alas.
OTRAS_VARIANTES = [
    (r"\bblack\b", "black"),
    (r"\bnude\b", "nude"),
    (r"\balas\b", "alas"),
]


def buscar_patrones(texto, patrones, todos=False):
    """Valor del primer patrón que coincide en el texto o, con todos=True, de todos."""
    encontrados = [valor for patron, valor in patrones if re.search(patron, texto)]
    if todos:
        return " ".join(encontrados) or None
    return encontrados[0] if encontrados else None


def extraer_tipo(texto):
    return buscar_patrones(texto, TIPOS)


def extraer_talla(texto, tipo=None):
    """
    Talla estándar. "talla X" o "size X" se acepta siempre (también la talla 1
    o 2 de algunas marcas); una talla suelta ("Slip Comfort L") solo en
    pañales, ropa interior o anuncios sin tipo, porque en una toalla "medium"
    es la absorción.
    """
    tokens = tokenizar(unir_numeros_y_unidades(texto))
    for anterior, token in zip(tokens, tokens[1:]):
        if anterior in ("talla", "size"):
            if token in TALLAS:
                return TALLAS[token]
            if token.isdigit() and len(token) == 1:
                return token
    if tipo in TIPOS_SIN_TALLA:
        return None
    for token in tokens:
        if token in TALLAS:
            return TALLAS[token]
    return None


def extraer_linea(texto, tipo=None):
    patrones = LINEAS
    if tipo == "Toalla o protector":
        # En toallas, "nocturna" es absorción, no una línea.
        patrones = [(p, v) for p, v in LINEAS if v != "nocturno"]
    return buscar_patrones(texto, patrones)


def extraer_absorcion(texto, tipo=None):
    if tipo != "Toalla o protector":
        return None
    return buscar_patrones(texto, ABSORCIONES, todos=True)


def extraer_otra_variante(texto):
    return buscar_patrones(texto, OTRAS_VARIANTES, todos=True)


def extraer_atributos(corpus, anuncios, gazetteer):
    """
    Tabla atributos_texto: un registro por documento del corpus con cada
    atributo y la fuente de la que salió. Solo lee texto y el campo de marca
    de la tienda; nunca el EAN, el SKU ni el producto comparable.

    Marca: nombre, luego encabezado de la descripción y, si el texto no la
    trae, el campo de marca de la tienda cuando es una marca del gazetteer
    (no un vendedor ni un fabricante).

    Tipo, talla, línea, absorción y otras variantes: nombre y luego
    encabezado de la descripción.

    Cantidad: nombre, luego la presentación que publica la tienda y luego el
    encabezado de la descripción. Si el anuncio dice que se envían varios
    paquetes y el total se divide exacto entre ellos, el contenido es el de
    cada paquete; contenido_total es siempre lo que trae el anuncio completo.
    """
    variantes = variantes_de_marca(gazetteer)
    marca_tienda = dict(zip(anuncios["anuncio_id"], anuncios["marca"].fillna("")))
    filas = []
    for doc in corpus.itertuples():
        fuentes = fuentes_de_texto(doc)
        marca, fuente_marca = primera_fuente(fuentes, lambda t: extraer_marca(t, variantes))
        if marca is None:
            campo = limpiar_marca(marca_tienda.get(doc.anuncio_id, ""))
            if campo in variantes:
                marca, fuente_marca = variantes[campo], "campo marca"
        tipo, fuente_tipo = primera_fuente(fuentes, extraer_tipo)
        talla, fuente_talla = primera_fuente(fuentes, lambda t: extraer_talla(t, tipo))
        linea, fuente_linea = primera_fuente(fuentes, lambda t: extraer_linea(t, tipo))
        absorcion, _ = primera_fuente(fuentes, lambda t: extraer_absorcion(t, tipo))
        otra_variante, _ = primera_fuente(fuentes, extraer_otra_variante)

        cantidad = cantidad_del_anuncio(
            fuentes[0][1], doc.presentacion_texto, fuentes[1][1],
            doc.descripcion_texto if doc.usa_descripcion else "")

        filas.append({"anuncio_id": doc.anuncio_id, "comercio": doc.comercio,
                      "marca": marca, "fuente_marca": fuente_marca,
                      "tipo": tipo, "fuente_tipo": fuente_tipo,
                      "talla": talla, "fuente_talla": fuente_talla,
                      "talla_equivalente": TALLAS_EQUIVALENTES.get(talla, talla),
                      "linea": linea, "fuente_linea": fuente_linea,
                      "absorcion": absorcion, "otra_variante": otra_variante,
                      **cantidad})
    return pd.DataFrame(filas)


def describir_marcas(anuncios, corpus, atributos, gazetteer):
    """
    Tablas para revisar la marca extraída: marcas por comercio, de qué fuente
    salió, anuncios sin marca y anuncios cuya marca leída en el texto no
    coincide con el campo de marca de la tienda.
    """
    variantes = variantes_de_marca(gazetteer)
    tabla = atributos.merge(corpus[["anuncio_id", "nombre_texto"]], on="anuncio_id").merge(
        anuncios[["anuncio_id", "marca"]].rename(columns={"marca": "campo_marca_tienda"}),
        on="anuncio_id")
    tabla["marca_del_campo"] = (tabla["campo_marca_tienda"].fillna("").apply(limpiar_marca)
                                .map(variantes))
    por_comercio = pd.crosstab(tabla["marca"].fillna("(sin marca)"), tabla["comercio"],
                               margins=True, margins_name="Total")
    por_fuente = pd.crosstab(tabla["fuente_marca"].fillna("(sin marca)"), tabla["comercio"],
                             margins=True, margins_name="Total")
    columnas = ["anuncio_id", "comercio", "nombre_texto", "campo_marca_tienda", "marca"]
    sin_marca = tabla[tabla["marca"].isna()][columnas]
    distinta = tabla[tabla["marca"].notna() & (tabla["marca"] != tabla["marca_del_campo"])][columnas]
    del_campo = tabla[tabla["fuente_marca"] == "campo marca"][columnas]
    return {"marca por comercio": por_comercio, "fuente de la marca": por_fuente,
            "anuncios con la marca tomada del campo de la tienda": del_campo,
            "anuncios sin marca": sin_marca,
            "marca del texto distinta del campo de la tienda": distinta}


def describir_cantidad(corpus, atributos):
    """
    Tablas para revisar la cantidad extraída: regla y fuente por comercio,
    unidades encontradas, anuncios sin cantidad, anuncios con varios paquetes
    y anuncios donde el nombre y el encabezado de la descripción dan cantidades
    distintas.
    """
    tabla = atributos.merge(corpus, on=["anuncio_id", "comercio"])
    por_regla = pd.crosstab(tabla["regla_cantidad"].fillna("(sin cantidad)"), tabla["comercio"],
                            margins=True, margins_name="Total")
    por_fuente = pd.crosstab(tabla["fuente_cantidad"].fillna("(sin cantidad)"), tabla["comercio"],
                             margins=True, margins_name="Total")
    por_unidad = pd.crosstab(tabla["unidad"].fillna("(sin cantidad)"), tabla["comercio"],
                             margins=True, margins_name="Total")
    sin_cantidad = tabla[tabla["contenido_total"].isna()][
        ["anuncio_id", "comercio", "nombre_texto", "presentacion_texto"]]
    varios = tabla[tabla["paquetes"] > 1][
        ["anuncio_id", "comercio", "nombre_texto", "contenido_total", "paquetes",
         "contenido", "frase_paquetes"]]

    en_descripcion = [extraer_cantidad(encabezado_descripcion(d) if u else "")[0]
                      for d, u in zip(tabla["descripcion_texto"], tabla["usa_descripcion"])]
    tabla["cantidad_en_descripcion"] = en_descripcion
    distintas = tabla[(tabla["fuente_cantidad"] == "nombre")
                      & tabla["cantidad_en_descripcion"].notna()
                      & (tabla["cantidad_en_descripcion"] != tabla["contenido_total"])][
        ["anuncio_id", "comercio", "nombre_texto", "contenido_total", "cantidad_en_descripcion"]]
    return {"regla que dio la cantidad": por_regla, "fuente de la cantidad": por_fuente,
            "unidad": por_unidad, "anuncios sin cantidad": sin_cantidad,
            "anuncios con varios paquetes": varios,
            "nombre y descripción con cantidades distintas": distintas}


def describir_variantes(corpus, atributos):
    """
    Tablas para revisar tipo, talla, línea y absorción: valores por comercio,
    de qué fuente salieron y anuncios a los que les falta algo que deberían
    tener.
    """
    tabla = atributos.merge(corpus[["anuncio_id", "nombre_texto"]], on="anuncio_id")

    def cruce(columna):
        return pd.crosstab(tabla[columna].fillna("(sin valor)"), tabla["comercio"],
                           margins=True, margins_name="Total")

    lleva_talla = tabla["tipo"].isin(["Pañal", "Ropa interior absorbente"])
    columnas = ["anuncio_id", "comercio", "nombre_texto", "tipo", "talla", "linea"]
    return {
        "tipo": cruce("tipo"),
        "talla": cruce("talla"),
        "talla escrita y equivalente (solo las que cambian)": (
            tabla[tabla["talla"] != tabla["talla_equivalente"]]
            .groupby(["talla", "talla_equivalente"]).size().rename("anuncios").reset_index()),
        "línea": cruce("linea"),
        "absorción (toallas y protectores)": pd.crosstab(
            tabla.loc[tabla["tipo"] == "Toalla o protector", "absorcion"].fillna("(sin valor)"),
            tabla.loc[tabla["tipo"] == "Toalla o protector", "comercio"]),
        "otras variantes": cruce("otra_variante"),
        "fuente de tipo, talla y línea": pd.concat(
            {c: tabla[f"fuente_{c}"].fillna("(sin valor)").value_counts()
             for c in ["tipo", "talla", "linea"]}, axis=1).fillna(0).astype(int),
        "anuncios sin tipo": tabla[tabla["tipo"].isna()][columnas],
        "pañales y ropa interior sin talla": tabla[lleva_talla & tabla["talla"].isna()][columnas],
        "anuncios con talla o línea tomada de la descripción": tabla[
            (tabla["fuente_talla"] == "descripcion") | (tabla["fuente_linea"] == "descripcion")
            | (tabla["fuente_tipo"] == "descripcion")][columnas],
    }


# Corrección de la consulta
#
# Vocabulario = palabras del corpus (sin tildes, en minúsculas, antes de sacar
# raíces) con su frecuencia. Una palabra de la consulta se corrige solo si:
# - no está en el vocabulario, no es un número ni una palabra vacía, no es
#   parte de una marca y no es una talla ("xxl" no pasa a "xl");
# - no es una palabra válida en español que simplemente no aparece en los
#   anuncios ("dental", "papel", "silla"): la lista sale del vocabulario de
#   spaCy (preparar_palabras_validas.py), más una lista corta revisada a mano
#   con palabras de la categoría que spaCy no trae (recursos/palabras_validas_extra.txt);
#   también cuenta como válida si su plural lo es ("calzon" por "calzones");
# - hay una palabra del vocabulario a distancia de edición 1 (si tiene hasta 4
#   letras) o 2 (si es más larga) que empieza con la misma letra. Los errores
#   de digitación casi nunca están en la primera letra, y así una marca de otra
#   categoría no se convierte en una palabra del corpus ("pantene" no pasa a
#   "mantener"). La candidata tampoco puede ser una palabra vacía: "solr" no
#   pasa a "solo", que el buscador descarta de todas formas. En empate gana la
#   más frecuente.

ARCHIVO_PALABRAS_VALIDAS = Path(__file__).resolve().parent / "recursos" / "palabras_validas_es.txt.gz"
ARCHIVO_PALABRAS_VALIDAS_EXTRA = Path(__file__).resolve().parent / "recursos" / "palabras_validas_extra.txt"
_palabras_validas = None


def palabras_validas():
    """Palabras válidas en español (sin tildes), leídas una sola vez: la lista de spaCy y la revisada a mano."""
    global _palabras_validas
    if _palabras_validas is None:
        import gzip
        with gzip.open(ARCHIVO_PALABRAS_VALIDAS, "rt", encoding="utf-8") as archivo:
            palabras = set(archivo.read().split())
        with open(ARCHIVO_PALABRAS_VALIDAS_EXTRA, encoding="utf-8") as archivo:
            palabras |= {linea.strip() for linea in archivo if linea.strip() and not linea.startswith("#")}
        _palabras_validas = frozenset(palabras)
    return _palabras_validas


def es_palabra_valida(palabra):
    """Está en la lista, o está su plural ("calzon" por "calzones": spaCy trae unas formas y no otras)."""
    validas = palabras_validas()
    return palabra in validas or palabra + "s" in validas or palabra + "es" in validas


def vocabulario_palabras(documentos):
    """Palabra -> número de veces que aparece en los documentos."""
    conteo = {}
    for documento in documentos:
        for token in tokenizar(unir_numeros_y_unidades(quitar_tildes(documento))):
            if not token[0].isdigit():
                conteo[token] = conteo.get(token, 0) + 1
    return conteo


def distancia_maxima(palabra):
    return 1 if len(palabra) <= 4 else 2


def corregir_palabra(palabra, vocabulario, protegidas=frozenset()):
    """La palabra corregida, o la misma si no hace falta o no hay candidata."""
    if (palabra in vocabulario or palabra[0].isdigit() or palabra in protegidas
            or palabra in STOPWORDS or len(palabra) <= 2 or palabra in TALLAS
            or es_palabra_valida(palabra)):
        return palabra
    limite = distancia_maxima(palabra)
    mejor, mejor_clave = palabra, None
    for candidata, frecuencia in vocabulario.items():
        if candidata[0] != palabra[0] or candidata in STOPWORDS:
            continue
        distancia = Levenshtein.distance(palabra, candidata, score_cutoff=limite)
        if distancia <= limite:
            clave = (distancia, -frecuencia, candidata)
            if mejor_clave is None or clave < mejor_clave:
                mejor, mejor_clave = candidata, clave
    return mejor


def corregir_consulta(consulta, vocabulario, protegidas=frozenset()):
    """(consulta corregida, lista de (original, corregida)) palabra por palabra."""
    palabras = tokenizar(unir_numeros_y_unidades(quitar_tildes(consulta or "")))
    corregidas = [corregir_palabra(p, vocabulario, protegidas) for p in palabras]
    cambios = [(p, c) for p, c in zip(palabras, corregidas) if p != c]
    return " ".join(corregidas), cambios


# Representación y buscador
#
# Las dos estrategias usan los mismos tokens normalizados del corpus
# (texto_normalizado) y la consulta pasa por la misma función normalizar():
#   A. TF-IDF de palabras y similitud coseno.
#   B. BM25 (Okapi), que satura la repetición de una palabra y penaliza los
#      documentos largos, como las descripciones de Éxito.

ESTRATEGIAS = ["TF-IDF + coseno", "BM25"]


def construir_buscador(corpus, protegidas):
    """Objetos precalculados del buscador. Se guardan con joblib."""
    from rank_bm25 import BM25Okapi
    from sklearn.feature_extraction.text import TfidfVectorizer

    documentos = corpus["texto_normalizado"].fillna("")
    vectorizador = TfidfVectorizer(token_pattern=r"\S+", lowercase=False)
    matriz = vectorizador.fit_transform(documentos)
    bm25 = BM25Okapi([d.split() for d in documentos])
    return {
        "anuncio_id": corpus["anuncio_id"].tolist(),
        "vectorizador": vectorizador,
        "matriz": matriz,
        "bm25": bm25,
        "vocabulario_palabras": vocabulario_palabras(corpus["documento"]),
        "protegidas": frozenset(protegidas),
    }


def describir_representacion(buscador):
    """Dimensión, vocabulario y densidad de la matriz TF-IDF."""
    matriz = buscador["matriz"]
    filas, columnas = matriz.shape
    return pd.DataFrame([
        {"medida": "documentos", "valor": filas},
        {"medida": "términos (columnas)", "valor": columnas},
        {"medida": "celdas distintas de cero", "valor": matriz.nnz},
        {"medida": "densidad (%)", "valor": round(100 * matriz.nnz / (filas * columnas), 2)},
        {"medida": "términos por documento (promedio)", "valor": round(matriz.nnz / filas, 1)},
    ])


def puntajes(buscador, consulta, estrategia):
    """Puntaje de cada documento del corpus para la consulta."""
    from sklearn.metrics.pairwise import cosine_similarity

    tokens = normalizar(consulta, buscador["protegidas"])
    if not tokens:
        return None
    if estrategia == ESTRATEGIAS[0]:
        vector = buscador["vectorizador"].transform([" ".join(tokens)])
        return cosine_similarity(vector, buscador["matriz"]).ravel()
    return buscador["bm25"].get_scores(tokens)


def buscar(buscador, consulta, estrategia=ESTRATEGIAS[0], n=10, permitidos=None):
    """
    Los n anuncios con mayor puntaje (mayor que cero): posición, anuncio_id y
    puntaje. permitidos limita el ranking a ciertos anuncios (filtros de la app).
    """
    valores = puntajes(buscador, consulta, estrategia)
    tabla = pd.DataFrame({"anuncio_id": buscador["anuncio_id"]})
    if valores is None:
        return tabla.iloc[0:0].assign(posicion=[], puntaje=[])
    tabla["puntaje"] = valores
    if permitidos is not None:
        tabla = tabla[tabla["anuncio_id"].isin(set(permitidos))]
    tabla = (tabla[tabla["puntaje"] > 0]
             .sort_values(["puntaje", "anuncio_id"], ascending=[False, True])
             .head(n).reset_index(drop=True))
    tabla.insert(0, "posicion", range(1, len(tabla) + 1))
    return tabla


# Atributos que pide la consulta. Se leen con las mismas reglas que los
# anuncios; un resultado cumple la consulta si tiene igual cada atributo que la
# consulta especifica. Es el mismo criterio de relevancia de la evaluación.
ATRIBUTOS_CONSULTA = ["marca", "tipo", "forma", "talla_equivalente", "linea", "absorcion",
                      "contenido_total", "unidad"]


def atributos_de_consulta(consulta, variantes):
    """Atributos que la consulta especifica (solo los que se leen en ella)."""
    t = texto_para_reglas(consulta)
    tipo = extraer_tipo(t)
    talla = extraer_talla(t, tipo)
    contenido, unidad, regla = extraer_cantidad(t)
    if regla == "N al final del nombre":
        # En la consulta un número suelto ("champu anticaspa 400") no dice la unidad.
        contenido = unidad = None
    # Una consulta que dice "toalla" no busca protectores masculinos. No se usa la
    # palabra del anuncio: Olímpica llama "Protector Tena Mujer" a sus toallas.
    forma = "toalla" if tipo == "Toalla o protector" and "toalla" in t else None
    valores = {"marca": extraer_marca(t, variantes), "tipo": tipo, "forma": forma,
               "talla_equivalente": TALLAS_EQUIVALENTES.get(talla, talla),
               "linea": extraer_linea(t, tipo), "absorcion": extraer_absorcion(t, tipo),
               "contenido_total": contenido, "unidad": unidad}
    return {k: v for k, v in valores.items() if v is not None}


def palabras_sin_coincidencia(buscador, consulta):
    """Palabras de la consulta que, ya normalizadas, no aparecen en ningún anuncio."""
    vocabulario = buscador["vectorizador"].vocabulary_
    faltan = []
    for palabra in tokenizar(unir_numeros_y_unidades(quitar_tildes(consulta))):
        tokens = normalizar(palabra, buscador["protegidas"])
        if tokens and not any(token in vocabulario for token in tokens):
            faltan.append(palabra)
    return faltan


def cumple_consulta(resultados, pedidos):
    """
    Serie booleana: el resultado tiene cada atributo pedido. resultados debe
    traer las columnas de atributos_texto (talla_equivalente o talla). La
    absorción se cumple si el anuncio tiene todos los niveles pedidos ("noche"
    está en "maxi noche"); la forma "toalla", si el anuncio no es de la línea
    masculina.
    """
    tabla = resultados.copy()
    if "talla_equivalente" not in tabla:
        tabla["talla_equivalente"] = tabla["talla"].map(lambda v: TALLAS_EQUIVALENTES.get(v, v))
    cumple = pd.Series(True, index=tabla.index)
    for atributo, valor in pedidos.items():
        if atributo == "forma":
            cumple &= tabla["linea"].ne("men")
        elif atributo == "absorcion":
            cumple &= tabla["absorcion"].map(
                lambda tiene: isinstance(tiene, str) and set(valor.split()) <= set(tiene.split()))
        else:
            cumple &= tabla[atributo] == valor
    return cumple


# Emparejamiento entre comercios
#
# Para cada par de anuncios de comercios distintos:
#   1. similitud coseno de sus vectores TF-IDF y Jaccard de sus conjuntos de tokens;
#   2. reglas sobre atributos_texto: misma marca, mismo tipo, misma talla
#      (equivalente), mismo contenido total con la misma unidad, el mismo
#      número de paquetes, y línea y
#      absorción iguales cuando los dos anuncios las tienen.
# Un par es propuesta si cumple las reglas y su coseno supera el umbral.

COLUMNAS_REGLAS = ["marca", "tipo", "talla_equivalente", "linea", "absorcion",
                   "contenido_total", "unidad", "paquetes"]


def iguales_si_existen(a, b):
    return pd.isna(a) or pd.isna(b) or a == b


def cumple_reglas(a, b):
    """(cumple, motivo del rechazo). a y b son filas de atributos_texto."""
    if pd.isna(a["marca"]) or a["marca"] != b["marca"]:
        return False, "marca distinta o sin marca"
    if not iguales_si_existen(a["tipo"], b["tipo"]):
        return False, "tipo distinto"
    if not (pd.isna(a["talla_equivalente"]) and pd.isna(b["talla_equivalente"])) \
            and a["talla_equivalente"] != b["talla_equivalente"]:
        return False, "talla distinta"
    if pd.isna(a["contenido_total"]) or pd.isna(b["contenido_total"]) \
            or a["contenido_total"] != b["contenido_total"] or a["unidad"] != b["unidad"]:
        return False, "contenido distinto o sin contenido"
    if not iguales_si_existen(a["paquetes"], b["paquetes"]):
        # 2 paquetes de 400 mL no son la misma presentación que uno de 800 mL.
        return False, "número de paquetes distinto"
    if not iguales_si_existen(a["linea"], b["linea"]):
        return False, "línea distinta"
    if not iguales_si_existen(a["absorcion"], b["absorcion"]):
        return False, "absorción distinta"
    return True, ""


def jaccard(tokens_a, tokens_b):
    a, b = set(tokens_a), set(tokens_b)
    return len(a & b) / len(a | b) if a | b else 0.0


def pares_candidatos(corpus, atributos, matriz):
    """Todos los pares de anuncios de comercios distintos con sus similitudes y reglas."""
    from sklearn.metrics.pairwise import cosine_similarity

    similitud = cosine_similarity(matriz, dense_output=False).tocoo()
    coseno = {(i, j): v for i, j, v in zip(similitud.row, similitud.col, similitud.data)}
    datos = corpus[["anuncio_id", "comercio", "texto_normalizado"]].merge(
        atributos[["anuncio_id"] + COLUMNAS_REGLAS], on="anuncio_id")
    filas = datos.to_dict("records")
    tokens = [str(f["texto_normalizado"] or "").split() for f in filas]
    pares = []
    for i in range(len(filas)):
        for j in range(i + 1, len(filas)):
            a, b = filas[i], filas[j]
            if a["comercio"] == b["comercio"]:
                continue
            cumple, motivo = cumple_reglas(a, b)
            pares.append({"anuncio_a": a["anuncio_id"], "comercio_a": a["comercio"],
                          "anuncio_b": b["anuncio_id"], "comercio_b": b["comercio"],
                          "coseno": round(float(coseno.get((i, j), 0.0)), 4),
                          "jaccard": round(jaccard(tokens[i], tokens[j]), 4),
                          "cumple_reglas": cumple, "motivo_rechazo": motivo})
    return pd.DataFrame(pares)


def proponer_pares(candidatos, umbral):
    """Pares que cumplen las reglas y tienen coseno mayor o igual al umbral."""
    return candidatos[candidatos["cumple_reglas"] & (candidatos["coseno"] >= umbral)]


def grupos_equivalentes(pares):
    """
    Une los pares en grupos (componentes conexas): cada grupo es un producto
    con sus anuncios en distintos comercios. Devuelve anuncio_id -> grupo.
    """
    padre = {}

    def raiz_de(x):
        padre.setdefault(x, x)
        while padre[x] != x:
            padre[x] = padre[padre[x]]
            x = padre[x]
        return x

    for a, b in zip(pares["anuncio_a"], pares["anuncio_b"]):
        padre[raiz_de(a)] = raiz_de(b)
    raices = {x: raiz_de(x) for x in padre}
    numeros = {r: n for n, r in enumerate(sorted(set(raices.values())), start=1)}
    return {x: numeros[r] for x, r in raices.items()}


# Temas
#
# K-means sobre la matriz TF-IDF (filas de norma 1, así la distancia euclídea
# ordena igual que el coseno). El número de grupos se elige con la silueta y
# con la lectura de los términos de cada grupo.

SEMILLA = 42


def kmeans_temas(matriz, k):
    from sklearn.cluster import KMeans
    modelo = KMeans(n_clusters=k, n_init=10, random_state=SEMILLA)
    etiquetas = modelo.fit_predict(matriz)
    return modelo, etiquetas


def silueta_por_k(matriz, valores_k):
    from sklearn.metrics import silhouette_score
    filas = []
    for k in valores_k:
        _, etiquetas = kmeans_temas(matriz, k)
        filas.append({"k": k, "silueta": round(silhouette_score(matriz, etiquetas, metric="cosine"), 4)})
    return pd.DataFrame(filas)


def terminos_por_tema(modelo, vectorizador, n=8):
    """Los n términos con mayor peso en el centro de cada grupo."""
    terminos = vectorizador.get_feature_names_out()
    filas = []
    for tema, centro in enumerate(modelo.cluster_centers_):
        orden = centro.argsort()[::-1][:n]
        filas.append({"tema": tema, "terminos": ", ".join(terminos[orden])})
    return pd.DataFrame(filas)


def vectorizador_temas():
    """
    TF-IDF para los temas: sin los términos de un solo documento (min_df=2) ni
    los que están en más de la mitad (max_df=0.5, como "tena" o "panal"), y sin
    "con", "par" y "sin", que se conservan para el buscador pero en los temas
    solo agrupan las descripciones largas.
    """
    from sklearn.feature_extraction.text import TfidfVectorizer
    return TfidfVectorizer(token_pattern=r"\S+", lowercase=False, min_df=2, max_df=0.5,
                           stop_words=["con", "par", "sin"])


K_TEMAS = 6

# Nombre de cada tema según un término que esté entre sus tres primeros. Si
# ningún término coincide (por ejemplo, después de una recolección que cambie
# los grupos), el nombre se arma con el tipo más frecuente y los dos primeros
# términos.
NOMBRES_TEMAS = [
    ("slip", "Pañales de cinta (slip)"),
    ("pants", "Ropa interior absorbente (pants)"),
    ("medical", "Pañales Content Medical y Advanced"),
    ("protector", "Protectores masculinos y extralargos"),
    ("muj", "Toallas higiénicas y toallas húmedas"),
    ("absorbent", "Anuncios con descripción larga"),
]


def construir_temas(corpus, atributos, k=K_TEMAS):
    """
    (tabla temas por anuncio, tabla de términos por tema, matriz, vectorizador).
    El nombre de cada tema sale de NOMBRES_TEMAS.
    """
    vectorizador = vectorizador_temas()
    matriz = vectorizador.fit_transform(corpus["texto_normalizado"].fillna(""))
    modelo, etiquetas = kmeans_temas(matriz, k)
    asignacion = corpus[["anuncio_id", "comercio"]].assign(tema=etiquetas).merge(
        atributos[["anuncio_id", "tipo"]], on="anuncio_id", how="left")
    terminos = terminos_por_tema(modelo, vectorizador)
    tipo_principal = (asignacion.dropna(subset=["tipo"]).groupby("tema")["tipo"]
                      .agg(lambda s: s.value_counts().index[0]))
    terminos["tipo_principal"] = terminos["tema"].map(tipo_principal)
    terminos["anuncios"] = terminos["tema"].map(asignacion["tema"].value_counts())
    nombres = []
    for tipo, lista in zip(terminos["tipo_principal"].fillna("Varios"), terminos["terminos"]):
        primeros = lista.split(", ")[:3]
        nombre = next((n for clave, n in NOMBRES_TEMAS if clave in primeros and n not in nombres), None)
        nombres.append(nombre or f"{tipo} ({', '.join(primeros[:2])})")
    terminos["nombre_tema"] = nombres
    asignacion = asignacion.merge(terminos[["tema", "nombre_tema"]], on="tema")
    return asignacion[["anuncio_id", "tema", "nombre_tema"]], terminos, matriz, vectorizador


# Tabla emparejamientos_auto

UMBRAL_EMPAREJAMIENTO = 0.2
METODO_EMPAREJAMIENTO = "coseno TF-IDF + reglas de atributos"


def clave_par(a, b):
    return (min(int(a), int(b)), max(int(a), int(b)))


def tabla_emparejamientos(candidatos, revisiones=None, umbral=UMBRAL_EMPAREJAMIENTO):
    """
    Pares propuestos con su puntaje (coseno), Jaccard, método y estado:
    "validada" o "rechazada" si el par se revisó a mano, "propuesta" si no.
    revisiones: {(anuncio menor, anuncio mayor): True/False}.
    """
    revisiones = revisiones or {}
    tabla = proponer_pares(candidatos, umbral).copy()
    estados = []
    for a, b in zip(tabla["anuncio_a"], tabla["anuncio_b"]):
        revisado = revisiones.get(clave_par(a, b))
        estados.append("propuesta" if revisado is None else
                       "validada" if revisado else "rechazada")
    tabla = tabla.assign(puntaje=tabla["coseno"], metodo=METODO_EMPAREJAMIENTO, estado=estados)
    return tabla[["anuncio_a", "comercio_a", "anuncio_b", "comercio_b", "puntaje",
                  "coseno", "jaccard", "metodo", "estado"]].reset_index(drop=True)


def productos_equivalentes(emparejamientos, estados=("validada",)):
    """Grupos de anuncios equivalentes con los pares en esos estados y cuántos comercios tiene cada uno."""
    pares = emparejamientos[emparejamientos["estado"].isin(estados)]
    grupos = grupos_equivalentes(pares)
    if not grupos:
        return pd.DataFrame(columns=["anuncio_id", "grupo", "comercios_grupo"])
    comercios = pd.concat([
        pares[["anuncio_a", "comercio_a"]].set_axis(["anuncio_id", "comercio"], axis=1),
        pares[["anuncio_b", "comercio_b"]].set_axis(["anuncio_id", "comercio"], axis=1),
    ]).drop_duplicates()
    comercios["grupo"] = comercios["anuncio_id"].map(grupos)
    comercios["comercios_grupo"] = comercios.groupby("grupo")["comercio"].transform("nunique")
    return comercios[["anuncio_id", "grupo", "comercios_grupo"]].sort_values(["grupo", "anuncio_id"])
