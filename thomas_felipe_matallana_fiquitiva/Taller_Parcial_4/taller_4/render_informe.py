"""Ejecuta el cuaderno con el entorno activo y exporta un HTML autónomo."""
from pathlib import Path
from html import escape
import os
import re
import tempfile
import nbformat
import mistune
from IPython.core.interactiveshell import InteractiveShell
from IPython.utils.capture import capture_output

ROOT = Path(__file__).resolve().parent
CUADERNO = ROOT / "taller_4.ipynb"
ESTILO = """
*{box-sizing:border-box}body{margin:0;background:#f2f5f5;color:#183442;font:16px/1.62 'Segoe UI',Arial,sans-serif}
main{max-width:1100px;margin:auto;padding:0 48px 56px;background:white;border-top:7px solid #087f81}
header{padding:24px 0 12px;display:flex;gap:20px;justify-content:space-between;align-items:center;font-size:12px;letter-spacing:1.5px;text-transform:uppercase;color:#39616b}
h1{font-size:clamp(34px,5vw,52px);line-height:1.09;letter-spacing:-1.6px;margin:24px 0 16px;max-width:900px;color:#10364a}
h2{font-size:30px;letter-spacing:-.7px;line-height:1.2;margin:52px 0 12px;padding-top:19px;border-top:2px solid #098080}
h3{font-size:21px;margin:29px 0 8px;color:#126060}p,li{max-width:87ch}
p{margin:12px 0}a{color:#006e72}strong{color:#10364a}
blockquote{background:#f0f7f6;border-left:4px solid #087f81;padding:8px 20px;margin:22px 0}
section{margin:18px 0 22px;overflow:auto}section>img{display:block;margin:0 auto;max-width:100%;height:auto}
table{border-collapse:collapse;font-size:14px;width:100%;line-height:1.45;background:#fff}
th,td{padding:9px 11px;text-align:left!important;vertical-align:top;border:0;border-bottom:1px solid #d7e3e5;font-variant-numeric:tabular-nums}
th{background:#123f50;color:#fff;font-weight:600}tr:nth-child(even){background:#f2f7f7}
.summary{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin:10px 0}
.summary div{padding:16px;background:#eef6f5;border-radius:8px;color:#24535b;font-size:14px}
.summary b{display:block;font-size:32px;line-height:1.2;color:#086967;margin-bottom:7px}
nav{display:flex;flex-wrap:wrap;gap:6px;margin:20px 0 24px;padding:14px 0;border-block:1px solid #d7e3e5}
nav a{padding:5px 10px;background:#f0f7f6;color:#1d535b;border-radius:4px;font-weight:600;text-decoration:none;font-size:14px}
nav a:hover,nav a:focus{background:#134b5a;color:white}h2{scroll-margin-top:1rem}
@media print{nav{display:none}td,th{overflow-wrap:anywhere;padding:4px}}
code,pre{font-family:Consolas,monospace;font-size:13px}code{background:#eaf2f4;padding:2px 4px}
details{margin:12px 0 0}summary{cursor:pointer;color:#33606e;font-size:13px;font-weight:600}
pre{padding:16px;background:#f1f5f6;white-space:pre-wrap;overflow-wrap:anywhere}footer{margin-top:50px;padding:20px 0;border-top:1px solid #c3d6d8;color:#44616a;font-size:13px}
@media(max-width:680px){main{padding:0 16px 32px}.summary{grid-template-columns:repeat(2,1fr)}h2{font-size:26px}header{font-size:10px}th,td{padding:7px}}
@media print{main{padding:0}body{background:white;font-size:11pt}details{display:none}tr,img,.summary{break-inside:avoid}h2,h3{break-after:avoid}section{overflow:visible}table{font-size:9pt}}
"""

