"""limpieza.py - Calidad de datos, limpieza y construcción de variables (Taller 3, secciones 4.1 y 4.2).

Entrada : datos/filtrado/*.parquet (de descarga.py) · Salida: datos/internaciones_limpias.parquet + salidas/tablas/*.csv
Cada decisión deja una tabla en salidas/tablas/ que el documento .qmd muestra y justifica.
Uso: python limpieza.py
"""
from __future__ import annotations

import numpy as np
import pandas as pd

import config
import variables

# Columnas que identifican a la persona, al establecimiento o al trámite: NO son predictores
IDENTIFICADORES = ["N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF", "SEQ_AIH5", "SEQUENCIA", "REMESSA", "CEP",
                   "NASC", "INSC_PN", "NUM_PROC", "CBOR", "CNAER", "GESTOR_COD", "GESTOR_DT", "AUD_JUST", "SIS_JUST"]
# Columnas numéricas del layout (se convierten con to_numeric; lo no numérico queda NaN)
NUMERICAS = ["IDADE", "COD_IDADE", "DIAS_PERM", "UTI_MES_TO", "UTI_INT_TO", "QT_DIARIAS", "VAL_TOT", "US_TOT", "TOT_PT_SP",
             "VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP",
             "VAL_OBSANG", "VAL_PED1AC", "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
             "ANO_CMPT", "MES_CMPT"]


def cargar_filtrado() -> pd.DataFrame:
    archivos = sorted(config.DIR_FILTRADO.glob("*.parquet"))
    if not archivos:
        raise FileNotFoundError(f"No hay archivos en {config.DIR_FILTRADO}. Ejecute primero `python descarga.py`.")
    return pd.concat([pd.read_parquet(a) for a in archivos], ignore_index=True)


def _vacio(s: pd.Series) -> pd.Series:
    t = s.astype("string").str.strip()
    return t.isna() | (t == "") | (t.str.lower().isin(["nan", "none", "<na>"]))


def auditoria_columnas(df: pd.DataFrame, diccionario: pd.DataFrame | None = None) -> pd.DataFrame:
    """Una fila por columna: % vacío, valores distintos, tipo (vacía / constante / identificador / usable)."""
    filas = []
    for c in df.columns:
        v = _vacio(df[c])
        nun = df.loc[~v, c].nunique()
        pct = 100 * v.mean()
        if pct >= 99.9:
            tipo = "vacía"
        elif nun <= 1:
            tipo = "constante"
        elif c in IDENTIFICADORES:
            tipo = "identificador"
        else:
            tipo = "usable"
        filas.append({"columna": c, "pct_vacio": round(pct, 2), "valores_distintos": int(nun), "tipo": tipo})
    t = pd.DataFrame(filas)
    if diccionario is not None and len(diccionario):
        cols = diccionario.columns.tolist()
        nombre = next((c for c in cols if c.lower() in ("variable", "campo", "nombre", "columna")), cols[0])
        info = diccionario.assign(columna=diccionario[nombre].astype(str).str.upper()).drop_duplicates("columna").set_index("columna")
        t["en_diccionario"] = t["columna"].isin(info.index)
        for k in ("grupo", "descripcion"):
            if k in info:
                t[k] = t["columna"].map(info[k])
        if "descripcion" in t:
            t["descontinuado"] = t["descripcion"].astype("string").str.contains("descontinuado", case=False, na=False)
    return t


def leer_diccionario() -> pd.DataFrame | None:
    """Diccionario del curso (xlsx o csv) con columnas variable, grupo, descripcion, tipo."""
    for ruta in config.DICCIONARIOS:
        if ruta.exists():
            if ruta.suffix == ".xlsx":
                return pd.read_excel(ruta)
            return pd.read_csv(ruta, encoding="utf-8-sig", sep=None, engine="python")
    return None


