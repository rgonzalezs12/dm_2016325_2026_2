"""
Calidad de datos y limpieza de las internaciones por asma (J45-J46).

Lee las tablas internaciones_asma y control_descarga que deja 01_descarga.py y:
  1. verifica que estén los 27 estados y los 24 meses;
  2. perfila las 114 variables (vacías, constantes, identificadores) y decide
     cuáles se conservan;
  3. decodifica las variables categóricas;
  4. lleva la edad a años con IDADE y COD_IDADE y la valida con NASC;
  5. revisa la coherencia entre DT_INTER, DT_SAIDA y DIAS_PERM;
  6. revisa si una misma AIH (N_AIH) aparece más de una vez;
  7. analiza costos nulos y valores extremos de VAL_TOT.

Guarda la tabla asma_limpia en la misma base y las tablas de evidencia en
resultados/.

Uso: python 02_calidad_limpieza.py
"""

import numpy as np
import pandas as pd

from comun import CARPETA_RESULTADOS, conectar

# ----------------------------------------------------------------------------
# Tablas de códigos (documentación del SIH/DATASUS y diccionario_sih_rd.csv)
# ----------------------------------------------------------------------------
SEXO = {"1": "Masculino", "2": "Femenino", "3": "Femenino"}
RACA_COR = {"01": "Blanca", "02": "Negra", "03": "Parda", "04": "Amarilla",
            "05": "Indígena", "99": "Sin información"}
CAR_INT = {"01": "Electiva", "02": "Urgencia", "03": "Accidente de trabajo",
           "04": "Accidente de trayecto", "05": "Otro accidente de trabajo",
           "06": "Otras lesiones o envenenamientos"}
ESPEC = {"01": "Quirúrgica", "02": "Obstétrica", "03": "Clínica", "04": "Crónicos",
         "05": "Psiquiatría", "06": "Neumología sanitaria", "07": "Pediátrica",
         "08": "Rehabilitación", "09": "Hospital día", "13": "Hospital día"}
# El primer dígito de COBRANCA indica el tipo de salida o permanencia
COBRANCA_GRUPO = {"1": "Alta", "2": "Permanencia", "3": "Transferencia",
                  "4": "Óbito", "5": "Encerramiento administrativo",
                  "6": "Alta de madre o recién nacido"}
# Tipo de UCI (MARCA_UTI)
MARCA_UTI_GRUPO = {"00": "Sin UCI", "74": "UCI adulto", "75": "UCI adulto",
                   "76": "UCI adulto", "77": "UCI pediátrica", "78": "UCI pediátrica",
                   "79": "UCI pediátrica", "80": "UCI neonatal", "81": "UCI neonatal",
                   "82": "UCI neonatal", "01": "Más de un tipo de UCI"}
# Primer dígito de la naturaleza jurídica (tabla de naturaleza jurídica del CONCLA/IBGE)
NAT_JUR_GRUPO = {"1": "Administración pública", "2": "Entidad empresarial",
                 "3": "Entidad sin fines de lucro", "4": "Persona física"}
GESTAO = {"1": "Estatal", "2": "Municipal"}
SUBCODIGO_CID = {"J45": "J45 Asma (sin subcódigo)", "J450": "J45.0 Asma predominantemente alérgica",
                 "J451": "J45.1 Asma no alérgica", "J458": "J45.8 Asma mixta",
                 "J459": "J45.9 Asma no especificada", "J46": "J46 Estado asmático"}

# ----------------------------------------------------------------------------
# Clasificación previa de variables según el diccionario
# ----------------------------------------------------------------------------
IDENTIFICADORES = ["N_AIH", "CGC_HOSP", "CNPJ_MANT", "CEP", "GESTOR_CPF", "CPF_AUT",
                   "SEQUENCIA", "REMESSA", "INSC_PN", "SEQ_AIH5", "NASC", "CNES"]
TEXTO_LIBRE = ["AUD_JUST", "SIS_JUST"]
PROXIES = ["VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED",
           "VAL_SH_GES", "VAL_SP_GES", "US_TOT", "QT_DIARIAS", "DIAR_ACOM", "TOT_PT_SP"]


