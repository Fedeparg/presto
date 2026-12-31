<div align="center">

<img src="docs/assets/icono.png" alt="Icono de Presto" width="160">

# Presto

**Un cliente nativo para Apple Music en el Mac, rápido y ligero.**

Un proyecto independiente: ni hecho, ni patrocinado, ni aprobado por Apple. Hace falta tu propia suscripción a Apple Music.

[English](README.md) · Español

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-555555)
![Swift 6](https://img.shields.io/badge/Swift-6-555555)
[![Licencia MIT](https://img.shields.io/badge/Licencia-MIT-555555)](LICENSE)
[![Versión 0.1.0](https://img.shields.io/badge/Versi%C3%B3n-0.1.0-555555)](CHANGELOG.md)

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/home-dark.png"><img src="docs/assets/capturas/es/home-light.png" alt="La página de Inicio en Presto"></picture>

</div>

> **Presto 0.1 es la primera versión pública, en desarrollo temprano.** Tiene cosas por pulir.
> El proyecto está abierto a sugerencias: [abre una incidencia](../../issues) con ideas, fallos o comparaciones con Música.

## Qué es

Presto es una app de Mac, escrita en Swift y SwiftUI, para escuchar Apple Music con tu propia suscripción. Es una alternativa al
cliente oficial, con tres objetivos: responder rápido, sentirse en casa en macOS y gastar poca memoria.

Reproduce las canciones con MusicKit, la biblioteca de Apple. No es un navegador metido en una ventana: la única vista web es la
que enseña los videoclips, porque MusicKit no tiene vídeo en el Mac.

<table>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/album-dark.png"><img src="docs/assets/capturas/es/album-light.png" alt="La página de un álbum con sus canciones"></picture><br><sub>Álbum</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/artist-dark.png"><img src="docs/assets/capturas/es/artist-light.png" alt="La página de un artista"></picture><br><sub>Artista</sub></td>
</tr>
<tr>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/lyrics-dark.png"><img src="docs/assets/capturas/es/lyrics-light.png" alt="El panel de la letra junto a un álbum"></picture><br><sub>Letra sincronizada</sub></td>
<td width="50%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/capturas/es/queue-dark.png"><img src="docs/assets/capturas/es/queue-light.png" alt="El panel de la cola, con el historial y lo siguiente"></picture><br><sub>Cola</sub></td>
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

<sub>Los artistas, discos, carátulas y letras de estas capturas son inventados: los dibuja el propio Presto. Siguen el tema claro u oscuro de GitHub.</sub>

## Qué hace

- **Catálogo:** Inicio, Novedades, Radio y páginas de álbum, playlist y artista.
- **Tu biblioteca:** canciones, álbumes, artistas y playlists, en una base de datos local para que se abran sin esperar a la red.
- **Búsqueda** en todo Apple Music o solo en tu biblioteca.
- **Reproductor:** cola con historial, aleatorio, repetir, volumen y radio en directo.
- **Letra sincronizada** que se rellena poco a poco, palabra a palabra cuando Apple da esos tiempos. En un panel o a ventana completa.
- **Carátulas animadas** en los álbumes, playlists y artistas que las tienen.
- **Videoclips** en su propia ventana.
- **Minirreproductor** con su letra y su cola.
- **Ajustes:** cuenta, tamaño del texto, carátulas animadas, si Presto puede cambiar tu biblioteca y qué ventanas se quedan delante.
- **Favoritos y edición de la biblioteca:** añadir y quitar música; crear, renombrar y borrar playlists.
- **Accesibilidad:** etiquetas para VoiceOver, control con el teclado, tamaño de texto ajustable, Reducir movimiento.
- **Inglés y español**, según el idioma del sistema.

## Qué no hace

- No funciona sin una **suscripción a Apple Music**.
- **Ni lossless, ni Dolby Atmos, ni AutoMix.**
- **No descarga música para oírla sin conexión.** MusicKit no lo ofrece a otras apps.
- No tiene botón de AirPlay: la salida se elige en el Centro de control.

## Instalar

Hace falta un Mac con **Apple silicon**, **macOS 26 o posterior** y una suscripción a Apple Music.

1. Descarga `Presto-0.1.0.zip` de [Releases](../../releases) y ábrelo para descomprimirlo.
2. Mueve `Presto.app` a la carpeta Aplicaciones.
3. Ábrela. macOS la bloqueará, porque la app **no está notarizada por Apple**: eso exige una cuenta de desarrollador de pago, que
   este proyecto no tiene. Cierra el aviso sin mover la app a la papelera.
4. Ve a **Ajustes del Sistema → Privacidad y seguridad**, baja hasta **Seguridad** y pulsa **Abrir igualmente**. El botón está
   ahí alrededor de una hora desde que intentaste abrir la app.
5. Confirma con tu contraseña. Solo hay que hacerlo una vez por versión.
6. Presto pide acceso a Apple Music. Sin él no puede enseñar tu biblioteca ni reproducir nada.

Que no esté notarizada significa que Apple no ha comprobado si lleva software malicioso. Hazlo solo si te fías del sitio del que la has
descargado; Apple explica el riesgo [aquí](https://support.apple.com/es-es/102445). Si lo prefieres, compílala: es un solo comando.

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

## Rendimiento

Medido en el propio Presto, en un MacBook Pro con M1 Pro y macOS 27.3, con la pantalla bloqueada:

| | |
| --- | --- |
| Ventana en pantalla desde que se abre | 267 ms |
| Inicio con su contenido desde que se abre, desde la caché local | 446 ms |
| Volver a una página ya visitada | 73 ms (106 ms en el peor caso) |
| Memoria de la app, antes de reproducir nada | 45 MB |
| Memoria con música sonando (app 43 MB + servicio de audio del sistema 68 MB) | 111 MB |

**Comparación con Música: pendiente.** Hasta que esté medida, esta página no dice que Presto sea más rápido.
Todas las mediciones, con su fecha y su commit, están en [docs/MEDICIONES.md](docs/MEDICIONES.md).

## Cómo funciona por dentro

- **Sonido:** MusicKit nativo. Presto prepara una canción al posar el ratón encima, y así empieza antes. [Más](docs/MOTOR.md)
- **Datos:** la API web de Apple Music, con cada respuesta guardada en SQLite. Lo que ya has visto sale primero del disco.
- **Biblioteca:** una copia local en SQLite que se sincroniza en segundo plano. [Más](docs/fases/fase-3-biblioteca.md)
- **Interfaz:** SwiftUI, en un paquete que no sabe nada de la red y puede funcionar con datos inventados. [Más](docs/fases/README.md)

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

Presto no tiene analítica, ni envía informes de fallos, ni tiene servidores propios. Solo se conecta con Apple: la web y la API de
Apple Music, los servidores de las carátulas y los vídeos, y MusicKit de Apple, incluido el guion que carga para enseñar los
videoclips. Apple recibe lo que recibe con cualquier uso de Apple Music, como lo que escuchas y los cambios que haces en tu
biblioteca, según [su propia política de privacidad](https://www.apple.com/es/legal/privacy/).

Lo que queda en tu Mac, sin cifrar:

| Dónde, dentro de `~/Library` | Qué |
| --- | --- |
| `Application Support/Presto` | Una base de datos con la copia de tu biblioteca y respuestas de Apple Music guardadas (nombre y foto de tu cuenta, recomendaciones, páginas, resultados de búsqueda con lo que escribiste, letras); y, en un archivo aparte (`developer-token.json`), el token público del reproductor web |
| `Caches/app.presto.Presto` | Carátulas y fotos, y las cachés de red que macOS guarda para la app |
| `Preferences/app.presto.Presto.plist` | Ajustes y posición de las ventanas |
| `HTTPStorages/app.presto.Presto*`, `WebKit/app.presto.Presto` | Carpetas que macOS crea a cualquier app que usa la red o una vista web |

Presto no escribe en sus archivos tu contraseña ni el token de tu cuenta.

**Cerrar la sesión** (en Ajustes) borra de tu Mac la copia de la biblioteca, las imágenes guardadas y las respuestas guardadas
sobre tu cuenta, y deja la app Música y Apple Music como están. Conserva tus preferencias, el token público y las respuestas del
catálogo guardadas. Estas pueden dejar ver qué buscaste o miraste, y entre ellas puede estar tu emisora personal, que identifica
tu cuenta.

**Para borrarlo todo**, cierra Presto, mueve la app a la papelera y ejecuta esto en Terminal:

```sh
rm -rf ~/Library/Application\ Support/Presto
rm -rf ~/Library/Caches/app.presto.Presto
rm -rf ~/Library/WebKit/app.presto.Presto
rm -rf ~/Library/HTTPStorages/app.presto.Presto*
defaults delete app.presto.Presto
```

Para retirar también el permiso, abre **Ajustes del Sistema → Privacidad y seguridad → Multimedia y Apple Music**.

## Sugerencias y contribuciones

**Las sugerencias son muy bienvenidas.** Ideas, fallos, cosas que Música hace mejor, una comparación en tu Mac:
[abre una incidencia](../../issues/new/choose), en español o en inglés. No hace falta saber programar.
La [hoja de ruta](ROADMAP.es.md) enseña qué está en curso, qué podría venir y qué no está previsto.
Si quieres cambiar algo tú, empieza por [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencia

[MIT](LICENSE). Presto usa [GRDB](https://github.com/groue/GRDB.swift) y [Nuke](https://github.com/kean/Nuke), también MIT. Sus
avisos, y los del código que GRDB toma de otros proyectos, están en [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) (en inglés).
