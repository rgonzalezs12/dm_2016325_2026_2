"""Taller 10 - Ejercicio 2: explorador de arriendos en Streamlit.
Autor: Kevin Andrey Perez Olarte
Ejecutar:  streamlit run app.py     (requiere arriendos.csv en la misma carpeta)
"""
import numpy as np, pandas as pd
import plotly.express as px
import streamlit as st
from scipy import stats

st.set_page_config(page_title="Explorador de arriendos", layout="wide")

@st.cache_data
def cargar():
    return pd.read_csv("arriendos.csv")

def limites_iqr(x):
    q1, q3 = x.quantile(.25), x.quantile(.75)
    i = q3 - q1
    return q1 - 1.5 * i, q3 + 1.5 * i

df = cargar()

# ---- 1. Sidebar: filtros
with st.sidebar:
    st.header("Filtros")
    ciudad = st.selectbox("Ciudad", ["Todas"] + sorted(df["ciudad"].unique()))
    est_min, est_max = st.slider("Rango de estrato", 1, 6, (1, 6))
    umbral = st.slider("Umbral de |asimetría| (regla de decisión)", 0.0, 2.0, 0.5, 0.1,
                       help="Convención práctica: 0,5. Muévelo y mira cuándo cambia la decisión.")
    st.caption("Kevin Andrey Perez Olarte")

datos = df[df["estrato"].between(est_min, est_max)]
if ciudad != "Todas":
    datos = datos[datos["ciudad"] == ciudad]

st.title("Explorador de arriendos")
st.caption(f"Grupo filtrado: {ciudad} · estratos {est_min} a {est_max} · {len(datos)} registros")
if len(datos) < 10:
    st.error("Muy pocos registros para calcular medidas confiables. Amplía los filtros.")
    st.stop()

x = datos["arriendo"]
media, mediana, de = x.mean(), x.median(), x.std()
q1, q3 = x.quantile(.25), x.quantile(.75)
iqr = q3 - q1
cv = de / media * 100
asim = stats.skew(x, bias=False)
lo, hi = limites_iqr(x)
atip = datos[(x < lo) | (x > hi)]

# ---- 3. Regla automática: qué medida de centro mostrar
if abs(asim) > umbral:
    centro_nombre, centro, disp_nombre, disp = "Mediana", mediana, "IQR", iqr
    motivo = (f"|asimetría| = {abs(asim):.2f} > {umbral:.1f}: la distribución es sesgada, "
              "así que la media la jalan los valores extremos. Se reporta mediana e IQR.")
else:
    centro_nombre, centro, disp_nombre, disp = "Media", media, "DE", de
    motivo = (f"|asimetría| = {abs(asim):.2f} ≤ {umbral:.1f}: distribución aproximadamente simétrica. "
              "Se reporta media y desviación estándar.")

# ---- 2. Métricas
c1, c2, c3, c4 = st.columns(4)
c1.metric(f"Arriendo típico ({centro_nombre})", f"$ {centro:,.0f}")
c2.metric(f"Dispersión ({disp_nombre})", f"$ {disp:,.0f}")
c3.metric("CV", f"{cv:.1f}%")
c4.metric("Atípicos (regla IQR)", len(atip))
st.info(f"**¿Por qué {centro_nombre.lower()}?** {motivo}")

# Regla CV
if cv > 30:
    st.warning(f"CV = {cv:.1f}% > 30%: el grupo es **heterogéneo**. "
               "Cuidado: unos pocos valores extremos (p. ej. errores de digitación) inflan el CV.")
else:
    st.success(f"CV = {cv:.1f}% ≤ 30%: variabilidad baja o moderada.")

tab_h, tab_a, tab_c = st.tabs(["Histograma", "Atípicos", "Correlaciones"])

with tab_h:
    fig = px.histogram(datos, x="arriendo", nbins=40, title="Distribución del arriendo")
    fig.add_vline(x=media, line_dash="dash", line_color="red", annotation_text="Media")
    fig.add_vline(x=mediana, line_color="green", annotation_text="Mediana", annotation_position="top left")
    st.plotly_chart(fig, width="stretch")

with tab_a:
    # Atípico != error: la app marca, no elimina ni etiqueta como error.
    st.write(f"Límites de la regla del IQR: **[{lo:,.0f} ; {hi:,.0f}]**. "
             "Un atípico es un valor inusual **dentro de este grupo**; no necesariamente un error.")
    tabla = atip.assign(marca="atípico (revisar)").sort_values("arriendo", ascending=False)
    st.dataframe(tabla, width="stretch")
    st.download_button("Descargar atípicos (.csv)", tabla.to_csv(index=False).encode("utf-8"),
                       "atipicos.csv", "text/csv")

with tab_c:
    # Estrato es ordinal -> Spearman, no Pearson.
    st.write("Se usa **Spearman** porque `estrato` es una variable ordinal y la relación "
             "con el arriendo puede ser monótona pero no lineal.")
    corr = datos[["arriendo", "estrato", "area_m2", "antiguedad"]].corr(method="spearman").round(2)
    st.plotly_chart(px.imshow(corr, text_auto=True, zmin=-1, zmax=1,
                              color_continuous_scale="RdBu_r", title="Correlación de Spearman"),
                    width="stretch")
