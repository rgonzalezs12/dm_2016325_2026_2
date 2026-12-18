import json
from itertools import product
from pathlib import Path
from urllib.request import urlopen

import matplotlib.pyplot as plt
import numpy as np
import pandas as pd

from descargar import CARPETA, UFS

SALIDAS = Path(__file__).resolve().parent / "resultados"
IBGE = "https://apisidra.ibge.gov.br/values/t/4709/n6/all/v/93/p/2022?formato=json"
REGIONES = {"Norte": "AC AP AM PA RO RR TO", "Nordeste": "AL BA CE MA PB PE PI RN SE",
            "Centro-Oeste": "DF GO MT MS", "Sudeste": "ES MG RJ SP", "Sur": "PR RS SC"}
CAMAS = {1: "Quirúrgica", 2: "Obstetricia", 3: "Clínica", 4: "Crónicos", 5: "Psiquiatría",
         6: "Neumología sanitaria", 7: "Pediatría", 8: "Rehabilitación", 9: "Hospital de día quirúrgico",
         14: "Hospital de día de salud mental", 87: "Salud mental clínica"}
CARACTER = {1: "Electiva", 2: "Urgencia", 3: "Accidente laboral", 4: "Accidente en trayecto laboral",
            5: "Otro accidente de tránsito", 6: "Otras lesiones o intoxicaciones"}
IDENTIFICADORES = set("N_AIH CGC_HOSP CEP NASC CPF_AUT NUM_PROC GESTOR_CPF CNPJ_MANT SEQUENCIA REMESSA INSC_PN".split())
CAPITULOS = ["A00 B99 I", "C00 D48 II", "D50 D89 III", "E00 E90 IV", "F00 F99 V", "G00 G99 VI",
             "H00 H59 VII", "H60 H95 VIII", "I00 I99 IX", "J00 J99 X", "K00 K93 XI", "L00 L99 XII",
             "M00 M99 XIII", "N00 N99 XIV", "O00 O99 XV", "P00 P96 XVI", "Q00 Q99 XVII", "R00 R99 XVIII",
             "S00 T98 XIX", "V01 Y98 XX", "Z00 Z99 XXI", "U00 U99 XXII"]


def numero(s):
    return pd.to_numeric(s, errors="coerce")


def etiquetas(s, mapa):
    return numero(s).map(mapa).fillna(s.map(lambda v: f"Código {v}" if pd.notna(v) else "Sin dato"))


def tabla(datos, nombre):
    datos.to_csv(SALIDAS / f"{nombre}.csv", index=False)


def poblacion():
    ruta = CARPETA.parent / "ibge_4709_2022.json"
    if not ruta.exists():
        with urlopen(IBGE, timeout=90) as respuesta:
            contenido = respuesta.read()
        json.loads(contenido)
        ruta.write_bytes(contenido)
    ibge = pd.DataFrame(json.loads(ruta.read_bytes())[1:])
    ibge["municipio"] = ibge.D1C.str[:6]
    return numero(ibge.set_index("municipio", verify_integrity=True).V)


