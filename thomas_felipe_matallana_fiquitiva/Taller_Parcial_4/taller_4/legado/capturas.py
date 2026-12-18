"""Lectura de capturas nuevas en raw/ y del histórico sin descomprimirlo en disco."""
from pathlib import Path, PurePosixPath
from zipfile import ZipFile


def leer(ruta, raw_root):
    """Busca la misma ruta relativa que guarda SQLite, por ejemplo raw/tienda/id/página."""
    ruta = Path(ruta).resolve()
    raiz = Path(raw_root).resolve()
    relativa = ruta.relative_to(raiz)
    if ruta.is_file():
        return ruta.read_bytes()
    paquete = raiz.parent / "legado" / "capturas.zip"
    if paquete.is_file():
        with ZipFile(paquete) as z:
            try:
                return z.read("raw/" + relativa.as_posix())
            except KeyError:
                pass
    raise FileNotFoundError(f"Falta la captura {relativa.as_posix()}")


def ejecuciones(raw_root, comercios):
    """Solo ofrece fechas con manifiesto para todos los comercios."""
    raiz = Path(raw_root)
    por_tienda = {c: {p.parent.name for p in (raiz / c).glob("*/manifest.json")}
                  for c in comercios}
    paquete = raiz.parent / "legado" / "capturas.zip"
    if paquete.is_file():
        with ZipFile(paquete) as z:
            for nombre in z.namelist():
                partes = PurePosixPath(nombre).parts
                if len(partes) == 4 and partes[0] == "raw" and partes[3] == "manifest.json":
                    if partes[1] in por_tienda:
                        por_tienda[partes[1]].add(partes[2])
    return sorted(set.intersection(*por_tienda.values()), reverse=True) if por_tienda else []
