"""Estilo gráfico común a todas las figuras del taller."""
from __future__ import annotations

from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

BASE = Path(__file__).resolve().parents[1]
FIG = BASE / "resultados" / "figuras"
TABLAS = BASE / "resultados" / "tablas"

# Paleta categórica en orden fijo (validada para daltonismo en pares adyacentes)
AZUL, NARANJA, AGUA, AMARILLO, MAGENTA, VERDE, VIOLETA, ROJO = (
    "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647")
CATEGORICA = [AZUL, NARANJA, AGUA, AMARILLO, MAGENTA, VERDE, VIOLETA, ROJO]
TEXTO, TEXTO2, GRILLA = "#191919", "#666666", "#e6e6e6"


def aplicar_estilo() -> None:
    plt.rcParams.update({
        "figure.dpi": 110, "savefig.dpi": 140, "savefig.bbox": "tight",
        "font.size": 10, "axes.titlesize": 12, "axes.titleweight": "bold",
        "axes.titlelocation": "left", "axes.labelcolor": TEXTO2, "axes.edgecolor": GRILLA,
        "axes.spines.top": False, "axes.spines.right": False,
        "axes.grid": True, "grid.color": GRILLA, "grid.linewidth": 0.6,
        "axes.axisbelow": True, "xtick.color": TEXTO2, "ytick.color": TEXTO2,
        "text.color": TEXTO, "axes.prop_cycle": plt.cycler(color=CATEGORICA),
        "legend.frameon": False,
    })


def guardar(fig, nombre: str) -> None:
    FIG.mkdir(parents=True, exist_ok=True)
    fig.savefig(FIG / f"{nombre}.png", facecolor="white")
    plt.close(fig)


def miles(x, _pos=None) -> str:
    return f"{x:,.0f}".replace(",", ".")
