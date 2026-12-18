"""
Análisis descriptivo de las internaciones por asma (SIH-RD 2024-2025).

Responde, con tablas y gráficos, cuatro preguntas:
  1. ¿Cuántas internaciones hay y cómo se reparten en el tiempo y en el país?
  2. ¿Cómo se distribuye el costo (VAL_TOT)?
  3. ¿Qué características del paciente, de la estancia y del hospital se
     asocian con un costo mayor?
  4. ¿Cuántos datos faltan en cada variable?

Las tablas se guardan en resultados/descriptivo_*.csv y los gráficos en
figuras/descriptivo_*.png. El título de cada gráfico resume su hallazgo.

Uso: python 05_descriptivo.py
"""

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.ticker as mticker
import numpy as np
import pandas as pd
import seaborn as sns

from comun import CARPETA_FIGURAS, CARPETA_RESULTADOS, conectar

# Paleta Okabe-Ito: distinguible para personas con daltonismo
AZUL, NARANJA, VERDE, GRIS = "#0072B2", "#E69F00", "#009E73", "#999999"
sns.set_theme(style="whitegrid", font_scale=0.95)
MINIMO_CASOS_HOSPITAL = 100


def numero(valor, decimales=0):
    """Número con punto de miles y coma decimal."""
    texto = f"{valor:,.{decimales}f}"
    return texto.replace(",", "X").replace(".", ",").replace("X", ".")


def guardar(figura, nombre):
    figura.tight_layout()
    figura.savefig(CARPETA_FIGURAS / f"descriptivo_{nombre}.png", dpi=150)
    plt.close(figura)


def resumen_por(datos, variable):
    """Casos, participación y costo (mediana, media, P90 y total) por categoría."""
    tabla = datos.groupby(variable)["val_tot"].agg(
        casos="count", mediana="median", media="mean",
        p90=lambda x: x.quantile(0.9), total="sum")
    tabla["pct_casos"] = 100 * tabla["casos"] / tabla["casos"].sum()
    tabla["pct_costo"] = 100 * tabla["total"] / tabla["total"].sum()
    return tabla.round(2).sort_values("casos", ascending=False)


def eje_reales(eje, cual="x"):
    """Etiquetas del eje en reales con punto de miles; en escala log. marca 1, 2 y 5."""
    eje_mpl = eje.xaxis if cual == "x" else eje.yaxis
    if eje_mpl.get_scale() == "log":
        eje_mpl.set_major_locator(mticker.LogLocator(subs=[1, 2, 5]))
        eje_mpl.set_minor_formatter(mticker.NullFormatter())
    eje_mpl.set_major_formatter(mticker.FuncFormatter(lambda v, _: numero(v)))


def volumen_y_tiempo(datos):
    por_mes = datos.groupby(datos["dt_inter"].dt.to_period("M")).size()
    por_mes = por_mes[(por_mes.index >= "2024-01") & (por_mes.index <= "2025-12")]
    por_mes.rename("internaciones").to_csv(CARPETA_RESULTADOS / "descriptivo_por_mes.csv")
    mes_tipico = datos.groupby("mes_internacion").size()
    pico = mes_tipico.loc[3:6].sum() / mes_tipico.sum()

    figura, eje = plt.subplots(figsize=(9, 4))
    eje.plot(por_mes.index.to_timestamp(), por_mes.values, marker="o", color=AZUL)
    eje.set_ylim(0, por_mes.max() * 1.15)
    eje.set_xlabel("Mes de internación")
    eje.set_ylabel("Internaciones por asma")
    eje_reales(eje, "y")
    eje.set_title(f"Las internaciones por asma se concentran de marzo a junio "
                  f"({100 * pico:.0f} % de los casos en 4 meses)", loc="left")
    guardar(figura, "internaciones_por_mes")

    por_uf = resumen_por(datos, "uf_hospital")
    por_uf.to_csv(CARPETA_RESULTADOS / "descriptivo_por_estado.csv")
    resumen_por(datos, "region").to_csv(CARPETA_RESULTADOS / "descriptivo_por_region.csv")
    orden = por_uf.sort_values("casos")
    figura, (eje1, eje2) = plt.subplots(1, 2, figsize=(10, 7), sharey=True)
    eje1.barh(orden.index, orden["casos"], color=AZUL)
    eje1.set_xlabel("Internaciones (2024-2025)")
    eje_reales(eje1)
    eje2.barh(orden.index, orden["mediana"], color=NARANJA)
    eje2.set_xlabel("Costo mediano por internación (R$)")
    eje1.set_ylabel("Estado del hospital")
    dos_primeros = 100 * por_uf["casos"].iloc[:2].sum() / por_uf["casos"].sum()
    figura.suptitle(f"{por_uf.index[0]} y {por_uf.index[1]} reúnen el {dos_primeros:.0f} % de los "
                    f"casos, pero el costo mediano casi no cambia entre estados",
                    x=0.02, ha="left")
    guardar(figura, "por_estado")


