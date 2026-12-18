"""Contratos entre corpus, revisión y canasta con información sintética."""
from itertools import combinations
import sqlite3
from test_logica import fila, insertar, base
import db
from texto import cargar_corpus, evaluar_atributos_manual, metricas_busqueda
from integracion_texto import grupos_validados, guardar_revision, canasta_ampliada, tabla_resultados
from build_artifacts import _persistir, guardar_csv
import csv


def test_corpus_ultimo_precio_y_exclusion_historica(base):
    for run,precio in [('20260101T100000_test',100),('20260102T100000_test',150)]:
        normal=fila(run=run,price=precio)
        fuera=fila(run=run,price=precio,sku='2')
        fuera.update(incluido=int(precio==150),comparable=0,producto_comun=None)
        insertar(base,[normal,fuera])
    anuncios=cargar_corpus(base)
    assert len(anuncios)==1 and anuncios[0]['precio']==150
    assert 'marca' not in anuncios[0] and 'contenido_total' not in anuncios[0]


def test_minimos_separados_por_unidad():
    rows=[dict(id_anuncio=str(i),comercio='tienda',precio=p,nombre_original='Cosmético') for i,p in enumerate([120,90,150,10])]
    attrs=[dict(id_anuncio=str(i),unidad=u,contenido_total=x) for i,(u,x) in enumerate([('g',10),('g',10),('mL',5),(None,None)])]
    resultado=tabla_resultados([dict(id_anuncio=r['id_anuncio'],puntaje=.5) for r in rows],dict(rows=rows,attrs=attrs))
    assert list(resultado.menor_precio_por_unidad)==[False,True,True,False]


def test_revision_persiste_y_carrito_exige_tres_validaciones(base,monkeypatch):
    monkeypatch.setattr(db,'DB',base)
    for store in ('cafam','colsubsidio','larebaja'):
        r=fila(store=store,product=None)
        r.update(comparable=0)
        insertar(base,[r])
    rows=cargar_corpus(base)
    attrs=[dict(id_anuncio=r['id_anuncio'],marca='Ejemplo',contenido_total=100,unidad='g',unidades_empaque=1,variante='avena') for r in rows]
    modelos=dict(rows=rows,attrs=attrs)
    aristas=list(combinations(sorted(r['id_anuncio'] for r in rows),2))
    def regenerar():
        pares=[dict(id_anuncio_a=a,id_anuncio_b=b,metodo='prueba',puntaje=.8,estado='propuesta') for a,b in aristas]
        _persistir(base,rows,['jabón']*3,attrs,pares,dict(asignaciones=[]),[])
    regenerar()
    for a,b in aristas[:2]: guardar_revision(a,b,'validada')
    assert not grupos_validados(modelos)
    guardar_revision(*aristas[2],'validada')
    regenerar()
    grupos=grupos_validados(modelos)
    assert len(grupos)==1
    pedido=canasta_ampliada(rows[0]['ejecucion'],{next(iter(grupos)):2},modelos,grupos)
    assert pedido['total_dividido']==200
    assert all(r['total']==200 for r in pedido['tiendas'])
    guardar_revision(*aristas[0],'propuesta')
    regenerar()
    assert not grupos_validados(modelos)


def test_csv_preserva_etiquetas_solo_del_mismo_resultado(tmp_path):
    ruta=tmp_path/'revisiones.csv'
    campos=['consulta','estrategia','posicion','id_anuncio','relevante']
    fila=dict(consulta='gel',estrategia='bm25',posicion=1,id_anuncio='x',relevante=1)
    guardar_csv(ruta,[fila],campos)
    guardar_csv(ruta,[{**fila,'relevante':''}],campos,campos[:-1],('relevante',))
    assert metricas_busqueda(ruta)['resumen'][0]['precision_at_5']==.2
    guardar_csv(ruta,[{**fila,'relevante':'','id_anuncio':'nuevo'}],campos,campos[:-1],('relevante',))
    assert metricas_busqueda(ruta)['estado']=='pendiente_revision'


def test_ausencia_revisada_difiere_de_celda_pendiente():
    filas=[{'marca_real':'__AUSENTE__','marca_predicho':''},{'marca_real':'','marca_predicho':'ejemplo'}]
    resultado=evaluar_atributos_manual(filas,['marca'])['por_atributo'][0]
    assert (resultado['revisados'],resultado['pendientes'],resultado['aciertos'])==(1,1,1)
