# Fase 8: carátulas animadas

> **Desde el 1-1-2027 las tarjetas de álbum no se mueven**, como en Música: solo la carátula del álbum abierto. Las de playlist,
> sí. Lo que se dice y se mide más abajo sobre tarjetas de álbum es de antes de ese cambio.
>
> Se mueven **todas las carátulas de playlist a la vista** que tengan vídeo. Decisión de diseño: primero la
> experiencia y después la optimización. Lo más caro que se ha visto en la app real, una cuadrícula con 15 a la vez, son unos **96 MB más** que
> con las carátulas apagadas (30-12-2026). El tope de 150 MB se retiró ese mismo día: la memoria se mide y se
> ajusta, pero no bloquea. Se apagan con `PRESTO_ANIMATED_ARTWORK=0`.

## Qué hay

| Sitio | Qué se mueve |
|---|---|
| Cabecera de álbum y de playlist | La carátula, si Apple tiene su vídeo. Incluye las mezclas personales y lo de la biblioteca que esté en el catálogo |
| Cabecera de artista | La foto apaisada |
| Tarjetas de playlist | Todas las que estén a la vista y tengan vídeo, a la vez: filas, cuadrículas, biblioteca, «Ver todo» y búsqueda; cuadradas o verticales |
| Tarjetas de álbumes, artistas, emisoras y canciones; carátulas de las listas de canciones y del reproductor | Nada |

- La carátula fija se pinta como siempre, sin esperar. El vídeo aparece encima cuando ya tiene un fotograma.
- Sin sonido y en bucle.
- **Tope de seguridad: 72 vídeos a la vez** (`MotionSettings.defaultMaximumVideos`). No es un límite de diseño: ver «El tope».
  Los que no quepan se quedan con la carátula fija y hacen cola: el hueco es para el que más tiempo lleva esperando sin dejar
  de verse. Pasar a otra app vacía la cola.
- **Al desplazarse no arranca ninguna** hasta que la página lleva 0,2 s quieta, y entonces salen de una en una, cada 60 ms, con el
  fundido de siempre. Las que ya se movían siguen mientras se vean.
- **Only covers that show at least half** (January 2, 2027). Before, 10 % was enough: on Home, a card cut off at the edge of the window cost as much as a whole one.
- **Solo en primer plano.**

## Qué ofrece Apple

Comprobado con peticiones de lectura y con el código de la web de Apple Music.

- El catálogo devuelve `editorialVideo` si se pide con `extend=editorialVideo`. No está en la documentación
  pública de la API: Apple podría cambiarlo. Si desaparece, se queda la carátula fija.
- Cada variante trae una lista HLS sin cifrar, con muchas resoluciones: de 360×360 a 2160×2160 en un álbum
  y de 480×270 a 3840×2160 en un artista. Duran entre 5 y 15 segundos.

| Sitio | La web de Apple usa | Presto usa |
|---|---|---|
| Álbum y playlist | `motionDetailSquare`, `motionDetailTall` | `motionDetailSquare`; si falta, `motionSquareVideo1x1` |
| Artista | `motionArtistFullscreen16x9`, `motionArtistWide16x9` | Las mismas, en ese orden |
| Tarjetas | `motionSquareVideo1x1`, `motionTallVideo3x4`, `motionMediumVideo16x9` | El cuadrado, o `motionTallVideo3x4` si la imagen de la tarjeta es vertical |

No se ha comprobado qué variante pide la app Música del Mac; en las capturas de referencia la cabecera de
artista sí es un vídeo.

### Por qué se pide aparte

| Respuesta | Sin vídeos | Con `extend=editorialVideo` | Petición aparte |
|---|---|---|---|
| Álbum | 67.540 B | 72.784 B | 2 KB |
| Artista | 46.563 B | 53.783 B | 1 KB |
| Playlist | 25.507 B | 27.339 B | 1 KB |
| Novedades | 227.760 B | 590.551 B | — |