def render():
    nb=nbformat.read(CUADERNO,as_version=4)
    with tempfile.TemporaryDirectory(prefix="t4_informe_") as temporal:
        for variable in ("JUPYTER_RUNTIME_DIR","JUPYTER_CONFIG_DIR","IPYTHONDIR","MPLCONFIGDIR"):
            os.environ[variable]=temporal
        os.environ.update(PYTHONDONTWRITEBYTECODE="1",MPLBACKEND="Agg")
        # Ejecutar las celdas consecutivamente en el mismo intérprete. No se
        # requiere un servidor de Jupyter, un puerto ni un kernel global.
        import base64
        os.chdir(ROOT)
        from traitlets.config import Config
        cfg=Config()
        cfg.HistoryManager.enabled=False
        cfg.HistoryManager.hist_file=":memory:"
        shell=InteractiveShell.instance(config=cfg)
        for n,celda in enumerate((c for c in nb.cells if c.cell_type=="code"),1):
            print(f"Ejecutando bloque {n}",flush=True)
            with capture_output() as captura:
                resultado=shell.run_cell(celda.source,store_history=False)
            resultado.raise_error()
            celda.execution_count=n
            celda.outputs=[]
            if captura.stdout.strip():
                celda.outputs.append(nbformat.v4.new_output("stream",name="stdout",text=captura.stdout))
            for item in captura.outputs:
                data={k:base64.b64encode(v).decode("ascii") if isinstance(v,bytes) else v for k,v in item.data.items()}
                celda.outputs.append(nbformat.v4.new_output("display_data",data=data,metadata=item.metadata or {}))
    nbformat.write(nb,CUADERNO)
    md=mistune.create_markdown(escape=True)
    partes=['<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Higiene corporal · Taller 4</title><style>'+ESTILO+'</style></head><body><main>',
            '<header><b>Minería de Datos · 2016325</b><span>Universidad Nacional de Colombia &nbsp; / &nbsp; Taller 4</span></header>']
    for celda in nb.cells:
        if celda.cell_type=="markdown":
            texto_html=md(celda.source)
            texto_html=re.sub(r'<h2>(\d+)\.',r'<h2 id="parte-\1">\1.',texto_html)
            partes.append(texto_html)
            if celda.source.startswith('# '):
                nombres=['Corpus','Atributos','Búsqueda','Equivalencias','Temas','Evaluación','Reproducción']
                partes.append('<nav aria-label="Secciones del informe">'+''.join(
                    f'<a href="#parte-{i}">{i} · {t}</a>' for i,t in enumerate(nombres,1))+'</nav>')
        elif celda.cell_type=="code":
            partes.append('<details><summary>Ver código reproducible · bloque '+str(celda.execution_count)+'</summary><pre>'+escape(celda.source)+'</pre></details>')
            for salida in celda.outputs:
                data=salida.get("data",{})
                if "text/html" in data: html=data["text/html"]
                elif "image/png" in data:
                    titulos = ['Cobertura y longitud de los anuncios', 'Precisión, exhaustividad y F1 según el umbral',
                               'Silueta y coocurrencia para cada K', 'Composición de los grupos por tienda',
                               'Comparación de la precisión por consulta']
                    j=sum('src="data:image/png' in parte for parte in partes)
                    alt=titulos[j] if j < len(titulos) else "Resultados del análisis"
                    html='<img alt="'+alt+'" src="data:image/png;base64,'+data["image/png"]+'">'
                elif salida.output_type=="stream" and salida.get("name")=="stderr": continue
                else: html='<pre>'+escape(salida.get("text",data.get("text/plain","")))+'</pre>'
                partes.append('<section>'+html+'</section>')
    partes.append('<footer>Thomas Felipe Matallana Fiquitiva · Minería de Datos · 2026-2<br>Fuente de precios y textos: capturas archivadas del comparador de higiene corporal.</footer></main></body></html>')
    (ROOT/"taller_4.html").write_text("\n".join(partes),encoding="utf-8")
    print("Cuaderno ejecutado y HTML generado en",ROOT)

if __name__=="__main__":
    render()
