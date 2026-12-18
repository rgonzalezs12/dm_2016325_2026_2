"""streamlit run revisar.py : confirmar las marcas. Solo las filas marcadas en 'visto' quedan a tu nombre."""
import pandas as pd, streamlit as st
st.set_page_config(layout="wide")
for f, cols in {"evaluacion_consultas.csv": ["relevante"], "pares_canasta.csv": ["correcto"], "pares_revisados.csv": ["correcto"],
                "atributos_revisar.csv": ["marca_ok", "contenido_ok", "paquetes_ok", "variante_ok"]}.items():
    d = pd.read_csv(f)
    if "visto" not in d: d["visto"] = False
    st.subheader(f"{f}: {int(d.visto.sum())} de {len(d)} vistas")
    n = st.data_editor(d, key=f, hide_index=True, disabled=[c for c in d if c not in cols + ["visto"]])
    if st.button("Guardar", key="g" + f):
        n.loc[n.visto, "revisor"] = "estudiante"
        n.to_csv(f, index=False); st.rerun()
