# -*- coding: utf-8 -*-
"""Revision manual (ciega) de los pares propuestos. Decisiones puestas a mano
tras leer nombre y descripcion de ambos anuncios."""
from pathlib import Path
import pandas as pd

AQUI = Path(__file__).resolve().parent
ENTRADA = AQUI / "pares_propuestos_para_revisar.csv"
SALIDA = AQUI / "pares_revisados.csv"

VD, CD, UD, PD = "variante distinta", "contenido distinto", "unidades distintas", "producto distinto"
KU, MD, II = "kit vs unidad", "modelo distinto", "información insuficiente"

# (anuncio_a, anuncio_b): (correcto, tipo_error, comentario)
DEC = {
    (179, 5375): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno, mismo anuncio de marketplace"),
    (5512, 5999): (1, "", "Venus íntima/zona íntima, máquina reutilizable x1"),
    (5405, 6262): (1, "", "Remington PG6125 en ambos"),
    (5535, 6083): (0, VD, "Venus Suave vs Venus Suave Sensitive"),
    (81, 5505): (0, II, "Schick Women Sensitive x2 vs Intuition Sensitive x2 sin marca; no consta que sea la misma línea"),
    (145, 6098): (0, PD, "Mach3 vs Skinguard"),
    (5521, 5620): (0, KU, "Combo Venus Suave x4 + Íntima x1 vs Venus íntima x4"),
    (5399, 7179): (0, II, "Vivitar PGV207 en Jumbo; Carulla sin marca ni modelo (texto parecido)"),
    (5465, 5864): (0, II, "Jumbo no indica repuestos; Carulla mango + 5 recambios (versión importada)"),
    (220, 9078): (1, "", "Nombre y descripción idénticos (Gemei 7 en 1); sin modelo en ninguno"),
    (106, 5539): (1, "", "Repuestos Mach3 x4"),
    (164, 5661): (0, VD, "Locatel describe Prestobarba3 para mujer; Carulla la Comfortgel de hombre"),
    (5418, 5627): (0, VD, "Ultragrip2 (2 hojas) vs Prestobarba3 Ultragrip"),
    (5393, 9540): (0, PD, "Máquina de corte vs patillera/cortador de nariz"),
    (5467, 6005): (0, VD, "Groomen 300 de 3 navajas vs Groomen de 5 cuchillas"),
    (214, 5921): (0, KU, "Combo máquina + patillera Wahl vs solo patillera 9307"),
    (152, 6590): (1, "", "Satin Care Sensitive 200 ml; la desc. de Carulla confirma piel sensible (con aloe)"),
    (210, 5366): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno"),
    (180, 5372): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno"),
    (5426, 5587): (1, "", "Babaria aloe 300 ml"),
    (5343, 9152): (1, "", "Remington Style R3 rotativa; Carulla precisa R3011, sin contradicción"),
    (221, 9540): (0, PD, "Máquina de corte vs patillera/cortador de nariz"),
    (169, 5518): (0, VD, "Venus Suave Sensitive vs Venus Suave (Simply3)"),
    (139, 5477): (1, "", "Repuestos Mach3 Sensitive x4"),
    (200, 5377): (1, "", "Idénticos, Modelo 10 en ambos"),
    (206, 5386): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno"),
    (211, 5365): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno"),
    (5365, 6781): (0, PD, "Cortadora con LCD vs kit de afeitar y cortar USB; descripciones distintas"),
    (131, 6131): (0, KU, "Mach3 Sensitive máquina + 2 repuestos vs máquina 1 und"),
    (211, 6781): (0, PD, "Cortadora con LCD vs kit de afeitar y cortar USB; descripciones distintas"),
    (5406, 9172): (1, "", "Remington R27A en ambos"),
    (209, 6768): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno"),
    (5422, 6101): (0, VD, "Mach3 AquaGrip vs Mach3 Sensitive AquaGrip"),
    (121, 6002): (0, VD, "Groomen 300 de 3 navajas vs Groomen 5 navajas"),
    (194, 6921): (0, MD, "Locatel 'Modelo 1'; Carulla sin modelo y con descripción distinta"),
    (201, 6925): (0, MD, "Locatel 'Modelo 6'; Carulla sin modelo y con descripción distinta"),
    (5392, 9079): (0, MD, "3 en 1 vs 4 en 1"),
    (221, 5393): (1, "", "Nombre y descripción idénticos; sin modelo en ninguno"),
    (5494, 5540): (0, VD, "Jumbo describe Prestobarba3 para mujer; Carulla la Comfortgel de hombre"),
    (171, 5535): (0, VD, "Venus Extra Suave vs Venus Suave"),
    (80, 5488): (0, VD, "Prestobarba3 vs Prestobarba3 SenseCare"),
    (5477, 5659): (1, "", "Repuestos Mach3 Sensitive x4"),
}

df = pd.read_csv(ENTRADA, encoding="utf-8")
claves = list(zip(df["anuncio_a"], df["anuncio_b"]))
faltan = [k for k in claves if k not in DEC]
sobran = [k for k in DEC if k not in claves]
assert not faltan and not sobran, (faltan, sobran)

df["correcto"] = [DEC[k][0] for k in claves]
df["tipo_error"] = [DEC[k][1] for k in claves]
df["comentario"] = [DEC[k][2] for k in claves]
cols = ["anuncio_a", "anuncio_b", "comercio_a", "nombre_a", "comercio_b", "nombre_b",
        "correcto", "tipo_error", "comentario"]
df[cols].to_csv(SALIDA, index=False, encoding="utf-8")
print(len(df), "pares;", int(df["correcto"].sum()), "correctos")
print(df.loc[df["correcto"] == 0, "tipo_error"].value_counts().to_string())
