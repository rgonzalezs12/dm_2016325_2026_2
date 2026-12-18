# Regresión lineal simple, múltiple y logística en R

Solución de los **cinco ejercicios de práctica** de la sección final del PDF de Clase 13: *Regresión linea, Múltiple y logística*, Departamento de Estadística, Sede Bogotá.

## Ejecutar

Requiere **R >= 3.6.0**, sin instalar paquetes adicionales. Abrir `regresion-practica.Rproj` en RStudio y ejecutar:

```r
source("ejecutar.R", encoding = "UTF-8")
```

O desde una terminal situada en esta carpeta:

```bash
Rscript ejecutar.R
```

## Contenido y resultados

`R/ejercicios.R` resuelve y comenta los cinco ejercicios. Al ejecutarlo crea:

- `datos/ventas.csv`: los 120 registros, usando exactamente el orden de generación y la semilla 42 del enunciado.
- `resultados/solucion.md`: respuestas con cifras calculadas, interpretación de coeficientes, pruebas y conclusión de negocio de dos párrafos.
- `resultados/*.csv`: coeficientes, intervalos, comparación de modelos, importancia de predictores, dummies, odds ratios y diagnóstico.
- `resultados/01_regresion_simple.png` y `05_diagnosticos_multiple.png`: gráficos.
- `resultados/salida_modelos.txt` y `sessionInfo.txt`: salida detallada y entorno de ejecución.

En RStudio queda disponible `modelos`, con los datos y cuatro modelos. Por ejemplo: `summary(modelos$multiple)`.

## Criterios de solución

1. **Simple:** pendiente, R² y limitación del ajuste dentro de muestra.
2. **Múltiple:** comparación de R² ajustado; aporte de cada predictor mediante pérdida de R², R² parcial y beta estandarizado.
3. **Región:** Norte como referencia, tres dummies, coeficientes ajustados y prueba F conjunta del factor.
4. **Logística:** evento `promo = 1`, OR e IC95% de Wald, distinción entre odds y probabilidad, efecto marginal y escenario precio 14 frente a 15.
5. **Diagnóstico:** tres gráficos solicitados, Cook complementario, Shapiro-Wilk, prueba studentizada de varianza y prueba conjunta de términos no lineales. Conclusión de dos párrafos generada con los valores obtenidos.

La región y la promoción no intervienen en el mecanismo generador de las ventas; `promo` se sortea independientemente de los predictores. Los resultados son pedagógicos y no constituyen evidencia comercial real. No rechazar una prueba no demuestra que se cumpla un supuesto. La lectura visual complementa las pruebas.

## Subir a Git

### Si ya tienes un repositorio

Copia el contenido de esta carpeta al repositorio local, ejecuta el script y revisa los archivos. Desde esa carpeta:

```bash
git status
git add README.md ejecutar.R R/ regresion-practica.Rproj .gitignore datos/ resultados/
git commit -m "Resuelve ejercicios de regresion en R"
git push
```

### Si empiezas un repositorio nuevo

Crea un repositorio remoto vacío, sin README inicial. Desde esta carpeta, después de ejecutar R:

```bash
git init
git add .
git commit -m "Resuelve cinco ejercicios de regresion en R"
git branch -M main
git remote add origin https://github.com/TU_USUARIO/TU_REPOSITORIO.git
git push -u origin main
```

Sustituye la URL por la real. No se ha configurado un remoto ni realizado un push desde este entorno.

## Estado de verificación

El código fue revisado contra los cinco enunciados, pero **no fue ejecutado en R en el entorno de entrega**, porque no había un intérprete R disponible y no se pudo completar su instalación. Por esa razón no se adjuntan salidas numéricas ni gráficos como si se hubieran calculado. El script los genera al ejecutarlo localmente; revisa `resultados/solucion.md` y las gráficas antes de entregar el trabajo. Incluye comprobaciones de tamaño, codificación, convergencia y rango de probabilidades.
