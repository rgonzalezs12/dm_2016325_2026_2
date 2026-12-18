"""Revisión humana de las tres muestras de la construcción local."""
import csv
import hashlib
import io
import math
import os
from pathlib import Path
import tempfile

import pandas as pd
import streamlit as st

import db
import texto
from integracion_texto import guardar_revision, pares_guardados

RAIZ = Path(db.DB).resolve().parent
CAMPOS = {
    "marca": "Marca",
    "contenido_total": "Contenido total",
    "unidad": "Unidad",
    "unidades_empaque": "Unidades por paquete",
    "variante": "Variante",
}
ESTADOS = {"validada": "1", "rechazada": "0"}


def leer_csv(ruta):
    with ruta.open(encoding="utf-8-sig", newline="") as archivo:
        lector = csv.DictReader(archivo)
        return lector.fieldnames, list(lector)


def exportar(campos, filas):
    salida = io.StringIO(newline="")
    escritor = csv.DictWriter(salida, fieldnames=campos)
    escritor.writeheader()
    escritor.writerows(filas)
    return salida.getvalue().encode("utf-8-sig")


def guardar():
    # Usar un archivo temporal en el mismo directorio para evitar CSV truncados.
    if hashlib.sha256(ruta.read_bytes()).digest() != huella:
        st.warning("La muestra cambió mientras la revisabas. Recarga la página antes de volver a guardar.")
        st.stop()
    temporal = None
    try:
        with tempfile.NamedTemporaryFile(dir=RAIZ, delete=False, suffix=".tmp") as archivo:
            temporal = Path(archivo.name)
            archivo.write(exportar(campos, filas))
        os.replace(temporal, ruta)
    except OSError:
        st.error("No se pudo guardar el CSV. Si lo tienes abierto en otra aplicación, ciérralo y vuelve a intentarlo.")
        st.stop()
    finally:
        if temporal:
            temporal.unlink(missing_ok=True)
    st.session_state["revision_guardada"] = True
    st.rerun()


def opcion_binaria(etiqueta, anterior, clave, si, no):
    opciones = {"": "Pendiente", "1": si, "0": no}
    return st.radio(etiqueta, list(opciones), format_func=opciones.get, horizontal=True,
                    index=list(opciones).index(anterior), key=clave)


def mostrar_progreso(pendientes, total):
    st.progress((total - pendientes) / total if total else 0,
                text=f"{total - pendientes} de {total} revisados · {pendientes} pendientes")


def selector(opciones, rotulo, etiqueta, key):
    solo_pendientes = st.checkbox("Mostrar solo pendientes", value=True, key="pendientes_" + key)
    indices = [i for i, pendiente in enumerate(opciones) if pendiente or not solo_pendientes]
    if not indices:
        st.info("No quedan casos pendientes. Desmarca el filtro para consultar o corregir una decisión.")
        return None
    return st.selectbox(rotulo, indices, format_func=etiqueta, key="caso_" + key)


def evidencia(texto_original):
    if texto_original:
        st.text(texto_original)


