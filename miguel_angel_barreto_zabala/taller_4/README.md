# Taller 4 (Taller Final) — Comparador de Precios Ampliado con NLP y Minería de Texto

**Asignatura:** Minería de Datos (2016325) — Universidad Nacional de Colombia  
**Autor:** Miguel Ángel Barreto Zabala (`Miguel-Barre`)  
**Categoría:** Lágrimas artificiales y medicamentos de aplicación ocular u ótica  
**Comercios:** Farmatodo, Colsubsidio y Farmacias Pasteur  

## Aplicación desplegada en línea

- **Taller 4 (aplicación ampliada con NLP):** <https://2sp8pn-miguel0ngel-barreto0zabala.shinyapps.io/taller_4/>
- **Informe reproducible:** [taller_4.html](taller_4.html) (fuente: [taller_4.qmd](taller_4.qmd))

---

## Estructura de la entrega

| Archivo / Carpeta | Descripción |
|---|---|
| `app.R` | Aplicación Shiny ampliada organizada en **6 secciones principales** (`Dashboard`, `Buscador inteligente`, `Comparación automática`, `Análisis de temas`, `Precios y canasta`, `Administración y NLP`): conserva **100 % del Taller 2** y añade buscador con evaluación por consulta y errores, exactitud individual de 5 atributos (`n = 73`), auditoría y validación/rechazo interactivo de emparejamientos en SQLite, tabla cruzada + mapa de calor de temas, Canasta ampliada (27 productos) y panel de rendimiento computacional NLP. |
| `texto.R` | Módulo reutilizable de NLP (limpieza HTML/boilerplate, normalización, extracción de atributos, Levenshtein, corrección ortográfica, matrices dispersas TF-IDF / BM25 / char n-grams, emparejamiento automático y clustering temático LSA + k-means esférico). Usado sin duplicación por la app, el informe y las pruebas. |
| `reconstruir_nlp.R` | Script de **reconstrucción en un solo comando** de todos los objetos NLP y tablas SQLite nuevas a partir de `comparador_precios.sqlite`. |
| `db.R`, `scraper.R`, `validacion.R`, `migracion.R` | Capa de acceso SQL parametrizada (ampliada con consultas NLP sin alterar las vistas ni funciones del Taller 2), recolector y validador. |
| `comparador_precios.sqlite` | Base SQLite con las tablas intactas del Taller 2 más las tablas nuevas `atributos_texto`, `emparejamientos_auto`, `grupos_emparejados_auto`, `temas_anuncios` y `temas_resumen`. |
| `objetos_nlp.rds` | Índices vectoriales dispersos precalculados (`Matrix::dgCMatrix`, ~118 KB) cargados una sola vez al iniciar Shiny. |
| `evaluacion_consultas.csv` | Juicios manuales de relevancia (`0`/`1`) del top 5 para las 10 consultas × 3 estrategias. |
| `pares_revisados_manual.csv` | Revisión manual exhaustiva de los **85 pares nuevos** propuestos fuera de la referencia Taller 2. |
| `referencia_atributos_manual.csv` | Referencia manual de **73 anuncios** (38 comparables + 35 no comparables) para evaluar extracción de atributos. |
| `tests/test_taller2.R`, `tests/test_taller4.R` | Suite automatizada `testthat` (**82 aserciones**, 0 fallas). |
| `taller_4.qmd`, `taller_4.html`, `output/` | Informe reproducible en Quarto, tablas y figuras en alta resolución. |
| `renv.lock` | Versiones exactas de R (`4.6.0`) y paquetes para reproducibilidad. |

---

## Cómo reconstruir, ejecutar y probar

Desde la carpeta `taller_4/`:

```bash
# 1. Reconstruir todos los objetos NLP y tablas SQLite en un solo comando (~4 s)
Rscript --vanilla reconstruir_nlp.R

# 2. Ejecutar todas las pruebas automatizadas (Taller 2 + Taller 4)
Rscript --vanilla -e "testthat::test_dir('tests')"

# 3. Renderizar el informe reproducible
quarto render taller_4.qmd

# 4. Abrir la aplicación Shiny localmente
Rscript --vanilla -e "shiny::runApp('.')"
```

*(Nota de seguridad: las credenciales locales como `.Renviron` y `rsconnect/` están excluidas mediante `.gitignore` y nunca se suben al repositorio.)*

---

## Hallazgos

