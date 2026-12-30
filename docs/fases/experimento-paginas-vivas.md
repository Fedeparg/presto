# Experimento descartado: páginas vivas

Rama: `experimento/fase-6-paginas-vivas` (sale de `fase-6-rendimiento`). **No está fusionada en ninguna otra.**

## La idea

Volver a una sección ya visitada cuesta entre 41 y 101 ms en la app real, y el objetivo es menos de 50. El muestreador del hilo principal dice que casi todo ese tiempo es SwiftUI construyendo y colocando la página desde cero, aunque los datos estén en memoria: no hay ninguna función propia que destaque.

Si construir es lo caro, no construir: se conservan creadas (ocultas, con opacidad 0) las vistas de las cinco últimas páginas, y volver a una es enseñarla.

## Qué se hizo

- `RootModel.livePages` y `liveViewLimit = 5`: las páginas con la vista creada.
- `ContentArea` pinta todas en un `ZStack`; solo la actual se ve, recibe clics y teclado.
- Al volver a elegir una sección en la barra lateral se reutiliza su vista y el scroll vuelve arriba (`PageModel.restart()`).
- Al cambiar el ancho de la ventana se sueltan las ocultas, para no recolocarlas todas en cada paso.

## Mediciones

Interfaz con datos de mentira (`PRESTO_SELFTEST_ONLY=nav`, pantalla bloqueada, 15 vueltas por sección):

| Volver a una sección | Antes | Con páginas vivas |
| --- | --- | --- |
| Inicio | 49–55 ms | 21 ms |
| Álbumes | 40–49 ms | 18–19 ms |
| Canciones | 43–54 ms | 20 ms |
| La sección se dejó con el scroll en 9.000 pt | 47–57 ms | 29–34 ms |

| Coste | Antes | Con páginas vivas |
| --- | --- | --- |
| Memoria de la prueba automática completa | 83–89 MB | 137 MB |
| Procesador por cambio de canción | 19,8 ms | 49,8 ms |
| **App real, memoria tras navegar por cinco secciones** | **47 MB** | **71 MB** |

Los tiempos de la app real se midieron con otros procesos compilando a la vez y no son fiables (salieron entre 43 y 66 ms, sin mejora clara); la memoria sí lo es.

## Por qué se descarta

1. **Memoria.** 24 MB más en la app real. Con el servicio de audio del sistema (68 MB) el total sonando pasaría de 110 a unos 134 MB, demasiado cerca del tope de 150 para una mejora de 25 ms.
2. **Las páginas ocultas no están quietas.** Siguen observando lo que suena: cambiar de canción repinta también sus filas (de 19,8 a 49,8 ms de procesador). Se puede arreglar, pero cada cosa observable nueva tendría que acordarse de las páginas ocultas.
3. **Sin verificar a la vista.** El efecto del borde superior del scroll con varias páginas apiladas no se ha podido mirar con la pantalla bloqueada.

## Qué se aprovecha

- El muestreador (`PRESTO_PROFILE`) y el banco de navegación (`PRESTO_SELFTEST_ONLY=nav`) están en `fase-6-rendimiento`.
- El dato de fondo: una página vacía se pinta en unos 14 ms y cada tarjeta o fila añade entre 2 y 3 ms. El camino que queda es abaratar la tarjeta y la fila, que además mejora la primera visita y el scroll, y no cuesta memoria.

## Si se quisiera recuperar

Con `liveViewLimit = 2` (la actual y la anterior) solo sería instantáneo «volver atrás», con un coste de memoria de una página. Habría que resolver antes el punto 2.