def es_relleno(serie):
    """Vacío, solo espacios o solo ceros (con o sin decimales): así marca el SIH lo que no aplica."""
    texto = serie.fillna("").str.strip()
    return texto.eq("") | texto.str.fullmatch(r"0+(\.0+)?")


def verificar_completitud(con):
    """Matriz estado × mes de archivos procesados (27 × 24) y filas de asma."""
    control = pd.read_sql_query("SELECT * FROM control_descarga", con)
    control["periodo"] = control["anio"].astype(str) + "-" + control["mes"].astype(int).map("{:02d}".format)
    matriz = control.pivot_table(index="estado_uf", columns="periodo", values="filas_asma",
                                 aggfunc="sum")
    matriz.to_csv(CARPETA_RESULTADOS / "completitud_asma_estado_mes.csv")
    control["relativo_a_mediana"] = (control["filas_archivo"]
                                     / control.groupby("estado_uf")["filas_archivo"].transform("median"))
    resumen = {
        "archivos_esperados": 27 * 24,
        "archivos_ok": int((control["estado"] == "ok").sum()),
        "estados": control["estado_uf"].nunique(),
        "periodos": control["periodo"].nunique(),
        "celdas_vacias_matriz": int(matriz.isna().sum().sum()),
        "internaciones_brasil": int(control["filas_archivo"].sum()),
        "internaciones_asma": int(control["filas_asma"].sum()),
        "min_relativo_a_mediana_estado": round(control["relativo_a_mediana"].min(), 2),
        "archivo_min_relativo": control.loc[control["relativo_a_mediana"].idxmin(), "archivo"],
        "archivos_sin_FONTE_ORC": int(control["columnas_faltantes"].fillna("").str.contains("FONTE_ORC").sum()),
    }
    por_mes = control.groupby("periodo")[["filas_archivo", "filas_asma"]].sum()
    por_mes.to_csv(CARPETA_RESULTADOS / "internaciones_por_periodo.csv")
    return resumen


def perfilar_variables(datos):
    """Perfil de las 114 variables y decisión de conservar o descartar cada una."""
    diccionario = pd.read_csv("diccionario_sih_rd.csv")
    filas = []
    for variable in diccionario["variable"]:
        serie = datos[variable]
        texto = serie.fillna("").str.strip()
        frecuencias = texto.value_counts(normalize=True)
        pct_relleno = 100 * es_relleno(serie).mean()
        distintos = texto.nunique()
        if variable in IDENTIFICADORES:
            clase = "Identificador"
        elif variable in TEXTO_LIBRE:
            clase = "Texto libre"
        elif variable in PROXIES:
            clase = "Proxy candidata (ver 04_proxies.py)"
        elif variable == "VAL_TOT":
            clase = "Variable objetivo"
        elif distintos <= 1:
            clase = "Constante o vacía"
        elif pct_relleno >= 99.5:
            clase = "Casi vacía (99,5 % o más sin dato)"
        elif frecuencias.iloc[0] >= 0.995:
            clase = "Casi constante (99,5 % o más un mismo valor)"
        else:
            clase = "Candidata"
        filas.append({
            "variable": variable,
            "grupo": diccionario.loc[diccionario["variable"] == variable, "grupo"].iloc[0],
            "pct_vacio_o_relleno": round(pct_relleno, 2),
            "valores_distintos": distintos,
            "valor_mas_frecuente": frecuencias.index[0],
            "pct_valor_mas_frecuente": round(100 * frecuencias.iloc[0], 2),
            "clasificacion": clase,
            "se_conserva": clase in ("Candidata", "Variable objetivo",
                                     "Proxy candidata (ver 04_proxies.py)")
                           or variable in ("CNES", "N_AIH"),
        })
    perfil = pd.DataFrame(filas)
    perfil.to_csv(CARPETA_RESULTADOS / "perfil_variables.csv", index=False)
    return perfil


