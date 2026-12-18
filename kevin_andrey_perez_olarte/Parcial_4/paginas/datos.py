"""Página Origen y calidad de los datos: ejecuciones, trazabilidad hasta raw/, rechazos, correcciones y disponibilidad."""
import pandas as pd
import streamlit as st

import cache
import scraper
import ui

e = ui.cargar_ejecuciones()
st.title("🔎 Origen y calidad de los datos")
st.markdown("Todos los datos salen del scraper (`scraper.py`) ejecutado sobre los sitios de los comercios. Cada observación "
            "conserva su ejecución, su fecha-hora y el archivo crudo de `raw/` del que salió.")

st.subheader("Ejecuciones registradas")
st.dataframe(cache.ejecuciones_detalle(), hide_index=True, width="stretch")

st.subheader("Trazabilidad hasta las copias crudas")
rc = cache.raw_claves().copy()
rc["existe"] = [(scraper.CFG["dir_raw"] / c / x / f"{k}.gz").exists()
                for c, x, k in zip(rc.comercio, rc.ejecucion_id, rc.raw_clave)]
res = rc.groupby(["ejecucion_id", "comercio"]).agg(archivos=("raw_clave", "nunique"), encontrados=("existe", "sum"),
                                                   observaciones=("observaciones", "sum")).reset_index()
res["verificado"] = res.archivos == res.encontrados
st.dataframe(res, hide_index=True, width="stretch")
if res.verificado.all():
    st.success("Todas las observaciones remiten a una copia cruda existente en `raw/`.")
else:
    st.error("Hay observaciones cuya copia cruda no se encontró en `raw/`.")

st.subheader("Disponibilidad (disponible / agotado / no observado)")
ejec = ui.selector_ejecucion(e, "dat_ejec")
disp = cache.disponibilidad_resumen(ejec)
if disp.empty:
    ui.sin_datos("Sin datos de disponibilidad para esa ejecución.")
else:
    st.dataframe(disp.pivot_table(index="comercio", columns="estado", values="anuncios", fill_value=0).reset_index(),
                 hide_index=True, width="stretch")
    st.caption("«No observado» es un anuncio conocido que no apareció en esa ejecución; no se interpreta como agotado ni retirado.")

st.subheader("Observaciones rechazadas por la validación")
rj = cache.rechazadas()
st.dataframe(rj, hide_index=True, width="stretch") if len(rj) else st.info("Ninguna observación fue rechazada.")

st.subheader("Correcciones registradas")
st.dataframe(cache.correcciones(), hide_index=True, width="stretch")
