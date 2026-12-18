"""
Interpretación del modelo final con valores SHAP.

Toma el modelo LightGBM guardado por 06_modelos.py y una muestra del conjunto
de prueba. Como el modelo predice el costo en reales, cada valor SHAP se lee
en R$: cuánto sube o baja la predicción de una internación por el valor de
cada variable, frente a la predicción promedio.

Salidas:
  - figuras/shap_importancia.png: importancia global (media de |SHAP|);
  - figuras/shap_beeswarm.png: dirección y tamaño del efecto de cada variable;
  - figuras/shap_dependencia_*.png: efecto de una variable según su valor;
  - figuras/shap_caso_alto.png y shap_caso_bajo.png: dos casos individuales;
  - resultados/shap_importancia.csv y shap_casos.csv.

Uso: python 07_shap.py
"""

import json

import matplotlib
import matplotlib.patches

matplotlib.use("Agg")
import lightgbm as lgb
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import shap

from comun import CARPETA_DATOS, CARPETA_FIGURAS, CARPETA_RESULTADOS, SEMILLA, matriz_lightgbm

TAMANO_MUESTRA = 3000
NOMBRES = {
    "edad": "Edad (años)", "anio_internacion": "Año de internación",
    "mes_internacion": "Mes de internación", "fin_de_semana": "Ingreso en fin de semana",
    "fuera_municipio": "Atendido fuera de su municipio", "fuera_estado": "Atendido fuera de su estado",
    "n_diag_secundarios": "N.º de diagnósticos secundarios", "sec_neumonia": "Neumonía secundaria",
    "sec_insuficiencia_respiratoria": "Insuficiencia respiratoria secundaria",
    "camas_total": "Camas del hospital", "camas_sus": "Camas SUS del hospital",
    "camas_uci": "Camas de UCI del hospital", "volumen_hospital": "Casos de asma del hospital",
    "dias_perm": "Días de estancia", "uci_dias": "Días de UCI", "murio": "Murió",
    "cambio_procedimiento": "Cambio de procedimiento", "sexo": "Sexo", "raza": "Raza/color",
    "caracter": "Carácter de la internación", "especialidad": "Especialidad de la cama",
    "diag_subcodigo": "Subcódigo CIE-10", "region": "Región", "uf_hospital": "Estado del hospital",
    "dia_semana": "Día de la semana", "capitulo_diag_secundario": "Tipo de diagnóstico secundario",
    "proc_solicitado_grupo": "Procedimiento solicitado", "nat_juridica": "Naturaleza jurídica",
    "gestion": "Gestión", "regimen_contractual": "Régimen contractual", "uci_tipo": "Tipo de UCI",
    "salida": "Tipo de salida", "proc_realizado_grupo": "Procedimiento realizado",
}


def numero(valor, decimales=0):
    texto = f"{valor:,.{decimales}f}"
    return texto.replace(",", "X").replace(".", ",").replace("X", ".")


def traducir_barra_color(figura):
    """Pone en español la barra de color que dibuja shap."""
    for eje in figura.axes[1:]:
        if eje.get_ylabel() == "Feature value":
            eje.set_ylabel("Valor de la variable")
            eje.set_yticklabels(["Bajo", "Alto"])


def guardar(nombre):
    figura = plt.gcf()
    traducir_barra_color(figura)
    figura.tight_layout()
    figura.savefig(CARPETA_FIGURAS / f"shap_{nombre}.png", dpi=150, bbox_inches="tight")
    plt.close(figura)


def elegir_caso(muestra, cuantil):
    """Internación bien predicha (error < 10 %) con costo cercano al cuantil pedido."""
    objetivo = muestra["val_tot"].quantile(cuantil)
    error_relativo = (muestra["prediccion"] - muestra["val_tot"]).abs() / muestra["val_tot"]
    candidatos = muestra[error_relativo < 0.10]
    return (candidatos["val_tot"] - objetivo).abs().idxmin()


def valores_a_la_derecha(eje):
    """Escribe el valor de cada barra a su derecha, del color de la barra, para que no se superponga."""
    extremos = {}
    for barra in eje.patches:
        vertices = barra.get_path().vertices
        if isinstance(barra, matplotlib.patches.FancyArrow):
            fila = round(float(vertices[:, 1].mean()))
            extremos[fila] = (float(vertices[:, 0].max()), barra.get_facecolor())
    inicio, fin = eje.get_xlim()
    margen = 0.01 * (fin - inicio)
    renderer = eje.figure.canvas.get_renderer()
    for texto in eje.texts:
        x, y = texto.get_position()
        fila = round(float(y))
        if fila not in extremos:
            continue
        derecha, color = extremos[fila]
        texto.set_position((derecha + margen, y))
        texto.set_ha("left")
        texto.set_color(color)
    derecha = max(t.get_window_extent(renderer).x1 for t in eje.texts) if eje.texts else 0
    limite = eje.transData.inverted().transform((derecha, 0))[0]
    if limite > fin:
        eje.set_xlim(inicio, limite + 2 * margen)