def revisar_consultas():
    _, resultados = leer_csv(RAIZ / "resultados_consultas.csv")
    claves = ("consulta", "estrategia", "posicion", "id_anuncio")
    detalles = {tuple(f[k] for k in claves): f for f in resultados}
    grupos = {}
    for f in filas:
        grupos.setdefault((f["consulta"], f["estrategia"]), []).append(f)
    pares = list(grupos)
    revisables = [f for f in filas if f["id_anuncio"]]
    mostrar_progreso(sum(not f["relevante"] for f in revisables), len(revisables))
    st.caption("Las posiciones sin anuncio cuentan como cero en Precision@5 y no requieren evaluación.")
    pendientes = [any(f["id_anuncio"] and not f["relevante"] for f in grupos[p]) for p in pares]
    idx = selector(pendientes, "Consulta y estrategia", lambda i: f"{pares[i][0]} · {pares[i][1].upper()}", "consulta")
    if idx is not None:
        grupo = grupos[pares[idx]]
        detalle = detalles[tuple(grupo[0][k] for k in claves)]
        st.info(detalle["criterio_relevancia"])
        st.caption(f"Consulta ejecutada tras corrección ortográfica · {detalle['consulta_ejecutada']}")
        cambios = []
        with st.form("form_consultas"):
            for r in grupo:
                d = detalles[tuple(r[k] for k in claves)]
                if not r["id_anuncio"]:
                    st.caption(f"Posición {r['posicion']} · Sin resultado")
                    continue
                st.write(f"**{r['posicion']}. {d['nombre_original']}** · {d['comercio']}")
                with st.expander("Texto del anuncio · posición " + r["posicion"]):
                    evidencia(d["texto_evidencia"])
                clave = f"q_{idx}_{r['posicion']}_{r['id_anuncio']}"
                valor = opcion_binaria("Relevancia", r["relevante"], clave, "1 · Relevante", "0 · Irrelevante")
                cambios.append((r, valor))
            if st.form_submit_button("Guardar consulta", type="primary"):
                for r, valor in cambios:
                    r["relevante"] = valor
                guardar()
    m = texto.metricas_busqueda(filas)
    if m["contradicciones"]:
        st.warning("El mismo anuncio recibió decisiones distintas para la misma consulta. Revisa " +
                   ", ".join(m["contradicciones"]) + " para calcular nDCG@5.")
    with st.expander("Precision@5, MRR@5 y nDCG@5"):
        st.caption("Los promedios por estrategia aparecen cuando todas sus consultas están revisadas.")
        st.caption("nDCG@5 da más peso a los primeros lugares. Su orden ideal usa los relevantes distintos encontrados entre ambas estrategias. Requiere decisiones coherentes en las dos listas.")
        st.dataframe(pd.DataFrame(m["resumen"]), hide_index=True, width="stretch")
        st.dataframe(pd.DataFrame(m["por_consulta"]), hide_index=True, width="stretch")


def validar_referencia(referencia):
    for campo, valor in referencia.items():
        if not valor:
            raise ValueError(f"Completa el campo {CAMPOS[campo]} o indica __AUSENTE__.")
        if valor == "__AUSENTE__":
            continue
        if campo == "unidad" and valor not in ("mL", "g", "unidad"):
            raise ValueError("Usa mL, g o unidad para el campo Unidad.")
        if campo in ("contenido_total", "unidades_empaque"):
            numero = float(valor.replace(",", "."))
            if not math.isfinite(numero) or numero <= 0 or (campo == "unidades_empaque" and not numero.is_integer()):
                raise ValueError("El contenido debe ser positivo y el número de unidades debe ser un entero positivo.")
            referencia[campo] = str(int(numero)) if numero.is_integer() else str(numero)


def revisar_atributos():
    pendientes = [r["revisado"] != "1" for r in filas]
    mostrar_progreso(sum(pendientes), len(filas))
    idx = selector(pendientes, "Anuncio", lambda i: f"{i + 1}. {filas[i]['nombre_original']} · {filas[i]['comercio']}", "atributo")
    if idx is not None:
        r = filas[idx]
        st.write("**" + r["nombre_original"] + "**")
        st.caption("Presentación publicada · " + (r["presentacion_original"] or "Sin dato"))
        evidencia(r["texto_evidencia"])
        st.caption("Transcribe solo lo que puedas verificar. Usa __AUSENTE__ si falta evidencia. "
                   "Expresa el total de todo el paquete en mL, g o unidad.")
        with st.form("form_atributos"):
            referencia = {}
            for campo, nombre in CAMPOS.items():
                referencia[campo] = st.text_input(nombre, value=r[campo + "_real"],
                    key="a_" + r["id_anuncio"] + campo).strip()
            notas = st.text_input("Observaciones", value=r["observaciones"], key="na_" + r["id_anuncio"])
            if st.form_submit_button("Guardar referencia revisada", type="primary"):
                try:
                    validar_referencia(referencia)
                except ValueError as error:
                    st.error(str(error))
                else:
                    r.update({k + "_real": v for k, v in referencia.items()})
                    r.update(revisado="1", observaciones=notas)
                    guardar()
        with st.expander("Comparar con los valores extraídos"):
            st.table([{"Atributo": nombre, "Extracción": r[campo + "_predicho"] or "Sin dato"}
                      for campo, nombre in CAMPOS.items()])
    m = texto.evaluar_atributos_manual(filas)
    with st.expander("Exactitud por atributo"):
        st.dataframe(pd.DataFrame(m["por_atributo"]), hide_index=True, width="stretch")
        if m["errores"]:
            st.dataframe(pd.DataFrame(m["errores"]), hide_index=True, width="stretch")


