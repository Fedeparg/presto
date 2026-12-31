# Fase 8 — Selección múltiple en las listas de canciones

Rama `trabajo/fase-8-seleccion-multiple`, sobre `9c86002`. Equipo: macOS 27.3, Xcode 27; la app pide macOS 26. Todo se ha probado con datos inventados y en segundo plano. **No se ha abierto la app real, no se ha usado ninguna cuenta y no se ha reproducido música.**

Origen de cada afirmación: **[prueba]**, comprobado con las pruebas, con la autoprueba o con un experimento; **[supuesto]**, no comprobado.

---

## 1. Qué hace

En los álbumes, las playlists, las canciones de la biblioteca, las canciones de los resultados del buscador y las populares de un artista:

| Gesto | Qué hace |
| --- | --- |
| Clic | Elige solo esa |
| ⌘clic | La añade a lo elegido o la quita |
| ⇧clic | Extiende hasta ella desde donde se empezó; sin nada elegido, desde la primera |
| ⌘A | Las elige todas |
| Flechas, ⇧flechas | Mueven; con ⇧, extienden o encogen |
| Escape | Suelta lo elegido, cuando ya no queda nada abierto que cerrar |
| Doble clic | Reproduce la pulsada, con su lista entera en la cola, como antes |
| Intro | Reproduce la primera de las elegidas que se pueda, con su lista entera en la cola |

El clic derecho y «…» actúan sobre **todas las elegidas** si la fila es una de ellas. Si no lo es, solo sobre esa fila, y lo elegido se queda como está. El menú Canción de la barra de menús actúa sobre las elegidas.

| Orden | Con varias |
| --- | --- |
| Reproducir | La cola son ellas y nada más, en el orden de la lista |
| Reproducir a continuación, Añadir a la cola | Juntas y en su orden |
| Añadir a la biblioteca, Favorito, Quitar de favoritos | A todas las que lo admitan |
| Añadir a una playlist, o a una nueva | Todas, en su orden |
| Quitar de la playlist, Quitar de la biblioteca | Todas. De la biblioteca pregunta antes, una vez |
| Ir al álbum, Ir al artista, Compartir | No están: son de una sola |

## 2. Cómo está hecho

Las listas no son `List` ni `Table`, sino `LazyVStack` con su propia selección. Se ha seguido ese mecanismo: cambiarlas por una lista del sistema era reescribir las páginas.

| Pieza | Qué es |
| --- | --- |
| `Support/TrackSelection.swift` | La lógica, sin vistas. Guarda posiciones en un `IndexSet`: elegir una lista de miles es apuntar un tramo |
| `Pages/PageModel.swift` | Los gestos sobre la selección de cada página, y el aviso a VoiceOver |
| `Support/DoubleTap.swift` | Qué teclas lleva un clic. Con ⌘ o ⇧ nunca completa ni empieza un doble clic |
| `Components/TrackRowView.swift` | La fila mira solo lo que le toca a ella; las elegidas seguidas forman un bloque. Al elegirla cambian el fondo y los colores (`TrackRowLook`, `RowInk`), sin rehacer lo que hay dentro |
| `Components/SelectionMenu.swift` | El menú de varias |
| `Library/LibraryEditor.swift` y `+Targets.swift` | Las órdenes de la biblioteca, por tandas |

**Del sistema:** `contextMenu`, `Menu`, `onKeyPress`, `onCommand(selectAll:)` (el «Seleccionar todo» del menú Edición), `accessibilityActions`, `UnevenRoundedRectangle`. **De AppKit:** el nombre de la orden «Seleccionar todo» (`onSelectAll`, en `Support/ListFocus.swift`) y las teclas que lleva el clic (`Support/DoubleTap.swift`); están en la tabla de excepciones de `fase-8-integracion.md`. **Propio:** la lógica de la selección, porque SwiftUI solo la da con `List` y `Table`.

### Los casos raros, copiados de una tabla de verdad

Se le dieron los mismos clics a una `NSTableView`, en una ventana que no se enseña, cinco veces cada caso [prueba]. De ahí salió corregir tres cosas:

- Tras quitar una con ⌘, ⇧clic extiende desde la última de las que quedan, no desde la quitada.
- Al extender, los tramos que se pisan se sueltan enteros.
- ⌘ manda sobre ⇧. Estaba al revés.

Una diferencia: tras ⌘A, ⇧clic extiende desde la primera. La tabla lo hizo unas veces desde la primera y otras desde la última, según lo que se hubiera pulsado antes.

