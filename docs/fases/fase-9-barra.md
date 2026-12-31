# Fase 9: organizar la biblioteca desde la barra lateral

Fijados, carpetas de playlists, arrastrar y el orden de las canciones. Rama `trabajo/fase-9-barra-lateral`, desde `556b929`.

**Estado:** hecho y probado con un Apple Music de mentira. No se ha abierto la app real ni se ha tocado ninguna cuenta. Las
llamadas son las de [../API-SIN-DOCUMENTAR.md](../API-SIN-DOCUMENTAR.md); lo que nadie ha visto contestar a Apple está en
«Sin comprobar».

## Qué cambia para quien usa Presto

| Antes | Ahora |
| --- | --- |
| Los fijados solo se veían | Se fijan, se desfijan y se cambian de sitio, con el menú o arrastrando |
| Quitar de la biblioteca algo fijado dejaba su fila | La fila desaparece en el acto |
| El menú de una canción fijada actuaba sobre su álbum entero, también «Eliminar de la biblioteca» | Actúa sobre la canción |
| Las carpetas solo se veían | Se crean, se renombran, se meten unas en otras y se borran si están vacías |
| No se podía arrastrar nada | Canciones, álbumes y playlists se arrastran a una playlist propia, a una carpeta o a «Fijados» |
| El orden de una playlist propia no se podía cambiar | Se cambia arrastrando o con «Mover arriba» y «Mover abajo», hasta 100 canciones |
| Borrar algo que ya se había borrado en otro dispositivo lo devolvía a la pantalla con un aviso de fallo | Desaparece, sin aviso |

## Punto por punto

| | Qué | Commits |
| --- | --- | --- |
| 1 | Fijar, desfijar y reordenar | `5b31f35`, `6c01ceb`, `6c42882`, `d429c9f` |
| 2 | Carpetas | `29d11fa`, `0e89702`, `5b31f35`, `6c42882`, `d429c9f` |
| 3 | Arrastrar a una playlist propia | `d429c9f`, `dd18557` |
| 4 | Ordenar las canciones de una playlist propia | `0e89702`, `5b31f35`, `6c42882`, `d429c9f` |
| 5 | Borrar lo que ya no existe | `29d11fa`, `5b31f35` |

Todo sale por la puerta de edición de siempre (`LibraryEditor.enqueue`): se ve en el acto, se envía de uno en uno y, si Apple
lo rechaza, vuelve a su sitio con un aviso.

### 1. Fijados

- **Caben 6.** Con 6, «Fijar» no sale en los menús y «Fijados» no admite nada. Si aun así Apple contesta `40000`, porque se ha
  fijado algo en otro dispositivo, se deshace y se explica.
- **Moverlos usa el `positionUUID`**, que se pide justo antes. Esa llamada ya estaba bien en `PinEndpoints.swift`: no ha
  habido que corregirla.
- **Los fijados no están en la base.** Sus cambios se ponen encima de la última lista de Apple hasta que llega otra pedida
  después.
- **Se puede fijar** lo que está en la biblioteca: canciones con álbum, álbumes, playlists y artistas. Los vídeos no, porque
  no se ha probado; uno fijado con otra app sí se puede desfijar y mover.

### 2. Carpetas

- **Solo se borran vacías.** Apple borraría también lo de dentro. Con algo dentro, «Eliminar carpeta» sale desactivada y
  debajo pone por qué. Antes de borrar se pregunta además a Apple. Si acaba de vaciarse desde aquí, se espera hasta 20 segundos
  a que se entere. Si lo que hay lo ha puesto otro dispositivo, no se borra y se avisa.
- **`/children` con 404 es «vacía».**
- **La sincronización no puede deshacer un cambio.** Apple tarda de 2 a 17 segundos en enseñarlo. El diario manda sobre lo que
  llegue durante 10 minutos.
- **Recién creada ya se usa:** se le pueden meter cosas antes de que Apple conteste. Si no se llega a crear, cae también lo que
  iba dentro.

### 3. Arrastrar

| Se arrastra | Se suelta en | Qué pasa |
| --- | --- | --- |
| Canción, varias elegidas, álbum | Una playlist propia, también si está fijada | Se añade |
| Canción, álbum, playlist, artista | «Fijados» o una de sus filas | Se fija, al final |
| Un fijado | Otro fijado | Ocupa su puesto |
| Un fijado | La página | Se desfija |
| Playlist o carpeta | Una carpeta | Entra en ella |
| Playlist o carpeta | «Todas las playlists» | Sale de su carpeta |
| Canciones de una playlist propia | Entre otras de la misma | Cambian de sitio |

- **Se admite lo mismo que ofrecería el menú**, y lo decide el mismo código.
- **Con otras apps no se cruza nada.** En el portapapeles va un identificador que solo entiende Presto. Fuera de Presto no se
  ofrece ninguna operación.
- **Con la edición apagada** se puede empezar a arrastrar, pero no hay dónde soltarlo. Quitar el arrastre entonces obligaba a
  rehacer cada fila al encenderla.

### 4. El orden de las canciones

La API de Apple no tiene «mueve esta canción»: hay que enviar la lista entera con `PUT …/playlists/{id}/tracks`. Está comprobada
con una cuenta real ([fase-5-letras.md](fase-5-letras.md), 30 de diciembre), con listas de 2 y 3 canciones. Una canción que
faltara en el envío se perdería, así que:

1. Se pide la lista a Apple y se envían **esas mismas pistas**, todas, en otro orden. Si no coinciden con las de aquí, no se
   envía nada, se avisa y se actualiza la playlist.