def revisar_pares():
    estados = {tuple(sorted((p["id_anuncio_a"], p["id_anuncio_b"]))): p["estado"]
               for p in pares_guardados()}
    sincronizados = 0
    for r in filas:
        estado = estados.get(tuple(sorted((r["id_anuncio_a"], r["id_anuncio_b"]))))
        if estado in ESTADOS and ESTADOS[estado] != r["equivalente"]:
            r["equivalente"] = ESTADOS[estado]
            sincronizados += 1
    if sincronizados:
        st.info(f"Se muestran {sincronizados} decisiones del buscador que difieren del CSV. "
                "Al guardar o descargar se incluyen esas decisiones.")
        if st.button("Guardar decisiones del buscador en el CSV"):
            guardar()
    m = texto.evaluar_pares_manual(filas)
    mostrar_progreso(m["pendientes"], m["total"])
    st.caption("Precisión de la muestra revisada · " +
               (f"{m['precision']:.1%}" if m["precision"] is not None else "Pendiente"))
    idx = selector([not r["equivalente"] for r in filas], "Par propuesto",
                   lambda i: f"{i + 1}. {filas[i]['nombre_a']} / {filas[i]['nombre_b']}", "par")
    if idx is not None:
        r = filas[idx]
        st.write("Comprueba que coincidan la marca, la variante, el contenido y las unidades del paquete.")
        for col, letra in zip(st.columns(2), ("a", "b")):
            with col:
                st.caption(r["comercio_" + letra])
                st.write("**" + r["nombre_" + letra] + "**")
                evidencia(r["texto_" + letra])
        with st.expander("Puntaje y evidencia complementaria"):
            st.write(f"Puntaje {float(r['puntaje']):.3f} · {r['estrato']}")
            st.write(f"EAN del primer anuncio {r['ean_a'] or 'sin dato'} · EAN del segundo {r['ean_b'] or 'sin dato'}")
        a, b = r["id_anuncio_a"], r["id_anuncio_b"]
        with st.form("form_pares"):
            valor = opcion_binaria("¿Son la misma presentación?", r["equivalente"], f"p_{a}_{b}",
                                   "1 · Validar", "0 · Rechazar")
            notas = st.text_input("Observaciones", value=r["observaciones"], key=f"np_{a}_{b}")
            if st.form_submit_button("Guardar revisión del par", type="primary"):
                if not valor:
                    st.warning("Elige validar o rechazar para guardar una decisión.")
                else:
                    guardar_revision(a, b, "validada" if valor == "1" else "rechazada")
                    r.update(equivalente=valor, observaciones=notas)
                    guardar()


st.subheader("Revisión manual")
resumen = RAIZ / 'artifacts' / 'informe_datos.json'
if resumen.exists():
    import json
    datos = json.loads(resumen.read_text(encoding='utf-8'))
    elegida = next(r for r in datos['curva_emparejamiento'] if r['umbral'] == datos['umbral'])
    with st.expander('Cobertura y resultados de la reconstrucción'):
        cols = st.columns(4)
        cols[0].metric('Anuncios del corpus', datos['corpus']['anuncios'])
        cols[1].metric('Sin descripción', datos['corpus']['sin_descripcion'])
        cols[2].metric('Pares propuestos', datos['pares_propuestos'])
        cols[3].metric('Pares conocidos recuperados', f"{elegida['tp']} / {elegida['positivos_referencia']}")
        grupos = datos.get('grupos_iniciales', datos['grupos_emparejados'])
        st.write(f"Con umbral {datos['umbral']:.2f}, el modelo propuso {grupos['nuevos_en_al_menos_dos']} grupos nuevos en al menos dos tiendas. De ellos, {grupos['nuevos_en_todos']} tienen las tres conexiones.")
        st.caption("Estos recuentos describen los candidatos antes de aplicar las decisiones de revisión.")
        st.dataframe(pd.DataFrame(datos['curva_emparejamiento'])[['umbral','precision','recall','f1','tp','fp','fn','propuestas']], hide_index=True, width='stretch')
        st.caption('El umbral se ajustó sobre los ocho productos conocidos. La precisión en esta tabla se refiere solo a esos comparables.')
        if datos.get("validacion_producto", {}).get("pliegues"):
            validacion = datos["validacion_producto"]
            st.markdown("**Validación del umbral por producto**")
            st.caption("Cada fila reserva un producto. El umbral se elige con los restantes y cada par se evalúa una sola vez. El índice de títulos es común a todos los ensayos.")
            st.dataframe(validacion["pliegues"], hide_index=True, width="stretch")
            st.dataframe([validacion["global"]], hide_index=True, width="stretch")
    with st.expander("Del texto al índice de búsqueda"):
        st.dataframe(datos["impacto_vocabulario"], hide_index=True, width="stretch")
        if datos.get("poda_vocabulario"):
            st.caption("min_df indica en cuántos anuncios debe aparecer un rasgo. La búsqueda conserva los que aparecen una sola vez para admitir referencias raras.")
            st.dataframe(datos["poda_vocabulario"], hide_index=True, width="stretch")