### Si la lista cambia

La selección sigue a las canciones, no a las filas. Las que ya no están se sueltan. No se anuncia, porque no lo ha hecho el usuario.

Vale también al volver a una página lejana del historial, que suelta su contenido para no gastar memoria: con lo elegido se guarda la lista de entonces, y se vuelve a buscar hasta que la página llega entera [prueba].

## 3. La biblioteca

**No hay ninguna escritura nueva.** Son las órdenes que ya existían, con la misma puerta: apagada, no se envía nada y el menú solo ofrece reproducir [prueba].

- **Por tandas de diez.** La primera se ve en el acto; las demás van una por vuelta del bucle principal. La página se relee tras la primera y al final, no una vez por canción.
- **Lo que contesta Apple, también junto.** Deshacer un rechazo, o poner el identificador que da Apple al añadir, obliga a rehacer todos los cambios pendientes. Se acumula y se escribe de una vez fuera del hilo principal: cada segundo como mucho mientras queden órdenes, y al acabar [prueba]. Si Apple tarda en contestar a una, lo ya contestado a las anteriores espera a esa respuesta.
- **Una playlist, una petición** con hasta 100 canciones; las demás, en otras detrás. Cuántas admite Apple en una **no se ha comprobado**: 100 es una elección prudente.
- **Cada aviso, una vez.** Ni 25 errores iguales ni VoiceOver diciendo 25 veces «Añadida a favoritos».
- **Si se apaga la edición o cambia la cuenta a medias,** lo que quedaba por repartir no se da [prueba]. Si se apaga, lo que ya se veía hecho sí se envía; si cambia la cuenta, tampoco.
- **Las repetidas de una playlist no se quitan,** como hasta ahora: la petición de Apple se llevaría todas las copias.

Para saber qué ofrecer, el menú pregunta a la biblioteca por todas en una sola lectura (`librarySelection`): cuáles se pueden quitar, si hay alguna que añadir y si hay favoritas, se hayan visto o no en pantalla. En Release y con la base en disco son 9 ms con 3.050 canciones de una playlist, y menos de 1 ms en las listas de la propia biblioteca, donde solo falta saber las favoritas. La pregunta «¿Eliminar N canciones?» cuenta solo las que se van a quitar: ni los vídeos, ni las de fuera, ni las repetidas; si es una, dice su nombre.

## 4. Rendimiento

En Release, con 3.000 canciones y la ventana entera (1326 × 826): procesador que gasta el hilo principal desde que cambia la selección hasta que está pintada. Carga del Mac, de 2 a 4.

**El ritmo del procesador cambia el resultado casi al doble.** Tras una pausa, a una app en segundo plano le toca un núcleo lento o a medio gas: el mismo trabajo tarda entre 11 y 29 ms. Dándole antes 40 ms de trabajo, las medidas se juntan mucho más. Por eso se dan los dos casos.

| Qué (mediana) | Antes de este arreglo | Ahora |
| --- | --- | --- |
| Elegir las 3.000, procesador despierto | 13,7 ms | **10,8–13,1 ms** |
| Elegir las 3.000, siempre tras una pausa | 18,3–18,5 ms | 17,4–20,3 ms (con una versión intermedia) |
| Elegir las 3.000, alternando los dos casos: las que van tras una pausa | sin medir | 14,7–15,5 ms |
| Soltarlas, procesador despierto | 12,9 ms | 12,2–13,8 ms |
| Elegir una más, la que menos, despierto | 8,4 ms | 3,7 ms |

| Qué | Primera versión | Ahora |
| --- | --- | --- |
| Filas repintadas al elegir las 3.000 | 16 | 16 (las que se ven), sin rehacer lo de dentro |
| Filas repintadas al elegir una más | 16 | 2 |
| Abrir el menú de 3.000, con datos de mentira | 11–12 ms | 11–17 ms |

**Con el procesador a su ritmo cabe en un fotograma de 60 Hz (16,7 ms); si siempre viene de una pausa, en segundo plano, normalmente no (17,4–20,3 ms). En uno de 120 Hz no cabe.** Con la app delante no se ha medido. El autotest comprueba la mediana con el procesador despierto y enseña también la otra; antes miraba la mejor de 20.

De lo que queda, cuatro milisegundos son cambiar el color de los textos de las filas que se ven.

Lo que sobraba, encontrado quitando piezas de una en una:

- Cada fila elegida contaba como la señalada y hacía sus botones: la estrella hueca y los enlaces al artista y al álbum. Ahora solo los lleva la última tocada, igual que «…».
- La estrella y la carátula se rehacían en cada fila para saber un color que ahí no se ve.
- El modificador del teclado, que envuelve la página, miraba lo elegido y la rehacía en cada clic. Ahora lo mira `SelectionFocus`, una vista vacía.
- Al elegir una fila se rehacían sus textos, sus gestos y sus acciones de VoiceOver. Ahora solo el fondo y los colores.
- ⌘A le quitaba los botones a la última tocada para hacerlos en la última de la lista. Ahora se quedan donde estaban.

En la biblioteca, en Debug, con la página de 3.050 canciones abierta y la base de datos en disco:

| Qué | De una en una | Ahora |
| --- | --- | --- |
| Quitar 10: lo que bloquea | 231 ms | 27–81 ms, según la carga (la primera tanda) |
| Quitar 200: veces que se relee la página | 200 | 2 |
| Quitar 200: hasta que ha acabado todo, con un servidor de mentira | sin medir | 2,6–4,7 s, por tandas: la ventana responde entre una y otra |

Y con 300 canciones, según lo que conteste Apple, antes y después de juntar las respuestas:

| Qué | Antes | Ahora |
| --- | --- | --- |
| Quitar 300 sin red: hasta acabar | 18,0 s | 0,45 s |
| Quitar 300 sin red: bloqueos de más de 16 ms | 273 (el peor, 120 ms) | 1 (17 ms) |
| Añadir 300 y que Apple dé sus identificadores: hasta acabar | 27,0 s | 0,50 s |
| Añadir 300: bloqueos de más de 16 ms | 300 (el peor, 107 ms) | 1 (20 ms) |

## 5. Accesibilidad

- Cada fila elegida lleva el rasgo «seleccionada» [prueba].
- Al cambiar cuántas hay se anuncia «5 canciones seleccionadas», «1 canción seleccionada» o «Ninguna canción seleccionada». Al pasar de una fila a otra no, porque ya se oye la fila.
- Cada fila tiene la acción «Añadir a la selección» o «Quitar de la selección», para quien no puede hacer ⌘clic (VoiceOver, Control por voz, Control por botón). Va la última, detrás de las de siempre.
- Todo se puede hacer con el teclado: las órdenes están en el menú Canción.
- Con VoiceOver encendido **no se ha oído**: se ha comprobado qué recibe, no cómo suena.

## 6. Cómo probarlo

```
cd Packages/PrestoKit
swift test --filter "TrackSelectionTests|PageSelectionTests|SelectionMenuTests|SelectionMountedTests|SeveralSongsEditingTests"
PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=selection swift run -c release UIPreview
```

La autoprueba hace los clics con ⌘ y ⇧ dentro del propio evento, en una ventana aparcada fuera de la vista.

## 7. Lo que no se ha comprobado

**31-12-2026:** el primer punto, sí: Apple admite cien por petición y no frena treinta seguidas ([fase-9-prueba-real.md](fase-9-prueba-real.md)).

- Ninguna orden de varias contra la cuenta de verdad: ni cuántas canciones admite Apple en una petición, ni si limita el ritmo al quitar cientos seguidas (va una petición por canción).
- Cómo suena VoiceOver, y Control por voz.
- El menú Canción de la barra con varias elegidas, abierto con el ratón: sus órdenes son las mismas del clic derecho, que sí se ha probado.
- Los tiempos con la app delante.

## 8. Decisiones que conviene validar

- **Reproducir varias** deja solo esas en la cola. **Intro** y el doble clic mantienen la lista entera.
- **Escape** cierra antes los paneles abiertos y solo después suelta lo elegido.
- **⌘A** necesita que la lista tenga el teclado: un clic en ella o Tab, igual que las flechas.
- **Un clic en un hueco** no suelta lo elegido.
- **La estrella hueca y los enlaces** ya solo salen en la última fila tocada y en la que tiene el ratón encima. Con una sola elegida no cambia nada.
- **⌘A no cambia la fila que lleva los botones**, aunque las flechas sigan desde la última.

## 9. Cómo deshacerlo

Los cambios van en commits separados. Para quitar la selección múltiple entera, `git revert` de los de esta rama, del último al primero. Para dejarla y volver a editar de una en una, basta con que `LivePageSource.editLibrary(_:on tracks:in:)` recorra las canciones y llame a la orden de una sola.