2. Después se vuelve a mirar. Si falta alguna, se mira otra vez y se añade de nuevo; si no se puede, se dice cuáles faltan.
3. Solo hasta 100 canciones, y con todas ya leídas. Con más, la orden no sale.

**Queda un riesgo pequeño:** una canción añadida desde otro dispositivo en el instante entre la lectura y el envío se perdería,
y Presto no lo sabría.

**Quitar canciones ya funcionaba**, una o varias, con `DELETE …/tracks?…&mode=all`. Una repetida sigue sin poder quitarse: esa
llamada borra todas sus copias. La alternativa sería enviar la lista entera con una canción menos, y eso **no se ha hecho**
porque no está comprobado que Apple lo respete.

### 5. Borrar lo que ya no existe

Apple contesta 500 (`50001`) y no 404, lo mismo que cuando falla de verdad. Antes de deshacer se mira si sigue ahí: en la
biblioteca, en la playlist, en los fijados o en las carpetas. Lo borrado contesta 200 sin nombre. Si no está, la orden se da
por buena. Si no hubo respuesta no se mira, y se avisa como antes.

## Lo que encontró el autotest

La segunda vez que se arrastraba la misma tarjeta no se podía soltar en ningún sitio: SwiftUI reutiliza el contenido del
arrastre anterior. Arreglado en `dd18557`. Las pruebas no lo veían porque empezaban el arrastre a mano.

Ahora la parte `drag` del autotest pulsa y mueve como un ratón, dentro de su propia ventana. Coge el arrastre justo cuando AppKit
se lo iba a dar al sistema, y lo suelta en su destino. En la pantalla no sale nada. Para eso sustituye un método interno de
AppKit: está solo en UIPreview, que no se publica, y si una versión de macOS lo cambia, la parte falla y lo dice.

## Accesibilidad

- **Todo lo que se arrastra tiene su orden de menú:** Fijar, Desfijar, Mover arriba, Mover abajo, Trasladar a carpeta, Fuera de
  la carpeta y Añadir a la playlist.
- **Con el teclado:** «Archivo › Elemento de la barra lateral» tiene las órdenes de la fila marcada, y «Archivo › Nueva ›
  Carpeta de playlists…» crea una. Para las canciones sirve su menú, también con varias elegidas.
- **VoiceOver:** los fijados y las canciones de una playlist propia tienen acciones para subir y bajar.
- **Aumentar contraste** engrosa el borde de la fila que va a recibir algo. Nada de esto se anima.

## Cifras

Navegación entre secciones en Release, tres pasadas alternas con `556b929` y el Mac ocupado. La mejor vuelta con caché:

| | Antes | Ahora |
| --- | --- | --- |
| Inicio | 31,2 ms | 33,7 ms |
| Álbumes | 23,6 ms | 23,1 ms |
| Canciones | 30,3 ms | 31,9 ms |

Entre dos pasadas de la misma versión hay hasta 7 ms de diferencia, así que no se distingue del ruido. No se ha medido el
desplazamiento ni la memoria por separado.

## Pruebas

`swift test` entero, dos pasadas con el Mac muy cargado (de 25 a 40 de carga): 1.919 pruebas y un fallo en cada una, distinto y de
reloj. Ninguna pasada entera ha salido limpia:

| Prueba | Qué pasó |
| --- | --- |
| `lateAnswersOfThePreviousAccountAreDropped` | Dormía medio segundo y miraba una vez. Ahora espera por condición, y sigue fallando si se quita lo que vigila |
| `aNewKeystrokeCancelsThePreviousOne` (buscador, sin tocar en esta rama) | Depende de que 0,2 segundos reales no se acaben antes. A solas, dos de tres bien con la misma carga |

`loadsEverythingAndFillsTheCache` y `requestedSyncsDoNotPileUp`, tampoco de esta rama, fallaron también alguna vez al repetir `AppCoreTests`
con el procesador ocupado, y pasaron en las demás. Conviene pasarlas a esperas por condición.

Autotest en Release, en segundo plano: `drag`, `sidebar`, `settings`, `selection`, `menubar`, `menu`, `pages` y `nav`, todo correcto.
El recorrido completo, con el Mac cargado: 682 comprobaciones bien y 4 mal, seguidas, en un paso de «Primera ejecución» en el que la
pantalla no llegó a cambiar a tiempo. Esa parte a solas, dos veces, todo correcto.

## Sin comprobar

- **Con la cuenta real:** nada de esta rama. En particular:
  - fijar canciones, álbumes y artistas (solo se ha fijado una playlist) y el rechazo con 6;
  - ordenar una playlist de más de 3 canciones;
  - quitar de la biblioteca algo que está fijado.
- **Un arrastre de verdad, con el puntero del sistema.** Está probado que empieza y qué pasa al soltarlo. No se ha visto la
  imagen que acompaña al ratón, el símbolo del cursor ni si la lista se desplaza sola al acercarse al borde.
- **El resaltado en modo claro:** las capturas del autotest son en oscuro.
- **VoiceOver hablando:** se han comprobado las acciones y los nombres, no la voz.

## Para decidir

- **Soltar un fijado en la página lo desfija**, como al sacar algo de la barra lateral del Finder. Puede sorprender a quien lo
  suelte sin querer.
- **Algo nuevo soltado entre los fijados entra el último**, que es donde lo pone Apple, aunque se suelte sobre otro.
- **El límite de 100 canciones** para cambiar el orden. Subirlo exige probar antes el envío de listas largas.
- **Un orden recién cambiado manda 10 minutos** sobre lo que llegue de Apple. Si en ese rato se cambia también en otro
  dispositivo, aquí tarda en verse.
