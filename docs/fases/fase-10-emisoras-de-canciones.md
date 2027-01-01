# Fase 10: las emisoras de canciones se pueden pasar

Rama `trabajo/fase-10-emisoras-de-canciones`. Reproducir un artista pone su emisora, como en Música, pero Presto la enseñaba como una emisión en directo: el nombre de la emisora, «EN DIRECTO», sin progreso y sin «siguiente».

## La causa

- `PlayableMapper.nowPlaying` daba por directa cualquier emisora (`isLive: isStation`), y `PlayableMapper.station` tiraba el dato del catálogo.
- En el motor, «siguiente» solo se movía por la cola de Presto, donde una emisora es una única entrada. La posición, la duración y los saltos dentro de la canción estaban cortados para todas.

## Las clases de emisora

| | De dónde se sabe | Qué se ve |
| --- | --- | --- |
| En directo | `isLive` del catálogo | Como antes |
| De canciones (artista, canción, «Tu emisora») | `isLive` es falso y el sistema enseña una canción | La canción, como cualquier otra |
| Episodio | `isLive` es falso y no hay canción | El nombre de la emisora, sin «EN DIRECTO», sin progreso ni «siguiente» |
| Sin el dato | Lo que enseñe el sistema al sonar | Con una canción, de canciones; si no, en directo |

Las tres listas de campos de las peticiones (`Endpoints.swift`) ya piden `isLive`, y las demás llegan enteras. Solo falta en una tarjeta que no traiga con qué reproducirse.

## Qué hace una de canciones

- **Enseña** título, artista, álbum y carátula de la que suena, con su duración y su progreso. Si el sistema da una carátula que solo sabe abrir él, se pide una vez al catálogo por su número; mientras tanto se ve la de la emisora.
- **Siguiente** pide un salto al sistema sobre la cola que ya tiene (`skipToNextEntry`). No se pone otra cola ni se cambia la que hay. Si el sistema ya dice cuál viene, título y carátula cambian con el clic; si no, en cuanto lo diga.
- **Anterior** vuelve al principio; en los primeros 3 segundos, a la de antes si el sistema aún la tiene.
- **Lo demás** es lo de cualquier canción: moverse, letra, favorita, menú «…», ⌘→ y ⌘←, el minirreproductor y la pantalla completa. Aleatorio y repetir salen apagados. «Repetir una» de antes no se le aplica, que la dejaría en la primera.
- **Las teclas multimedia** las atiende el sistema. Presto recoge el cambio.
- **El panel de la cola** dice de qué emisora sale. No lista lo que viene: en la cola del sistema solo suele haber una más, y no se puede quitar, mover ni elegir.

## Si no deja pasar

Apple no documenta ningún límite de saltos ni qué error daría `skipToNextEntry`. Los 6 por hora que se encuentran son de 2015 y para quien no está suscrito; en los textos de Música de macOS no hay ninguno sobre ese límite. Por si acaso, el botón nunca se queda mudo:

- Si el sistema lo rechaza, o lo acepta y a los 4 segundos sigue en la misma, sale un aviso y la barra vuelve a la que suena. La música no se corta.
- Varios clics seguidos se piden de uno en uno, y cuentan todos.
- Saltar desde la última entrada acaba la reproducción (eso sí está documentado). Si Apple aún no ha puesto la siguiente, se espera hasta 3 segundos; después se pide igual.

## La «entrada inesperada»

Al prepararla, el sistema puede quejarse de que la primera entrada no es la que se le dio. En una emisora eso es lo normal: Apple la cambia por su primera canción. Por eso:

- Si ya enseña una canción de la emisora, está cargada: no se pone otra cola, que empezaría con otra canción. Solo se le pide sonar.
- Si no la enseña, se esperan 3 segundos antes de pedirla otra vez, y no los 0,5 o 1,5 de una canción.
- Después de la queja, la orden de sonar que sigue a un salto va suelta, como con las canciones ([fase 2](fase-2-reproductor.md)).

Recién puesta la emisora, el sistema puede enseñar todavía lo que sonaba antes: durante 2 segundos no se toma por una canción suya.

## Dónde está

| Pieza | Dónde |
| --- | --- |
| Qué suena y cómo se pasa | `Engine/StationPlayback.swift` |
| Su sitio en el motor | `PlayerEngine`, «Emisoras» |
| La canción de una entrada del sistema | `StationEntry.init(_:)`, en `PlayerBackend.swift` |
| Cómo se enseña | `PlayableMapper.nowPlaying` y `stationQueue`; `NowPlaying.isStation`, `hasSong` y `hasNeighbors` |

Mientras un salto no contesta tampoco se cambia la cola que se ponga después (`jumpsOut`), como con los de las canciones.

## Sin comprobar

No se ha puesto ninguna emisora: todo está probado con un reproductor de mentira. Falta ver con el de verdad:

- que la entrada que suena trae la canción (`item`), su duración y una carátula de la web;
- que enseña la siguiente antes de saltar, y cuánto tarda en cambiar;
- qué hace Música con «anterior», con moverse por la canción y con el panel de la cola en una emisora: aquí se ha hecho como con cualquier canción.