def convertir_tipos(df: pd.DataFrame) -> pd.DataFrame:
    d = df.copy()
    for c in NUMERICAS:
        if c in d:
            d[c] = pd.to_numeric(d[c].astype("string").str.strip().str.replace(",", ".", regex=False), errors="coerce")
    d["fecha_inter"] = variables.parsear_fecha(d["DT_INTER"]) if "DT_INTER" in d else pd.NaT
    d["fecha_saida"] = variables.parsear_fecha(d["DT_SAIDA"]) if "DT_SAIDA" in d else pd.NaT
    return d


def revisar_fechas(d: pd.DataFrame) -> tuple[pd.DataFrame, pd.Series]:
    """Coherencia DT_INTER / DT_SAIDA / DIAS_PERM. Devuelve (resumen, máscara de filas con fechas imposibles)."""
    dif = (d["fecha_saida"] - d["fecha_inter"]).dt.days
    imposible = d["fecha_inter"].isna() | d["fecha_saida"].isna() | (dif < 0)
    coherente = (dif == d["DIAS_PERM"]) | ((dif == 0) & (d["DIAS_PERM"].fillna(0) <= 1))
    resumen = pd.DataFrame({"revision": [
        "Filas", "Fecha de ingreso inválida", "Fecha de egreso inválida", "Egreso anterior al ingreso",
        "DIAS_PERM coincide con DT_SAIDA - DT_INTER", "DIAS_PERM no coincide (fechas válidas)", "DIAS_PERM nulo",
        "Ingreso fuera de 2023-2025"], "n": [
        len(d), int(d.fecha_inter.isna().sum()), int(d.fecha_saida.isna().sum()), int((dif < 0).sum()),
        int((coherente & ~imposible).sum()), int((~coherente & ~imposible).sum()), int(d.DIAS_PERM.isna().sum()),
        int((~d.fecha_inter.dt.year.between(2023, 2025) & d.fecha_inter.notna()).sum())]})
    resumen["pct"] = (100 * resumen.n / len(d)).round(2)
    return resumen, imposible


