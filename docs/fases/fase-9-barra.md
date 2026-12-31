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
| No se podía arrastrar nada | Canciones, álbumes de la biblioteca y playlists se arrastran a una playlist propia, a una carpeta o a «Fijados» |
| El orden de una playlist propia no se podía cambiar | Se cambia arrastrando o con «Mover arriba» y «Mover abajo», hasta 100 canciones y si todas están en la biblioteca |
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
- **Esa espera no para lo demás:** la carpeta se aparta y las otras órdenes se siguen enviando. Si se cierra la app en ese rato,
  la carpeta no se borra y vuelve a salir, vacía: las órdenes sin enviar no se guardan.
- **`/children` con 404 es «vacía».**
- **La sincronización no puede deshacer un cambio.** Apple tarda de 2 a 17 segundos en enseñarlo. El diario manda sobre lo que
  llegue durante 10 minutos.
- **Recién creada ya se usa:** se le pueden meter cosas antes de que Apple conteste. Si no se llega a crear, cae también lo que
  iba dentro.

### 3. Arrastrar

| Se arrastra | Se suelta en | Qué pasa |
| --- | --- | --- |
| Canción, varias elegidas, álbum de la biblioteca | Una playlist propia, también si está fijada | Se añade |
| Canción, álbum, playlist, artista | «Fijados» o una de sus filas | Se fija, al final |
| Un fijado | Otro fijado | Ocupa su puesto |
| Un fijado | La página | Se desfija |
| Playlist o carpeta | Una carpeta | Entra en ella |
| Playlist o carpeta | «Todas las playlists» | Sale de su carpeta |
| Canciones de una playlist propia | Entre otras de la misma | Cambian de sitio |

- **Se admite lo mismo que ofrecería el menú**, y lo decide el mismo código.
- **Un álbum que no está en la biblioteca no se puede meter en una playlist**, ni arrastrando ni con su menú: Presto solo tiene
  a mano las canciones de los álbumes guardados. En Inicio, Novedades, Buscar o un artista se puede empezar a arrastrar, pero
  ninguna playlist lo admite y nada explica por qué. Sus canciones sueltas sí se añaden, y el álbum también, una vez en la
  biblioteca.
- **Si la lista cambia mientras se arrastra,** se mueven las canciones que se cogieron, estén donde estén. Si alguna ya no está,
  no se mueve nada.
- **Con otras apps no se cruza nada.** En el portapapeles va un identificador que solo entiende Presto. Fuera de Presto no se
  ofrece ninguna operación.
- **Con la edición apagada** se puede empezar a arrastrar, pero no hay dónde soltarlo. Quitar el arrastre entonces obligaba a
  rehacer cada fila al encenderla.

### 4. El orden de las canciones

La API de Apple no tiene «mueve esta canción»: hay que enviar la lista entera con `PUT …/playlists/{id}/tracks`. Está comprobada
con una cuenta real ([fase-5-letras.md](fase-5-letras.md), 30 de diciembre), pero **solo con listas de 2 y 3 canciones que ya
estaban en la biblioteca** (`i.…`). Una canción que faltara en el envío, o que Apple no aceptara, se perdería, así que:

1. Se pide la lista a Apple y se envían **esas mismas pistas**, todas, en otro orden. Si no coinciden con las de aquí, o no
   están en el orden del que se partía, no se envía nada, se avisa y se actualiza la playlist
   ([cómo se decide](#cuándo-el-orden-de-apple-es-de-otro-dispositivo)).
2. Después se vuelve a mirar. Si falta alguna, se mira otra vez y se añade de nuevo; si no se puede, se dice cuáles faltan.
3. Solo hasta 100 canciones, y con todas ya leídas. Con más, la orden no sale.
4. **Solo si todas están en la biblioteca y ninguna es un vídeo.** Las que solo están en la playlist las llama Apple
   `a.<número>`, y nadie ha visto qué hace con ellas al recibir la lista entera. Con una sola, no se puede ordenar: ni sale en el
   menú ni se admite al arrastrar. Si aquí parecen todas de la biblioteca y en Apple no, tampoco se envía.

**Esto deja fuera muchas playlists:** en la cuenta medida, más de la mitad de las canciones distintas de las playlists son
`a.<número>` ([fase-3-biblioteca.md](fase-3-biblioteca.md)).

#### Cuándo el orden de Apple es de otro dispositivo

Apple tarda en enseñar lo que acaba de guardar: de 2 a 17 segundos en las carpetas. En el orden de las canciones solo hay una
medida, 0,4 segundos ([fase-5-letras.md](fase-5-letras.md)). Al mover dos veces seguidas puede contestar con un orden de antes, y
eso no es un cambio de nadie. Por eso se dan por buenos:

- el orden que se veía al pedir el cambio;
- el que se pide;
- cualquiera que esa playlist haya tenido por una orden de Presto en los últimos 10 minutos, saliera bien o mal. Es lo mismo que
  el diario protege un cambio ya aceptado.

Con otro, no se envía. Se enseña el de Apple, y el de aquí, aunque estuviera recién aceptado, deja de imponerse.

**Devolver una canción a su sitio se envía siempre**, aunque Apple ya enseñe la lista así: puede que aún no se haya enterado de que
se movió. Antes se daba por hecho, y la canción se quedaba movida.

Lo que esto no distingue:

- **Que alguien vuelva a poner en otro dispositivo justo un orden que Presto tuvo hace menos de 10 minutos.** Parece un retraso, y
  se pisa, como antes.
- **Un retraso que esconde un cambio ajeno.** Si Apple aún enseña un orden conocido, el otro cambio no se ve.
- **Cerrar la app nada más mover y abrirla enseguida.** Los órdenes recientes viven en memoria: si Apple sigue atrasado, sale el aviso
  sin haber conflicto. No se pierde nada y al repetirlo funciona.

#### Lo que se ve y lo que hay guardado

La sincronización puede guardar el orden de otro dispositivo un instante antes de que se pinte. Al arrastrar, la orden lleva la
lista que se veía y se compara con la guardada, canción por canción. No basta con mirar la que se mueve y la de destino: con repetidas pueden
cuadrar las dos y no el resto. Si no cuadra, no se mueve nada, sale el mismo aviso y la página se vuelve a leer. Que haya más
canciones detrás no estorba.

**Mover una sola canción desde el menú no se compara:** busca la canción en el orden guardado y la sube o la baja un puesto ahí,
no en el que se ve. Si en ese instante son distintos, puede quedar en otro sitio del esperado, pero se mueve la canción elegida (de una repetida, quizá otra copia).

**Puede salir el aviso sin haber conflicto** al mover justo después de añadir varias canciones con alguna repetida: aquí las copias
se guardan juntas (A, A, B) y Apple las guarda como se enviaron (A, B, A). No se envía nada, y al leerse la playlist de Apple
ya se puede mover.

**Queda un riesgo pequeño:** una canción añadida desde otro dispositivo en el instante entre la lectura y el envío se perdería,
y Presto no lo sabría.

**Quitar canciones ya funcionaba**, una o varias, con `DELETE …/tracks?…&mode=all`. Una repetida sigue sin poder quitarse: esa
llamada borra todas sus copias. La alternativa sería enviar la lista entera con una canción menos, y eso **no se ha hecho**
porque no está comprobado que Apple lo respete.

### 5. Borrar lo que ya no existe

Apple contesta 500 (`50001`) y no 404, lo mismo que cuando falla de verdad. Antes de deshacer se mira si sigue ahí: en la
biblioteca, en la playlist, en los fijados o en las carpetas. Lo borrado contesta 200 sin nombre. Si no está, la orden se da
por buena. Si no hubo respuesta no se mira, y se avisa como antes.

Una canción que no está en la biblioteca se quita de una playlist por su número de catálogo, y Apple la enseña como
`a.<número>`: se busca de las dos formas.

## Lo que encontró la verificación independiente

| Qué pasaba | Commit |
| --- | --- |
| Al quitar de una playlist una canción `a.<número>`, un fallo de Apple se daba por bueno: la fila se iba sin aviso y volvía sola | `7048656` |
| Se ofrecía ordenar playlists con canciones `a.<número>` o vídeos, sin haberlo probado nunca con Apple | `dfb87a8` |
| Si la lista cambiaba durante un arrastre, se movía otra canción | `7077ec6` |
| Ninguna prueba vigilaba los 5 segundos que aguanta en pantalla lo recién fijado | `1561951` |
| Borrar una carpeta recién vaciada paraba todas las órdenes hasta 20 segundos | `9e9d2a7` |
| El recuadro de «Fijados» y de las carpetas tocaba su flecha | `d49ce9a` |
| No se decía que un álbum del catálogo no se puede soltar en una playlist | Este documento |

Al repetir las pruebas salió otro: si la página de Fijados se estaba cargando al fijar algo, se quedaba con la respuesta de antes
(`2bef5e5`).

## Lo que encontró la revisión antes de publicar

Rama `trabajo/fase-9-mover-seguro`, desde `b9a4a69`. Los hallazgos eran ciertos.

| Qué pasaba | Commit |
| --- | --- |
| Mover por número de fila sobre un orden recién sincronizado movía otra canción | `c562f2f` |
| Cambiar el orden pisaba sin avisar el que habían puesto en otro dispositivo | `99f1f4a` |
| Mover una canción y devolverla enseguida podía dejarla movida en Apple (salió al arreglar lo anterior) | `99f1f4a` |
| En una playlist recién creada con su página abierta, mover no se veía y al repetirlo salía siempre el aviso | `7a475e6` |
| En la página de un álbum recién quitado, varias canciones elegidas ofrecían «Eliminar de la biblioteca» y no «Añadir» | `dfd931e` |

El último venía de decidir por la ruta de la página. Ahora lo dice cada canción.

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

**Tras la revisión antes de publicar:** `swift test` entero, una pasada: 2.258 pruebas, todas bien, 12 de ellas nuevas. Cada arreglo se
ha quitado por separado y alguna prueba falla sin él. No se ha pasado el autotest.

**Tras los arreglos de la verificación:** `swift test` entero, una pasada con una carga de 10 a 30: 1.928 pruebas, todas bien. Autotest
en Release, en segundo plano: `drag` (16 comprobaciones), `sidebar` (33), `selection` (30), `menu` (27) y `pages` (79), todo correcto.
No se ha repetido el recorrido completo.

**Antes de ellos:** `swift test` entero, dos pasadas con el Mac muy cargado (de 25 a 40 de carga): 1.919 pruebas y un fallo en cada una, distinto y de
reloj:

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
  - mover dos veces seguidas, o mover y devolver, y cuánto tarda Apple en enseñar el orden nuevo;
  - cambiar el orden en el teléfono y después aquí, antes de que sincronice: tiene que salir el aviso y verse el del teléfono;
  - ordenar una playlist de más de 3 canciones, o con alguna de fuera de la biblioteca (por eso esto último no se ofrece);
  - quitar de una playlist una canción que Apple tenga como `a.<número>`: se pide por su número de catálogo; si Apple no lo
    admite, se deshace y se avisa;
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
- **Ordenar playlists con canciones de fuera de la biblioteca.** Es lo que más limita. Para abrirlo hay que probar el envío con
  una playlist de prueba que lleve una `a.<número>` y un vídeo, y quitar la condición de `reorderable` y la de `sendOrder`.
- **Álbumes del catálogo a una playlist.** Habría que pedir antes sus canciones a Apple y ofrecerlo también en su menú.
- **Un orden recién cambiado manda 10 minutos** sobre lo que llegue de Apple. Si en ese rato se cambia también en otro
  dispositivo, aquí tarda en verse, o se ve al ir a mover otra canción.