def decodificar(datos):
    """Convierte tipos y agrega columnas decodificadas, sin borrar los códigos originales."""
    limpia = pd.DataFrame({"N_AIH": datos["N_AIH"], "CNES": datos["CNES"].str.strip()})
    limpia["ARCHIVO"] = datos["ARCHIVO"]
    limpia["anio_cmpt"] = datos["ANO_CMPT"].astype(int)
    limpia["mes_cmpt"] = datos["MES_CMPT"].astype(int)
    limpia["uf_hospital"] = datos["UF_ARCHIVO"]
    limpia["munic_res"] = datos["MUNIC_RES"].str.strip()
    limpia["munic_hosp"] = datos["MUNIC_MOV"].str.strip()

    limpia["diag_princ"] = datos["DIAG_PRINC"].str.strip()
    limpia["diag_subcodigo"] = limpia["diag_princ"].map(SUBCODIGO_CID).fillna("Otro")
    limpia["sexo"] = datos["SEXO"].str.strip().map(SEXO).fillna("Sin información")
    limpia["raza"] = datos["RACA_COR"].str.strip().map(RACA_COR).fillna("Sin información")
    limpia["caracter"] = datos["CAR_INT"].str.strip().map(CAR_INT).fillna("Sin información")
    limpia["especialidad"] = datos["ESPEC"].str.strip().map(ESPEC).fillna("Otra")
    limpia["salida_codigo"] = datos["COBRANCA"].str.strip()
    limpia["salida"] = limpia["salida_codigo"].str[0].map(COBRANCA_GRUPO).fillna("Otro")
    limpia["murio"] = (datos["MORTE"].str.strip() == "1").astype(int)
    limpia["uci_tipo"] = datos["MARCA_UTI"].str.strip().map(MARCA_UTI_GRUPO).fillna("Otra UCI")
    limpia["nat_juridica"] = datos["NAT_JUR"].str.strip().str[0].map(NAT_JUR_GRUPO).fillna("Sin información")
    limpia["gestion"] = datos["GESTAO"].str.strip().map(GESTAO).fillna("Sin información")
    limpia["regimen_contractual"] = datos["REGCT"].str.strip().replace({"0000": "Sin régimen"})
    limpia["proc_solicitado"] = datos["PROC_SOLIC"].str.strip()
    limpia["proc_realizado"] = datos["PROC_REA"].str.strip()

    for columna in ["DIAGSEC1", "DIAGSEC2", "DIAGSEC3", "DIAGSEC4", "DIAGSEC5",
                    "DIAGSEC6", "DIAGSEC7", "DIAGSEC8", "DIAGSEC9"]:
        limpia[columna.lower()] = datos[columna].fillna("").str.strip()

    numericas = {"VAL_TOT": "val_tot", "VAL_SH": "val_sh", "VAL_SP": "val_sp",
                 "VAL_UTI": "val_uti", "US_TOT": "us_tot", "DIAS_PERM": "dias_perm",
                 "UTI_MES_TO": "uci_dias", "QT_DIARIAS": "qt_diarias",
                 "DIAR_ACOM": "diarias_acompanante"}
    for original, nuevo in numericas.items():
        limpia[nuevo] = pd.to_numeric(datos[original], errors="coerce")
    limpia["dt_inter"] = pd.to_datetime(datos["DT_INTER"], format="%Y%m%d", errors="coerce")
    limpia["dt_saida"] = pd.to_datetime(datos["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    limpia["nasc"] = pd.to_datetime(datos["NASC"], format="%Y%m%d", errors="coerce")
    return limpia


def edad_en_anios(datos, limpia):
    """Edad en años con IDADE y COD_IDADE (2 días, 3 meses, 4 años, 5 más de 100 años)."""
    idade = pd.to_numeric(datos["IDADE"], errors="coerce")
    cod = datos["COD_IDADE"].str.strip()
    edad = np.select(
        [cod == "2", cod == "3", cod == "4", cod == "5"],
        [idade / 365.25, idade / 12, idade, 100 + idade],
        default=np.nan)
    limpia["edad"] = edad
    edad_nasc = (limpia["dt_inter"] - limpia["nasc"]).dt.days / 365.25
    revision = {
        "edad_unidades": datos["COD_IDADE"].value_counts().to_dict(),
        "edad_faltante": int(np.isnan(edad).sum()),
        "edad_negativa_o_mayor_110": int(((edad < 0) | (edad > 110)).sum()),
        "edad_difiere_de_NASC_mas_de_1_anio": int(((limpia["edad"] - edad_nasc).abs() > 1).sum()),
    }
    limpia.loc[(limpia["edad"] < 0) | (limpia["edad"] > 110), "edad"] = np.nan
    return revision


def revisar_fechas(limpia):
    diferencia = (limpia["dt_saida"] - limpia["dt_inter"]).dt.days
    return {
        "fecha_internacion_faltante": int(limpia["dt_inter"].isna().sum()),
        "fecha_salida_faltante": int(limpia["dt_saida"].isna().sum()),
        "salida_antes_de_internacion": int((diferencia < 0).sum()),
        "dias_perm_distinto_a_diferencia_fechas": int((diferencia != limpia["dias_perm"]).sum()),
        "internaciones_iniciadas_antes_de_2024": int((limpia["dt_inter"] < "2024-01-01").sum()),
        "fecha_internacion_minima": str(limpia["dt_inter"].min().date()),
        "fecha_internacion_maxima": str(limpia["dt_inter"].max().date()),
    }


def revisar_duplicados(datos):
    repetidas = datos["N_AIH"].duplicated(keep=False)
    return {
        "registros": len(datos),
        "aih_distintas": int(datos["N_AIH"].nunique()),
        "registros_con_aih_repetida": int(repetidas.sum()),
        "filas_identicas": int(datos.drop(columns=["ARCHIVO"]).duplicated().sum()),
        "tipos_de_aih_IDENT": datos["IDENT"].value_counts().to_dict(),
    }


def revisar_costo(limpia):
    costo = limpia["val_tot"]
    q1, q3 = costo.quantile([0.25, 0.75])
    limite_tukey = q3 + 1.5 * (q3 - q1)
    extremos = limpia[costo > costo.quantile(0.999)]
    resumen = {
        "val_tot_faltante": int(costo.isna().sum()),
        "val_tot_cero_o_negativo": int((costo <= 0).sum()),
        "limite_superior_tukey": round(limite_tukey, 2),
        "pct_sobre_limite_tukey": round(100 * (costo > limite_tukey).mean(), 2),
        "p99_9": round(costo.quantile(0.999), 2),
        "extremos_p99_9_sin_uci_y_3_dias_o_menos": int(((extremos["uci_dias"] == 0)
                                                        & (extremos["dias_perm"] <= 3)).sum()),
        "mediana_dias_extremos_p99_9": float(extremos["dias_perm"].median()),
        "pct_con_uci_extremos_p99_9": round(100 * (extremos["uci_dias"] > 0).mean(), 1),
        "pct_costo_en_el_1pct_mas_caro": round(100 * costo.nlargest(len(costo) // 100).sum()
                                                / costo.sum(), 1),
    }
    return resumen


def main():
    con = conectar()
    datos = pd.read_sql_query("SELECT * FROM internaciones_asma", con)
    print(f"Registros leídos: {len(datos):,}")

    revision = {"completitud": verificar_completitud(con)}
    perfil = perfilar_variables(datos)
    print(perfil["clasificacion"].value_counts().to_string())

    limpia = decodificar(datos)
    revision["edad"] = edad_en_anios(datos, limpia)
    revision["fechas"] = revisar_fechas(limpia)
    revision["duplicados"] = revisar_duplicados(datos)
    revision["costo"] = revisar_costo(limpia)

    # Decisión sobre VAL_TOT: se excluyen solo los costos faltantes o no positivos
    # (no son un pago del SUS). Los extremos se conservan porque son coherentes con
    # estancias largas y uso de UCI.
    excluidas = limpia["val_tot"].isna() | (limpia["val_tot"] <= 0)
    limpia = limpia[~excluidas].copy()
    revision["costo"]["filas_excluidas"] = int(excluidas.sum())

    filas = [{"tema": tema, "indicador": indicador, "valor": str(valor)}
             for tema, indicadores in revision.items() for indicador, valor in indicadores.items()]
    pd.DataFrame(filas).to_csv(CARPETA_RESULTADOS / "revision_calidad.csv", index=False)
    for fila in filas:
        print(f"  [{fila['tema']}] {fila['indicador']}: {fila['valor']}")

    limpia.to_sql("asma_limpia", con, if_exists="replace", index=False)
    print(f"\nTabla asma_limpia: {len(limpia):,} internaciones, {limpia.shape[1]} columnas")
    con.close()


if __name__ == "__main__":
    main()
