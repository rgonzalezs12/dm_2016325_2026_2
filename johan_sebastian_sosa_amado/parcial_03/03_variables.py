"""
Construcción de variables para el modelo de costo de las internaciones por asma.

Parte de la tabla asma_limpia (02_calidad_limpieza.py) y agrega:
  - edad en años y grupos de edad;
  - estado y región del hospital; internación fuera del municipio y del estado
    de residencia;
  - año, mes, día de la semana y fin de semana de la internación;
  - número y tipo de diagnósticos secundarios;
  - procedimiento solicitado y realizado agrupados, y si el procedimiento cambió;
  - uso, días y tipo de UCI;
  - camas totales, camas SUS y camas de UCI del hospital (CNES), si existe
    datos/cnes_camas.csv (03a_descarga_cnes.py).

Guarda la tabla asma_modelo en la base y un resumen en resultados/.

Uso: python 03_variables.py
"""

import numpy as np
import pandas as pd

from comun import CARPETA_DATOS, CARPETA_RESULTADOS, REGIONES, UF_CODIGO, conectar

DIAS_SEMANA = {0: "Lunes", 1: "Martes", 2: "Miércoles", 3: "Jueves", 4: "Viernes",
               5: "Sábado", 6: "Domingo"}
MINIMO_FRECUENCIA_PROCEDIMIENTO = 500


def grupo_edad(edad):
    return pd.cut(edad, bins=[-0.01, 4.99, 14.99, 39.99, 59.99, 200],
                  labels=["0 a 4", "5 a 14", "15 a 39", "40 a 59", "60 o más"]
                  ).astype(str).replace("nan", "Sin información")


def capitulo_cie10(codigo):
    """Capítulo CIE-10 resumido del primer diagnóstico secundario."""
    letra = codigo.str[:1]
    return np.select(
        [codigo.eq(""), letra.eq("J"), letra.eq("R"), letra.isin(["A", "B"])],
        ["Sin diagnóstico secundario", "Respiratorio (J)", "Síntomas y signos (R)",
         "Infecciosas (A-B)"],
        default="Otro capítulo")


def agrupar_frecuentes(serie, minimo):
    """Deja los códigos con al menos `minimo` casos y agrupa el resto como 'Otro'."""
    frecuencias = serie.value_counts()
    frecuentes = frecuencias[frecuencias >= minimo].index
    return serie.where(serie.isin(frecuentes), "Otro")


def main():
    con = conectar()
    datos = pd.read_sql_query("SELECT * FROM asma_limpia", con,
                              parse_dates=["dt_inter", "dt_saida", "nasc"])

    datos["grupo_edad"] = grupo_edad(datos["edad"])

    datos["uf_codigo"] = datos["munic_hosp"].str[:2]
    datos["region"] = datos["uf_codigo"].str[0].map(REGIONES).fillna("Sin información")
    datos["uf_hospital"] = datos["uf_codigo"].map(UF_CODIGO).fillna(datos["uf_hospital"])
    datos["fuera_municipio"] = (datos["munic_res"] != datos["munic_hosp"]).astype(int)
    datos["fuera_estado"] = (datos["munic_res"].str[:2] != datos["munic_hosp"].str[:2]).astype(int)

    datos["anio_internacion"] = datos["dt_inter"].dt.year
    datos["mes_internacion"] = datos["dt_inter"].dt.month
    datos["dia_semana"] = datos["dt_inter"].dt.dayofweek.map(DIAS_SEMANA)
    datos["fin_de_semana"] = datos["dt_inter"].dt.dayofweek.isin([5, 6]).astype(int)

    secundarios = datos[[f"diagsec{i}" for i in range(1, 10)]]
    datos["n_diag_secundarios"] = secundarios.ne("").sum(axis=1)
    datos["tiene_diag_secundario"] = (datos["n_diag_secundarios"] > 0).astype(int)
    datos["capitulo_diag_secundario"] = capitulo_cie10(datos["diagsec1"])
    tres = secundarios.apply(lambda columna: columna.str[:3])
    datos["sec_neumonia"] = tres.isin([f"J{n}" for n in range(12, 19)]).any(axis=1).astype(int)
    datos["sec_insuficiencia_respiratoria"] = tres.eq("J96").any(axis=1).astype(int)

    datos["proc_solicitado_grupo"] = agrupar_frecuentes(datos["proc_solicitado"],
                                                        MINIMO_FRECUENCIA_PROCEDIMIENTO)
    datos["proc_realizado_grupo"] = agrupar_frecuentes(datos["proc_realizado"],
                                                       MINIMO_FRECUENCIA_PROCEDIMIENTO)
    datos["cambio_procedimiento"] = (datos["proc_solicitado"] != datos["proc_realizado"]).astype(int)

    datos["uso_uci"] = (datos["uci_dias"] > 0).astype(int)

    archivo_cnes = CARPETA_DATOS / "cnes_camas.csv"
    if archivo_cnes.exists():
        camas = pd.read_csv(archivo_cnes, dtype={"CNES": str})
        camas["CNES"] = camas["CNES"].str.zfill(7)
        datos["CNES"] = datos["CNES"].str.zfill(7)
        datos = datos.merge(camas, on="CNES", how="left")
        print(f"Internaciones con camas del CNES: {datos['camas_total'].notna().mean():.1%}")
    else:
        print("No se encontró datos/cnes_camas.csv: el modelo se construye sin las camas del CNES")
        for columna in ["camas_total", "camas_sus", "camas_uci"]:
            datos[columna] = np.nan

    datos["log_val_tot"] = np.log(datos["val_tot"])
    datos.to_sql("asma_modelo", con, if_exists="replace", index=False)

    resumen = pd.DataFrame({
        "variable": ["grupo_edad", "region", "fuera_municipio", "fuera_estado", "dia_semana",
                     "tiene_diag_secundario", "capitulo_diag_secundario", "sec_neumonia",
                     "proc_realizado_grupo", "cambio_procedimiento", "uso_uci", "camas_total"],
    })
    resumen["valores"] = [
        datos[v].value_counts(dropna=False).head(6).to_dict() if v != "camas_total"
        else {"con_dato_pct": round(100 * datos[v].notna().mean(), 1)}
        for v in resumen["variable"]
    ]
    resumen.to_csv(CARPETA_RESULTADOS / "resumen_variables_derivadas.csv", index=False)
    print(f"Tabla asma_modelo: {len(datos):,} filas y {datos.shape[1]} columnas")
    con.close()


if __name__ == "__main__":
    main()
