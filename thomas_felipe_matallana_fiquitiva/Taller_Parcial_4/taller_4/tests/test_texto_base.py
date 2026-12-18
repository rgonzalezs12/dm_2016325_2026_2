"""Datos de juguete: ninguna prueba consulta sitios ni la base entregada."""
import json
import sqlite3

import pytest
from scipy import sparse

from texto import (IndiceBusqueda, construir_gazetteer, extraer_atributos,
                   normalizar_texto, tokenizar, texto_documento, distancia_levenshtein)


def test_normalizacion_html_tildes_numeros_y_modificadores():
    assert normalizar_texto('<p>JABÓN &amp; Loción <b>SIN</b> alcohol</p><script>malo()</script>') == 'jabon locion sin alcohol'
    assert normalizar_texto('1.000 ml; 1,5 L; 200g; x3') == '1000 ml 1.5 l 200 g x3'
    assert {'sin','con','para','no'} <= set(tokenizar('sin con para no de la'))


@pytest.mark.parametrize('texto,total,unidad,n', [
    ('Pack x 3 de 200 g',600,'g',3), ('3 x 110 g',330,'g',3),
    ('Jabón 3 barras de 90 g',270,'g',3), ('Jabón tripack x 270 g',270,'g',3),
    ('Gel 1,5 L',1500,'mL',1), ('Gel 1.000 ml',1000,'mL',1),
    ('Paquete 6 unidades',6,'unidad',6), ('Crema 500 mg',.5,'g',1),
])
def test_contenido_paquetes_y_unidades(texto,total,unidad,n):
    attr=extraer_atributos(texto, [])
    assert attr['contenido_total']==total
    assert attr['unidad']==unidad
    assert attr['unidades_empaque']==n


def test_correccion_no_cambia_marca_numero_ni_palabra_valida():
    index=IndiceBusqueda(['champu anticaspa loreal 200 ml','champu anticaspa suave 400 ml'])
    assert index.corregir('champu antikaspa LOREAL 200', ['loreal'])=='champu anticaspa LOREAL 200'
    assert index.corregir('champu 1,5 200g', ['loreal'])=='champu 1,5 200g'


@pytest.mark.parametrize('strategy',['tfidf','bm25'])
def test_ranking_y_filtro_indices(strategy):
    index=IndiceBusqueda(['jabon avena suave','desodorante sport hombre','gel ducha coco'])
    assert index.buscar('desodorante sport',strategy)[0]['indice']==1
    assert index.buscar('jabon',strategy,indices=[1,2])==[]
    assert index.buscar('',strategy)==[]
    assert index.buscar('computadora gamer',strategy)==[]
    assert sparse.isspmatrix_csr(index.matriz)
    assert sparse.isspmatrix_csr(index.matriz_bm25)


def test_identificadores_y_atributos_manuales_no_entran_al_texto():
    row={'nombre_original':'Jabón Suave 90 g','marca':'MARCA MANUAL','contenido_total':999,
         'producto_comun':'secreto','ean':'7701234567890','sku':'skuProhibido',
         'texto_original':json.dumps({'ficha':{'ML_EAN':['7701234567890'],'Registro Invima':['NSOC12345CO'],
                                           'Marca Comercial':['Suave'],'Contenido':['90 g'],'ML_CodigoRefe':['COD999']}})}
    doc=texto_documento(row)
    for forbidden in ['7701234567890','NSOC12345CO','COD999','MANUAL','999','secreto','skuProhibido']:
        assert forbidden not in doc
    assert '90 g' in doc and 'Suave' in doc


def test_gazetteer_desde_fuente_y_alias_levenshtein():
    rows=[{'nombre_original':'Champu LOREAL 200 ml','texto_original':json.dumps({'ficha':{'Marca Comercial':[b]}})}
          for b in ["L'Oréal",'LOREAL','LOREAL']]
    brands=construir_gazetteer(rows)
    assert len(brands)==1
    assert extraer_atributos("Champu L'Oréal 200 ml",brands)['marca']==brands[0]
    assert distancia_levenshtein('gillete','gillette')==1


def test_presentacion_distinta_sigue_distinta():
    a=extraer_atributos('Gel Suave Coco 400 ml',['suave'])
    b=extraer_atributos('Gel Suave Coco 700 ml',['suave'])
    assert a['marca']==b['marca']
    assert a['variante']==b['variante']
    assert a['contenido_total']!=b['contenido_total']


def test_inversion_adyacente_marca_y_numeros():
    indice = IndiceBusqueda(['desodorante rexona 48 g', 'gel natural para pies'])
    assert indice.corregir('rexnoa 48 g', ['rexona']) == 'rexona 48 g'
    assert indice.corregir('Rexona 48 g', ['rexona']) == 'Rexona 48 g'


def test_paquete_con_peso_separado_y_presentacion_repetida():
    producto = extraer_atributos('Jabón en barra 3 Unds\nEmpaque\nContenido: 110 Gramos')
    assert (producto['contenido_total'], producto['unidad'], producto['unidades_empaque']) == (330, 'g', 3)
    oferta = extraer_atributos('Jabón 3x110 g\nTripack x 330 g')
    assert oferta['contenido_total'] == 330
    assert extraer_atributos('Jabón 3U 110G')['contenido_total'] == 330