def distribucion_costo(datos):
    costo = datos["val_tot"]
    percentiles = costo.quantile([0.01, 0.05, 0.25, 0.5, 0.75, 0.95, 0.99, 0.999])
    resumen = pd.concat([costo.agg(["count", "mean", "std", "min", "max", "skew"]),
                         percentiles.rename(lambda p: f"p{100 * p:g}")])
    ordenado = costo.sort_values(ascending=False)
    resumen["pct_costo_top1pct"] = 100 * ordenado.iloc[:len(ordenado) // 100].sum() / costo.sum()
    resumen["pct_casos_entre_480_y_520"] = 100 * costo.between(480, 520).mean()
    resumen.round(2).rename("valor").to_csv(CARPETA_RESULTADOS / "descriptivo_costo.csv")

    figura, (eje1, eje2) = plt.subplots(1, 2, figsize=(11, 4))
    bordes = np.logspace(np.log10(costo.min()), np.log10(costo.max()), 80)
    eje1.hist(costo, bins=bordes, color=AZUL)
    eje1.set_xscale("log")
    eje1.axvline(costo.median(), color=NARANJA, linestyle="--",
                 label=f"Mediana: R$ {numero(costo.median())}")
    eje1.axvline(costo.mean(), color=VERDE, linestyle=":",
                 label=f"Media: R$ {numero(costo.mean())}")
    eje1.legend()
    eje1.set_xlabel("Costo de la internación (R$, escala logarítmica)")
    eje1.set_ylabel("Internaciones")
    eje_reales(eje1)
    eje_reales(eje1, "y")

    acumulado = ordenado.cumsum() / costo.sum()
    fraccion_casos = np.arange(1, len(ordenado) + 1) / len(ordenado)
    eje2.plot(100 * fraccion_casos, 100 * acumulado.values, color=AZUL)
    eje2.plot([0, 100], [0, 100], color=GRIS, linestyle="--", label="Costo repartido por igual")
    eje2.set_xlabel("Internaciones más costosas (% acumulado)")
    eje2.set_ylabel("Costo total (% acumulado)")
    eje2.legend(loc="lower right")
    diez = 100 * ordenado.iloc[:len(ordenado) // 10].sum() / costo.sum()
    figura.suptitle(f"La mitad de las internaciones cuesta cerca de R$ {numero(costo.median())}, "
                    f"pero el 10 % más costoso suma el {diez:.0f} % del gasto",
                    x=0.02, ha="left")
    guardar(figura, "distribucion_costo")


def caja_costo(datos, variable, orden, titulo, etiqueta, nombre, ancho=8):
    figura, eje = plt.subplots(figsize=(ancho, 4))
    sns.boxplot(data=datos, x=variable, y="val_tot", order=orden, color=AZUL,
                showfliers=False, ax=eje)
    sns.pointplot(data=datos, x=variable, y="val_tot", order=orden, estimator="mean",
                  errorbar=None, color=NARANJA, linestyles="", markers="D", ax=eje,
                  label="Media")
    eje.set_yscale("log")
    eje_reales(eje, "y")
    eje.set_xlabel(etiqueta)
    eje.set_ylabel("Costo de la internación (R$, escala log.)")
    eje.set_title(titulo, loc="left")
    eje.legend(loc="upper left")
    guardar(figura, nombre)


def costo_por_caracteristicas(datos):
    variables = ["sexo", "grupo_edad", "raza", "caracter", "especialidad", "region",
                 "diag_subcodigo", "uci_tipo", "salida", "gestion", "nat_juridica",
                 "capitulo_diag_secundario", "proc_realizado_grupo"]
    tablas = []
    for variable in variables:
        tabla = resumen_por(datos, variable).reset_index().rename(columns={variable: "categoria"})
        tabla.insert(0, "variable", variable)
        tablas.append(tabla)
    pd.concat(tablas, ignore_index=True).to_csv(
        CARPETA_RESULTADOS / "descriptivo_costo_por_categoria.csv", index=False)

    uci = resumen_por(datos, "uso_uci")
    uci.to_csv(CARPETA_RESULTADOS / "descriptivo_costo_uci.csv")
    datos["uci_texto"] = np.where(datos["uso_uci"] == 1, "Con UCI", "Sin UCI")
    caja_costo(datos, "uci_texto", ["Sin UCI", "Con UCI"],
               f"El {numero(uci.loc[1, 'pct_casos'], 1)} % de los casos usa UCI y suma el "
               f"{uci.loc[1, 'pct_costo']:.0f} % del costo total",
               "Uso de UCI", "costo_uci", ancho=7)

    edades = ["0 a 4", "5 a 14", "15 a 39", "40 a 59", "60 o más"]
    caja_costo(datos[datos["grupo_edad"].isin(edades)], "grupo_edad", edades,
               "La mediana es igual en todas las edades; adultos y mayores tienen más casos caros",
               "Grupo de edad (años)", "costo_edad")

    salidas = resumen_por(datos, "salida")
    salidas = salidas[salidas["casos"] >= 300].index.tolist()
    salidas_datos = datos[datos["salida"].isin(salidas)].copy()
    salidas_datos["salida"] = salidas_datos["salida"].str.replace(" ", "\n", n=1)
    salidas = [s.replace(" ", "\n", 1) for s in salidas]
    caja_costo(salidas_datos, "salida", salidas,
               "Las estancias que terminan en óbito o siguen abiertas cuestan más",
               "Tipo de salida", "costo_salida", ancho=9)

    tramos = pd.cut(datos["dias_perm"], [-1, 0, 1, 2, 3, 5, 7, 14, 30, 400],
                    labels=["0", "1", "2", "3", "4-5", "6-7", "8-14", "15-30", "más de 30"])
    por_dias = datos.groupby([tramos, "uci_texto"], observed=True)["val_tot"].agg(
        casos="count", mediana="median").reset_index()
    por_dias.to_csv(CARPETA_RESULTADOS / "descriptivo_costo_por_dias.csv", index=False)
    figura, eje = plt.subplots(figsize=(9, 4))
    sns.barplot(data=por_dias, x="dias_perm", y="mediana", hue="uci_texto",
                hue_order=["Sin UCI", "Con UCI"], palette=[AZUL, NARANJA], saturation=1, ax=eje)
    eje.set_xlabel("Días de estancia")
    eje.set_ylabel("Costo mediano (R$)")
    eje_reales(eje, "y")
    eje.legend(title="")
    eje.set_title("Sin UCI el costo crece poco con los días; con UCI cada día pesa mucho más",
                  loc="left")
    guardar(figura, "costo_por_dias")
    datos.drop(columns="uci_texto", inplace=True)


def hospitales(datos):
    por_hospital = datos.groupby("CNES").agg(
        casos=("val_tot", "count"), mediana=("val_tot", "median"), media=("val_tot", "mean"),
        pct_uci=("uso_uci", "mean"), uf=("uf_hospital", "first"), camas=("camas_total", "first"))
    por_hospital["pct_uci"] = 100 * por_hospital["pct_uci"]
    por_hospital.round(2).sort_values("casos", ascending=False).to_csv(
        CARPETA_RESULTADOS / "descriptivo_hospitales.csv")
    grandes = por_hospital[por_hospital["casos"] >= MINIMO_CASOS_HOSPITAL]
    correlacion = grandes["media"].corr(grandes["pct_uci"], method="spearman")

    figura, eje = plt.subplots(figsize=(8, 4.5))
    eje.scatter(grandes["pct_uci"], grandes["media"], s=grandes["casos"] / 10,
                color=AZUL, alpha=0.5)
    eje.set_xlabel("Internaciones con UCI en el hospital (%)")
    eje.set_ylabel("Costo medio por internación (R$)")
    eje_reales(eje, "y")
    eje.set_title(f"Los hospitales que usan más UCI tienen un costo medio mayor\n"
                  f"({len(grandes)} hospitales con {MINIMO_CASOS_HOSPITAL} casos o más; Spearman "
                  f"{numero(correlacion, 2)})", loc="left")
    guardar(figura, "hospitales")
    return pd.Series({"hospitales": len(por_hospital), "hospitales_100_casos": len(grandes),
                      "pct_casos_en_hospitales_100": 100 * grandes["casos"].sum() / len(datos),
                      "spearman_media_vs_pct_uci": correlacion})


def faltantes(datos):
    """Porcentaje de faltantes por variable y costo medio con y sin el dato."""
    columnas = [c for c in datos.columns if c not in ("log_val_tot",)]
    filas = []
    for columna in columnas:
        serie = datos[columna]
        vacio = serie.isna()
        if serie.dtype == object:
            vacio = vacio | serie.astype(str).str.strip().isin(["", "Sin información"])
        filas.append({"variable": columna, "faltantes": int(vacio.sum()),
                      "pct_faltantes": round(100 * vacio.mean(), 2),
                      "costo_medio_sin_dato": round(datos.loc[vacio, "val_tot"].mean(), 2),
                      "costo_medio_con_dato": round(datos.loc[~vacio, "val_tot"].mean(), 2)})
    tabla = pd.DataFrame(filas).sort_values("pct_faltantes", ascending=False)
    tabla.to_csv(CARPETA_RESULTADOS / "descriptivo_faltantes.csv", index=False)
    return tabla


def main():
    con = conectar()
    datos = pd.read_sql_query("SELECT * FROM asma_modelo", con, parse_dates=["dt_inter"])
    con.close()

    volumen_y_tiempo(datos)
    distribucion_costo(datos)
    costo_por_caracteristicas(datos)
    resumen_hospitales = hospitales(datos)
    tabla_faltantes = faltantes(datos)

    print(f"Internaciones: {len(datos):,}")
    print(resumen_hospitales.round(2).to_string())
    print(tabla_faltantes[tabla_faltantes["pct_faltantes"] > 0].to_string(index=False))


if __name__ == "__main__":
    main()
