"""Procesamiento de texto: normalización, atributos, corrección, ranking y emparejamiento."""
import html, re, sqlite3, unicodedata
from collections import Counter
import numpy as np, pandas as pd
from sklearn.feature_extraction.text import CountVectorizer, TfidfVectorizer

# Se conservan "sin", "con", "para": cambian el producto.
STOP = {"de","del","la","el","los","las","y","en","por","a","un","una","x"}
SINON = {"champu":"shampoo","shampu":"shampoo","bloqueador":"protector solar","tab":"tabletas",
         "und":"unidad","unds":"unidad","un":"unidad","unidades":"unidad","gr":"g","grs":"g","cc":"ml","toallitas":"panitos"}
UNID = r"(ml|l|lt|litros?|g|gr|grs|kg|cc|unidades|unidad|unds?|un)"

def limpiar(s):
    s = re.sub(r"<[^>]+>", " ", html.unescape(s or ""))
    s = unicodedata.normalize("NFKD", s.lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    s = re.sub(r"(?<=\d)\.(?=\d{3}\b)", "", s)
    s = re.sub(r"(?<=\d),(?=\d)", ".", s)
    return " ".join(re.sub(r"[^a-z0-9.+ ]|\.(?!\d)", " ", s).split())

def singular(t):
    if len(t) > 4 and t.endswith("ones"): return t[:-2]
    return t[:-1] if len(t) > 4 and t.endswith("s") and t.isalpha() and not t.endswith('is') else t

def tokens(s):
    s = re.sub(r"(?<=\d)(?=[a-z])", " ", limpiar(s))
    return " ".join(singular(SINON.get(t, t)) for t in s.split() if t not in STOP)

def atributos(nombre):
    """Contenido total (mL, g o unidad) y número de empaques."""
    s = re.sub(r"(\d)\s*u\b", r"\1 und", limpiar(nombre))
    s = re.sub(r"x\s*(\d+)\s*und \+ paquete x\s*(\d+)", lambda g: f"x{int(g[1]) + int(g[2])}", s)
    m = re.search(r"(?:pack|paquete|combo)\s*x?\s*(\d+)\b(?!\s*" + UNID + r"\b)|\b(\d+)\s*(?:unidades|und?s?) de(?= \d)", s)
    pack = int(m.group(1) or m.group(3)) if m else 1
    medidas = re.findall(r"(\d+(?:\.\d+)?)\s*" + UNID + r"\b", s)
    fisicas = [(float(n), u) for n, u in medidas if not u.startswith("un")]
    cont, uni = None, None
    if fisicas:
        cont, u = fisicas[-1]
        uni = "g" if u in ("g","gr","grs","kg") else "ml"
        if u in ("kg","l","lt") or u.startswith("litro"): cont *= 1000
    elif medidas:
        cont, uni = float(medidas[-1][0]), "unidad"
    else:
        m2 = re.search(r"\bx\s*(\d+)\b", s)
        if m2: cont, uni = float(m2.group(1)), "unidad"
    return dict(contenido=cont * pack if cont else None, unidad=uni, paquetes=pack)

VARIANTES = set("""avena original lavanda almendra aloe manzanilla romero miel coco vainilla karite calendula humectante
sensitive sensible hipoalergenico nocturno relajante recien nacido claro oscuro rn p m g xg xxg azul rosado rosa verde
sin fragancia nina nino""".split())

LINEAS = ["natural care","active sec","soft conf","triple proteccion","dermacare","maxi protect","eco protect","xtra care",
          "antibacterial","ultratrim","gold","sensitiv","pants","pure skin","acolchamax","4 en 1","4en1"]

def variante(nombre):
    s = limpiar(nombre)
    lin = [l.replace("4 en 1", "4en1") for l in LINEAS if l in s]
    lin += ["talla" + x for x in re.findall(r"\b([3-6]x+g|x{2,}g|xg)\b", s)]
    e = ["etapa" + n for n in re.findall(r"(?:etapa|talla)\s*(\d)", s)]
    # "g" después de un número es gramos, no talla
    s = re.sub(r"\d+(?:\.\d+)?\s*[a-z]+", " ", s)
    return "|".join(sorted(set(s.split()) & VARIANTES | set(e) | set(lin)))

def compatibles(a, b):
    """Rechaza solo contradicciones: en cada grupo, ambos lo mencionan y no coincide ninguno."""
    def grupos(v):
        w = set(v.split("|")) - {""}
        etapa = {x for x in w if x.startswith(("etapa", "talla")) or x in {"rn","p","m","g","xg","xxg"}}
        linea = w & {l.replace("4 en 1", "4en1") for l in LINEAS}
        return etapa, linea, w - etapa - linea
    return all(not x or not y or x & y for x, y in zip(grupos(a), grupos(b)))

def levenshtein(a, b):
    f = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        g = [i]
        for j, y in enumerate(b, 1):
            g.append(min(f[j] + 1, g[-1] + 1, f[j-1] + (x != y)))
        f = g
    return f[-1]

def unificar_marcas(m, umbral=0.85):
    """La escritura menos frecuente se une a la más frecuente si la similitud >= umbral."""
    canon, mapa = [], {}
    for x in m.value_counts().index:
        k = x.replace(" ", "")
        igual = next((c for c in canon if k and 1 - levenshtein(k, c.replace(" ", "")) / max(len(k), len(c.replace(" ", ""))) >= umbral), None)
        mapa[x] = igual if igual is not None else x
        if igual is None: canon.append(x)
    return m.map(mapa)

def cargar(ruta="comparador_precios.sqlite"):
    con = sqlite3.connect(ruta)
    d = pd.read_sql("select * from anuncios where incluido=1", con)
    p = pd.read_sql("select anuncio_id, precio, fecha_consulta from observaciones where precio>0 order by fecha_hora_consulta", con)
    con.close()
    d = d.merge(p.drop_duplicates("anuncio_id", keep="last"), on="anuncio_id", how="left")
    d["marca"] = d.marca_original.fillna("").map(limpiar)
    tienda = d.nombre_original.map(limpiar).str.extract(r"\b(pequenin|babysec|pampers|winny|huggies|rascal)\b")[0]
    d["marca"] = unificar_marcas(tienda.fillna(d.marca))
    d["variante"] = d.nombre_original.map(variante)
    d = d.join(pd.DataFrame(map(atributos, d.nombre_original), index=d.index))
    d["doc"] = (d.nombre_original + " " + d.marca).map(tokens)
    d["precio_unitario"] = d.precio / d.contenido
    return d

class Buscador:
    def __init__(self, d):
        self.d = d
        self.tfidf = TfidfVectorizer(token_pattern=r"\S+", ngram_range=(1,2), sublinear_tf=True)
        self.X = self.tfidf.fit_transform(d.doc)
        self.cv = CountVectorizer(token_pattern=r"\S+")
        tf = self.cv.fit_transform(d.doc).tocsr().astype(float)
        largo = np.asarray(tf.sum(1)).ravel()
        df = np.bincount(tf.indices, minlength=tf.shape[1])
        idf = np.log1p((len(d) - df + .5) / (df + .5))
        norma = 1.5 * (.25 + .75 * largo / largo.mean())
        filas = np.repeat(np.arange(len(d)), np.diff(tf.indptr))
        tf.data = idf[tf.indices] * tf.data * 2.5 / (tf.data + norma[filas])
        self.B = tf
        self.vocab = Counter(t for doc in d.doc for t in doc.split())

    def corregir(self, q):
        """Solo corrige palabras ausentes del vocabulario; nunca números. Distancia 1."""
        out, abc = [], "abcdefghijklmnopqrstuvwxyz"
        for t in tokens(q).split():
            if t not in self.vocab and len(t) > 3 and t.isalpha():
                s = [(t[:i], t[i:]) for i in range(len(t)+1)]
                cand = {a+b[1:] for a,b in s if b} | {a+c+b[1:] for a,b in s if b for c in abc} \
                     | {a+c+b for a,b in s for c in abc} | {a+b[1]+b[0]+b[2:] for a,b in s if len(b)>1}
                cand = [c for c in cand if c in self.vocab]
                if cand: t = max(cand, key=self.vocab.get)
            out.append(t)
        return " ".join(out)

    def buscar(self, q, metodo="bm25", k=10):
        pres = atributos(q)["contenido"] if re.search(r"\d\s*(ml|g|gr|l|kg)\b", limpiar(q)) else None
        q = tokens(q)
        if not q: return self.d.iloc[:0]
        if metodo == "bm25":
            v = self.cv.transform([q]); v.data[:] = 1
            p = (self.B @ v.T).toarray().ravel()
        else:
            p = (self.X @ self.tfidf.transform([q]).T).toarray().ravel()
        i = np.argsort(-p, kind="stable")[:len(p) if pres else k]
        t = set(q.split())   # relevancia: al menos la mitad de las palabras de la consulta
        i = [j for j in i if p[j] > 0 and len(t & set(self.d.doc.iat[j].split())) * 2 >= len(t)]
        if pres: i = [j for j in i if self.d.contenido.iat[j] == pres][:k]
        return self.d.iloc[i].assign(puntaje=p[i])

def emparejar(d, umbral=0.2):
    """Bloquea por marca, contenido, unidad y paquetes; luego coseno de n-gramas de caracteres.
    No usa EAN, SKU ni producto_id."""
    X = TfidfVectorizer(analyzer="char_wb", ngram_range=(3,5)).fit_transform(d.nombre_original.map(tokens))
    pares = []
    for _, g in d.reset_index(drop=True).dropna(subset=["contenido"]).groupby(["marca","contenido","unidad","paquetes"]):
        for a, b in [(1,2),(1,3),(2,3)]:
            i, j = g.index[g.comercio_id == a], g.index[g.comercio_id == b]
            if not len(i) or not len(j): continue
            S = (X[i] @ X[j].T).toarray()
            S *= np.array([[compatibles(d.variante.iat[m], d.variante.iat[n]) for n in j] for m in i])
            for x, y in zip(*np.nonzero(S >= umbral)):
                if S[x,y] == S[x].max() and S[x,y] == S[:,y].max():   # mejor mutuo
                    pares.append((d.anuncio_id.iat[i[x]], d.anuncio_id.iat[j[y]], float(S[x,y])))
    return pd.DataFrame(pares, columns=["anuncio_a","anuncio_b","puntaje"])