def caso_individual(explicacion, posicion, fila, nombre, etiqueta):
    shap.plots.waterfall(explicacion[posicion], max_display=10, show=False)
    eje = plt.gca()
    plt.gcf().canvas.draw()
    valores_a_la_derecha(plt.gcf().axes[0])
    eje.set_yticklabels([t.get_text().replace("other features", "variables más")
                         for t in eje.get_yticklabels()])
    # "R\$": el signo $ escapado para que matplotlib no lo lea como fórmula
    plt.title(f"{etiqueta}: costo real R\\$ {numero(fila['val_tot'])}, "
              f"predicho R\\$ {numero(fila['prediccion'])}", loc="left", pad=30)
    guardar(nombre)


def main():
    with open(CARPETA_DATOS / "modelo_final.json", encoding="utf-8") as archivo:
        configuracion = json.load(archivo)
    numericas, categoricas = configuracion["numericas"], configuracion["categoricas"]
    modelo = lgb.Booster(model_file=str(CARPETA_DATOS / "modelo_final.txt"))

    prueba = pd.read_parquet(CARPETA_DATOS / "prueba.parquet")
    muestra = prueba.sample(n=min(TAMANO_MUESTRA, len(prueba)), random_state=SEMILLA)
    muestra = muestra.reset_index(drop=True)
    X = matriz_lightgbm(muestra, numericas, categoricas, configuracion["categorias"])
    muestra["prediccion"] = modelo.predict(X)

    explicador = shap.TreeExplainer(modelo)
    valores = explicador.shap_values(X)
    base = float(np.ravel(explicador.expected_value)[0])
    reconstruida = base + valores.sum(axis=1)
    print(f"Diferencia máxima entre la suma SHAP y la predicción: "
          f"R$ {np.abs(reconstruida - muestra['prediccion']).max():.4f}")

    X_vista = X.rename(columns=NOMBRES)
    importancia = pd.DataFrame({
        "variable": X.columns, "nombre": X_vista.columns,
        "media_abs_shap_R$": np.abs(valores).mean(axis=0),
    }).sort_values("media_abs_shap_R$", ascending=False)
    importancia["pct"] = 100 * importancia["media_abs_shap_R$"] / importancia["media_abs_shap_R$"].sum()
    importancia.round(2).to_csv(CARPETA_RESULTADOS / "shap_importancia.csv", index=False)
    primera, segunda = importancia["nombre"].iloc[:2]
    dos_primeras = importancia["pct"].iloc[:2].sum()

    # Importancia global
    shap.summary_plot(valores, X_vista, plot_type="bar", max_display=15, show=False)
    plt.xlabel("Efecto medio sobre el costo predicho, media de |SHAP| (R$)")
    plt.title(f"{primera} y {segunda.lower()} explican el {dos_primeras:.0f} % del efecto total "
              f"sobre el costo predicho", loc="left")
    guardar("importancia")

    # Beeswarm: dirección del efecto
    shap.summary_plot(valores, X_vista, max_display=15, show=False)
    plt.xlabel("Valor SHAP: cambio en el costo predicho (R$)")
    plt.title("Más días de UCI y de estancia suben el costo; casi todo lo demás lo mueve poco",
              loc="left")
    guardar("beeswarm")

    # Dependencia: cómo cambia el efecto con el valor de la variable
    dependencias = [
        ("uci_dias", "edad", "Cada día de UCI suma al costo de forma casi lineal"),
        ("dias_perm", "uci_dias", "Cada día de estancia suma poco; con días de UCI suma más"),
        ("edad", "uci_dias", "La edad, por sí sola, mueve poco el costo predicho"),
    ]
    for variable, color, titulo in dependencias:
        shap.dependence_plot(NOMBRES[variable], valores, X_vista,
                             interaction_index=NOMBRES[color], show=False)
        plt.ylabel(f"Valor SHAP de {NOMBRES[variable]} (R$)")
        plt.title(titulo, loc="left")
        guardar(f"dependencia_{variable}")

    # Casos individuales: uno de costo alto y uno de costo bajo, ambos bien predichos
    explicacion = shap.Explanation(values=valores, base_values=np.full(len(X), base),
                                   data=X_vista.astype(object).values,
                                   feature_names=list(X_vista.columns))
    alto, bajo = elegir_caso(muestra, 0.98), elegir_caso(muestra, 0.05)
    caso_individual(explicacion, alto, muestra.loc[alto], "caso_alto", "Caso de costo alto")
    caso_individual(explicacion, bajo, muestra.loc[bajo], "caso_bajo", "Caso de costo bajo")

    columnas_caso = ["val_tot", "prediccion", "edad", "sexo", "uf_hospital", "dias_perm",
                     "uci_dias", "uci_tipo", "salida", "proc_realizado_grupo"]
    casos = muestra.loc[[alto, bajo], columnas_caso].copy()
    casos.insert(0, "caso", ["Costo alto", "Costo bajo"])
    for posicion, etiqueta in [(alto, "Costo alto"), (bajo, "Costo bajo")]:
        aporte = pd.Series(valores[posicion], index=X_vista.columns)
        principales = aporte.reindex(aporte.abs().sort_values(ascending=False).index[:3])
        casos.loc[casos["caso"] == etiqueta, "principales_aportes_R$"] = "; ".join(
            f"{nombre}: {numero(valor, 0)}" for nombre, valor in principales.items())
    casos["prediccion_promedio_R$"] = round(base, 2)
    casos.round(2).to_csv(CARPETA_RESULTADOS / "shap_casos.csv", index=False)

    print(importancia.head(12).round(2).to_string(index=False))
    print(casos.to_string(index=False))


if __name__ == "__main__":
    main()
