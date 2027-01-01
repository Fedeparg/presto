# Fase 10 — Tarjetas que cuestan menos de montar

Rama `trabajo/fase-10-tarjetas-ligeras`, sobre `3f48ec1`, con `trabajo/fase-10-integracion` (`88cf4cc`) ya dentro. Todo medido con `UIPreview` en Release y datos de mentira. **No se ha abierto la app real ni ha sonado nada.**

## 1. Qué se ha hecho

Una tarjeta son ahora **dos capas** (`Components/CardSurface.swift`):

- **Lo que se ve**: la carátula, los textos, el reflejo. Ni recibe el ratón ni la lee VoiceOver.
- **Lo que se pulsa**, encima y sin pintar nada: el botón, «Play» y «…», el menú contextual, el arrastre, la ayuda y lo que lee VoiceOver.

La tarjeta que entra al desplazarse **se pinta ya, y lo que se pulsa le llega al pararse la página** (100 ms quieta, de seis en seis por fotograma). Si antes llega cualquier otra cosa —un clic, un clic derecho, una tecla o mover el ratón—, se completan todas en ese momento y antes de que el aviso llegue a la ventana.

No hay espera al abrir una página, al ir con las flechas, al arrastrar la barra de desplazamiento, ni nunca con VoiceOver o Control por botón.

Lo usan todas las tarjetas: las normales, las grandes, las fichas, las compactas y las de conciertos.

## 2. Por qué

Montar lo que se pulsa costaba casi tanto como lo que se ve: de unos 14 millones de instrucciones por tarjeta, unos 8 son la cara y unos 6 lo demás. Se hacía todo en el fotograma en que entra la fila. Y el sistema busca qué hay bajo el ratón en cada paso del desplazamiento (el 27 % del trabajo del hilo principal), recorriendo también los textos y la carátula.

## 3. Medidas

**En segundo plano, con la ventana aparcada y el Mac ocupado por otras ramas: sirven para comparar antes y después entre sí, no con las cifras de [fase-10-fluidez.md](fase-10-fluidez.md).** Cada una es de una pasada; van las dos parejas de la versión que queda.

Como los tirones cambian mucho con el Mac ocupado, el banco cuenta también las instrucciones del hilo principal. El **peso** es la misma cuenta que los tirones, hecha con ellas: cuánto pasa cada vuelta de lo que cabe en un fotograma (35 millones), en milisegundos por segundo.

| Antes → después | Gesto | Peso, 1.ª | Peso, 2.ª | Tirones, 1.ª | Tirones, 2.ª |
| --- | --- | --- | --- | --- | --- |
| Álbumes | Despacio | 9,4 → **7,8** | 17,4 → **7,8** | 2,4 → 3,5 | 8,1 → 4,8 |
| | Impulso, bajar | 24,0 → **4,3** | 21,7 → **4,9** | 4,4 → 1,3 | 4,9 → 1,4 |
| | Impulso, volver | 43,0 → **7,9** | 50,5 → **8,2** | 16,3 → 2,6 | 38,5 → 4,7 |
| Inicio | Despacio | 13,4 → 8,8 | 4,5 → 2,8 | 9,3 → 5,7 | 4,8 → 3,9 |
| | Impulso, bajar | 13,2 → 4,0 | 7,6 → 15,0 | 11,4 → 4,1 | 4,1 → 10,8 |
| | Impulso, volver | 37,6 → 19,8 | 30,4 → 33,8 | 29,9 → 11,3 | 22,7 → 25,6 |

- **Álbumes**: con impulso, el peso baja entre cuatro y seis veces, en las dos parejas. El hilo principal trabaja un 15 % menos mientras se desplaza; parte de eso no desaparece, se hace al pararse.
- **Inicio**: el trabajo mientras se desplaza baja entre un 5 y un 10 %, pero **los tirones no mejoran de forma que se pueda afirmar**: en la segunda pareja, con impulso, salen peor. Lo que pesa ahí es montar una estantería entera de golpe.
- **Lo que se deja para después no sale gratis, pero no se nota**: en el medio segundo tras pararse, la vuelta más larga es en Álbumes de 21–27 ms (antes, 21–24), y en Inicio despacio, de 30–31 (antes, 23–51).

### Lo que no ha bajado, y no está

