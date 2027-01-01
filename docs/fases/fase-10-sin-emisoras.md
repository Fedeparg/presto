# Fase 10: la reproducción automática sigue con canciones, nunca con una emisora

Rama `trabajo/fase-10-sin-emisoras`. Al acabarse la cola con el infinito encendido sonaba la emisora de la última canción, y en una emisora no hay cola, ni «siguiente», ni «anterior» ([en las de canciones](fase-10-emisoras-de-canciones.md), ya sí se puede pasar). Ahora se añaden canciones parecidas al final de la cola, como en Música.

## Qué hace

- **Cuándo.** En cuanto se enciende, por larga que sea la cola: siempre hay 10 por delante, y al sonar una se añade otra. Al acabar la última del usuario, la siguiente ya está: el sistema pasa solo, sin cola nueva. Como son más de las ocho que se le dan al sistema, añadir una no le cambia nada.
- **Dónde.** En su sección, debajo de lo que ha puesto el usuario, con los textos de Música: el símbolo del infinito, «Reproducción automática» y «Se reproducirán similares». Son entradas como las demás: se puede saltar a una, quitarla, moverla y volver atrás.
- **Lo que añade el usuario** con «Añadir a la cola» va delante de ellas. Si lleva una a su parte, o deja algo suyo detrás de alguna, las que quedan por delante cuentan ya como suyas.
- **Apagar el infinito** quita las que no han sonado. Si suena una, sigue hasta que acaba. Al volver a encenderlo son las mismas.
- **Repetir** las quita, porque lo que se pide es dar vueltas a lo que hay; al dejar de repetir vuelven. **Aleatorio** baraja solo lo del usuario.
- **«Borrar»** quita solo lo del usuario, que es a lo que acompaña. Las otras se van apagando el infinito.
- **No se añaden** con una lista a medio llegar, con una tarjeta cargando, con la mezcla de la biblioteca (se alarga sola) ni con una emisora que ha puesto el usuario.
- **Sin repetir** lo que está en la cola, lo que acaba de sonar (200 canciones), lo que ya se ha añadido aunque se haya quitado, ni otra edición de la misma canción. Tampoco salen las de «Sugerir menos».

## De dónde salen

1. **Del catálogo**, con tres lecturas ([API-SIN-DOCUMENTAR.md](../API-SIN-DOCUMENTAR.md)). Se parte de las últimas canciones de la cola, hasta tres de artistas distintos. Se mezclan por turnos las más escuchadas de esos artistas y de nueve parecidos: dos del mismo quedan lo más separadas posible. Llegan unas 200 y se van añadiendo según suenan, así que no se vuelve a preguntar en horas, salvo que cambie lo último que ha puesto el usuario. Cuando se gastan, se parte de las últimas que se han añadido.
2. **De la biblioteca**, con las reglas de la [mezcla](fase-10-mezcla.md), si no hay red, si Apple no contesta en 20 segundos o si las canciones no tienen número de catálogo.
3. Si tampoco hay, la cola se acaba. Se vuelve a intentar con cada canción y una última vez al acabar.

Las canciones que daría la propia emisora se descartaron: solo se podrían pedir con una llamada sin documentar que escribe en la cuenta no se sabe qué.

## Si tardan

Lo que está sonando no espera. Si se acaba la última antes de que lleguen, suenan al llegar, salvo que entretanto se haya elegido otra cosa. «Siguiente» en la última canción la deja sonando y pasa a ellas cuando llegan. Si llegan a menos de dos segundos del final, entran nada más acabar: al sistema no le daría tiempo.

## Dónde está

| Pieza | Dónde |
| --- | --- |
| Cuándo se piden, cuáles valen y lo que sobra | `AppCore/Player/Autoplay.swift` |
| De dónde salen | `AppCore/Player/SimilarSongs.swift` |
| Cuáles de la cola son automáticas | `PlaybackQueue.appendAutoplay`, `removeAutoplay` y `autoplayCount` |
| Cuándo se puede seguir y qué hacer al llegar | `PlayerCoordinator`, «Al acabarse la cola» |
| El título en la lista | `PrestoUI/Queue/QueueLines.swift` |

Que no entre nunca una emisora lo asegura el motor: `appendAutoplay` las descarta. Se ha quitado el camino por el que se seguía con una (`onQueueEnd`, `continueAfterEnd`, `follow`).

## Sin comprobar

Con una cuenta de verdad sonando: que las canciones peguen y que se pase de la última del usuario a la primera sin pausa. En Música se ha visto la sección de la cola, pero no qué hace exactamente al apagar el infinito, al repetir o con «Borrar»: lo de arriba es lo que parece más natural. Música tiene otro botón junto al infinito, que aquí no está.
