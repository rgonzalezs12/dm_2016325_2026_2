import pandas as pd, texto as T

def corpus(*n, comercios=None):
    d = pd.DataFrame({"nombre_original": n, "anuncio_id": range(len(n)), "comercio_id": comercios or [1]*len(n)})
    d = d.join(pd.DataFrame(map(T.atributos, n))).assign(marca="pantene", variante=[T.variante(x) for x in n])
    return d.assign(doc=d.nombre_original.map(T.tokens))

def test_normaliza():
    assert T.limpiar("<b>CHAMPÚ</b> Niño") == "champu nino"

def test_pack():
    a = T.atributos("Pack x 3 de 200 g")
    assert (a["contenido"], a["paquetes"]) == (600, 3)

def test_correccion():
    b = T.Buscador(corpus("shampoo pantene 400 ml", "crema bebe 100 g"))
    assert b.corregir("shampo pantene 500") == "shampoo pantene 500"

def test_ranking():
    b = T.Buscador(corpus("crema bebe 100 g", "shampoo pantene 400 ml"))
    for m in ("bm25", "tfidf"):
        assert b.buscar("shampoo", m).anuncio_id.iat[0] == 1

def test_presentaciones_distintas():
    assert T.emparejar(corpus("shampoo pantene 400 ml", "shampoo pantene 700 ml", comercios=[1, 2])).empty
