"""Audita las tres muestras del Taller 4 en modo de solo lectura."""
import csv
import json
from contextlib import closing
from pathlib import Path
import sqlite3

import joblib
import texto

BASE = Path(__file__).resolve().parent


def comprobar(raiz=BASE):
    """Comprueba que las decisiones estén completas y correspondan a los mismos anuncios."""
    def leer(nombre):
        with (raiz / (nombre + ".csv")).open(encoding="utf-8-sig", newline="") as f:
            return list(csv.DictReader(f))

    def verificar(condicion, mensaje):
        if not condicion:
            raise ValueError(mensaje)

    modelo = joblib.load(raiz/"artifacts/modelos.joblib")
    registros = {r["id_anuncio"]: r for r in modelo["rows"]}
    campos = leer("evaluacion_atributos")
    consultas = leer("evaluacion_consultas")
    pares = leer("evaluacion_pares")
    criterios = leer("criterios_consultas")
    criterios_q = {r["consulta"]: r["consulta_ejecutada"] for r in criterios}
    reales = {i for i,r in registros.items() if r.get("producto_comun")}
    muestra = {r["id_anuncio"] for r in campos}
    verificar(len(muestra) == len(campos) and muestra <= registros.keys(), "Identificadores de atributos inconsistentes.")
    verificar(reales <= muestra and len(muestra-reales) >= 30, "Muestra insuficiente de atributos.")
    verificar(all(r["revisado"] == "1" for r in campos), "Hay anuncios pendientes de revisión.")
    atributos = texto.evaluar_atributos_manual(campos)
    verificar(atributos["estado"] == "completa", "Falta completar atributos.")
    verificar(len(criterios_q) == len(criterios) >= 8 and len(consultas) == 10*len(criterios), "Faltan consultas o posiciones.")
    for q, ejecutada in criterios_q.items():
        verificar(modelo["indice"].corregir(q,modelo["gazetteer"]) == ejecutada, "Cambió la consulta corregida.")
        for metodo in ("tfidf","bm25"):
            filas = sorted((r for r in consultas if r["consulta"]==q and r["estrategia"]==metodo), key=lambda r:int(r["posicion"]))
            verificar([f["posicion"] for f in filas] == list("12345"), f"Posiciones inválidas para {q} en {metodo}.")
            ids = [h["id_anuncio"] for h in modelo["indice"].buscar(ejecutada,metodo,5)]
            verificar([f["id_anuncio"] for f in filas]==ids+[""]*(5-len(ids)), f"El orden cambió para {q} en {metodo}.")
    verificar(all(r["relevante"] in {"0","1"} and (r["id_anuncio"] or r["relevante"]=="0") for r in consultas), "Faltan juicios de relevancia.")
    resultados = texto.metricas_busqueda(consultas)
    verificar(not resultados["contradicciones"], "Se asignaron marcas distintas al mismo anuncio para una consulta.")
    with closing(sqlite3.connect((raiz/"comparador_precios.sqlite").resolve().as_uri()+"?mode=ro",uri=True)) as con:
        verificar(con.execute("PRAGMA integrity_check").fetchone()[0]=="ok", "SQLite no pasó la verificación.")
        decisiones = {(a,b):(estado,puntaje) for a,b,estado,puntaje in con.execute(
            "SELECT id_anuncio_a,id_anuncio_b,estado,puntaje FROM emparejamientos_auto")}
    verificar(len({(p["id_anuncio_a"],p["id_anuncio_b"]) for p in pares})==len(pares)>=30, "Revisa el tamaño o los duplicados de la muestra de pares.")
    for p in pares:
        ids = p["id_anuncio_a"],p["id_anuncio_b"]
        verificar(not reales.intersection(ids) and ids in decisiones, "Hay un par ajeno a la muestra externa.")
        verificar(p["equivalente"] in {"0","1"}, "Falta revisar un par.")
        estado = "validada" if p["equivalente"]=="1" else "rechazada"
        verificar(decisiones[ids][0] == estado and abs(decisiones[ids][1]-float(p["puntaje"]))<1e-6,
                  "El estado o puntaje de un par difiere entre el CSV y SQLite.")
    evaluacion = texto.evaluar_pares_manual(pares)
    return {"anuncios_revisados":len(campos), "comparables":len(reales),
            "exactitud":{r["atributo"]:round(r["exactitud"],4) for r in atributos["por_atributo"]},
            "consultas":len(criterios_q),"posiciones":len(consultas),
            "posiciones_con_anuncio":sum(bool(f["id_anuncio"]) for f in consultas),
            "relevantes":sum(int(f["relevante"]) for f in consultas),
            "estrategias":resultados["resumen"],"pares_revisados":evaluacion["revisados"],
            "pares_aceptados":evaluacion["aciertos"],"precision_pares":evaluacion["precision"]}


if __name__ == "__main__":
    print(json.dumps(comprobar(),ensure_ascii=False,indent=2))