| Prueba | Resultado |
| --- | --- |
| Ir dando lo que se pulsa durante el desplazamiento, de una en una | Mucho peor: Álbumes, volver, de 32 a 143 ms/s de tirones. Cada cambio fuera del adelanto de la lista obliga a colocarla otra vez |
| Las dos capas sin esperar | Mejora pequeña: peso en Álbumes, 33 / 53 → 25 / 43 |
| Gesto en vez de botón; `focusable` en vez de botón | No compensa |
| Quitar de uno en uno el menú, el arrastre, la ayuda, el favorito, el foco, el recorte, el filo, el vídeo… | Ninguno se nota solo |
| Simplificar la cara (un marco en vez de dos, el título sin fila si no es explícito) | 1 millón menos por tarjeta montada suelta; al desplazarse, nada que se distinga del ruido |
| Quitar el seguimiento del ratón de fuera | Nada que se distinga del ruido |

## 4. Una tarjeta grande ya no enseña la carátula de otra a medio hacer

Va aparte. Mientras llega la suya, una carátula enseña la última que se haya visto, del tamaño que sea (`LastArtwork`). En una tarjeta grande esa imagen no había pasado por donde se saca el reflejo y se mide lo clara que es: salía pelada y, si la descarga fallaba, se quedaba así. Se ha reproducido con una prueba. Ahora, donde hay algo que preparar, espera a la suya con el color de fondo. Las demás siguen igual.

## 5. Accesibilidad

- **VoiceOver**: se lee un botón por tarjeta, con el mismo nombre, pista y acciones que antes: una prueba compara las dos formas. Sin esperas si está encendido. Las tarjetas que no abren nada se leen igual que antes.
- **Otras ayudas** (Control por voz, por ejemplo): las tarjetas que acaban de entrar están en el árbol de accesibilidad 100 ms después de pararse la página.
- **Teclado**: una tecla completa las tarjetas antes de atenderse. El aro sigue la misma forma.
- **Tamaño del texto y contraste**: sin cambios (apartado 6).

## 6. Cómo se ha comprobado

- **Capturas píxel a píxel**, antes y después: 40, en claro, oscuro, al 150 % y con «Aumentar contraste» en claro y en oscuro. Salen Inicio (tarjetas grandes, en directo, explícitas y conciertos), Álbumes, Artistas, Novedades, Buscar (fichas) y un artista. En el contenido son idénticas salvo dos, en la página de un artista en oscuro: 426 píxeles que difieren en 5 de 255 como mucho, en la lista de canciones; también difieren entre dos capturas de la misma versión. El contraste se puso con el valor de entorno de SwiftUI, no en los Ajustes del Sistema.
- `CardSurfaceTests`: la cola, el clic y el clic derecho en plena marcha, el ratón que ya estaba encima y lo que lee VoiceOver.
- `LargeCardTests`: la imagen prestada; falla sin el arreglo.
- **Autoprueba** aparcada, antes y después, una a una: `cards`, `keys`, `drag`, `info`, `search` y `artists`, sin fallos en ninguna de las dos.
- **Cinco pruebas del ratón fallan a veces al pasarlas todas** (dos de `RestingHoverTests`, dos de `CardButtonsTests` y una de `PageToolbarTests`), y con ellas la del ratón de `CardSurfaceTests`, que es nueva y depende de lo mismo. Las cinco fallan también en la base, sin estos cambios, y todas pasan en otras pasadas. Con alguna de ellas en rojo: 3 de 5 pasadas aquí y 1 de 4 en la base; son pocas para descartar que ahora ocurra más. No se ha buscado la causa.

## 7. Qué queda sin comprobar

- **Con la ventana delante**, que es lo que cuenta: `Scripts/fluidez.sh --delante --corto`.
- Con un trackpad de verdad, el ratón de verdad y VoiceOver encendido.
- El aro del teclado, a la vista.
- **En Inicio sigue habiendo trabajo**: el siguiente paso sería repartir el montaje de cada estantería, no aligerar más la tarjeta.

## 8. Cómo deshacerlo

- Las capas: revertir el commit «Las tarjetas se pintan ya y lo que se pulsa llega al pararse la página».
- Solo la espera, dejando las capas: que `CardQueue.isScrolling` devuelva siempre `false`.
