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
| `Components/TrackRowView.swift` | La fila mira solo lo que le toca a ella; las elegidas seguidas forman un bloque |
| `Components/SelectionMenu.swift` | El menú de varias |
| `Library/LibraryEditor.swift` y `+Targets.swift` | Las órdenes de la biblioteca, por tandas |

**Del sistema:** `contextMenu`, `Menu`, `onKeyPress`, `onCommand(selectAll:)` (el «Seleccionar todo» del menú Edición), `accessibilityActions`, `UnevenRoundedRectangle`. **Propio:** la lógica de la selección, porque SwiftUI solo la da con `List` y `Table`.

### Los casos raros, copiados de una tabla de verdad

Se le dieron los mismos clics a una `NSTableView`, en una ventana que no se enseña, cinco veces cada caso [prueba]. De ahí salió corregir tres cosas:

- Tras quitar una con ⌘, ⇧clic extiende desde la última de las que quedan, no desde la quitada.
- Al extender, los tramos que se pisan se sueltan enteros.
- ⌘ manda sobre ⇧. Estaba al revés.

Una diferencia: tras ⌘A, ⇧clic extiende desde la primera. La tabla lo hizo unas veces desde la primera y otras desde la última, según lo que se hubiera pulsado antes.

### Si la lista cambia

La selección sigue a las canciones, no a las filas. Las que ya no están se sueltan. No se anuncia, porque no lo ha hecho el usuario.

## 3. La biblioteca

**No hay ninguna escritura nueva.** Son las órdenes que ya existían, con la misma puerta: apagada, no se envía nada y el menú solo ofrece reproducir [prueba].

- **Por tandas de diez.** La primera se ve en el acto; las demás van una por vuelta del bucle principal. La página se relee al principio y al final, no una vez por canción.
- **Una playlist, una petición** con hasta 100 canciones; las demás, en otras detrás. Cuántas admite Apple en una **no se ha comprobado**: 100 es una elección prudente.
- **Cada aviso, una vez.** Ni 25 errores iguales ni VoiceOver diciendo 25 veces «Añadida a favoritos».
- **Si se apaga la edición o cambia la cuenta a medias,** lo que quedaba por repartir no se da. Lo que ya se veía hecho sí se envía.
- **Las repetidas de una playlist no se quitan,** como hasta ahora: la petición de Apple se llevaría todas las copias.

Para saber qué ofrecer, el menú pregunta como mucho por diez canciones (medio milisegundo cada una). Con más, fuera de la biblioteca, ofrece a la vez añadir y quitar, y las que no lo admiten se quedan como están.

## 4. Rendimiento

En Release, con 3.000 canciones y la ventana entera (1326 × 826), desde que cambia la selección hasta que está pintada. El Mac estaba compilando otras cosas a la vez (carga de 20 a 40), así que las cifras son pesimistas.

| Qué | Primera versión | Ahora |
| --- | --- | --- |
| Elegir las 3.000, mediana | 33,5 ms | **16,1–16,4 ms** |
| Elegir las 3.000, la que menos | 29–32 ms | 14,9–15,3 ms |
| Soltarlas, mediana | 28,2 ms | 14,3–14,8 ms |
| Elegir una más, la que menos | 11–13 ms | 9,4–10,5 ms |
| Filas rehechas al elegir las 3.000 | 16 | 16 (las que se ven) |
| Filas rehechas al elegir una más | 16 | 2 |
| Abrir el menú de 3.000 | 11–12 ms | 9–12 ms |

La primera versión se midió con el reloj y la de ahora con el procesador que gasta el hilo principal, que no cuenta esperar turno. Con el reloj, antes de los últimos arreglos, ya eran 16,7–20,7 ms de mediana según la carga.

**Cabe en un fotograma de 60 Hz (16,7 ms) por poco, y no en uno de 120 Hz.** Lo que queda es cambiar el color del texto de las filas que se ven y deshacer los botones de la última tocada: el de «…» es un menú del sistema, y hacerlo cuesta más de la mitad de lo que tarda un clic (de 9 a 4 ms sin él).

Lo que sobraba, encontrado quitando piezas de una en una:

- Cada fila elegida contaba como la señalada y hacía sus botones: la estrella hueca y los enlaces al artista y al álbum. Ahora solo los lleva la última tocada, igual que «…».
- La estrella y la carátula se rehacían en cada fila para saber un color que ahí no se ve.
- El modificador del teclado, que envuelve la página, miraba lo elegido y la rehacía en cada clic. Ahora lo mira `SelectionFocus`, una vista vacía.

En la biblioteca, en Debug, con la página de 3.050 canciones abierta y la base de datos en disco:

| Qué | De una en una | Ahora |
| --- | --- | --- |
| Quitar 10: lo que bloquea | 231 ms | 27–81 ms, según la carga (la primera tanda) |
| Quitar 200: veces que se relee la página | 200 | 2 |
| Quitar 200: hasta que ha acabado todo, con un servidor de mentira | sin medir | 2,6–4,7 s, por tandas: la ventana responde entre una y otra |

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

- Ninguna orden de varias contra la cuenta de verdad: ni cuántas canciones admite Apple en una petición, ni si limita el ritmo al quitar cientos seguidas (va una petición por canción).
- Cómo suena VoiceOver, y Control por voz.
- El menú Canción de la barra con varias elegidas, abierto con el ratón: sus órdenes son las mismas del clic derecho, que sí se ha probado.
- Los tiempos con el Mac en reposo.

## 8. Decisiones que conviene validar

- **Reproducir varias** deja solo esas en la cola. **Intro** y el doble clic mantienen la lista entera.
- **Escape** cierra antes los paneles abiertos y solo después suelta lo elegido.
- **⌘A** necesita que la lista tenga el teclado: un clic en ella o Tab, igual que las flechas.
- **Un clic en un hueco** no suelta lo elegido.
- **La estrella hueca y los enlaces** ya solo salen en la última fila tocada y en la que tiene el ratón encima. Con una sola elegida no cambia nada.

## 9. Cómo deshacerlo

Los cambios van en commits separados. Para quitar la selección múltiple entera, `git revert` de los de esta rama, del último al primero. Para dejarla y volver a editar de una en una, basta con que `LivePageSource.editLibrary(_:on tracks:in:)` recorra las canciones y llame a la orden de una sola.
