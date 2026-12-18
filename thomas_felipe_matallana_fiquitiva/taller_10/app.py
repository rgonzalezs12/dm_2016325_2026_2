"""Explorador de la clase 10. Ejecutar: streamlit run app.py."""
from pathlib import Path
import numpy as np
import pandas as pd
import streamlit as st
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parent
st.set_page_config(page_title="Arriendos",layout="wide")
st.title("Explorador de arriendos")
st.caption("Datos simulados de la clase 10 · Valores mensuales en COP")
limpio = st.sidebar.checkbox("Usar datos con errores confirmados corregidos")
archivo = ROOT / ("arriendos_limpios.csv" if limpio else "arriendos.csv")
if not archivo.exists():
    st.info("Ejecuta generar_datos.R y renderiza informe.qmd para generar ambos CSV.")
    st.stop()
d = pd.read_csv(archivo)
ciudades = st.sidebar.multiselect("Ciudad",sorted(d.ciudad.unique()),default=sorted(d.ciudad.unique()))
estratos = st.sidebar.slider("Estrato",1,6,(1,6))
d = d[d.ciudad.isin(ciudades) & d.estrato.between(*estratos)].copy()
if len(d) < 2:
    st.info("Selecciona un grupo con al menos dos registros.")
    st.stop()
x = d.arriendo
q1,q3 = x.quantile([.25,.75]); iqr=q3-q1
out = d[(x<q1-1.5*iqr)|(x>q3+1.5*iqr)]
sd=x.std(); mean=x.mean(); median=x.median()
moment2=((x-mean)**2).mean()
skew=((x-mean)**3).mean()/moment2**1.5 if moment2 else 0.0
cv=100*sd/mean if mean else np.nan
robusto=abs(skew)>.5
cols=st.columns(3)
cols[0].metric("Arriendo típico: "+("mediana" if robusto else "media"),f"${median if robusto else mean:,.0f}")
cols[1].metric("CV",f"{cv:.1f}%")
cols[2].metric("Atípicos",len(out))
st.info(f"Asimetría = {skew:.2f}. "+("Se usa mediana e IQR" if robusto else "Se usa media y DE")+
        f"; dispersión = ${iqr if robusto else sd:,.0f}. n = {len(d)}.")
if cv>30: st.warning("Grupo heterogéneo: CV superior al 30%.")
a,b,c=st.tabs(["Distribución","Atípicos","Correlaciones"])
with a:
    fig,ax=plt.subplots(); ax.hist(x,bins=30,color="#188977")
    ax.axvline(mean,color="#c25535",label="Media"); ax.axvline(median,color="#245c73",label="Mediana")
    ax.set(xlabel="Arriendo (COP)",ylabel="Frecuencia"); ax.legend(); st.pyplot(fig); plt.close(fig)
with b:
    st.caption("Atípico no significa error. La regla se recalcula dentro del grupo filtrado.")
    st.dataframe(out)
    st.download_button("Descargar atípicos",out.to_csv(index=False).encode("utf-8"),"atipicos.csv","text/csv")
with c:
    corr=d[["estrato","area_m2","antiguedad","arriendo"]].corr(method="spearman")
    st.caption("Spearman respeta el carácter ordinal del estrato; una correlación indefinida aparece vacía.")
    fig,ax=plt.subplots(); im=ax.imshow(corr,vmin=-1,vmax=1,cmap="RdBu")
    ax.set_xticks(range(4),corr.columns,rotation=30); ax.set_yticks(range(4),corr.columns)
    for i in range(4):
        for j in range(4): ax.text(j,i,f"{corr.iloc[i,j]:.2f}",ha="center",va="center")
    fig.colorbar(im,ax=ax); st.pyplot(fig); plt.close(fig)