if resumen.exists() and all((RAIZ / f"evaluacion_{k}.csv").is_file() for k in ("atributos","consultas","pares")):
    _, atr = leer_csv(RAIZ/"evaluacion_atributos.csv")
    _, cons = leer_csv(RAIZ/"evaluacion_consultas.csv")
    _, muestra = leer_csv(RAIZ/"evaluacion_pares.csv")
    reales = [r for r in cons if r["id_anuncio"]]
    estado_actual = {(r["id_anuncio_a"],r["id_anuncio_b"]):r["estado"] for r in pares_guardados()}
    completas = sum(r["revisado"]=="1" and all(r[k+"_real"] for k in CAMPOS) for r in atr)
    decisiones = sum(r["relevante"] in ("0","1") for r in reales)
    revisados = sum(r["equivalente"] in ("0","1") and r["equivalente"] == ESTADOS.get(
        estado_actual.get((r["id_anuncio_a"],r["id_anuncio_b"]))) for r in muestra)
    cols=st.columns(3)
    cols[0].metric("Anuncios revisados",f"{completas} / {len(atr)}")
    cols[1].metric("Resultados calificados",f"{decisiones} / {len(reales)}")
    cols[2].metric("Pares sincronizados",f"{revisados} / {len(muestra)}")
    if completas==len(atr) and decisiones==len(reales) and revisados==len(muestra) and not texto.metricas_busqueda(cons)["contradicciones"]:
        st.success("Revisión completa. Desmarca «Mostrar solo pendientes» para consultar la evidencia de cada decisión.")
    st.caption(f"Se excluyen del contador {len(cons)-len(reales)} posiciones sin anuncio. Los filtros del catálogo no afectan a las muestras.")
else:
    st.write("Consulta los textos de la muestra y registra las decisiones que hayas comprobado.")
if st.session_state.pop("revision_guardada", False):
    st.success("Revisión guardada. Puedes descargar el CSV actualizado.")
opciones = {"Consultas": ("consultas", revisar_consultas), "Atributos": ("atributos", revisar_atributos),
            "Pares de anuncios": ("pares", revisar_pares)}
seccion = st.radio("Muestra", list(opciones), horizontal=True, key="muestra_revision")
sufijo, revisar = opciones[seccion]
ruta = RAIZ / f"evaluacion_{sufijo}.csv"
if not ruta.exists() or (sufijo == "consultas" and not (RAIZ / "resultados_consultas.csv").exists()):
    st.info("Reconstruye los modelos desde SQLite en Actualizar datos para preparar las muestras.")
    st.stop()
huella = hashlib.sha256(ruta.read_bytes()).digest()
campos, filas = leer_csv(ruta)
if filas:
    revisar()
else:
    st.info("No hay casos disponibles para esta muestra.")
st.download_button("Descargar CSV de " + seccion.lower(), exportar(campos, filas), ruta.name, "text/csv")
st.caption("El guardado corresponde a esta instalación. Descarga tus revisiones antes de reiniciar una app publicada.")
