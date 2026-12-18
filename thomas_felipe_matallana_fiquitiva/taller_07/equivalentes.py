"""Equivalentes Python de los ejercicios 3, 4 y 5; ejecutar después de analisis.R."""
from pathlib import Path
import json
import numpy as np
import pandas as pd
from sklearn.model_selection import train_test_split
from sklearn.preprocessing import MinMaxScaler, OneHotEncoder, StandardScaler
from sklearn.impute import SimpleImputer
from sklearn.compose import ColumnTransformer
from sklearn.pipeline import Pipeline

ROOT=Path(__file__).resolve().parent
r=ROOT/"resultados"
d=pd.read_csv(r/"imputacion_comparacion.csv")
p=d.groupby(["pclass","sex"])["age"].transform("median").fillna(d.age.median())
assert np.allclose(p,d.pred_clase_sexo)

mov=pd.read_csv(ROOT/"datos/mobile_data.csv")
cols=["ram","battery_power","int_memory","px_height","px_width"]
ids=pd.read_csv(r/"train_moviles.csv").fila.to_numpy()-1
mask=np.ones(len(mov),dtype=bool);mask[ids]=False
scaler=MinMaxScaler().fit(mov.loc[ids,cols])
test=scaler.transform(mov.loc[mask,cols])
pct=100*((test<0)|(test>1)).mean(axis=0)
assert np.allclose(pct,pd.read_csv(r/"fuera_r.csv").porcentaje)
# Partición propia solicitada con train_test_split: la semilla no reproduce R.
tr,te=train_test_split(mov,test_size=.3,random_state=2024)
z=MinMaxScaler().fit(tr[cols]).transform(te[cols])

adult=pd.read_csv(ROOT/"datos/adult.csv")
for col in adult.select_dtypes("object"):
    adult[col]=adult[col].str.strip().replace("?",np.nan)
adult["capital_centinela"]=(adult["capital.gain"]==99999).astype(int)
adult.loc[adult["capital.gain"]==99999,"capital.gain"]=np.nan
adult["native.country"]=np.where(adult["native.country"].isna(),"Desconocido",
    np.where(adult["native.country"]=="United-States","Estados Unidos","Otro"))
adult[["capital.gain","capital.loss"]]=np.log1p(adult[["capital.gain","capital.loss"]])
y=adult.pop("income").str.rstrip(".").eq(">50K").astype(int)
tr,te=train_test_split(adult,test_size=.3,random_state=2024,stratify=y)
num=adult.select_dtypes("number").columns.tolist()
cat=adult.select_dtypes("object").columns.tolist()
prep=ColumnTransformer([
    ("numeric",Pipeline([("impute",SimpleImputer(strategy="median")),("scale",StandardScaler())]),num),
    ("categorical",Pipeline([("impute",SimpleImputer(strategy="constant",fill_value="Desconocido")),
        ("onehot",OneHotEncoder(handle_unknown="ignore"))]),cat)])
pipeline=Pipeline([("preprocess",prep)])
a=pipeline.fit_transform(tr); b=pipeline.transform(te)
assert a.shape[1]==b.shape[1] and b.shape[0]==len(te)
assert np.isfinite(a.data if hasattr(a,"toarray") else a).all()
assert np.isfinite(b.data if hasattr(b,"toarray") else b).all()
resultado={"imputacion_R_Python_igual":True,"escalado_misma_particion_igual":True,
 "fuera_particion_R":dict(zip(cols,pct)),
 "fuera_particion_sklearn":dict(zip(cols,100*((z<0)|(z>1)).mean(axis=0))),
 "adult_train":list(a.shape),"adult_test":list(b.shape)}
(r/"validacion_python.json").write_text(json.dumps(resultado,indent=2),encoding="utf-8")
print(json.dumps(resultado,indent=2))
# fit solo ve entrenamiento. handle_unknown conserva el número de columnas
# cuando aparecen categorías nuevas. No se exige igualdad R/Python con splits distintos.
