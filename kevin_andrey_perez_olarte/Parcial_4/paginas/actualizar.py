"""Página Actualizar datos: llama a scraper.ejecutar_recoleccion (en línea o sin conexión) y muestra el resumen."""
import streamlit as st

import cache
import db
import scraper
import ui

e = ui.cargar_ejecuciones()
st.title("🔄 Actualizar precios")
st.markdown("El botón llama a las funciones de `scraper.py` (el mismo módulo del Taller 1). Cada comercio se inserta en una "
            "transacción: si uno falla, se registra como *parcial* o *fallida* y se continúa con los demás. Las observaciones "
            "nuevas **se agregan** sin borrar las anteriores.")
st.info("Si la aplicación corre en un servidor (p. ej. Streamlit Community Cloud), los comercios suelen bloquear la "
        "consulta automática; en ese caso use el modo **sin conexión**, que reprocesa las copias de `raw/`. En la nube "
        "los cambios en la base se pierden al reiniciar la aplicación.")

modo = st.radio("Modo", ["En línea (consulta los sitios)", "Sin conexión (reprocesa raw/)"], key="act_modo")
com = cache.comercios()
sel = st.multiselect("Comercios", list(com.nombre), default=list(com.nombre), key="act_com")
claves = [com.comercio[com.nombre == n].iloc[0] for n in sel]
ejec_raw = None
if modo.startswith("Sin"):
    disponibles = scraper.ejecuciones_raw()
    if not disponibles:
        st.error("No hay copias en `raw/` para reprocesar.")
        st.stop()
    ejec_raw = st.selectbox("Copia cruda a reprocesar", disponibles, key="act_raw")
else:
    st.caption("Hay una pausa de 3 s entre peticiones y un tope de peticiones por comercio, así que la captura completa "
               "puede tardar varios minutos. Se respeta `robots.txt`.")

previo = st.session_state.get("ultimo_resumen")
if previo is not None:
    st.success(f"Última actualización desde esta sesión: ejecución **{previo['ejecucion']}**.")
    st.dataframe(previo["recoleccion"], hide_index=True, width="stretch")
    st.markdown("**Resumen por comercio**")
    st.dataframe(previo["resumen"], hide_index=True, width="stretch", column_config={
        "productos_recolectados": "Productos recolectados", "productos_nuevos": "Productos nuevos",
        "cambios_de_precio": "Cambios de precio", "no_observados": "No observados", "comparada_con": "Comparada con"})

if st.button("Actualizar precios", type="primary", disabled=not claves):
    avance = []
    with st.status("Actualizando precios...", expanded=True) as estado:
        def progreso(mensaje, **datos):
            st.write(mensaje)
            avance.append(mensaje)
        try:
            kw = {"modo": "offline", "ejecucion_raw": ejec_raw} if ejec_raw else {"modo": "online"}
            rec = scraper.ejecutar_recoleccion(comercios=claves, progreso=progreso, **kw)
        except Exception as ex:                          # noqa: BLE001 - mensaje claro en vez de un error técnico
            estado.update(label="La actualización no pudo completarse", state="error")
            st.error(f"No se pudo actualizar: {ex}. Pruebe el modo sin conexión.")
            st.stop()
        fallidas = rec[rec.estado == "fallida"]
        estado.update(label="Actualización terminada" if fallidas.empty else "Terminó con comercios fallidos",
                      state="complete" if fallidas.empty else "error")
    nueva = str(rec.ejecucion.iloc[0])
    cache.invalidar()                                    # indicadores, gráficos y tablas se recalculan
    st.session_state["ultimo_resumen"] = {
        "ejecucion": nueva,
        "recoleccion": rec.rename(columns={"ejecucion": "Ejecución", "comercio": "Comercio", "registros": "Registros",
                                           "total_sitio": "Total en el sitio", "estado": "Estado", "insertados": "Insertados",
                                           "rechazados": "Rechazados", "motivo": "Motivo si falló"}),
        "resumen": db.resumen_ejecucion(nueva)}
    st.session_state["_forzar_ejec"] = nueva
    st.rerun()
