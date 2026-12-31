# Compilar Presto

```sh
make run
```

Compila la variante pública de Presto y la abre. No hace falta certificado, ni cuenta de desarrollador, ni configurar nada.
La primera vez descarga dos dependencias (GRDB y Nuke) y tarda más: unos dos minutos en un M1 Pro.

## Qué hace falta

| Requisito | Detalle |
| --- | --- |
| Xcode 27 | Es con lo que se desarrolla. Con Xcode 26 se intenta y se avisa: no se ha probado. Con uno anterior no compila |
| XcodeGen | `brew install xcodegen`. Crea `Presto.xcodeproj` a partir de `project.yml`; por eso el proyecto no está en git |
| macOS 26 o posterior | Para abrir la app. Solo se ha probado en macOS 27.3 |
| Suscripción a Apple Music | Para usarla. Para compilar y pasar las pruebas, no |

`Scripts/build.sh` comprueba lo que falta antes de empezar y dice cómo arreglarlo. No instala nada por su cuenta.

Si Xcode está instalado y aun así dice que falta, están elegidas solo las herramientas de línea de órdenes:

```sh
sudo xcode-select -s /Applications/Xcode.app
```

## Todas las órdenes

| Orden | Qué hace |
| --- | --- |
| `make build` | `Scripts/build.sh Release --publica`: la misma variante que se reparte. La app queda en `build/publica/Build/Products/Release/Presto.app` |
| `make run` | Lo mismo, y la abre |
| `make test` | Las pruebas de `Packages/PrestoKit`. No usan la cuenta |
| `make preview` | La interfaz con música inventada, sin cuenta ni red |
| `make screenshots` | Rehace las capturas del README, en segundo plano |
| `make release VERSION=0.1.0` | Prepara `build/release/Presto-0.1.0.zip`. No publica nada |

Para trabajar en Xcode: `xcodegen generate` y abrir `Presto.xcodeproj`. Hay que repetirlo al cambiar `project.yml`.

Si la compilación falla, el registro completo está en `build/publica/last-build.log`.

## Las dos variantes

| | Para usarla | Para desarrollar y medir |
| --- | --- | --- |
| Orden | `make build`, `make run` | `Scripts/build.sh Release` (o `Debug`) |
| Dónde queda | `build/publica/Build/Products/Release/` | `build/Build/Products/Release/` |
| Modos de prueba y variables `PRESTO_…` | No existen | Sí |
| Registro de la compilación | `build/publica/last-build.log` | `build/last-build.log` |

La de desarrollo no se reparte: cualquier programa del Mac podría abrirla en un modo de prueba y, con el permiso que ya tiene, cambiar tu
biblioteca. El porqué, en [fases/fase-7-seguridad-binario.md](fases/fase-7-seguridad-binario.md).

## Por qué macOS vuelve a pedir permiso

Al abrir Presto, macOS pide permiso para usar Apple Music, y lo guarda para esa app en concreto. La reconoce por su firma.

Sin certificado, la firma es *ad hoc*: solo dice «este ejecutable es este ejecutable». Cada compilación da uno distinto, macOS cree que es
otra app y vuelve a preguntar. Es molesto, pero no estropea nada.

## Certificado local, para que lo pida una sola vez

Es opcional. Un certificado creado en tu Mac, gratuito y sin cuenta de desarrollador, da a todas las compilaciones la misma identidad.
Solo vale en tu Mac: no sirve para repartir la app.

1. Abre **Acceso a Llaveros** (búscala con Spotlight).
2. En el menú, **Acceso a Llaveros → Asistente para Certificados → Crear un certificado…**
3. Rellena:
   - **Nombre:** `Presto Local Development`
   - **Tipo de identidad:** raíz autofirmada
   - **Tipo de certificado:** firma de código
4. Pulsa **Crear**.
5. Di a Presto que lo use:

   ```sh
   cp Scripts/local-signing.env.example Scripts/local-signing.env
   ```

   Si has usado otro nombre, cámbialo en ese archivo. No está en git.
6. Compila con `make run`. La primera vez, macOS puede pedir tu contraseña para dejar que `codesign` use la clave; con «Permitir siempre» no
   vuelve a preguntar.

El permiso de Apple Music se pide una vez más, la primera con la firma nueva, y se conserva en las siguientes.

Para dejar de usarlo, borra `Scripts/local-signing.env`.

Si prefieres guardar el certificado en un llavero aparte, `Scripts/local-signing.env.example` tiene las dos opciones que hacen falta.