Aparte, las páginas no engordan ni cambian de clave de caché, sirve para la biblioteca (que sale de SQLite)
y con el interruptor apagado no hay ni una petición de más. Se guarda siete días, o uno si no había vídeo.

### Cómo se sabe qué tarjetas tienen vídeo

`MotionVideoRepository` junta las carátulas que se ponen a la vista casi a la vez (50 ms) y hace una petición para los álbumes y otra
para las playlists, con hasta **100 identificadores** cada una (con 101, Apple responde 400). Apple solo devuelve las que tienen vídeo.

- Se pregunta después del primer pintado y con la página quieta; la carátula fija no espera a nada.
- La respuesta se guarda por separado para cada carátula, también si no tiene vídeo, con la misma clave que usa su página: al volver, o
  al abrir el álbum, no se pregunta otra vez.
- Irse de la página no corta la consulta: lo que llega queda guardado.
- Sin red o sin sesión se quedan fijas, y no se pregunta nada más en 30 s. No hay reintentos solos: vuelven a probar al
  volver a verse o al volver a la app.
- Comprobado con una cuenta real: también valen para esto las mezclas personales (las cinco de Inicio, en una sola petición).

## Cuándo se mueve y cuándo no

| Situación | Qué hace |
|---|---|
| Sale de pantalla, o la ventana se oculta o se minimiza | Se para al momento y se suelta a los 2 s |
| Otra app delante | Frena en unos 0,4 s hasta pararse. Si a los 5 s sigue así, se funde con la carátula fija y se suelta |
| Se vuelve a Presto | Sigue por donde iba, aunque se hubiera soltado, y arranca igual de suave. Si se va otra vez antes de que se vea el primer fotograma, el punto se conserva |
| La carátula vuelve a verse tras desplazarse | Igual si solo se había apartado un poco; si la página ya la había desmontado, empieza de nuevo |
| «Reducir movimiento», «Atenuar luces intermitentes» o imágenes animadas desactivadas en Accesibilidad | No se reproduce: solo la carátula fija |
| Modo de bajo consumo | Igual |
| Aviso de poca memoria | Se suelta lo primero de todo y no vuelve en 5 minutos |
| «Modo de datos reducidos» en la red | No se descarga |

## Animación

`PRESTO_MOTION_BRAKE` elige cómo se para una carátula al pasar a otra app, para compararlo a ojo:

| Modo | Al irse | Al volver |
|---|---|---|
| `rate` (por defecto) | El vídeo pierde velocidad hasta pararse, en unos 0,4 s | Gana velocidad hasta la normal |
| `fade` | Se funde con la carátula fija y, cuando ya no se ve, se para | Se funde con el vídeo donde se quedó |
| `cut` | Se para en seco en el fotograma que haya | Sigue a velocidad normal |

Los tres paran solo con otra app delante, sueltan el vídeo a los 5 s y no dejan nada en marcha en reposo.

### Frenar un vídeo no es frenar un gráfico

La app Tiempo dibuja sus animaciones: a cualquier velocidad tiene un fotograma para cada instante. Un vídeo solo tiene los
que trae, y `AVPlayer` no inventa otros: a un décimo de velocidad, uno de 30 por segundo enseña 3 y se ve a saltos.
Se notaba a simple vista, y las medidas lo confirman.

Fotogramas por segundo de 105 vídeos de Apple (`FRAME-RATE` de su lista HLS): los 60 de playlist, a 30 (55) o 25 (5); los 38
de álbum, a 30 (15), 29,97 (15), 24 (4) o 23,976 (4); los 7 de artista, entre 23,976 y 30. En una mezcla no se ha leído la
lista: en pantalla cambia unas 3 veces cada 100 ms, lo propio de 30.

La rampa está entera en `MotionRamp`: duración, curva, mínimo de fotogramas por segundo y tamaño del paso.

