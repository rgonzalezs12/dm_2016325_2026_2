# Taller 4 · Buscador, emparejamiento y temas para el comparador de precios

**Asignatura:** Minería de Datos (2016325)
**Estudiante:** Andrea Catalina Mora Roa
**Aplicación publicada:** <https://01a285cd-9312-a4de-4579-a562a47c3603.share.connect.posit.cloud/>
**Documento:** `taller_4.html` (fuente: `taller_4.Rmd`)

Amplía la aplicación del Taller 2, que compara precios de analgésicos y antiinflamatorios en La Rebaja, Droguerías Cafam y Locatel. Conserva todo lo anterior (dashboard, canasta, actualización) y agrega, a partir del texto de los anuncios:

- **Buscar:** acepta la consulta con sus palabras, con abreviaturas o errores. Muestra el último precio, el precio por unidad de contenido y la opción más barata.
- **El mismo producto en los otros comercios:** al tocar un resultado aparecen sus equivalentes, con puntaje, precio y estado. Si está validado en los tres comercios, se puede agregar a la canasta.
- **Temas:** agrupa la categoría según el texto. Sirve como filtro del buscador y tiene un gráfico por comercio.

## Hallazgos

Con los precios del 11 de noviembre de 2026. Todos se pueden comprobar en la aplicación.

1. **El emparejamiento automático lleva la canasta de 44 a 72 productos, y Cafam sigue siendo el más barato.**
   - Agregó 28 productos que no eran comparables en el Taller 2, casi todos porque cada comercio publica un EAN distinto o no lo publica. Entre ellos están Voltaren Emulgel de 30 g y 60 g y acetaminofén MK x 100.
   - 71 de los 72 tienen precio en los tres comercios ese día. Una unidad de cada uno cuesta $1.949.538 en Cafam, $2.067.050 en Locatel y $2.149.510 en La Rebaja.
   - Cafam tiene el precio más bajo, solo o empatado, en 48 de esos 71.
   - *Pestaña Canasta: elija todos menos "Oferta Dolex Forte Tabletas 500/65mg".*
2. **El buscador corrige la escritura, pero no entiende lo que no está escrito.**
   - "voltarem emulgel 60 g" y "paracetamol tab 500 mg" funcionan.
   - "algo para los cólicos menstruales" falla en las dos estrategias, aunque existen Advil Fem y Dolorsin Fem, porque sus textos no dicen "menstrual".
   - *Pestaña Buscar, opción "Las dos, lado a lado".*
3. **Los comercios organizan por síntoma o por tipo de venta; el texto, por medicamento.**
   - Cafam pone los 20 jarabes y gotas, casi todos para niños, en "dolor general", junto a las tabletas para adultos. La Rebaja sí tiene "dolor y fiebre niños".
   - Los productos de "migraña" de La Rebaja quedan en 6 temas distintos: son combinaciones que también se venden para otros dolores.
   - *Pestaña Temas y sección 6 del documento.*

## Archivos

```
taller_4/
├── app.R                       interfaz y servidor (pestañas nuevas: Buscar y Temas)
├── texto.R                     NUEVO: normalización, atributos, corrección, buscador, emparejamiento y temas
├── construir_texto.R           NUEVO: reconstruye tablas e índice con un solo comando
├── db.R, graficos.R            consultas parametrizadas y gráficos
├── esquema.R                   tablas y vistas (agrega las del Taller 4 y v_canasta)
├── actualizacion.R, scraper.R, validacion.R, limpieza.R      actualización y reglas de los talleres 1 y 2
├── comparador_precios.sqlite   base con las tablas nuevas
├── modelos/indice_texto.rds    vocabularios y matrices dispersas del buscador
├── taller_4.Rmd, taller_4.html documento reproducible
├── evaluacion_consultas.csv    marcas de relevancia de las 10 consultas
├── revision/
│   ├── pares_revisados.csv         pares propuestos fuera de la referencia
│   ├── referencia_pares.csv        pares con el mismo EAN, revisados
│   └── referencia_atributos.csv    64 anuncios con sus atributos correctos
├── tests/                      pruebas del Taller 2 (1 a 8) y del Taller 4 (9 a 16)
```

## Despliegue y seguridad

- La aplicación no usa servicios externos ni API de pago para buscar. La base y el índice suman menos de 10 MB.
- Si el servidor no permite escribir en la carpeta, la aplicación trabaja sobre una copia temporal.
- No hay contraseñas, tokens ni claves en el repositorio. La cuenta de Posit Connect Cloud se vincula fuera del proyecto.
- El texto del usuario nunca entra al SQL: la búsqueda se resuelve con las matrices y las consultas son parametrizadas.

