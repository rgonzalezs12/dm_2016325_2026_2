# Decisiones tomadas a mano, par por par (índice = fila del CSV de entrada).
# Por defecto cada par vale 1; aquí se listan los 0, los vacíos (None) y los 1 con nota.
import pandas as pd
from pathlib import Path

BASE = Path(__file__).resolve().parent
UD = "unidades distintas"
GML = "unidad de medida distinta (g vs mL)"
KIT = "kit vs unidad"
VAR = "variante distinta"
INS = "información insuficiente"

DEC = {
    # ---- 0 ----
    2: (0, UD + " (16 vs 19)"),
    13: (0, KIT + " (repuestos x2 vs máquina + repuestos)"),
    14: (0, GML + " (150 g vs 155 mL)"),
    18: (0, VAR + " (Venus Tropical vs Venus Extra Suave; Jumbo mezcla ambos nombres)"),
    19: (0, VAR + " (Venus Tropical vs Venus Extra Suave)"),
    27: (0, UD + " (12 vs 14)"),
    52: (0, UD + " (3 vs 1); además variante distinta (Rainbow vs aloe vera)"),
    56: (0, UD + " (16 vs 19)"),
    78: (0, KIT + " (máquina + 2 repuestos vs 2 und)"),
    137: (0, GML + " (155 mL vs 150 g)"),
    148: (0, UD + " (4 vs 1)"),
    150: (0, UD + " (4 vs 3)"),
    151: (0, UD + " (10 vs 7)"),
    155: (0, GML + " (155 mL vs 150 g)"),
    161: (0, GML + " (71 g vs 72 mL)"),
    172: (0, UD + " (4 vs 3)"),
    173: (0, UD + " (pague 4 lleve 6 vs 4)"),
    181: (0, KIT + " (máquina 1 und vs máquina + repuestos)"),
    185: (0, UD + " (8 vs 6)"),
    206: (0, UD + " (pague 6 lleve 8 vs 6)"),
    214: (0, UD + " (4 vs 3)"),
    216: (0, UD + " (16 vs 19)"),
    222: (0, KIT + " (repuestos x2 vs máquina + repuestos)"),
    228: (0, UD + " (12 vs 14)"),
    244: (0, UD + " (16 vs 19)"),
    248: (0, UD + " (6 vs 5)"),
    # ---- vacíos ----
    9: (None, INS + " (Locatel 'Women Sensitive' no indica línea Quattro)"),
    10: (None, INS + " (Locatel 'Women Sensitive' no indica línea Quattro)"),
    48: (None, INS + " (Schick First vs 'para pieles sensibles' sin línea)"),
    50: (None, INS + " (Jumbo: 'Maquina Schick Desechable x2und' sin línea)"),
    51: (None, INS + " (Locatel no indica aroma; Carulla Raspberry Rain)"),
    65: (None, INS + " (piel sensible +2 repuestos vs titanium + repuesto)"),
    69: (None, INS + " (Locatel máquina + repuesto; Carulla no dice si trae repuesto)"),
    70: (None, INS + " ('+ repuesto x2und' vs '+ 2 repuestos')"),
    77: (None, INS + " (Jumbo no indica unidades ni repuestos)"),
    89: (None, INS + " (Carulla no indica marca)"),
    98: (None, INS + " (Locatel: nombre kit todo en 1 pero descripción de recortadora nariz/oídos)"),
    136: (None, INS + " (repuesto x3 + accesorio vs 'kit cuerpo (1 und)')"),
    149: (None, INS + " (Jumbo máquina + repuesto; Carulla no dice si trae repuesto)"),
    152: (None, INS + " (Carulla no indica marca)"),
    167: (None, INS + " (Carulla 'Rasuradora Recargabl FUSION Na' no dice si son repuestos)"),
    168: (None, INS + " (Jumbo no indica unidades)"),
    186: (None, INS + " (Carulla: 'Maquina SCHICK' sin línea)"),
    188: (None, INS + " (Jumbo no indica unidades ni repuestos)"),
    194: (None, INS + " (Jumbo: 'Maquina Schick Desechable x2und' sin línea)"),
    245: (None, INS + " (Jumbo: 'Maquina Schick Piel Normal' sin línea ni unidades)"),
    # ---- 1 con nota ----
    68: (1, "mismo kit: máquina + 1 repuesto (Locatel lo escribe 'X 2Und')"),
    87: (1, "mismo kit: la descripción de Carulla dice 'hombre + 2 repuestos'"),
    112: (1, "mismo kit: máquina + repuestos escrito de otra forma"),
    113: (1, "mismo kit: máquina + repuestos; sin contradicción"),
    126: (1, "mismo kit facial: crema + post-depilatoria (100 mL = 2 x 50 mL)"),
    127: (1, "mismo kit facial: crema + post-depilatoria (Carulla anota 50 mL por tubo)"),
    175: (1, "mismo kit: la descripción de Carulla dice 'hombre + 2 repuestos'"),
    178: (1, "mismo kit: máquina Ultrex + repuestos"),
    195: (1, "mismo paquete promocional pague 3 lleve 4"),
    196: (1, "la descripción de Carulla dice 4 unidades (el '1 und' es el paquete)"),
    198: (1, "mismo kit: máquina + repuestos"),
    238: (1, "mismo kit: Venus Suave x4 + Venus Íntima x1"),
    246: (1, "mismo kit facial: crema + post-depilatoria de 50 mL"),
}

d = pd.read_csv(BASE / "pares_referencia_para_revisar.csv", encoding="utf-8")
vals, mots = [], []
for i in d.index:
    v, m = DEC.get(i, (1, ""))
    vals.append(v)
    mots.append(m)
out = d[["anuncio_a", "anuncio_b", "origen", "comercio_a", "nombre_a", "comercio_b", "nombre_b"]].copy()
out["misma_presentacion"] = pd.array(vals, dtype="Int64")
out["motivo"] = mots
out.to_csv(BASE / "revision_referencia.csv", index=False, encoding="utf-8")
print(len(out), out.misma_presentacion.value_counts(dropna=False).to_dict())