- **Curva**: `UnitCurve.easeIn`, que cae despacio al principio y rápido al final. La de antes (`.easeOut`) hacía lo contrario
  y pasaba la mayor parte del tiempo donde faltan fotogramas.
- **Corte**: se para en cuanto el siguiente fotograma tardaría más de 1/12 de segundo. Seguir bajando no se vería, o se
  vería como un salto.
- **Arranque**: el camino contrario, empezando ya en una velocidad que dé al menos 12 fotogramas por segundo (0,4 a 30; 0,5 a 24).
- **Duración**: 0,6 s hasta cero, de los que el corte deja unos 0,4. Con 1 s, a 24 fotogramas por segundo, quedan
  dos por debajo del mínimo; con 0,4 s solo hay cinco en total, pocos para notar que frena.

Fotogramas nuevos en cada tramo de 100 ms, medidos con `AVPlayerItemVideoOutput` y vídeos de Apple (una pasada de tres; las
otras dos son parecidas):

| | Rampa anterior, 1 s | Rampa nueva |
|---|---|---|
| Frenar, álbum a 30 | 3 2 2 1 2 0 1 0 0 0 | 4 2 3 1 1 |
| Frenar, artista a 23,976 | 2 2 1 1 1 1 0 0 0 0 | 4 2 1 2 |
| Arrancar, álbum | 0 0 1 0 1 1 2 2 2 3 | 1 2 2 3 3 3 3 3 3 3 |
| Arrancar, artista | 1 0 0 0 1 1 1 2 1 2 | 1 2 2 2 3 2 3 2 2 3 |
| Mayor hueco al frenar (9 pasadas) | de 127 a 268 ms | de 59 a 79 ms |
| Mayor hueco al arrancar (9 pasadas) | de 123 a 374 ms | de 55 a 59 ms |

Con la app real, cinco mezclas en Inicio y pasando de verdad al Finder y de vuelta, unas 150 capturas por segundo de la
ventana dan lo mismo: 64 ms de hueco máximo al frenar y 72 al arrancar.

**Por defecto, `rate`.** Decisión de diseño: frena de forma apreciable y en las capturas no salta. `fade` tarda unos 0,7 s
y cambia el dibujo de todas las tarjetas cada vez que se cambia de app: a medio fundido se ve doble, porque el vídeo y la
carátula fija no coinciden. `cut` es correcto, pero no frena. Juzgado con capturas y tiempos: **falta que
alguien lo mire en movimiento**.

Si algún vídeo no admite velocidades intermedias (`canPlaySlowForward`), usa el fundido. Los tres de Apple probados sí.

### Por qué no se interpolan fotogramas

Mezclar cada par de fotogramas permitiría frenar más despacio. Se descarta:

- `AVVideoComposition` no actúa sobre estos vídeos: con la lista HLS de un álbum, el compositor no se llama ni una vez.
- Con un fichero local sí, y pasar cada fotograma por la app sube su procesador de 17 a 71 ms por segundo y su memoria de 15 a
  25 MB, por vídeo. Es una mezcla mínima, en un programa aparte y con el Mac cargado.
- Hacerlo a mano exigiría sacar los fotogramas del reproductor y pintarlos la app, siempre, para medio segundo al cambiar
  de app. Y mezclar no es interpolar: se vería doble, como el fundido.

El fundido con la carátula fija, a la ida y a la vuelta, es `withAnimation(.smooth)`, sin duración propia. El vídeo
se suelta cuando el sistema avisa de que ha terminado (`completion`). Solo cambia la opacidad.

## Accesibilidad

