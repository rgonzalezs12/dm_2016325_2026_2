# Decisiones de relevancia marcadas a mano (revision ciega), segun criterio_relevancia.md.
# Cada tupla: (consulta, anuncio_id, relevante, motivo)
from pathlib import Path
import pandas as pd

AQUI = Path(__file__).resolve().parent

DECISIONES = [
    # cera depilatoria (consulta general: cualquier cera depilatoria)
    ("cera depilatoria", 6256, 1, "cera depilatoria (kit con lienzos)"),
    ("cera depilatoria", 7306, 0, "otro tipo de producto (olla calentadora)"),
    ("cera depilatoria", 6538, 1, "cera depilatoria"),
    ("cera depilatoria", 6441, 0, "otro tipo de producto (calentador)"),
    ("cera depilatoria", 6565, 1, "cera depilatoria en perlas"),
    ("cera depilatoria", 6502, 0, "otro tipo de producto (calentador)"),
    ("cera depilatoria", 9390, 0, "otro tipo de producto (olla calentadora)"),
    ("cera depilatoria", 6289, 0, "otro tipo de producto (olla calentadora)"),
    ("cera depilatoria", 6299, 0, "kit cuyo articulo principal es la olla, no la cera"),
    ("cera depilatoria", 6293, 0, "otro tipo de producto (olla calentadora)"),
    ("cera depilatoria", 6285, 0, "otro tipo de producto (bandas/lienzos, no cera)"),
    # crema depilatoria 200 ml
    ("crema depilatoria 200 ml", 161, 1, "crema depilatoria 200 ml"),
    ("crema depilatoria 200 ml", 6595, 0, "otra presentacion (30 g)"),
    ("crema depilatoria 200 ml", 5491, 1, "crema depilatoria 200 ml"),
    ("crema depilatoria 200 ml", 162, 1, "crema depilatoria 200 ml"),
    ("crema depilatoria 200 ml", 5501, 1, "crema depilatoria 200 ml"),
    ("crema depilatoria 200 ml", 6570, 1, "crema depilatoria 200 ml"),
    ("crema depilatoria 200 ml", 5514, 1, "crema depilatoria 200 ml (hombre; la consulta no fija genero)"),
    ("crema depilatoria 200 ml", 6207, 1, "crema depilatoria 200 ml"),
    ("crema depilatoria 200 ml", 6238, 1, "crema depilatoria 200 ml (hombre; la consulta no fija genero)"),
    # cuchiyas gilete prestobarva = cuchillas Gillette Prestobarba (maquina desechable o repuesto)
    ("cuchiyas gilete prestobarva", 5996, 1, "Prestobarba"),
    ("cuchiyas gilete prestobarva", 5629, 0, "otra linea (Mach3, no Prestobarba)"),
    ("cuchiyas gilete prestobarva", 5447, 1, "Prestobarba UltraGrip3"),
    ("cuchiyas gilete prestobarva", 5540, 1, "Prestobarba3"),
    ("cuchiyas gilete prestobarva", 9660, 0, "otro tipo de producto (cartucho de depiladora IPL)"),
    ("cuchiyas gilete prestobarva", 5661, 1, "Prestobarba3"),
    ("cuchiyas gilete prestobarva", 6547, 0, "otro tipo de producto (repuesto de cera)"),
    ("cuchiyas gilete prestobarva", 5997, 1, "Prestobarba Ultragrip + Prestobarba3"),
    ("cuchiyas gilete prestobarva", 6134, 1, "Prestobarba3 (mujer; la consulta no fija genero)"),
    ("cuchiyas gilete prestobarva", 113, 1, "Prestobarba3 Carbon"),
    ("cuchiyas gilete prestobarva", 5653, 1, "Prestobarba3"),
    ("cuchiyas gilete prestobarva", 5559, 1, "Prestobarba3"),
    # gel de afeitar nivea men
    ("gel de afeitar nivea men", 5683, 1, "gel de afeitar Nivea Men"),
    ("gel de afeitar nivea men", 5432, 1, "gel de afeitar Nivea Men"),
    ("gel de afeitar nivea men", 6181, 1, "gel de afeitar Nivea Men"),
    ("gel de afeitar nivea men", 5666, 0, "otro tipo de producto (espuma, no gel)"),
    ("gel de afeitar nivea men", 100, 1, "gel de afeitar Nivea Men"),
    ("gel de afeitar nivea men", 5413, 1, "gel de afeitar Nivea Men"),
    ("gel de afeitar nivea men", 5560, 1, "gel de afeitar Nivea Men"),
    ("gel de afeitar nivea men", 6190, 1, "dudoso: 'Gel NIVEA 200 ml' sin descripcion; se asume gel de afeitar por la categoria"),
    # gillette venus breeze repuestos x 2
    ("gillette venus breeze repuestos x 2", 5420, 0, "otra presentacion (x4)"),
    ("gillette venus breeze repuestos x 2", 5550, 1, "repuestos Venus Breeze x2"),
    ("gillette venus breeze repuestos x 2", 6146, 0, "otra linea (Venus Malibu) y maquina, no repuesto"),
    ("gillette venus breeze repuestos x 2", 5508, 0, "maquina, no repuesto (x1)"),
    ("gillette venus breeze repuestos x 2", 5519, 0, "no indica la linea Breeze (repuesto Venus generico)"),
    ("gillette venus breeze repuestos x 2", 165, 0, "otra linea (Venus Original)"),
    ("gillette venus breeze repuestos x 2", 5507, 1, "repuestos Venus Breeze x2"),
    ("gillette venus breeze repuestos x 2", 145, 0, "otra linea (Mach3)"),
    ("gillette venus breeze repuestos x 2", 156, 1, "repuestos Venus Breeze x2"),
    # maquina para cortar el pelo de mascotas
    ("maquina para cortar el pelo de mascotas", 6886, 0, "otro tipo de producto (cepillo)"),
    ("maquina para cortar el pelo de mascotas", 186, 1, "cortadora de pelo para mascotas"),
    ("maquina para cortar el pelo de mascotas", 6884, 0, "otro tipo de producto (cardina)"),
    ("maquina para cortar el pelo de mascotas", 5865, 0, "producto para humanos, no mascotas"),
    ("maquina para cortar el pelo de mascotas", 7208, 1, "maquina de peluqueria para mascotas"),
    ("maquina para cortar el pelo de mascotas", 7087, 0, "producto para humanos, no mascotas"),
    ("maquina para cortar el pelo de mascotas", 6751, 0, "producto para humanos, no mascotas"),
    ("maquina para cortar el pelo de mascotas", 7092, 0, "producto para humanos, no mascotas"),
    ("maquina para cortar el pelo de mascotas", 5754, 0, "producto para humanos, no mascotas"),
    ("maquina para cortar el pelo de mascotas", 222, 1, "cortapelo para mascotas"),
    # protector solar spf 50 (fuera de categoria)
    ("protector solar spf 50", 5955, 0, "otro tipo de producto (balsamo labial, sin FPS 50)"),
    ("protector solar spf 50", 9163, 0, "otro tipo de producto (afeitadora)"),
    ("protector solar spf 50", 5962, 0, "otro tipo de producto (balsamo labial, sin FPS 50)"),
    ("protector solar spf 50", 6028, 1, "bloqueador Nivea FPS 50"),
    ("protector solar spf 50", 7333, 0, "otro tipo de producto (maquina peluquera)"),
    ("protector solar spf 50", 5967, 0, "otro tipo de producto (balsamo labial, sin FPS 50)"),
    ("protector solar spf 50", 5951, 0, "otro tipo de producto (balsamo labial, sin FPS 50)"),
    ("protector solar spf 50", 5947, 0, "otro tipo de producto (maquina de motilar)"),
    ("protector solar spf 50", 6103, 0, "otro tipo de producto (maquina de afeitar Schick Protector)"),
    ("protector solar spf 50", 7369, 0, "otro tipo de producto (maquina de peluqueria)"),
    ("protector solar spf 50", 7490, 0, "otro tipo de producto (afeitadora)"),
    ("protector solar spf 50", 6644, 0, "otro tipo de producto (afeitadora)"),
    ("protector solar spf 50", 6750, 0, "otro tipo de producto (maquina de peluqueria)"),
    # rasuradora electrica = maquina/afeitadora electrica (incl. recortadoras o patilleras para afeitar)
    ("rasuradora electrica", 6899, 1, "afeitadora electrica"),
    ("rasuradora electrica", 5572, 1, "afeitadora/rasuradora electrica"),
    ("rasuradora electrica", 6910, 1, "afeitadora electrica (descripcion la llama cortadora de pelo)"),
    ("rasuradora electrica", 7365, 1, "afeitadora electrica"),
    ("rasuradora electrica", 6898, 1, "afeitadora electrica"),
    ("rasuradora electrica", 6813, 0, "otro tipo de producto (depiladora)"),
    ("rasuradora electrica", 6521, 1, "rasuradora electrica para barba"),
    ("rasuradora electrica", 9400, 0, "otro tipo de producto (depiladora para mujer)"),
    ("rasuradora electrica", 9080, 1, "afeitadora electrica patillera"),
    ("rasuradora electrica", 7647, 1, "afeitadora electrica"),
    ("rasuradora electrica", 6620, 1, "maquina de afeitar electrica"),
]

entrada = pd.read_csv(AQUI / "relevancia_para_revisar.csv", encoding="utf-8")
dec = pd.DataFrame(DECISIONES, columns=["consulta", "anuncio_id", "relevante", "motivo"])
assert not dec.duplicated(["consulta", "anuncio_id"]).any()
salida = entrada[["consulta", "anuncio_id", "nombre"]].merge(
    dec, on=["consulta", "anuncio_id"], how="left", validate="one_to_one", indicator=True)
assert (salida["_merge"] == "both").all(), salida[salida["_merge"] != "both"]
assert len(dec) == len(entrada)
salida = salida.drop(columns="_merge")
salida["relevante"] = salida["relevante"].astype(int)
salida.to_csv(AQUI / "relevancia_revisada.csv", index=False, encoding="utf-8")
print(len(salida))
print(salida.groupby("consulta")["relevante"].agg(["sum", "count"]))