def construir():
    SALIDAS.mkdir(exist_ok=True)
    nombres = [f"RD{uf}{y}{m:02d}" for uf, y, m in product(UFS, (24, 25), range(1, 13))]
    control = pd.concat([pd.read_csv(CARPETA / f"{n}.csv") for n in nombres], ignore_index=True)
    partes = []
    esquemas = []
    for n, esperado in zip(nombres, control.cohorte):
        parte = pd.read_parquet(CARPETA / f"{n}.parquet")
        if len(parte) != esperado:
            raise ValueError(f"Conteo inconsistente en {n}")
        esquemas.append(len(parte.columns) - 1)
        partes.append(parte)
    control["campos_fuente"] = esquemas
    datos = pd.concat(partes, ignore_index=True)
    del partes
    if list(control.archivo) != nombres or len(datos) != control.cohorte.sum():
        raise ValueError("Diferencia entre el inventario y los registros descargados")
    tabla(control, "cobertura")
    datos = datos.apply(lambda s: s.astype("string").str.strip().replace("", pd.NA))
    perfil = pd.DataFrame({"variable": datos.columns, "faltan": datos.isna().sum().values,
                           "distintos": datos.nunique().values})
    perfil["decision"] = "Solo auditoría o descripción"
    perfil.loc[perfil.distintos <= 1, "decision"] = "Constante o vacía"
    perfil.loc[perfil.variable.isin(IDENTIFICADORES), "decision"] = "Identificador o dato de enlace excluido"
    perfil.loc[perfil.variable.str.startswith(("VAL_", "US_TOT", "TOT_PT")), "decision"] = "Campo de liquidación excluido"
    perfil.loc[perfil.variable.isin("UF_ARCHIVO CNES MUNIC_RES MUNIC_MOV IDADE COD_IDADE SEXO CAR_INT DT_INTER RACA_COR".split()), "decision"] = "Predictor o insumo de un predictor"
    perfil.loc[perfil.variable == "VAL_TOT", "decision"] = "Objetivo"
    diccionario = pd.read_excel(Path(__file__).with_name("diccionario_sih_rd.xlsx"))
    fuente = set(datos.columns) - {"UF_ARCHIVO"}
    if set(diccionario.variable) != fuente or diccionario.variable.duplicated().any():
        raise ValueError("El esquema nacional difiere del diccionario del curso")
    perfil = perfil.merge(diccionario, on="variable", how="left", validate="one_to_one")
    perfil.loc[perfil.variable.eq("UF_ARCHIVO"), ["grupo", "descripcion", "tipo"]] = [
        "Derivada", "UF identificada en el nombre del archivo fuente", "Código"]
    tabla(perfil, "perfil_columnas")
    datos["Pago"] = numero(datos.VAL_TOT)
    datos["Ingreso"] = pd.to_datetime(datos.DT_INTER, format="%Y%m%d", errors="coerce")
    datos["Salida"] = pd.to_datetime(datos.DT_SAIDA, format="%Y%m%d", errors="coerce")
    datos["Competencia"] = pd.to_datetime(datos.ANO_CMPT + datos.MES_CMPT.str.zfill(2), format="%Y%m")
    datos["Días"] = numero(datos.DIAS_PERM)
    duracion = (datos.Salida - datos.Ingreso).dt.days
    datos["Fecha_incoherente"] = duracion.isna() | (duracion < 0) | (duracion != datos["Días"])
    repetidos = datos.N_AIH.duplicated(False) & datos.N_AIH.notna()
    auditoria = dict(filas=len(datos), aih_repetidas=int(datos.loc[repetidos, "N_AIH"].nunique()),
                     filas_repetidas=int(repetidos.sum()), continuidades=int(datos.IDENT.isin(["3", "5"]).sum()),
                     fecha_invalida=int(duracion.isna().sum()), salida_anterior=int(duracion.lt(0).sum()),
                     dias_distintos=int((duracion.notna() & duracion.ne(datos["Días"])).sum()),
                     pago_ausente=int(datos.Pago.isna().sum()), pago_cero=int(datos.Pago.eq(0).sum()),
                     pago_negativo=int(datos.Pago.lt(0).sum()), columnas_fuente=len(perfil)-1)
    flujo = []
    def registrar(etapa, d):
        flujo.append({"etapa": etapa, "n": len(d), "pago": d.Pago.sum()})
    registrar("Registros con G43 o G44", datos)
    continuaciones = datos.loc[datos.IDENT.isin(["3", "5"])].copy()
    datos = datos.loc[datos.IDENT.eq("1") & datos.N_AIH.notna()].copy()
    registrar("AIH iniciales identificadas", datos)
    datos = datos.sort_values(["Competencia", "SEQUENCIA"], kind="stable").drop_duplicates("N_AIH", keep="last").set_index("N_AIH", drop=False)
    datos["Liquidación final"] = datos.Competencia
    montos = [c for c in datos if c.startswith(("VAL_", "TOT_PT")) or c in ("US_TOT", "UTI_MES_TO")]
    for clave, grupo in continuaciones.groupby("N_AIH"):
        if clave not in datos.index:
            raise ValueError("Continuación sin AIH inicial en la cohorte")
        inicial = datos.loc[clave]
        grupo = grupo.sort_values(["Competencia", "Salida"])
        if not (grupo.CNES.eq(inicial.CNES) & grupo.Ingreso.eq(inicial.Ingreso)).all():
            raise ValueError("Enlace de continuidad ambiguo")
        if grupo.duplicated(["Competencia", "Salida", "SEQ_AIH5"]).any():
            raise ValueError("Continuación duplicada")
        for col in montos:
            datos.at[clave, col] = str(round(float(inicial[col]) + numero(grupo[col]).sum(), 2))
        datos.at[clave, "Pago"] = float(datos.at[clave, "VAL_TOT"])
        datos.at[clave, "Días"] = inicial["Días"] + grupo["Días"].sum()
        datos.at[clave, "Salida"] = grupo.Salida.iloc[-1]
        datos.at[clave, "MORTE"] = grupo.MORTE.iloc[-1]
        datos.at[clave, "Liquidación final"] = grupo.Competencia.iloc[-1]
    datos = datos.reset_index(drop=True)
    registrar("Internaciones con pagos de continuación enlazados", datos)
    datos = datos.loc[datos.Pago.ge(0)].copy()
    registrar("Pago conocido y no negativo", datos)
    tabla(pd.DataFrame(flujo), "flujo")
    edad = numero(datos.IDADE)
    unidad = numero(datos.COD_IDADE)
    datos["Edad"] = np.select([unidad.eq(i).fillna(False) for i in (2, 3, 4, 5)],
                               [edad / 365.25, edad / 12, edad, edad + 100], default=np.nan).astype(float)
    datos["Grupo de edad"] = pd.cut(datos.Edad, [0, 5, 18, 35, 50, 65, 80, np.inf], right=False,
                                     labels=["0–4", "5–17", "18–34", "35–49", "50–64", "65–79", "80+"])
    datos["Sexo"] = etiquetas(datos.SEXO, {1: "Masculino", 2: "Femenino", 3: "Femenino", 0: "Sin dato", 9: "Sin dato"})
    datos["Raza o color"] = etiquetas(datos.RACA_COR, {1: "Blanca", 2: "Negra", 3: "Parda", 4: "Amarilla", 5: "Indígena", 0: "Sin dato", 99: "Sin dato"})
    datos["Carácter"] = etiquetas(datos.CAR_INT, CARACTER)
    datos["Especialidad"] = etiquetas(datos.ESPEC, CAMAS)
    datos["Familia diagnóstica"] = datos.DIAG_PRINC.str[:3].map({"G43": "G43 · Migraña", "G44": "G44 · Otros síndromes de cefalea"})
    datos["Estado"] = datos.UF_ARCHIVO
    datos["Región"] = datos.Estado.map({u: r for r, us in REGIONES.items() for u in us.split()})
    datos["Hospital"] = datos.CNES
    datos["Municipio de residencia"] = datos.MUNIC_RES
    datos["Municipio del hospital"] = datos.MUNIC_MOV
    datos["Fuera del municipio"] = datos.MUNIC_RES.ne(datos.MUNIC_MOV).map({True: "Sí", False: "No"})
    datos["Población municipal"] = datos.MUNIC_RES.map(poblacion())
    datos["Mes de ingreso"] = datos.Ingreso.dt.month.astype("Int64").astype("string")
    datos["Día de la semana"] = datos.Ingreso.dt.dayofweek.map(dict(enumerate("Lunes Martes Miércoles Jueves Viernes Sábado Domingo".split())))
    datos["UCI"] = numero(datos.UTI_MES_TO).gt(0).map({True: "Sí", False: "No"})
    datos["Desenlace"] = etiquetas(datos.MORTE, {0: "Vivo", 1: "Fallecido"})
    datos["Estancia"] = pd.cut(datos["Días"], [-1, 0, 1, 3, 7, 14, np.inf], labels=["0", "1", "2–3", "4–7", "8–14", "15+"])
    secundarios = datos[[f"DIAGSEC{i}" for i in range(1, 10)] + ["DIAG_SECUN"]]
    sec = secundarios.where(secundarios.apply(lambda s: s.str.fullmatch(r"[A-Z]\d{2}[A-Z0-9]*").fillna(False))).bfill(axis=1).iloc[:, 0].str[:3]
    datos["Primer capítulo secundario"] = "Sin registro"
    for fila in CAPITULOS:
        inicio, fin, capitulo = fila.split()
        datos.loc[sec.between(inicio, fin).fillna(False), "Primer capítulo secundario"] = capitulo
    datos["Diagnóstico secundario registrado"] = sec.notna().map({True: "Sí", False: "No"})
    datos["Año"] = datos.Competencia.dt.year
    datos["Mes de procesamiento"] = datos.Competencia.dt.strftime("%Y-%m")
    auditoria["sin_poblacion"] = int(datos["Población municipal"].isna().sum())
    auditoria["raza_ausente"] = int(datos["Raza o color"].eq("Sin dato").sum())
    auditoria["edad_ausente"] = int(datos.Edad.isna().sum())
    tabla(pd.DataFrame([auditoria]), "auditoria")
    grupos = ["Familia diagnóstica", "Año", "Mes de procesamiento", "Estado", "Región", "Hospital", "Sexo", "Grupo de edad",
              "Raza o color", "Carácter", "Especialidad", "UCI", "Estancia", "Desenlace",
              "Primer capítulo secundario", "Diagnóstico secundario registrado"]
    resumen = []
    for grupo in grupos:
        serie = datos[grupo].astype("string").fillna("Sin dato").rename("categoría")
        d = datos.groupby(serie).Pago.agg(n="size", media="mean", mediana="median", total="sum").reset_index()
        resumen.append(d.assign(variable=grupo))
    tabla(pd.concat(resumen, ignore_index=True), "descriptivos")
    p = datos.Pago
    tabla(pd.DataFrame([dict(n=len(p), media=p.mean(), mediana=p.median(), desviacion=p.std(),
                             minimo=p.min(), p25=p.quantile(.25), p75=p.quantile(.75), p95=p.quantile(.95),
                             p99=p.quantile(.99), maximo=p.max(), asimetria=p.skew(),
                             cuota_superior=p.nlargest(int(np.ceil(len(p)*.01))).sum()/p.sum())]), "distribucion")
    fig, (ax1, ax2) = plt.subplots(2, 1, figsize=(8, 6.5), layout="constrained")
    mensual = datos.groupby("Competencia").size()
    ax1.plot(mensual.index, mensual.values, marker="o", markersize=3, color="teal")
    ax1.set(ylabel="Internaciones", title="Volumen por mes de procesamiento", xlabel="Competencia")
    ax2.hist(np.log1p(p), bins=50, color="steelblue")
    ticks = np.array([0, 100, 300, 1000, 3000, 10000, 30000, 100000])
    ticks = ticks[ticks <= p.max()]
    ax2.set_xticks(np.log1p(ticks), [f"{v:,}".replace(",", ".") for v in ticks])
    ax2.set(xlabel="Pago por internación en R$ (escala logarítmica de 1 + pago)", ylabel="Internaciones",
            title="Distribución de los pagos aprobados")
    fig.savefig(SALIDAS / "volumen_pago.png", dpi=150)
    plt.close(fig)
    datos.to_parquet(CARPETA.parent / "cohorte.parquet", index=False)


if __name__ == "__main__":
    construir()