| Ajuste o función | Qué se hace | API |
|---|---|---|
| Reducir movimiento | Ningún vídeo | `\.accessibilityReduceMotion` |
| Reproducir automáticamente imágenes animadas | Si está apagado, ningún vídeo | `\.accessibilityPlayAnimatedImages` |
| Atenuar luces intermitentes | Ningún vídeo: no se sabe si alguno tiene destellos | `\.accessibilityDimFlashingLights` |
| Aumentar contraste | El nombre del artista pasa de 3:1 a 7:1 sobre el peor fotograma posible, uno blanco | `\.colorSchemeContrast` |
| VoiceOver | La carátula de álbum o playlist se lee «Carátula de X», con vídeo o sin él. El vídeo está oculto y no recibe el foco ni los clics | `accessibilityLabel`, `accessibilityHidden` |

- macOS no tiene un ajuste propio de reproducción automática de **vídeo**: no aparece en el SDK (en iOS sí
  existe). Se usa el de imágenes animadas, que es el que ofrece SwiftUI.
- El oscurecido detrás del nombre del artista crece con el texto, así que vale con dos líneas o con letra mayor.
- La foto del artista no lleva etiqueta: el nombre va encima y ya se lee como cabecera.

## Decisiones que protegen la memoria

- **La resolución más pequeña que se ve bien**: cubre al menos el 85 % del ancho y del alto del hueco y nunca pasa
  de 1024×576. En Retina la carátula de 270 puntos usa 486×486 y se ve nítida; la cabecera de artista se
  amplía bastante y queda algo más blanda que la foto fija.
