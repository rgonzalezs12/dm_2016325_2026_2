"""ui.py - Utilidades de interfaz compartidas: colores, formato (COP, fechas) y panel lateral de filtros.
No contiene SQL: todo dato llega de db.py a través de cache.py."""
from __future__ import annotations

import pandas as pd
import streamlit as st

import cache
import db

# Un color fijo por comercio en TODA la aplicación (paleta apta para daltonismo)
COLOR = {"La Rebaja": "#D55E00", "Droguerías Cafam": "#0072B2", "Locatel Colombia": "#009E73"}
ORDEN = list(COLOR)
ESTADO_TXT = {"completa": "completa", "parcial": "parcial", "fallida": "fallida"}


def cop(x) -> str:
    return "—" if x is None or pd.isna(x) else "$" + f"{x:,.0f}".replace(",", ".")


def num(x, d: int = 1) -> str:
    return "—" if x is None or pd.isna(x) else f"{x:,.{d}f}".replace(",", "§").replace(".", ",").replace("§", ".")


def pct(x, d: int = 1) -> str:
    return "—" if x is None or pd.isna(x) else num(x, d) + " %"


def fecha(iso) -> str:
    """'2026-10-08...' -> '08/10/2026'."""
    s = str(iso or "")[:10]
    return f"{s[8:10]}/{s[5:7]}/{s[0:4]}" if len(s) == 10 else "—"


def cargar_ejecuciones() -> pd.DataFrame:
    """Lista de ejecuciones o, si la base no está disponible, un mensaje claro y se detiene la página."""
    try:
        e = cache.ejecuciones()
    except Exception:                                     # noqa: BLE001 - mensaje entendible en vez de un error técnico
        st.error("No se pudo abrir la base de datos. Verifique que `comparador_precios.sqlite` esté junto a `app.py`.")
        st.stop()
    if e.empty or e.observaciones.sum() == 0:
        st.warning("La base todavía no tiene observaciones. Use la página **Actualizar datos** (modo sin conexión "
                   "reprocesa las copias de `raw/`).")
        st.stop()
    return e


def etiqueta_ejecucion(fila) -> str:
    return f"{fecha(fila.fecha)} · {fila.ejecucion_id} ({fila.estado})"


def selector_ejecucion(e: pd.DataFrame, clave: str, etiqueta: str = "Ejecución", predeterminada: str | None = None):
    ids = list(e.ejecucion_id)
    nombres = {r.ejecucion_id: etiqueta_ejecucion(r) for r in e.itertuples()}
    idx = ids.index(predeterminada) if predeterminada in ids else 0
    return st.selectbox(etiqueta, ids, index=idx, format_func=nombres.get, key=clave)


def encabezado_datos(ejecucion: str, e: pd.DataFrame) -> None:
    fila = e[e.ejecucion_id == ejecucion].iloc[0]
    st.caption(f"📅 Datos de la ejecución **{ejecucion}**, capturados el **{fecha(fila.fecha)}** · estado: "
               f"**{fila.estado}** · precios en **pesos colombianos (COP)** por empaque, tal como los publica cada sitio "
               "(sin envío ni dirección de entrega).")


def ejecucion_previa(e: pd.DataFrame, ejecucion: str):
    """Ejecución inmediatamente anterior que no haya fallado, o None."""
    ant = e[(e.ejecucion_id < ejecucion) & (e.estado != "fallida") & (e.observaciones > 0)]
    return None if ant.empty else str(ant.ejecucion_id.iloc[0])


def fig_estilo(fig, alto: int = 420, titulo: str | None = None):
    fig.update_layout(template="plotly_white", height=alto, margin=dict(t=60 if titulo else 30, l=10, r=10, b=40),
                      title=dict(text=titulo, x=0, font=dict(size=15)) if titulo else None,
                      legend=dict(orientation="h", x=0, y=1.02, yanchor="bottom", title=""))
    return fig


def mostrar(fig) -> None:
    st.plotly_chart(fig, width="stretch", config={"displaylogo": False})


def sin_datos(mensaje: str = "Ningún producto cumple los filtros elegidos. Amplíe el rango de precio o quite algún filtro.") -> None:
    st.info(mensaje)


def sidebar_filtros(e: pd.DataFrame) -> db.Filtros:
    """Panel lateral con filtros combinables. Una selección vacía significa 'sin filtrar'."""
    pend = st.session_state.pop("_forzar_ejec", None)       # tras una actualización se muestra la ejecución nueva
    if pend:
        st.session_state["f_ejec"] = pend
    completas = e[e.estado == "completa"]
    por_defecto = str(completas.ejecucion_id.iloc[0]) if len(completas) else str(e.ejecucion_id.iloc[0])
    with st.sidebar:
        st.header("Filtros")
        ejec = selector_ejecucion(e, "f_ejec", "Ejecución (fecha de captura)", por_defecto)
        op = cache.opciones_filtros(ejec)
        com = cache.comercios()
        nombre_a_clave = dict(zip(com.nombre, com.comercio))
        sel_com = st.multiselect("Comercio", list(com.nombre), placeholder="Todos", key="f_com")
        sel_sub = st.multiselect("Subcategoría", op["subcategorias"], placeholder="Todas", key="f_sub")
        sel_mar = st.multiselect("Marca", op["marcas"], placeholder="Todas", key="f_mar")
        lo, hi = op["precio_min"], op["precio_max"]
        if hi > lo:
            rango = st.slider("Rango de precio (COP)", float(lo), float(hi), (float(lo), float(hi)), step=500.0,
                              format="$%.0f", key="f_precio")
        else:
            rango = (lo, hi)
        promo = st.checkbox("Solo promociones", key="f_promo")
        comp = st.checkbox("Solo comparables (en los 3 comercios)", key="f_comp")
        texto = st.text_input("Buscar en el nombre o texto del anuncio", max_chars=60, key="f_texto",
                              placeholder="p. ej. acetaminofén 500")
    return db.Filtros(ejecucion=ejec, comercios=tuple(nombre_a_clave[n] for n in sel_com),
                      subcategorias=tuple(sel_sub), marcas=tuple(sel_mar),
                      precio_min=None if rango[0] <= lo else rango[0], precio_max=None if rango[1] >= hi else rango[1],
                      solo_promo=promo, solo_comparables=comp, texto=texto)
