import json
import gzip
import hashlib
from zipfile import ZipFile
import pytest
import db
import scraper
from test_logica import fila


def test_disponibilidad_explicita(tmp_path):
    folder=tmp_path/'colsubsidio'/'r';folder.mkdir(parents=True)
    payload=[{'items':[{'itemId':str(i),'sellers':[{'sellerId':'1','commertialOffer':offer}]} for i,offer in enumerate([{'IsAvailable':True},{'IsAvailable':False},{}])]}]
    (folder/'pagina.json.gz').write_bytes(gzip.compress(json.dumps(payload).encode()))
    manifest={'ejecucion':'r','comercio':'colsubsidio','categorias':[{'paginas':['pagina.json.gz']}]}
    result=scraper.evidencia_disponibilidad([{'sku':str(i)} for i in range(3)],manifest,tmp_path)
    assert [r['disponibilidad'] for r in result]==['disponible','agotado','desconocida']


def test_fallo_aislado_y_modo_offline(tmp_path,monkeypatch):
    path=tmp_path/'prueba.sqlite'
    monkeypatch.setattr(scraper,'ROOT',tmp_path)
    monkeypatch.setattr(scraper,'archivadas',lambda raw:['r'])
    monkeypatch.setattr(scraper,'evidencia_disponibilidad',lambda rows,manifest,raw:rows)
    calls=[]
    def tienda(store):
        def call(run,raw,offline):
            calls.append((store,offline))
            if store=='cafam':raise OSError('Fallo de red simulado exclusivamente en prueba')
            row=fila(run=run,store=store)
            return [row],dict(ejecucion=run,comercio=store,inicio=row['fecha_hora'],estado='completa',categorias=[])
        return call
    monkeypatch.setattr(scraper,'FUNCIONES',{s:tienda(s) for s in ('colsubsidio','cafam','larebaja')})
    result=scraper.ejecutar(True,'r',path,raw_root=tmp_path)
    assert len(calls)==3 and all(offline for _,offline in calls)
    assert result['resultados'][1]['estado']=='fallida'
    assert db.calidad(path)['totales'][0]['registros']==2
    assert db.ejecuciones(path)[0]['comercios']==3
    assert not (tmp_path/'.actualizando.lock').exists()


def test_captura_empaquetada_y_fechas_incompletas(tmp_path):
    from legado import capturas
    from build_artifacts import categorias_archivadas

    raw = tmp_path / 'raw'
    (tmp_path / 'legado').mkdir()
    ruta = 'raw/cafam/r/pagina.json.gz'
    cuerpo = json.dumps([{'categories': ['/Higiene/Jabones/'], 'items': [{'itemId': '17'}]}]).encode()
    with ZipFile(tmp_path / 'legado/capturas.zip', 'w') as z:
        for comercio in ('cafam', 'colsubsidio', 'larebaja'):
            z.writestr(f'raw/{comercio}/r/manifest.json', '{}')
        z.writestr('raw/cafam/incompleta/manifest.json', '{}')
        z.writestr(ruta, gzip.compress(cuerpo))
        z.writestr(ruta[:-3] + '.meta.json', json.dumps({'sha256': hashlib.sha256(cuerpo).hexdigest()}))
    assert scraper.archivadas(raw) == ['r']
    filas = [{'archivo_raw': ruta, 'sku': '17', 'id_anuncio': 'cafam:17', 'comercio': 'cafam'}]
    assert categorias_archivadas(filas, tmp_path)[0]['categoria_original'] == '/Higiene/Jabones/'
    assert not raw.exists()
    with pytest.raises(FileNotFoundError):
        capturas.leer(raw / 'ausente', raw)
    with pytest.raises(ValueError):
        capturas.leer(raw / '..' / 'fuera', raw)


def test_captura_local_conserva_prioridad(tmp_path):
    from legado import capturas
    ruta = 'raw/cafam/r/manifest.json'
    (tmp_path / 'legado').mkdir()
    with ZipFile(tmp_path / 'legado/capturas.zip', 'w') as z:
        z.writestr(ruta, 'anterior')
    local = tmp_path / ruta
    local.parent.mkdir(parents=True)
    local.write_bytes(b'nueva')
    assert capturas.leer(local, tmp_path / 'raw') == b'nueva'