- Solo lo que está a la vista, nada de precargar y soltarlo al dejar de verse.
- `AVPlayer` que vuelve al principio en vez de `AVPlayerLooper`: el segundo volvía a descargar en cada vuelta ([medido](#la-descarga-que-no-paraba)).

### El tope

Con todas las tarjetas con vídeo, en la interfaz de prueba (`PRESTO_SELFTEST_ONLY=motion-count`), a la vista hay:

| Ventana | Inicio | Novedades | Cuadrícula |
|---|---|---|---|
| 1326×900 | 10 | 18 | 20 |
| Pantalla completa de este portátil, 1512×982 | 19 | 21 | 24 |
| 2560×950 (más alto no cabe en esta pantalla) | 30 | 36 | 44 |

En un monitor de 2560×1440 caben once columnas y seis filas: **66**, calculado con las medidas de la página (la misma cuenta da los 44 de la tabla), no visto. El tope es 72,
eso y un margen. Un programa aparte ha movido 72 y 120 a la vez en este Mac sin errores. En un monitor mayor, las que pasen
de 72 esperan en la cola.

## Tarjetas normales

Decisión de diseño: se mueven todas las visibles, y el tope de ocho sube. Primero la experiencia; después se optimiza.

**Cuántas tienen vídeo** (30-12-2026, peticiones de solo lectura):

| Dónde | Playlists | Álbumes |
|---|---|---|
| Inicio (sin contar mezclas) | 35 de 38 | 12 de 115 |
| Novedades | 123 de 126 | 24 de 100 |
| Una biblioteca real | La mayoría de las de Apple | Uno de cada diez |

Se verá, por tanto, una fila de álbumes con una o dos moviéndose y una de playlists con todas.

**Red.** Un vídeo de tarjeta suele pesar unos 0,4 MB.

Cinco minutos en la app real, sin música, antes y después de [cortar la descarga continua](#la-descarga-que-no-paraba). MB de red:

| Página abierta por primera vez | Vídeos | Primer minuto, antes | Minutos 2 a 5, antes | Primer minuto, después | Minutos 2 a 5, después |
|---|---|---|---|---|---|
| Novedades | 9 | 8,9 | **13,7** (59 KB por segundo) | 7,2 | **0** |
| Cuadrícula de playlists | 15 | 6,5 | 0 | 6,5 | 0 |
| Inicio | 6 antes, 5 después | 4,0 | 0 | 3,7 | 0 |

Después, todo lo que se baja está ya a los 15 s. En Inicio había un vídeo menos la segunda vez. La
ventana estaba tapada por otra y `MotionCheck` la contaba como visible; en las 60 muestras de cada página todos los vídeos
estaban en marcha y avanzando. Sin eso, la app los para, como debe: cero vídeos y 42 MB en cinco minutos. Procesador, en ms por segundo de
la app y del decodificador: Novedades 149+162 antes y 153+171 después; cuadrícula 183+210 y 183+201.

### La descarga que no paraba

**Causa.** Se aisló con un vídeo en bucle y un servidor local que apunta cada petición; con los de Apple, el registro del
reproductor da los mismos bytes. Con 2 s de búfer por delante, `AVPlayer` también tira lo que ha dejado atrás: al acabar uno
de 40 s le quedaba del segundo 5 al 40. Al volver al principio no lo tenía, y a partir de ahí volvía a pedir los catorce trozos, en
cada vuelta. No era la lista, que se pide una vez, ni un cambio de variante. De 7 a 23 s no se tira nada y se pide todo una vez.

| Vídeo de 40 s, tres vueltas | Peticiones de vídeo | Bajado |
|---|---|---|
| Búfer de 2 s (como estaba) | 42 | 4,5 MB |
| Búfer de 2 s, con descarga en pausa permitida | 42 | 4,5 MB |
| Búfer de 20, 40 o 60 s, o automático | 14 | 1,5 MB |
| Automático, con un vídeo de 120 s | Vuelve a pedir | Automático no garantiza nada con los largos |
| Búfer igual a la duración, con uno de 120 s | 42, los que tiene | Una sola vez |
| `AVPlayerLooper` | Pide todo en cada vuelta, también con los cortos | 13 vueltas de uno de 10 s: 3,9 MB en vez de 0,3 |

Sin `automaticallyWaitsToMinimizeStalling` el vídeo no llegó a dar una vuelta. `AVPlayerLooper`, además, engaña: el registro del
reproductor da casi cero desde la segunda vuelta, y el servidor ve las peticiones.

**Remedio.** A los 10 s de verlo, `MotionPlayer` pide un búfer tan largo como el vídeo, y el reproductor lo conserva entero. Antes no,
para que quien pasa de largo no baje un vídeo que no va a ver. En una cabecera de 768 px y 40 s eran 9 MB en cada vuelta; ahora,
9 MB una vez. La prueba «Cada trozo se pide una sola vez» lo comprueba con un servidor que cuenta.

**Memoria.** El búfer completo no sale caro. El peor caso, quince vídeos de 40 s a la vez en un programa aparte: 99 MB, frente a
entre 68 y 88 con el búfer corto, y 44 a los 3 s de soltarlos. En la app real, una medida de
cada: Novedades crece 5 MB del segundo 5 al minuto 5 antes, y 6 después; la cuadrícula, 9 antes y 17 después, con un salto de 10 MB al
minuto cuatro que no coincide con ninguna descarga y sin explicar. La memoria de partida cambia hasta unos 20 MB de un arranque a
otro, así que los totales no se pueden comparar entre sí. Se suelta con el
reproductor, como antes: al dejar de verse la carátula, al tapar la ventana o al pasar a otra app.

**Por qué no en disco.** Para esto no hace falta. Solo ahorraría al volver a una página, porque al soltar un vídeo se pierde lo bajado.
El servidor de Apple marca los vídeos como `Cache-Control: private`: no prohíbe que los guarde el propio usuario, pero no dice por
cuánto tiempo. No se han leído las condiciones de uso de Apple para este caso.

**Para la tanda de optimización**, sin hacer nada de esto ahora. De más a menos ahorro por lo que se perdería:

1. **Guardar los vídeos en disco.** Ahorra red al volver a una página. No se nota en nada más.
2. Tarjetas grandes de Inicio a 360×360 en vez de 456×456: unos 3 MB menos por vídeo (estimado), algo más blandas.
3. Soltar antes de 2 s lo que sale de la vista al desplazarse mucho.
4. Bajar el tope: con 12 en vez de 15, unos 15 MB menos; con 8, unos 40. Quedarían tarjetas quietas junto a otras en marcha.
5. Mover los álbumes y playlists normales solo con el ratón encima, y siempre las mezclas y las cabeceras.

## AppKit que queda en esta pieza

| Qué | Dónde | Motivo | Cifra (orientativa) |
|---|---|---|---|
| `NSViewRepresentable` con `AVPlayerLayer` | `AnimatedArtwork.swift`, solo la capa | SwiftUI no tiene equivalente: `VideoPlayer` siempre lleva controles y no se pueden quitar | 18 MB, frente a 20,5 MB con `VideoPlayer` |
| `NSImage` en las carátulas fijas (ya estaba) | `ArtworkView.swift`, `ArtworkPipeline.swift` | Es el tipo que entrega Nuke en macOS; se pinta con `Image(nsImage:)`, de SwiftUI | Sin medir |
| `Color(nsColor: .windowBackgroundColor)` (ya estaba) | `ArtworkView.swift` | Color del sistema para el hueco sin imagen | No procede |

El fundido, los estados, la visibilidad y el ciclo de vida son SwiftUI. Las carátulas fijas no usan vistas
de AppKit. **Nuke** es de terceros: el equivalente de Apple es `AsyncImage`, y no se ha sustituido ni comparado.
Recomendación: decidirlo con una medición de memoria y desplazamiento, no antes.

## Memoria

### Con todas las tarjetas

App real el 30-12-2026, **sin música**, ventana de 1326×826, una pasada por caso, con otras compilaciones en marcha.

| MB | Vídeos | App | Decodificador | Suma | Procesador, ms/s (app + decodificador) |
|---|---|---|---|---|---|
| Inicio | 6 | 57 | 43 | **100** | 83 + 83 |
| Novedades | 9 | 65 | 55 | **120** | 115 + 120 |
| Álbumes de la biblioteca | 2 | 48 | 14 | **62** | 32 + 27 |
| Cuadrícula de playlists, 8 | 8 | 57 | 41 | **98** | 100 + 110 |
| Cuadrícula de playlists, 12 | 12 | 64 | 60 | **124** | 155 + 184 |
| Cuadrícula de playlists, todas | 15 | 68 | 70 | **138** | 156 + 175 |
| Novedades, apagadas | 0 | 43 | 0 | 43 | 1 |
| Cuadrícula, apagadas | 0 | 42 | 0 | 42 | 1 |
| Inicio, apagadas | 0 | 41 | 0 | 41 | 7 |
| Álbumes de la biblioteca, apagadas | 0 | 40 | 0 | 40 | 2 |

- Con tope 16 se mueven las mismas 15: no se ven más. No se ha encontrado en la app real una página con más de 15 a la vista en esa ventana.
- **La variante pequeña ahorra:** una tarjeta usa 360×360, la menor que ofrece Apple, y el decodificador gasta unos 5 MB por
  vídeo, frente a los 7-8 de las mezclas grandes (456×456), los 11 de un álbum (486×486) y los 20 de un artista (1024×576).
- En la interfaz de prueba, con 24 en marcha: 95 MB la app y 82 el decodificador. Con 44, 127 y 158. El decodificador varía
  mucho de una vez a otra: con 36 ha dado 126 y 234.
- Al salir de la página, el decodificador baja a 4 MB a los 8 s (17 al salir de Inicio, aún soltando).
- Desplazarse por una cuadrícula de 800 con todas las tarjetas con vídeo cuesta entre 0 y 1 ms más por paso que sin ninguna (mediana de
  2,8-3,5 a 3,5-3,6 ms; el peor paso, de 13-16 a 17-18). Orientativo: interfaz de prueba, Mac cargado, dos o tres pasadas.
- El procesador es orientativo. La cuenta no es solo de memoria: **15 vídeos ocupan un tercio de un núcleo**
  mientras se miran. En reposo, sin vídeos o con otra app delante, nada.

### Con música, antes de mover las tarjetas normales

App real el 30-12-2026, con la canción más reciente del historial sonando. Una pasada por caso y con otras compilaciones en
marcha. El decodificador es un proceso del sistema (`VTDecoderXPCService`): mirar solo la app engaña.

| MB | App | Decodificador | App + decodificador | Audio |
|---|---|---|---|---|
| Inicio, 5 mezclas (456×456) | 57 | 39 | **96** | 69 |
| Inicio, apagadas | 45 | 0 | 45 | 64 |
| Álbum (486×486) | 41 | 11 | **52** | 68 |
| Álbum, apagadas | 38 | 0 | 38 | 76 |
| Artista (1024×576) | 45 | 20 | **65** | 144 |
| Artista, apagadas | 40 | 0 | 40 | 57 |

- Cada vídeo costaba unos 10 MB en Inicio, 14 en un álbum y 25 en un artista.
- **Se suelta:** 8 s después de salir de la página el decodificador queda en 3-4 MB, y la app entre 46 y 53, frente a 44-49 con
  las carátulas apagadas.
- **Lo de la biblioteca también se anima**, sin música: un álbum guardado, 38 MB la app y 10 el decodificador; una playlist
  guardada, 41 y 10.
- El proceso de audio va por su cuenta (de 57 a 144 MB, también con las carátulas apagadas hasta 88): no sirve para comparar.

En la interfaz de prueba, con cuatro vídeos en Inicio (orientativo): 92 MB la app y 32 el decodificador si solo se prueba esto;
137 y 34 al final del autotest entero.
Un programa con un solo reproductor gastaba 18 MB a 486×486 y 30 a 1024×576.

## Pendiente de medir

La medición se lanza desde la carpeta del proyecto, con `Scripts/build.sh Release` ya hecho y el Mac silenciado, y se cierra sola:

```
open -n -W build/Build/Products/Release/Presto.app --env PRESTO_ROUTE=home --env PRESTO_MOTION_PLAY=1 --env PRESTO_MOTION_CHECK=/tmp/inicio.json
```

1. [ ] Repetir la tabla con el Mac tranquilo y varias pasadas. Con música, **una sola copia de Presto a la vez**: Apple
   limita los dispositivos que suenan a la vez con una cuenta, y varias pruebas simultáneas cuentan como varios.
2. [ ] Lo que queda ocupado después de muchas páginas seguidas.
3. [ ] Procesador en reposo y desplazamiento en Inicio, antes y después.
4. [ ] `NSImage` y Nuke frente a `AsyncImage`.

## Sin comprobar

- **El acabado del frenado en movimiento.** Se han visto capturas muy seguidas y tiempos, no la animación.
- Con otra ventana de Presto delante, la principal también deja de estar activa y debería frenar igual.
- Una tarjeta con imagen vertical en la app real: no había ninguna en la cuenta usada.
- Más de 15 vídeos a la vez en la app real, y el tope de 72 en un monitor grande.
- Cómo se ven tantas a la vez en movimiento, y el arranque escalonado: hay capturas y tiempos.
- La batería.
- «Reducir movimiento», bajo consumo, «Aumentar contraste» y los demás ajustes activados de verdad en el sistema.
- «Atenuar luces intermitentes» encendido en el sistema: las pruebas comprueban que se lee ese ajuste y no otro, y que
  si vale verdadero no hay vídeo.
- VoiceOver de viva voz: se ha leído lo que la app le ofrece, no se ha escuchado.
- «Modo de datos reducidos»: se le pide al sistema que no descargue, sin prueba automática.

## Cómo se prueba

- `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=motion swift run -c release UIPreview`: con un vídeo generado en local,
  comprueba que se mueve, que vuelve a empezar, que se suelta, que un fundido se puede interrumpir y lo que
  encuentra VoiceOver (esto último se salta, avisando, si se está en otro escritorio).
- `swift test`: elección de resolución, cuándo se para, interruptor, caché y de dónde sale cada vídeo,
  lectura de una lista HLS inventada, la consulta por lotes, el arranque escalonado, qué tarjetas están a la vista, frenado, y que los ajustes del sistema lleguen a una carátula montada en una
  ventana que nunca se enseña. 8 de las pruebas del paquete se saltan siempre: 7 que
  preguntan a Apple de verdad y `fullCache`, de SQLite.
- `PRESTO_MOTION_MAXIMUM=8`: otro tope, para medir. `PRESTO_PREVIEW_MOTION=all`: en la interfaz de prueba, todas las tarjetas con vídeo.
- `PRESTO_MOTION_SWITCH=1` con `PRESTO_MOTION_CHECK=/ruta.json`: en la app real, pasa al Finder y vuelve con cada modo, minimiza
  y oculta, y deja las capturas en una carpeta al lado. **Pone ventanas delante.**

## Cómo deshacerlo

- Sin tocar código: `PRESTO_ANIMATED_ARTWORK=0`.
- Un solo sitio: quitar la línea `.animatedArtwork(…)` de `DetailPage.swift`, `ArtistPage.swift` o `CardViews.swift`.
- Todo: `git revert` de los commits de `trabajo/fase-8-caratulas`.

## Cambios tras la verificación

Quinta ronda:

- **Los vídeos de más de unos 35 s se bajaban otra vez en cada vuelta.** Ver [la descarga que no paraba](#la-descarga-que-no-paraba).
- `MotionCheck` puede medir varios minutos (`PRESTO_MOTION_SAMPLES`), y con la ventana tapada por otra: antes daba cero vídeos.

Cuarta ronda, decisión de diseño: se mueven también las tarjetas normales. El tope pasa de 8 a 72.

- La fila que asoma en el margen de la barra del reproductor no se movía: SwiftUI no cuenta ese margen como visible.

Tercera ronda, tras una segunda verificación independiente:

- **Un vídeo podía acelerar con la app detrás**, si se volvía y se iba tan seguido que la tarea de acelerar aún no había empezado.
- **Se perdía por dónde iba** al irse otra vez antes del primer fotograma.
- **Se podía perder un sitio de los ocho** si un arranque interrumpía a otro y no encontraba vídeo.
- Los huecos se dan por orden de llegada.
- Las mezclas se mueven en cualquier fila. Las verticales no se movían porque su rama de la tarjeta no llevaba el modificador; el
  vídeo no llega con la página, se pide igual que el de las demás.
- Rampa rediseñada y tres modos de frenado.
- Pruebas de la capa que cambia de reproductor, de la ventana tapada (del aviso del sistema al vídeo parado) y de la lectura de
  «Atenuar luces intermitentes».
- Decía que saber qué tarjetas tienen vídeo exigía una petición por cada una: no es así.

Primera ronda.

Decisiones de diseño:

- Se mueven a la vez todas las mezclas a la vista, y no solo la del ratón. El límite pasa de uno a ocho vídeos.
- Solo en primer plano, con frenado y arranque suaves. Antes seguían 10 s con otra app delante.

Fallos que encontró una revisión independiente:

- **El aviso de bajo consumo se perdía** si llegaba sin ninguna carátula animada en pantalla. Lo escuchaba la vista;
  ahora, `MotionSettings`.
- **Nada probaba que los ajustes del sistema llegaran a la decisión.** Ahora se leen en un solo sitio
  (`EnvironmentValues.motionAccessibility`) y hay pruebas con la vista montada. El autotest manda el aviso de energía
  real en vez de llamar a la función.
- **Un vídeo sin imagen podía quedarse cargado** si la espera de 15 s se interrumpía y se reanudaba.
- El vídeo tapaba el borde de la carátula: ahora va por encima.
- Faltaban aquí las medidas menos favorables, y las cifras por vídeo no cuadraban entre sí.
