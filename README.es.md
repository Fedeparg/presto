<div align="center">

<img src="docs/assets/icono.png" alt="Icono de Presto" width="160">

# Presto

**Apple Music en tu Mac, sin la espera ni el peso.**

En música, *presto* quiere decir muy rápido. Es un cliente nativo que funciona como la app Música,<br>se abre antes y usa menos memoria.

| | Música | Presto 0.2 |
| :-- | --: | --: |
| Ventana en pantalla | 1,07 s | **0,73 s** |
| Termina de abrirse | 3,0 s | **0,8 s** |
| Memoria tras un minuto en Inicio | 270 MB | **130 MB** |

<sub>Medianas en un MacBook Pro con M1 Pro, 2 de enero de 2027, sin nada sonando. [Cómo se ha medido](#rendimiento)</sub>

**[Descargar Presto 0.2.1](https://github.com/Fedeparg/presto/releases/download/v0.2.1/Presto-0.2.1.zip)** · [Cómo abrirlo la primera vez](#instalar) · [Novedades](CHANGELOG.md) (en inglés)

Un proyecto independiente: ni hecho, ni patrocinado, ni aprobado por Apple. Hace falta tu propia suscripción a Apple Music.

[English](README.md) · Español

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-555555)
![Swift 6](https://img.shields.io/badge/Swift-6-555555)
[![Licencia MIT](https://img.shields.io/badge/Licencia-MIT-555555)](LICENSE)
[![Versión 0.2.1 beta](https://img.shields.io/badge/Versi%C3%B3n-0.2.1_beta-555555)](CHANGELOG.md)

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/home-dark.png"><img src="docs/assets/capturas/es/home-light.png" alt="La página de Inicio en Presto"></picture>

</div>

> **Presto 0.2 es una beta, en desarrollo temprano.** Tiene cosas por pulir.
> El proyecto está abierto a sugerencias: [abre una incidencia](../../issues) con ideas, fallos o comparaciones con Música.

## Por qué Presto

Si conoces la app Música, ya conoces Presto: los mismos sitios, los mismos gestos, el aspecto de una app de Mac. Lo que cambia es lo
que cuesta usarla. **La velocidad y la memoria van antes que las funciones nuevas**, y hay una regla para eso: cuando algo que haces
tarda más de 150 ms en verse, se mide por dentro y se trabaja para bajarlo.

- **Empieza por tu disco.** Lo que ya has visto está guardado en tu Mac, y tu biblioteca es una base de datos local. La página sale
  primero y la red llega después.
- **Se prepara antes del clic.** Al posar el ratón en una canción, un álbum o el botón de la cola, lo deja listo.
- **Dibuja lo que se ve.** Las listas largas no montan las filas que quedan fuera de la vista.
- **Volver no es empezar de nuevo.** La página de la que vienes se queda lista en vez de montarse otra vez.
- **Es nativa de arriba abajo.** Swift, SwiftUI y MusicKit, el framework de Apple. No es un navegador metido en una ventana: la única
  vista web es la que enseña los videoclips, porque MusicKit no tiene vídeo en el Mac.

No hace todo lo que hace Música: mira [qué le falta](#qué-no-hace).

## Rendimiento

Medido el 2 de enero de 2027 contra la app Música, en un solo Mac: un MacBook Pro con M1 Pro y 32 GB, con macOS 27.3.1. Las dos
abiertas en Inicio, con la misma cuenta y nada sonando. La ventana de Música era más alta (1238 × 949 puntos, contra 1218 × 629).
Medianas; menos es mejor en todas las filas.

| | Música | Presto 0.2 |
| --- | --- | --- |
| Ventana en pantalla, con la app cerrada desde hace un rato | 1071 ms | **730 ms** |
| Hasta que se calma el trabajo de abrirse, igual | 3021 ms | **845 ms** |
| Ventana en pantalla, recién cerrada la app | 1081 ms | **739 ms** |
| Memoria al cabo de un minuto, app y procesos propios | 270 MB | **130 MB** |
| Memoria tras un rato delante en Inicio, igual | 229 MB | **190 MB** |
| Procesador en reposo, detrás de otra app (% de un núcleo) | 0,14 | **0,02** |
| Procesador, la misma playlist abierta con la carátula en movimiento (% de un núcleo) | 7,3 | **4,1** |
| Tamaño en disco | 62,8 MB | **35,9 MB** |

- **Lo que gasta procesador en reposo son las ilustraciones dinámicas**, en las dos apps: alrededor de un 5 % de un núcleo por cada una en Inicio. Sin nada
  que se mueva, las dos se quedan por debajo de 0,2. Presto solo mueve una mientras se vea al menos la mitad, y se apagan en Ajustes. Esa fila sale de un
  solo tramo por app, 60 segundos de Música y 30 de Presto, y cuenta la app y la decodificación. macOS también trabaja para pintarlas: 13,5 con Música y 11,7 con Presto.
- **Contra la 0.1:** la ventana tarda más o menos lo mismo en salir. Presto gasta ahora más memoria desde el principio (la 0.1, 66 MB tras un minuto), porque
  prepara el reproductor y la copia de tu biblioteca de Apple antes de la primera canción.
- Las filas de arranque salen de 8 a 10 pasadas por app; las de memoria y reposo, de solo 4 o 5. Son de justo antes de dejar quietas las ilustraciones que se ven menos de la mitad. «Ventana» no es lo mismo que «contenido».
- Música hace cosas que Presto no, como archivos locales, dispositivos y compras, y parte de su código va dentro de macOS.
- **Sin medir:** abrir un álbum, buscar o volver a una página comparado con Música, y la memoria con música sonando.

El método y las tablas completas están en [docs/COMPARATIVA.md](docs/COMPARATIVA.md), y las mediciones hechas durante el desarrollo, en
[docs/MEDICIONES.md](docs/MEDICIONES.md).

## Cómo se ve

<table>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/album-dark.png"><img src="docs/assets/capturas/es/album-light.png" alt="La página de un álbum con sus canciones"></picture><br><sub>Álbum</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/artist-dark.png"><img src="docs/assets/capturas/es/artist-light.png" alt="La página de un artista"></picture><br><sub>Artista</sub></td>
</tr>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/lyrics-dark.png"><img src="docs/assets/capturas/es/lyrics-light.png" alt="El panel de la letra junto a un álbum"></picture><br><sub>Letra sincronizada</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/queue-dark.png"><img src="docs/assets/capturas/es/queue-light.png" alt="El panel de la cola, con lo que suena a continuación"></picture><br><sub>Cola</sub></td>
</tr>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/search-dark.png"><img src="docs/assets/capturas/es/search-light.png" alt="Resultados de búsqueda en Apple Music"></picture><br><sub>Búsqueda</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/library-dark.png"><img src="docs/assets/capturas/es/library-light.png" alt="Los álbumes de la biblioteca"></picture><br><sub>Biblioteca</sub></td>
</tr>
</table>

<table><tr>
<td width="67%" valign="top"><img src="docs/assets/capturas/es/lyrics-full-dark.png" alt="La letra a ventana completa"><br><sub>Letra a ventana completa</sub></td>
<td width="33%" valign="top"><img src="docs/assets/capturas/es/mini-dark.png" alt="El minirreproductor con la letra"><br><sub>Minirreproductor</sub></td>
</tr></table>

<sub>Los artistas, discos, carátulas y letras de estas capturas son inventados: los dibuja el propio Presto. Menos las dos últimas, siguen el tema claro u oscuro de GitHub.</sub>

## Qué hace

- **Catálogo:** Inicio, Novedades, Radio y páginas de álbum, playlist y artista, con un punto junto a las canciones populares de un álbum, y conciertos cerca de ti si los activas.
- **Tu biblioteca:** canciones, álbumes, artistas, playlists y videoclips, en una base de datos local para que se abran sin esperar a la
  red. Puedes ordenar una lista, buscar en la página que estás viendo y elegir varias canciones a la vez.
- **Búsqueda** en todo Apple Music o solo en tu biblioteca.
- **Reproductor:** cola con historial, aleatorio, repetir, volumen y radio en directo. También tiene reproducción automática, para cuando se
  acaba la cola, y un fundido entre canciones experimental, los dos apagados hasta que los enciendas. «Mezcla de tu biblioteca» elige canciones tuyas que pegan entre sí.
- **Letra sincronizada** que se rellena poco a poco, palabra a palabra cuando Apple da esos tiempos, con traducción y pronunciación
  cuando las tiene. En un panel o a ventana completa.
- **Ilustraciones dinámicas** en los álbumes, playlists y artistas que las tienen.
- **Videoclips** en su propia ventana.
- **Ahora suena**, sobre la página o en su propia ventana, y un **minirreproductor** con su letra y su cola.
- **Edición de la biblioteca:** añadir y quitar música, favoritos, Sugerir menos, fijados, carpetas de playlists; crear, renombrar, reordenar y
  borrar playlists; arrastrar y soltar. **Viene encendida, y los cambios llegan a tu cuenta de Apple Music y a todos tus dispositivos.** Se puede
  apagar en Ajustes.
- **Obtener información** de canciones, álbumes, playlists y videoclips, con los créditos de las canciones, y emisoras creadas a partir de una canción o un artista.
- **Ajustes:** cuenta, tamaño del texto, ilustraciones dinámicas, fundido, conciertos, cambios en la biblioteca, actualizaciones y qué ventanas se quedan delante.
- **Accesibilidad:** etiquetas y acciones para VoiceOver, control con el teclado, tamaño de texto ajustable, Reducir movimiento.
- **Inglés y español**, según el idioma del sistema.

### Hasta dónde está probado

Presto se ha probado en **un solo Mac, con una sola cuenta, en macOS 27.3**. Hay pruebas automáticas de todo lo anterior, pero casi todas usan datos inventados.

- **Con una cuenta real:** la reproducción, la cola, la reproducción automática, el fundido, la letra con traducción, un videoclip, añadir y quitar un álbum, crear, editar
  y borrar playlists, cerrar la sesión y volver a entrar, y actualizar de una versión a otra. Una parte se probó con la 0.1 y no se ha repetido. Los cortes entre canciones, el fundido y si la letra va a tiempo
  se han comprobado por lo que dice el reproductor del sistema, **no de oído**.
- **Desde la app, solo con datos inventados o nada:** las emisoras creadas, los créditos, Sugerir menos, los fijados, las carpetas, arrastrar y soltar en playlists, reordenar playlists,
  «Mezcla de tu biblioteca», los conciertos, cambiar a otra cuenta, y VoiceOver de oído.

La lista completa de límites está en [docs/releases/0.2.1.md](docs/releases/0.2.1.md#en-español).

## Qué no hace

- No reproduce música sin una **suscripción a Apple Music**, y no tiene inicio de sesión propio: usa la cuenta de tu Mac.
- **Ni lossless, ni Dolby Atmos, ni AutoMix.**
- **No descarga música para oírla sin conexión.** MusicKit no lo ofrece a otras apps.
- No tiene botón de AirPlay: la salida se elige en el Centro de control.
- No reproduce los archivos que guardes en el Mac, ni compra música, ni sincroniza dispositivos.

## Instalar

Hace falta un Mac con **Apple silicon**, **macOS 26 o posterior** y una suscripción a Apple Music, con la sesión iniciada en la app Música de ese Mac.
Solo se ha probado en macOS 27.3.

1. Descarga [`Presto-0.2.1.zip`](https://github.com/Fedeparg/presto/releases/download/v0.2.1/Presto-0.2.1.zip) y ábrelo para descomprimirlo.
2. Mueve `Presto.app` a la carpeta Aplicaciones.
3. Ábrela. macOS la bloqueará, porque la app **no está notarizada por Apple**: eso exige una cuenta de desarrollador de pago, que
   este proyecto no tiene. Cierra el aviso sin mover la app a la papelera.
4. Ve a **Ajustes del Sistema → Privacidad y seguridad**, baja hasta **Seguridad** y pulsa **Abrir igualmente**, junto al mensaje
   que habla de Presto. El botón está ahí alrededor de una hora desde que intentaste abrir la app.
5. macOS avisa una vez más: confirma que quieres abrirla y escribe la contraseña con la que inicias sesión en el Mac. Solo hay que hacerlo una vez, salvo que descargues otra versión a mano.
6. Presto explica que necesita acceso a Apple Music, y macOS te pide el permiso. Sin él no puede enseñar tu biblioteca ni reproducir
   nada. Si vienes de la 0.1, macOS lo vuelve a pedir.

Que no esté notarizada significa que Apple no ha comprobado si lleva software malicioso. Hazlo solo si te fías del sitio del que la has
descargado; Apple explica los pasos y el riesgo [aquí](https://support.apple.com/es-es/guide/mac-help/mh40616/mac). Si lo prefieres, compílala: es un solo comando.

**Actualizaciones.** Desde la 0.2, Presto te avisa en la barra lateral cuando hay una versión nueva, y la instala si se lo dices, al salir o en el momento. También puedes preguntar con
**Presto → Buscar actualizaciones…**. Cada actualización se comprueba con una clave que va dentro de la app, y no se tocan la copia de tu biblioteca ni los ajustes.
La versión 0.1 no lo tiene: instala la 0.2 a mano, encima de la anterior. [Cómo funciona](docs/UPDATES.md) (en inglés).

## Compilar

Hacen falta **Xcode 27** y [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). Ni cuenta de desarrollador ni certificado.

```sh
git clone https://github.com/Fedeparg/presto.git && cd presto && make run
```

Eso compila Presto y lo abre. Si falta algo, te dice qué y cómo conseguirlo.

| Comando | Qué hace |
| --- | --- |
| `make build` | Compila sin abrir. La app queda en `build/publica/Build/Products/Release/` |
| `make run` | Compila y abre |
| `make test` | Pasa las pruebas. Sin cuenta, y sin red una vez descargadas las dependencias |
| `make preview` | Abre la interfaz con música inventada, sin cuenta |
| `make screenshots` | Rehace las capturas de esta página |

macOS vuelve a pedir el acceso a Apple Music con cada compilación tuya, porque sin certificado cada una le parece una app distinta.
Un certificado local gratuito lo evita: está en [docs/COMPILAR.md](docs/COMPILAR.md).

## Cómo funciona por dentro

- **Sonido:** MusicKit nativo. Presto prepara una canción al posar el ratón encima, y así empieza antes. [Más](docs/MOTOR.md)
- **Datos:** la API web de Apple Music, con cada respuesta guardada en SQLite. Lo que ya has visto sale primero del disco.
- **Biblioteca:** una copia local en SQLite que se sincroniza en segundo plano. [Más](docs/fases/fase-3-biblioteca.md)
- **Interfaz:** SwiftUI, en un paquete que no sabe nada de la red y puede funcionar con datos inventados.

Cómo encajan las piezas está en [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md), y el [diario de cada fase](docs/fases/README.md), aparte.

## Sobre el token, y sobre Apple

Conviene leerlo antes de usar Presto.

Toda petición a Apple Music necesita un *token de desarrollador*, que dice qué app pregunta. La vía oficial para tenerlo es una
cuenta de Apple Developer de pago. Presto no la tiene, así que **al funcionar lee el token público que usa el reproductor web de
music.apple.com** y llama a la misma API que esa página, que en parte no está documentada.

- **Qué puede fallar:** si Apple cambia su web, su API u otra pieza sin documentar de la que Presto depende (como la que hay detrás
  de su control de volumen), una parte de Presto, o todo, puede dejar de funcionar en cualquier momento y seguir así hasta que se
  actualice, si es que se puede.
- **Qué dice Apple:** Apple no ha aprobado este uso. Las [condiciones de sus servicios multimedia](https://www.apple.com/legal/internet-services/itunes/us/terms.html)
  (versión de Estados Unidos, en inglés; mira la de tu país) dicen que solo se puede acceder a ellos con software de Apple, y Apple
  puede suspender o cerrar las cuentas que las incumplan. Usar Presto es decisión tuya y bajo tu responsabilidad.
- **Dónde está cada token:** no hay ninguno en este repositorio ni en la descarga. Cada copia lee el del reproductor web cuando
  funciona y lo guarda en tu Mac.
- **Tu cuenta:** tu contraseña nunca pasa por Presto. macOS te pide permiso y da a la app un token de tu cuenta, que Presto solo
  envía a Apple.
- **Sin analítica y sin servidores propios.** Ver [Privacidad](#privacidad).

Presto es un proyecto independiente, **sin relación con Apple, ni patrocinado ni aprobado por ella**. Apple, Apple Music, AirPlay, Mac,
macOS, MusicKit, Swift, SwiftUI y Xcode son marcas de Apple Inc., registradas en Estados Unidos y en otros países y regiones.
Los demás nombres son de sus dueños.

## Privacidad

Presto no tiene analítica, ni envía informes de fallos, ni tiene servidores propios. Se conecta con Apple, y con GitHub para saber
si hay una versión nueva. De Apple usa la web y la API de Apple Music, los servidores de las carátulas y los vídeos, y MusicKit, incluido
el guion que carga para enseñar los videoclips. Apple recibe lo que recibe con cualquier uso de Apple Music, como lo que escuchas y los cambios que haces en tu
biblioteca, según [su propia política de privacidad](https://www.apple.com/es/legal/privacy/).

**Actualizaciones.** Más o menos una vez al día, unos minutos después de abrirse, Presto le pide a GitHub la lista de sus versiones publicadas. GitHub recibe tu dirección IP, la hora y que
la petición viene de Presto, igual para todo el mundo: ni tu cuenta, ni tu biblioteca, ni tu idioma, ni tu versión de macOS. Si hay versiones más nuevas, Presto descarga también el archivo que describe la última, o los de las anteriores si esa no vale para tu copia,
y, solo si decides instalarla, la app: por eso GitHub puede saber que la tuya era anterior. Tiene [su propia declaración de privacidad](https://docs.github.com/es/site-policy/privacy-policies/github-general-privacy-statement).
Para apagarlo, **Ajustes → Actualizaciones → Buscar actualizaciones automáticamente**: entonces solo pregunta cuando eliges **Buscar actualizaciones…**.

**Los conciertos cercanos** están apagados hasta que eliges dónde buscarlos, en Ajustes. Puedes escribir una ciudad o encender la
ubicación del Mac: macOS te pregunta entonces, nunca al abrir Presto. Con la ubicación encendida, Presto lee una posición
aproximada cada varias horas y la convierte en una zona de unos 39 × 20 km. A Apple Music solo se le envía esa zona, para pedir la
fila de conciertos. La posición aproximada se le da a Mapas de Apple para saber cómo se llama el sitio y enseñártelo en Ajustes.
Presto no guarda esa posición, solo la zona y el nombre del sitio, y los borra al apagar la ubicación. Mientras escribes una
ciudad, el texto también va a Mapas de Apple, para que proponga. Los enlaces para comprar entradas se abren en el navegador y son
de otras empresas: Presto no les añade nada sobre ti.

Lo que queda en tu Mac, sin cifrar:

| Dónde, dentro de `~/Library` | Qué |
| --- | --- |
| `Application Support/Presto` | Una base de datos con la copia de tu biblioteca y respuestas de Apple Music guardadas (nombre y foto de tu cuenta, recomendaciones, conciertos de la zona elegida, páginas, resultados de búsqueda con lo que escribiste, letras); y, en un archivo aparte (`developer-token.json`), el token público del reproductor web |
| `Caches/app.presto.Presto` | Carátulas y fotos, las cachés de red que macOS guarda para la app, y una versión nueva de Presto mientras espera a instalarse |
| `Preferences/app.presto.Presto.plist` | Ajustes y posición de las ventanas; cuándo buscó actualizaciones por última vez y la versión que omitiste; si usas los conciertos, la ciudad que elegiste y la última zona (de unos 39 × 20 km) donde estaba el Mac, con el nombre del sitio |
| `HTTPStorages/app.presto.Presto*`, `WebKit/app.presto.Presto` | Carpetas que macOS crea a cualquier app que usa la red o una vista web |

Presto no escribe en sus archivos tu contraseña ni el token de tu cuenta.

**Cerrar la sesión** (en Ajustes) borra de tu Mac la copia de la biblioteca, las imágenes guardadas y las respuestas guardadas
sobre tu cuenta, y deja la app Música y Apple Music como están. Conserva tus preferencias, el token público y las páginas
y búsquedas del catálogo que tuviera guardadas, que pueden dejar ver qué miraste o buscaste. La ciudad y el interruptor de la
ubicación también son preferencias: al apagar la ubicación se borran la última zona y su nombre, y la ✕ junto a la ciudad borra la ciudad.

**Para borrarlo todo**, cierra Presto, mueve la app a la papelera y ejecuta esto en Terminal:

```sh
rm -rf ~/Library/Application\ Support/Presto
rm -rf ~/Library/Caches/app.presto.Presto
rm -rf ~/Library/WebKit/app.presto.Presto
rm -rf ~/Library/HTTPStorages/app.presto.Presto*
defaults delete app.presto.Presto
```

Para retirar también el permiso, abre **Ajustes del Sistema → Privacidad y seguridad → Multimedia y Apple Music**,
y **Localización** en el mismo sitio si lo diste.

## Sugerencias y contribuciones

**Las sugerencias son muy bienvenidas.** Ideas, fallos, cosas que Música hace mejor, una comparación en tu Mac:
[abre una incidencia](../../issues/new/choose), en español o en inglés. No hace falta saber programar.
La [hoja de ruta](ROADMAP.es.md) enseña qué podría venir y qué no está previsto.
Si quieres cambiar algo tú, empieza por [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencia

[MIT](LICENSE). Presto usa [GRDB](https://github.com/groue/GRDB.swift) y [Nuke](https://github.com/kean/Nuke), también MIT. Sus
avisos, y los del código que GRDB toma de otros proyectos, están en [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) (en inglés).