1. **El ruido legal domina las descripciones y la normalización curada es indispensable.**  
   En los **217 anuncios incluidos** (`Colsubsidio: 86`, `Farmacias Pasteur: 80`, `Farmatodo: 51`), el **41,5 %** no trae descripción y el **47,0 % (102 anuncios)** repite literalmente la misma proclama legal obligatoria del INVIMA; solo **10 anuncios (4,6 %)** aportan texto descriptivo adicional genuino. Limpiar HTML y la proclama legal redujo el total de tokens de **4.830 a 2.677 (-44,6 %)** y el vocabulario único de **583 a 353 (-39,5 %)** conservando términos críticos del dominio (`sin`, `x`, `pague`, `lleve`, concentraciones y volúmenes).

2. **La extracción basada en reglas y Levenshtein recuperó el contenido del 99,5 % del catálogo con exactitud ≥ 98,6 %.**  
   Separar marcas comerciales de laboratorios en un *gazetteer* jerárquico y aplicar reglas de multipacks/viales elevó la cobertura de contenido normalizado de **176/217 (Taller 2)** a **216/217 (Taller 4)**. En la auditoría manual de **73 anuncios**, la exactitud fue de **100,0 % en marca**, **100,0 % en número de unidades**, **98,6 % en contenido/unidad** y **98,6 % en variante** (con solo 2 errores reales documentados por omisión del símbolo `%` y del volumen en un duopack).

3. **El emparejamiento puramente textual duplicó con creces el catálogo comparable y demostró los límites del registro INVIMA.**  
   Sin usar jamás SKU, INVIMA, EAN ni `producto_id`, el método textual con `umbral = 0,30` obtuvo **Precisión = 1,000, Recall = 0,975 y F1 = 0,987** sobre los 40 pares de referencia del Taller 2, y descubrió **85 pares nuevos** validados manualmente con **100,0 % de precisión**. Esto amplió los productos comparables presentes en los **3 comercios** de **12 a 27 (+15 productos nuevos**, como *Hylo Comod/Dual/Gel 10 mL*, *Systane Gel/HA SP 10 mL*, *Tears Naturale 15 mL*, *Hialub 10 mL*, *Softane 10 mL*, *Splash Tears 15 mL*, *Optive 10 mL* y *Lagrifresh Pague 1 Lleve 2*), todos integrados directamente en la **Canasta**. Al mismo tiempo, se verificó que el registro INVIMA no sirve como verdad terreno automática: un único registro (`2018DM18992`) agrupa 4 variantes distintas de *Hylo* (rechazadas 11/11 veces por nuestro método), mientras un mismo producto (*Vital Vision 2x1*) presenta años de renovación distintos (`2022M17095` vs `2016M17095`).

4. **La estrategia híbrida superó ampliamente a TF-IDF y BM25 en consultas reales y eliminó falsos positivos fuera de categoría.**  
   Sobre las 9 consultas dentro de la categoría evaluadas manualmente en [evaluacion_consultas.csv](evaluacion_consultas.csv), la estrategia **Híbrida** alcanzó **Precision@5 = 0,733, MRR@5 = 0,926 y nDCG@5 = 0,944**, frente a **TF-IDF coseno** (`0,444 / 0,667 / 0,640`) y **BM25** (`0,400 / 0,667 / 0,658`), con las mayores ganancias en sinónimos (*"lagrimas sin preservantes"*, *"gotas para oido"*: de `0,000` a `1,000`) y presentaciones (*"pague 1 lleve 2 15 ml"*). Además, en la consulta fuera de categoría (*"shampoo anticaspa 400 ml"*), TF-IDF y BM25 devolvieron falsos positivos por el número `"400"` de *Polietilenglicol 400*, mientras Híbrida logró **0 falsos positivos**. El límite principal identificado aparece en consultas basadas únicamente en síntomas ausentes en los títulos (*"ojo rojo irritacion alergia"*).

5. **El clustering textual (LSA + k-means esférico, `k = 7`, silueta `0,420`) revela una estructura de mercado más fina que las subcategorías de tienda.**  
   Sin usar `categoria_sitio` ni `subcategoria`, los 7 temas descubiertos separan limpiamente las promociones *Pague 1 Lleve 2* (`n = 21`, concentradas en Colsubsidio y Pasteur), los lubricantes de polietilenglicol (*Systane*, `n = 24`), la línea *Sophia Ofteno* (`n = 17`), las lágrimas *PF* con carboximetilcelulosa (`n = 23`), el hialuronato de sodio (`n = 21`) y las gotas óticas (concentradas casi exclusivamente en Farmatodo).
