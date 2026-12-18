"""Ejercicio clase 16. Datos Python del enunciado; evaluación externa sin fuga."""
from pathlib import Path
import json, platform
import numpy as np
import pandas as pd
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import sklearn, xgboost
from sklearn.model_selection import StratifiedKFold, train_test_split
from sklearn.tree import DecisionTreeClassifier
from sklearn.ensemble import RandomForestClassifier, StackingClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import accuracy_score, f1_score, roc_auc_score
from xgboost import XGBClassifier

ROOT=Path(__file__).resolve().parent
OUT=ROOT/'resultados'; OUT.mkdir(exist_ok=True)
(ROOT/'data').mkdir(exist_ok=True)
rng=np.random.default_rng(42);n=600
df=pd.DataFrame({'turbiedad':rng.exponential(10,n),'pH':rng.normal(7.2,.8,n),
 'coliformes':rng.poisson(80,n),'DBO':rng.exponential(5,n),
 'poblacion':rng.integers(5000,500001,n),'altitud':rng.uniform(100,3000,n)})
df['apta']=((df.turbiedad<5)&(df.pH>6.5)&(df.pH<8.5)&(df.coliformes<100)&(df.DBO<5)).astype(int)
df.to_csv(ROOT/'data/agua.csv',index=False)
X=df.drop(columns='apta'); y=df.apta
def tree(): return DecisionTreeClassifier(random_state=42)
def forest(): return RandomForestClassifier(n_estimators=500,random_state=42,n_jobs=2)
def boost(rounds,early=False):
 kw=dict(n_estimators=rounds,max_depth=3,learning_rate=.05,subsample=.8,
         colsample_bytree=1,objective='binary:logistic',eval_metric='logloss',
         tree_method='hist',random_state=42,n_jobs=2,importance_type='gain')
 if early: kw['early_stopping_rounds']=20
 return XGBClassifier(**kw)
def choose_rounds(indices):
 a,b=train_test_split(indices,test_size=.2,stratify=y.iloc[indices],random_state=42)
 assert not set(a)&set(b)
 m=boost(2000,True);m.fit(X.iloc[a],y.iloc[a],eval_set=[(X.iloc[b],y.iloc[b])],verbose=False)
 return m.best_iteration+1,len(m.evals_result()['validation_0']['logloss'])
cv=StratifiedKFold(n_splits=5,shuffle=True,random_state=42)
rows=[]; rounds=[]; importances=[]; oof=[]; seen=np.zeros(n,dtype=int)
for fold,(tr,te) in enumerate(cv.split(X,y),1):
 assert not set(tr)&set(te); seen[te]+=1
 best,run=choose_rounds(tr)
 rounds.append(dict(pliegue=fold,arboles_optimos=best,rondas_ejecutadas=run))
 models={'Arbol':tree(),'RandomForest':forest(),'XGBoost':boost(best),
 'Stacking':StackingClassifier(estimators=[('arbol',tree()),('rf',forest())],
 final_estimator=LogisticRegression(max_iter=1000),
 cv=StratifiedKFold(5,shuffle=True,random_state=43),
 stack_method='predict_proba',passthrough=False,n_jobs=1)}
 # StackingClassifier crea OOF internos SOLO en tr y reajusta bases en todo tr.
 for name,m in models.items():
  m.fit(X.iloc[tr],y.iloc[tr]);p=m.predict_proba(X.iloc[te])[:,1];pred=(p>=.5).astype(int)
  rows.append(dict(pliegue=fold,modelo=name,accuracy=accuracy_score(y.iloc[te],pred),
                   F1=f1_score(y.iloc[te],pred,zero_division=0),AUC=roc_auc_score(y.iloc[te],p)))
  oof.extend(dict(id=int(i),pliegue=fold,modelo=name,real=int(y.iloc[i]),probabilidad=float(v)) for i,v in zip(te,p))
  if name in ('RandomForest','XGBoost'):
   importances.extend(dict(pliegue=fold,modelo=name,variable=v,importancia=float(w)) for v,w in zip(X.columns,m.feature_importances_))
 print('Pliegue',fold,'completo; XGBoost:',best,'arboles',flush=True)
assert (seen==1).all()
metrics=pd.DataFrame(rows); metrics.to_csv(OUT/'metricas_pliegues.csv',index=False)
summary=metrics.groupby('modelo')[['accuracy','F1','AUC']].agg(['mean','std'])
summary.columns=['_'.join(c) for c in summary.columns];summary.to_csv(OUT/'resumen.csv')
pd.DataFrame(rounds).to_csv(OUT/'early_stopping.csv',index=False)
pd.DataFrame(oof).to_csv(OUT/'predicciones_oof.csv',index=False)
imp=pd.DataFrame(importances);imp.to_csv(OUT/'importancias_pliegues.csv',index=False)
avg=imp.groupby(['variable','modelo']).importancia.mean().unstack();avg.to_csv(OUT/'importancias.csv')
avg.plot.barh(figsize=(8,4));plt.xlabel('Importancia normalizada media (5 pliegues)')
plt.tight_layout();plt.savefig(OUT/'importancias.png',dpi=160);plt.close()
final,run=choose_rounds(np.arange(n))
meta={'n':n,'aptas':int(y.sum()),'tasa_apta':float(y.mean()),'semilla':42,
 'arboles_finales':final,'rondas_finales_ejecutadas':run,
 'validacion':'5 pliegues externos; early stopping interno y stacking OOF interno',
 'python':platform.python_version(),'numpy':np.__version__,'pandas':pd.__version__,
 'sklearn':sklearn.__version__,'xgboost':xgboost.__version__}
(OUT/'entorno.json').write_text(json.dumps(meta,indent=2,ensure_ascii=False),encoding='utf-8')
print(summary.to_string(),flush=True)