def tratar_duplicados(d: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Una internación = (UF, N_AIH). Duplicados EXACTOS se eliminan; si la misma N_AIH tiene filas distintas (AIH de
    continuación / larga permanencia) se consolida en UNA fila: costos y días se SUMAN, ingreso = mínimo, egreso = máximo y
    el resto de campos se toman del último registro. `n_registros` conserva cuántas filas había."""
    n0 = len(d)
    cols_cmp = [c for c in d.columns if c not in ("fecha_inter", "fecha_saida")]
    sin_exactos = d.drop_duplicates(subset=cols_cmp)
    n_exactos = n0 - len(sin_exactos)
    clave = ["UF_DESCARGA", "N_AIH"]
    tam = sin_exactos.groupby(clave, dropna=False)["N_AIH"].transform("size")
    multi = sin_exactos[tam > 1].sort_values(clave + ["fecha_saida"])
    unico = sin_exactos[tam == 1].assign(n_registros=1)
    if len(multi):
        sumar = [c for c in ("VAL_TOT", "US_TOT", "DIAS_PERM", "UTI_INT_TO", "UTI_MES_TO", "QT_DIARIAS", "VAL_SH", "VAL_SP",
                             "VAL_UTI", "VAL_UCI", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR",
                             "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "TOT_PT_SP") if c in multi]
        g = multi.groupby(clave, dropna=False)
        cons = g.last()
        cons[sumar] = g[sumar].sum(min_count=1)
        cons["fecha_inter"], cons["fecha_saida"] = g["fecha_inter"].min(), g["fecha_saida"].max()
        cons["n_registros"] = g.size()
        cons = cons.reset_index()
        unico = pd.concat([unico, cons[unico.columns.tolist()]], ignore_index=True)
    resumen = pd.DataFrame({"concepto": [
        "Filas antes", "Duplicados exactos eliminados", "Internaciones (N_AIH) con más de una fila distinta",
        "Filas involucradas en esos casos", "Internaciones únicas después"],
        "n": [n0, n_exactos, int(multi.groupby(clave, dropna=False).ngroups) if len(multi) else 0, len(multi), len(unico)]})
    return unico.reset_index(drop=True), resumen


def resumen_costos(d: pd.DataFrame) -> pd.DataFrame:
    y = d["VAL_TOT"]
    pos = y[y > 0]
    q = pos.quantile([.01, .25, .5, .75, .95, .99, .999])
    iqr_sup = q[.75] + 3 * (q[.75] - q[.25])
    top1 = pos.sort_values(ascending=False).head(max(1, int(len(pos) * .01))).sum() / pos.sum()
    return pd.DataFrame({"medida": [
        "VAL_TOT nulo", "VAL_TOT igual a cero", "VAL_TOT negativo", "VAL_TOT > 0", "Media (R$)", "Mediana (R$)", "Desv. estándar",
        "Coef. de variación", "Asimetría", "Mínimo (>0)", "Percentil 99 (R$)", "Percentil 99,9 (R$)", "Máximo (R$)",
        "Cota Q3+3·IQR (R$)", "Extremos sobre la cota", "% del costo total en el 1 % más caro"], "valor": [
        int(y.isna().sum()), int((y == 0).sum()), int((y < 0).sum()), int(len(pos)), pos.mean(), pos.median(), pos.std(),
        pos.std() / pos.mean(), pos.skew(), pos.min(), q[.99], q[.999], pos.max(), iqr_sup, int((pos > iqr_sup).sum()),
        100 * top1]})


def limpiar(df_crudo: pd.DataFrame) -> tuple[pd.DataFrame, dict]:
    rep = {"auditoria_columnas": auditoria_columnas(df_crudo, leer_diccionario())}
    rep["valores_cod_idade"] = (df_crudo["COD_IDADE"].astype("string").value_counts(dropna=False).rename_axis("COD_IDADE")
                                .reset_index(name="n")) if "COD_IDADE" in df_crudo else pd.DataFrame()
    d = convertir_tipos(df_crudo)
    rep["fechas"], imposible = revisar_fechas(d)
    d, rep["duplicados"] = tratar_duplicados(d)
    imposible = d["fecha_inter"].isna() | d["fecha_saida"].isna() | (d["fecha_saida"] < d["fecha_inter"])
    rep["costos_antes"] = resumen_costos(d)
    # DIAS_PERM: si las fechas son válidas, se recalcula como diferencia de fechas cuando no coincide
    dif = (d["fecha_saida"] - d["fecha_inter"]).dt.days
    d["dias_perm_corregido"] = np.where((~imposible) & (dif != d["DIAS_PERM"]), dif, d["DIAS_PERM"])
    d["dias_perm_corregido"] = d["dias_perm_corregido"].astype(float)
    d["fecha_incoherente"] = imposible
    d = variables.construir_variables(d)
    d["costo_valido"] = d["VAL_TOT"] > 0
    d["analizable"] = d["costo_valido"] & ~d["fecha_incoherente"] & d["edad_anios"].notna()
    rep["exclusiones"] = pd.DataFrame({"motivo": [
        "Internaciones tras consolidar duplicados", "Costo nulo o cero (no es un costo observable)",
        "Fechas imposibles (faltan o egreso < ingreso)", "Edad sin unidad válida", "Internaciones analizables (modelamiento)"],
        "n": [len(d), int((~d.costo_valido).sum()), int(d.fecha_incoherente.sum()), int(d.edad_anios.isna().sum()),
              int(d.analizable.sum())]})
    rep["costos_despues"] = resumen_costos(d[d.analizable])
    return d, rep


def main() -> None:
    config.DIR_TABLAS.mkdir(parents=True, exist_ok=True)
    crudo = cargar_filtrado()
    d, rep = limpiar(crudo)
    for nombre, t in rep.items():
        t.to_csv(config.DIR_TABLAS / f"{nombre}.csv", index=False)
    d = d.drop(columns=[c for c in IDENTIFICADORES if c in d.columns and c != "N_AIH"])
    config.DATASET_LIMPIO.parent.mkdir(parents=True, exist_ok=True)
    d.to_parquet(config.DATASET_LIMPIO, index=False)
    print(f"{len(crudo):,} filas crudas -> {len(d):,} internaciones -> {int(d.analizable.sum()):,} analizables")
    print(rep["exclusiones"].to_string(index=False))


if __name__ == "__main__":
    main()
