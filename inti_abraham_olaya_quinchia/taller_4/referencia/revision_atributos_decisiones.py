import sys, pandas as pd
inp, out = sys.argv[1], sys.argv[2]
# formato: id: marca; c=contenido; u=unidad; n=unidades(def 1); fam; lin; piel; aroma; gen; hojas; rep(def 0); com
L = """
77: veet; c=16; u=unidad; n=16; piel=sensible
78: gillette; c=2; u=unidad; n=2; fam=fusion; hojas=5; rep=1
79: schick; c=2; u=unidad; n=2; fam=hydro; hojas=5
80: gillette; c=4; u=unidad; n=4; fam=prestobarba; hojas=3
81: schick; c=2; u=unidad; n=2; lin=sensitive; piel=sensible; gen=mujer; rep=1; com=gama no indicada (Schick Women)
88: gillette; c=3; u=unidad; n=3; fam=venus; lin=tropical; aroma=tropical
90: nivea; c=100; u=mL; lin=sensitive; piel=sensible; gen=hombre
91: schick; c=2; u=unidad; n=2; fam=xtreme; lin=hawaiian tropic; aroma=hawaiian tropic; hojas=3
92: schick; c=2; u=unidad; n=2; fam=quattro; piel=sensible; hojas=4; com=piel delicada -> sensible
95: veet; c=12; u=unidad; n=12; piel=sensible
96: gillette; c=1; u=unidad; fam=mach3; lin=carbono; aroma=carbon; hojas=3
98: schick; c=1; u=unidad; fam=intuition; gen=mujer; hojas=4
100: nivea; c=200; u=mL; lin=deep clean; aroma=carbon; gen=hombre
101: gillette; c=6; u=unidad; n=6; fam=mach3; hojas=3; rep=1
102: gillette; c=1; u=unidad; fam=styler
103: gillette; c=1; u=unidad; fam=venus; lin=spa
104: gillette; c=2; u=unidad; n=2; fam=mach3; lin=sensitive; piel=sensible; aroma=aloe; hojas=3; rep=1
105: schick; c=2; u=unidad; n=2; fam=quattro; lin=titanium; hojas=4; com=4 hojas + 1 de precision
111: schick; c=2; u=unidad; n=2; fam=quattro; lin=you; aroma=aloe; hojas=4
113: gillette; c=2; u=unidad; n=2; fam=prestobarba; lin=carbono; aroma=carbon; hojas=3
114: veet; c=16; u=unidad; n=16
117: gillette; c=4; u=unidad; n=4; fam=mach3; lin=carbono; aroma=carbon; hojas=3; rep=1
124: gillette; c=1; u=unidad; fam=venus; lin=breeze
128: gillette; c=1; u=unidad; fam=proshield; hojas=5
135: gillette; c=1; u=unidad; fam=fusion; hojas=5
139: gillette; c=4; u=unidad; n=4; fam=mach3; lin=sensitive; piel=sensible; aroma=aloe; hojas=3; rep=1
140: gillette; c=2; u=unidad; n=2; fam=prestobarba; lin=sensitive; piel=sensible; aroma=aloe; hojas=3; com=nombre dice Sense Care; descripcion: Prestobarba3 Sensitive con Aloe
153: gillette; c=2; u=unidad; n=2; fam=venus; lin=intima; rep=1
154: gillette; c=2; u=unidad; n=2; fam=venus; lin=intima
156: gillette; c=2; u=unidad; n=2; fam=venus; lin=breeze; rep=1
157: schick; c=2; u=unidad; n=2; fam=xtreme; lin=beauty; aroma=coco; gen=mujer; hojas=3
158: veet; c=100; u=mL
160: gillette; c=2; u=unidad; n=2; fam=venus; lin=sensitive; piel=sensible; hojas=3
161: veet; c=200; u=mL; lin=pure; piel=normal
162: veet; c=200; u=mL; lin=pure; piel=sensible; com=descripcion dice piel normal (copia); se usa el nombre
164: gillette; c=4; u=unidad; n=4; fam=prestobarba; gen=mujer; hojas=3; com=marca_original es la gama
5409: gillette; c=4; u=unidad; n=4; fam=prestobarba; hojas=3
5412: gillette; c=2; u=unidad; n=2; fam=fusion; hojas=5; rep=1
5417: gillette; c=1; u=unidad; fam=fusion; gen=hombre; hojas=5
5428: gillette; c=2; u=unidad; n=2; fam=prestobarba; lin=carbono; aroma=carbon; hojas=3
5432: nivea; c=200; u=mL; lin=deep; aroma=carbon; gen=hombre
5435: nivea; c=100; u=mL; lin=sensitive; piel=sensible; gen=hombre
5437: schick; c=2; u=unidad; n=2; fam=quattro; lin=titanium; piel=normal; hojas=4
5438: gillette; c=2; u=unidad; n=2; fam=prestobarba; lin=sensitive; piel=sensible; aroma=aloe; hojas=3
5441: gillette; c=4; u=unidad; n=4; fam=mach3; lin=sensitive; piel=sensible; aroma=aloe; gen=hombre; hojas=3; rep=1
5445: gillette; c=4; u=unidad; n=4; fam=mach3; lin=carbono; aroma=carbon; hojas=3; rep=1
5451: schick; c=2; u=unidad; n=2; fam=hydro; hojas=5
5456: gillette; c=6; u=unidad; n=6; fam=mach3; hojas=3; rep=1
5471: gillette; c=1; u=unidad; fam=mach3; lin=carbono; aroma=carbon; hojas=3
5475: schick; c=2; u=unidad; n=2
5485: gillette; c=1; u=unidad; fam=styler; gen=hombre
5486: gillette; c=1; u=unidad; fam=proshield; hojas=5
5489: gillette; c=2; u=unidad; n=2; fam=mach3; lin=sensitive; piel=sensible; aroma=aloe; gen=hombre; hojas=3; rep=1
5491: veet; c=200; u=mL; piel=sensible
5492: gillette; c=2; u=unidad; n=2; fam=venus; lin=intima; gen=mujer
5493: gillette; c=3; u=unidad; n=3; fam=venus; lin=extra suave; gen=mujer; hojas=3; com=nombre mezcla Extra Suave y Tropical; descripcion confirma Extra Suave
5495: gillette; c=2; u=unidad; n=2; fam=venus; lin=sensitive; piel=sensible; aroma=aloe; gen=mujer; hojas=3; com=Venus Extra Suave Sensitive / Sensitive Aloe
5498: veet; c=16; u=unidad; n=16; piel=sensible
5501: veet; c=200; u=mL; piel=normal
5502: veet; c=100; u=mL; piel=sensible; com=incluye espatula
5503: schick; c=2; u=unidad; n=2; fam=xtreme; lin=beauty; gen=mujer; hojas=3
5504: gillette; c=1; u=unidad; fam=venus; lin=spa; gen=mujer; hojas=3
5506: schick; c=2; u=unidad; n=2; fam=quattro; lin=sensitive; piel=sensible; gen=mujer; hojas=4
5507: gillette; c=2; u=unidad; n=2; fam=venus; lin=breeze; hojas=3; rep=1
5508: gillette; c=1; u=unidad; fam=venus; lin=breeze; hojas=3
5509: schick; c=1; u=unidad; fam=intuition; lin=sensitive; piel=sensible; gen=mujer; com=sensitive tomado de la descripcion
5511: veet; c=12; u=unidad; n=12
5513: gillette; c=2; u=unidad; n=2; fam=venus; lin=intima; gen=mujer; rep=1
5516: gillette; c=4; u=unidad; n=4; fam=prestobarba; gen=mujer; hojas=3
5517: schick; c=2; u=unidad; n=2; fam=xtreme; lin=hawaiian tropic; aroma=hawaiian tropic; gen=mujer; hojas=3
5529: veet; c=16; u=unidad; n=16
5537: schick; c=2; u=unidad; n=2; fam=quattro; gen=mujer; hojas=4; rep=1
5550: gillette; c=2; u=unidad; n=2; fam=venus; lin=breeze; hojas=3; rep=1
5555: gillette; c=2; u=unidad; n=2; fam=venus; lin=intima; gen=mujer
5560: nivea; c=200; u=mL; lin=deep; aroma=carbon; gen=hombre; com=descripcion dice 250 ml; se usa el nombre (200 ml)
5562: schick; c=2; u=unidad; n=2; fam=quattro; lin=sensitive; piel=sensible; gen=mujer; hojas=4
5586: gillette; c=2; u=unidad; n=2; fam=prestobarba; lin=carbono; aroma=carbon; hojas=3
5607: gillette; c=1; u=unidad; fam=mach3; lin=carbono; aroma=carbon; hojas=3
5608: gillette; c=4; u=unidad; n=4; fam=mach3; lin=carbono; aroma=carbon; hojas=3; rep=1
5619: gillette; c=2; u=unidad; n=2; fam=venus; lin=intima; rep=1
5621: schick; c=2; u=unidad; n=2; fam=quattro; lin=you; aroma=raspberry rain; hojas=4
5636: gillette; c=1; u=unidad; fam=fusion; hojas=5
5643: gillette; c=1; u=unidad; fam=venus; lin=spa; hojas=3
5644: gillette; c=3; u=unidad; n=3; fam=venus; lin=extra suave; gen=mujer; hojas=3
5645: schick; c=2; u=unidad; n=2; fam=hydro; piel=sensible; hojas=5
5646: gillette; c=2; u=unidad; n=2; fam=fusion; hojas=5; rep=1
5647: schick; c=1; u=unidad; fam=intuition; lin=sensitive; piel=sensible
5650: gillette; c=1; u=unidad; fam=proshield; hojas=5; com=marca_original FUSION (Fusion Proshield)
5656: gillette; c=2; u=unidad; n=2; fam=prestobarba; lin=sensitive; piel=sensible; aroma=aloe; hojas=3
5657: gillette; c=6; u=unidad; n=6; fam=mach3; hojas=3; rep=1
5658: gillette; c=1; u=unidad; fam=venus; lin=breeze; hojas=3
5659: gillette; c=4; u=unidad; n=4; fam=mach3; lin=sensitive; piel=sensible; gen=hombre; hojas=3; rep=1
5660: gillette; c=2; u=unidad; n=2; fam=mach3; lin=sensitive; piel=sensible; aroma=aloe; hojas=3; rep=1
5661: gillette; c=4; u=unidad; n=4; fam=prestobarba; hojas=3
5662: schick; c=2; u=unidad; n=2; fam=quattro; gen=mujer; hojas=4; rep=1
5667: gillette; c=2; u=unidad; n=2; fam=venus; lin=sensitive; piel=sensible; gen=mujer; com=Venus Extra Suave Sensitive
5669: gillette; c=1; u=unidad; fam=styler
5673: schick; c=2; u=unidad; n=2; fam=xtreme; lin=hawaiian tropic; piel=sensible; aroma=aloe; hojas=3; com=nombre dice piel delicada; descripcion dice Hawaiian Tropic
5678: schick; c=2; u=unidad; n=2; fam=quattro; lin=titanium; gen=hombre; hojas=4; com=descripcion menciona Titanium sensitive
5679: schick; c=2; u=unidad; n=2; fam=xtreme; lin=beauty; hojas=3
5689: nivea; c=100; u=mL; lin=sensitive; piel=sensible
5904: gillette; fam=styler; com=electrica sin cantidad
6134: gillette; c=4; u=unidad; n=4; fam=prestobarba; gen=mujer; hojas=3
6207: veet; c=200; u=mL; piel=sensible
6231: veet; c=14; u=unidad; n=14
6232: veet; c=19; u=unidad; n=19
6233: veet; c=19; u=unidad; n=19; piel=sensible
6234: veet; c=200; u=mL; piel=normal
6239: veet; c=100; u=mL
8002: kemei
6534: ; c=100; u=unidad; n=100; com=sin marca
7278: ; rep=1; com=cabezal generico compatible con Philips; marca no es Philips
5813: ; com=fuera de categoria (pezoneras)
9155: philips
6268: bell franz; c=180; u=g
8699: sokany; gen=hombre; com=marca tomada de la descripcion
9055: gemei; com=marca_original GEEMY; nombre Gemei
6462: omkarsy; gen=mujer
8945: kinsei beauty; com=marca de la descripcion; fuera de categoria (rodillo facial)
5523: gillette; c=1; u=unidad; fam=venus; lin=original; aroma=aloe; hojas=3; com=Venus Essential Care Original
7803: kemei; gen=hombre; com=triple cabezal flotante; hojas ambiguas
6318: 
6181: nivea; c=200; u=mL; lin=silver protect; gen=hombre
7918: kemei
5916: gemei; com=Progemei
7577: micro touch; com=marca_original SOLO (Micro Touch Solo)
7400: ; com=Vg posible marca, no confirmada
5545: gillette; c=2; u=unidad; n=2; fam=mach3; hojas=3; rep=1
7667: turbox; com=Turbox posible marca o modelo
9183: philips; fam=norelco; com=Norelco 7700
9494: gemei; gen=mujer; com=Geemy = Gemei
8291: fghgf; com=marca de la descripcion
9463: flawless; lin=legs
8074: jinding; gen=hombre; hojas=3; com=marca y Triple Blade de la descripcion
7956: kemei; gen=hombre; hojas=2; com=marca de la descripcion; 2 cuchillas
6522: miniso
6623: philips; fam=oneblade
7366: 
7265: ; com=incluye patillera; dos rodillos
8424: becornce; com=fuera de categoria (freidora de aire)
9487: super look; gen=mujer
5745: morfose; c=1000; u=mL; fam=ossion
6106: gillette; c=2; u=unidad; n=2; fam=venus
6241: bell franz; c=905; u=g; aroma=kiwi
7185: babyliss pro; fam=4artists
6937: ; com=kit sin detalle de piezas
5634: gillette; c=175; u=g; fam=foamy; lin=sensitive; piel=sensible
9357: flawless; lin=body; gen=mujer
8263: ufree; com=marca de la descripcion
"""
K = {"c":"contenido","u":"unidad","n":"unidades","fam":"familia","lin":"linea","piel":"piel","aroma":"aroma","gen":"genero","hojas":"hojas","rep":"es_repuesto","com":"comentario"}
cols = ["marca"] + list(K.values())
lab = {}
for line in L.strip("\n").splitlines():
    k, v = line.split(":", 1)
    com = ""
    if "com=" in v:
        v, com = v.split("com=", 1)
    toks = [t.strip() for t in v.split(";")]
    d = {c: "" for c in cols}; d["unidades"] = "1"; d["es_repuesto"] = "0"
    d["marca"] = toks[0]
    for t in toks[1:]:
        if not t: continue
        kk, vv = t.split("=", 1)
        d[K[kk]] = vv
    d["comentario"] = com.strip()
    assert int(k) not in lab
    lab[int(k)] = d
df = pd.read_csv(inp, encoding="utf-8")
assert set(df.anuncio_id) == set(lab), set(df.anuncio_id) ^ set(lab)
for i, d in lab.items():
    assert d["unidad"] in ("", "mL", "g", "unidad"), i
    assert bool(d["contenido"]) == bool(d["unidad"]), i
    assert d["piel"] in ("", "sensible", "normal", "seca"), i
    assert d["genero"] in ("", "hombre", "mujer"), i
    if d["unidad"] == "unidad": assert d["contenido"] == d["unidades"], i
rows = []
for _, r in df.iterrows():
    d = {"anuncio_id": r.anuncio_id, "comercio": r.comercio, "grupo_muestra": r.grupo_muestra, "nombre_original": r.nombre_original}
    d.update(lab[r.anuncio_id]); rows.append(d)
o = pd.DataFrame(rows, columns=["anuncio_id","comercio","grupo_muestra","nombre_original"]+cols)
o.to_csv(out, index=False, encoding="utf-8")
print(len(o), (o.contenido != "").sum(), o.unidad.value_counts().to_dict(), (o.es_repuesto=="1").sum())
