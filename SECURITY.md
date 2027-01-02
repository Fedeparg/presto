# Security policy

*[En español más abajo](#en-español).*

## Reporting a vulnerability

**Please do not open a public issue for a security problem.** Report it privately with GitHub's security advisories: open the
**Security** tab of this repository and choose **Report a vulnerability**. Only the maintainers can read the report.

If that button is not there, open an issue that only says you have a security problem to report, with no details, and ask for a
private channel.

Please include the Presto version, the macOS version, the steps to reproduce it and what someone could do with it. **Never paste
tokens or other account data**: replace them before sending logs, requests or files.

This is a small project in early development. Reports are read and answered as time allows; no response time is promised.

## Supported versions

Only the latest release and the `main` branch get fixes. There are no fixes for older versions.

## In scope

- Your account's token or your data being written where they should not be, shown in logs, or sent anywhere other than Apple.
- Your location being read without the switch in Settings, sent with more detail or to more services than the README describes, or shown in
  logs, in the performance panel or in the keys of the cache.
- Presto changing your library or account without you asking.
- Content from the network (API responses, lyrics, images, the music video page) making Presto run code, read or write files, or
  act on your account.
- Presto installing an update that is not signed with its key, an older version, or anything from outside this repository's releases ([how it works](docs/UPDATES.md)).
- Problems in the release zip or in the build and release scripts, such as something being packaged that should not be.

## Out of scope

- Vulnerabilities in Apple's services, MusicKit or macOS: [report them to Apple](https://support.apple.com/en-us/102549).
- What the README already describes: the use of the web player's public token and undocumented API, and the app not being notarized.
- Vulnerabilities in [GRDB](https://github.com/groue/GRDB.swift) or [Nuke](https://github.com/kean/Nuke) themselves: report them to
  those projects. Do tell us if Presto needs to update or is affected in a particular way.
- Attacks that need someone who already controls your Mac or your user account.

Known limits, so that nobody has to report them: Presto does not run in the App Sandbox and does not encrypt the files it keeps on
your Mac. The app that is published is signed with the hardened runtime, but without a developer certificate. Its only entitlement is the one macOS asks for to use your location. Proposals to improve this are welcome as ordinary issues.

## En español

**No abras una incidencia pública para un problema de seguridad.** Avísalo en privado con los avisos de seguridad de GitHub: en
la pestaña **Security** de este repositorio, **Report a vulnerability**. Solo lo leen quienes mantienen el proyecto. Si no aparece
el botón, abre una incidencia que solo diga que tienes un fallo de seguridad que contar, sin detalles, y pide una vía privada.

Indica la versión de Presto y de macOS, cómo reproducirlo y qué se podría hacer con él. **No pegues tokens ni datos de tu
cuenta.** Solo se corrigen la última versión publicada y la rama `main`. No se promete un plazo de respuesta. Puedes escribir
en español.

**Qué entra:**

- Que el token de tu cuenta o tus datos se escriban donde no deben, salgan en los registros o se envíen a alguien que no sea Apple.
- Que se lea tu ubicación sin el interruptor de Ajustes, que se envíe con más detalle o a más servicios de los que cuenta el README, o que
  salga en los registros, en el panel de rendimiento o en las claves de la caché.
- Que Presto cambie tu biblioteca o tu cuenta sin que lo pidas.
- Que un contenido llegado de la red (respuestas de la API, letras, imágenes, la página del videoclip) consiga que Presto
  ejecute código, lea o escriba archivos o actúe sobre tu cuenta.
- Que Presto instale una actualización que no esté firmada con su clave, una versión anterior o algo que no venga de las versiones publicadas en este
  repositorio ([cómo funciona](docs/UPDATES.md), en inglés).
- Problemas en el zip publicado o en los guiones de compilación y publicación, como que se empaquete algo que no debería ir.

**Qué no entra:**

- Los fallos de los servicios de Apple, de MusicKit o de macOS: [comunícalos a Apple](https://support.apple.com/es-es/102549).
- Lo que el README ya cuenta: el uso del token público del reproductor web y de una API sin documentar, y que la app no esté
  notarizada.
- Los fallos propios de [GRDB](https://github.com/groue/GRDB.swift) o [Nuke](https://github.com/kean/Nuke): comunícalos a esos
  proyectos. Avisa aquí si Presto tiene que actualizarse o le afectan de una forma particular.
- Los ataques que necesitan que alguien ya controle tu Mac o tu cuenta de usuario.

**Límites conocidos**, para que nadie tenga que avisar de ellos: Presto no usa App Sandbox y no cifra los archivos que
guarda en tu Mac. La app que se publica se firma con el *hardened runtime*, pero sin certificado de desarrollador. Su único permiso especial (*entitlement*) es el que pide macOS para usar la ubicación. Las propuestas para mejorarlo son bienvenidas como incidencias normales.
