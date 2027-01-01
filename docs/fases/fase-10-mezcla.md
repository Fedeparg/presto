# Fase 10: «Mezcla de tu biblioteca»

Rama `trabajo/fase-10-genius`. Una orden que elige una canción de la biblioteca y sigue con otras que pegan con ella, como el «Genius Shuffle» de Música. Si se repite, sale otra mezcla.

## Qué hace Apple

Según su [guía de Música para Mac](https://support.apple.com/guide/music/use-genius-musbe3694c1b/mac):

- **Genius Shuffle** (menú Controles, ⌥Espacio): elige una canción de la biblioteca y reproduce otras que van con ella. Hace falta tener bastantes canciones.
- **Playlist Genius**: lo mismo a partir de una canción que elige el usuario, guardado como playlist, con «Actualizar» y con el número de canciones a elegir.
- **Genius Mix**: solo está en la [ayuda de iTunes](https://support.apple.com/en-asia/guide/itunes/aside/itnsa0f69510/mac), una lista sin fin por género, hasta doce. La guía de Música ya no la nombra.
- Los parecidos los calcula Apple con datos anónimos de las bibliotecas de sus usuarios.

**No hay API.** En el SDK de macOS, `ShuffleMode` de MusicKit no tiene ese modo; `iTunesLibrary` solo sabe decir si una playlist ya guardada es Genius, y el AppleScript de Música tampoco tiene la orden. Así que se hace a la manera de Presto, y con nombre propio.

## Cómo se llama

**«Library Mix» / «Mezcla de tu biblioteca».** Dice lo que es, y no es de nadie. Otras dos opciones:

- «Smart Shuffle» / «Mezcla inteligente»: se entiende, pero [Smart Shuffle es una función de Spotify](https://newsroom.spotify.com/2023-03-08/smart-shuffle-new-life-spotify-playlists/), que además mete canciones que no son tuyas.
- «Instant Mix» / «Mezcla instantánea»: más corto, pero no dice de dónde salen las canciones.

Cambiarlo es tocar tres textos en cada idioma: `action.libraryMix` y su `.help` en PrestoUI y `mix.title` en AppCore. Una prueba comprueba que el menú y la cola lo llaman igual.

## Dónde está

- **Menú Controles**, detrás de «Anterior», con **⌥Espacio**. No hace falta que suene nada. Escribiendo en un campo de texto, ⌥Espacio sigue escribiendo su espacio.
- **Biblioteca › Canciones**, un botón con una varita en la barra de herramientas, al lado de «Ordenar por». Es la página que enseña la biblioteca entera, que es de donde sale la mezcla; quien busca «ponme algo de lo mío» pasa por ahí. La cápsula no cambia. Las demás páginas tampoco: en un álbum o una playlist parecería que mezcla eso.

La mezcla va en la cola de siempre, con «De Mezcla de tu biblioteca» arriba: se puede reordenar, quitar canciones y volver atrás.

**Sustituye lo que hubiera en la cola y apaga el aleatorio.** Lo primero es lo mismo que al poner un álbum: suena en el acto y lo que estaba a continuación se pierde, sin preguntar. Lo que ya ha sonado sigue en el historial. Lo segundo, no: un álbum respeta el aleatorio si está encendido, y la mezcla lo apaga. Se queda apagado para lo que se ponga después, hasta que se vuelva a encender.

## Con qué se decide

Lo que hay de verdad en la base local, y lo que no:

| Dato | ¿Está? |
| --- | --- |
| Género principal, artista, año de publicación | Sí, si Apple los da |
| Cuándo se añadió | Solo el orden: Apple no da la fecha de una canción |
| Playlists en las que coinciden dos canciones | Sí. En una playlist, una canción puede ir con su número de catálogo y no con el de la biblioteca: se casan por los dos |
| Favoritas y «Sugerir menos» | Solo las que Presto ha visto en pantalla |
| Cuántas veces y cuándo se ha escuchado | **No.** La API no lo da y Presto no lo guarda. Solo se sabe lo que ha sonado con la app abierta |

### Las reglas

**Qué puede entrar.** Lo que está en la biblioteca y Apple deja reproducir. Fuera: vídeos, canciones con «Sugerir menos», las recién añadidas que aún no tienen identificador de Apple y, si hay de sobra, las de menos de un minuto o más de quince.

**La primera** sale al azar, y es más fácil que sea:

- una favorita (lo que más cuenta),
- de un artista del que se guardan muchas canciones,
- que esté en una playlist propia,
- añadida hace poco.

No puede ser ninguna de las que abrieron las últimas 20 mezclas, ni de los artistas que abrieron las 5 últimas. En una biblioteca pequeña puede haber salido ya todo: entonces se repite canción antes que artista, y si no hay bastantes artistas para dejar cinco en medio, al menos no es el de la última vez. Solo se repite si no hay otro. Y tiene que ir bien acompañada: se prueban hasta 12 y se queda la primera con canciones de sobra que peguen con ella.

**Las que siguen** se eligen al azar, y cuanto más pegan con la primera más fácil es que salgan. Lo que suma, de más a menos:

| | Puntos |
| --- | --- |
| Mismo género. Si es otro, cuenta según cuántos artistas de la biblioteca tienen canciones de los dos | 0,45 |
| Están juntas en alguna playlist. Una corta cuenta más que una larga, y las de más de 1.000 no cuentan | 0,35 |
| El mismo artista, o uno que ha cantado con él | 0,20 |
| Años parecidos | 0,15 |
| Añadidas por la misma época | 0,10 |
| Es del gusto del usuario | 0,10 |

A lo que ya salió en las últimas mezclas (200 canciones) o ha sonado desde que se abrió la app se le quitan 0,35 puntos: puede volver a salir, pero le cuesta.

**El orden.** Como mucho tres canciones de cada artista por tanda y cuatro de otros entre dos suyas. Los invitados cuentan, estén en la firma o en el título («feat.»). La misma canción no sale dos veces en una mezcla, aunque esté en un disco, en un recopilatorio y en una reedición: «Tema», «Tema (Remastered 2011)» y «Tema (Deluxe)» son la misma. Un directo, un remix o una versión acústica son otra.

**Cuántas.** 40 y, cuando quedan 5, otras 25 del mismo aire. Si ya no quedan que peguen, sigue con otra canción de la que tirar. No repite ninguna: cuando se han oído todas, se acaba, y ahí entra la reproducción automática si está encendida. Con «Repetir» encendido no añade, porque lo que se ha pedido es dar vueltas a lo que hay.

**Biblioteca pequeña.** Con menos de 40 suenan todas, una vez. Si casi todo es de un artista, sale seguido: no hay otra cosa. Sin ninguna, un aviso, y lo que sonaba sigue sonando.

**Si la primera no llega a sonar**, depende de por qué. Si no está disponible, se pasa a la siguiente sin avisar, hasta tres intentos. Si no contesta o no se ha podido cargar, se prueba solo una más y se avisa: cada una puede tardar 12 segundos en darse por perdida, y entonces lo más fácil es que no sea cosa de la canción (no hay red, o la cuenta está sonando en otro dispositivo).

**El aleatorio se apaga** al poner la mezcla: ya va al azar, y barajarla juntaría a los artistas.

Los pesos están en `LibraryMix.Weight` y los demás números, justo debajo.

## Canciones parecidas según Apple: por ahora, no

- **Emisora de una canción** (la de la reproducción automática): Apple devuelve la emisora, no sus canciones. No se puede cruzar con la biblioteca.
- **Artistas parecidos** (`similar-artists`, en la página de un artista): sí serviría para puntuar, en una petición por mezcla. No está puesto: cambiar la cola después de haberla enseñado sería peor que no hacerlo, así que solo valdría para las 25 siguientes. Si de oído las mezclas de un género grande quedan revueltas, es lo primero que añadiría.

## Cómo está hecho

- `Store/Library/LibraryMixSource.swift`: lee lo justo de cada canción, sin carátulas.
- `AppCore/Player/LibraryMix.swift`: las reglas. Lógica pura, con el azar de fuera.
- `AppCore/Player/LibraryMixer.swift`: lo une con el reproductor y recuerda las últimas mezclas (en `appState`, y se borra al cambiar de cuenta).
- `PlayerCoordinator.playMix`: la cola de siempre y, si quedan pocas, más.

Todo se lee y se elige fuera del hilo principal, y no queda nada en memoria entre una mezcla y otra. No pide nada a Apple.

## Medidas

**Lo que tarda.** Desde que se pide hasta tener la lista, en Release, con 6.000 canciones inventadas, 1.200 artistas, 30 playlists y uno de cada tres títulos con algo entre paréntesis (100 mezclas, sin otra compilación ni otra ventana de prueba a la vez):

| | Mediana |
| --- | --- |
| Leer la biblioteca | 10,7 ms |
| Elegir | 33,4 ms |
| Traer las 40 | 0,4 ms |
| **Total** | **44,6 ms** (la peor, 46,4) |

Sin ningún título con paréntesis, y antes de reconocer las reediciones, eran 26,6 ms. Después queda lo de siempre: lo que tarde Apple en empezar la primera canción. Eso no se ha medido.

`swift build -c release --build-tests -Xswiftc -enable-testing` y `PRESTO_MEASURE=1 swift test -c release -Xswiftc -enable-testing --skip-build --filter LibraryMixerTests/speed`.

**Cómo salen las mezclas.** Con una copia de una biblioteca de verdad, `PRESTO_MIX_DB=/ruta/copia.sqlite swift test --filter LibraryMixTests/figures` hace 200 seguidas y dice, solo en cifras, cuántas canciones son del género de la primera, cuántos artistas hay, si alguno sale seguido y cuántas se repiten de la anterior. Los pesos se han mirado así; los resultados no se guardan aquí, porque son de la biblioteca de una persona.

**En la interfaz.** La parte «menubar» del autotest, con datos inventados y la ventana detrás: la orden está, con ⌥Espacio, y no repite el atajo de otra. Los atajos no se pulsan, porque harían falta la app delante y el foco.

## Accesibilidad

El botón y la orden llevan nombre y descripción, funcionan con el teclado y el aviso de biblioteca vacía va por el mismo camino que los demás, que VoiceOver lee. Sin oírlo con VoiceOver de verdad.

## Sin comprobar

- **Cómo suena.** No se ha reproducido nada: solo el dueño puede decir si las mezclas pegan.
- La app real y ⌥Espacio con la app delante. **Otras apps se quedan con ese atajo en todo el sistema** (es el de fábrica en varios lanzadores y asistentes): si una lo tiene, a Presto no le llega.
- Sin escuchas, y si Presto conoce pocas favoritas, «del gusto del usuario» quiere decir sobre todo «de quien guarda muchas canciones».

## Deshacerlo

`git revert` de los commits de la rama. No hay migración: la única huella es la clave `player.libraryMix` de `appState`.
