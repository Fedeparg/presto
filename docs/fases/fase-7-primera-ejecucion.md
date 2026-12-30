# Fase 7 — La primera vez que se abre Presto

Rama `trabajo/fase-7-primera-ejecucion`, sobre `9c86002`. Probado con `UIPreview` (un Mac y una cuenta de mentira), en segundo plano, y con pruebas unitarias. **No se ha abierto la app real, no se ha pedido ningún permiso, no se ha abierto Ajustes del Sistema ni se ha tocado ninguna cuenta.**

Hasta ahora solo había abierto la app su autor, con la cuenta ya autorizada. La versión 0.1 la va a abrir gente con un Mac limpio: nadie debe quedarse ante una ventana vacía sin saber por qué.

---

## 1. Estados: antes y después

«Antes» es lo que decía el código, no algo que se haya visto en un Mac limpio.

| Situación | Antes | Después |
| --- | --- | --- |
| Permiso sin decidir | El diálogo del sistema salía solo, con la primera petición, sin explicación | Bienvenida: qué es Presto, para qué pide permiso y que nunca pide la contraseña. El diálogo sale al pulsar «Continuar» |
| Permiso denegado | Páginas con «No se ha podido cargar», icono de red y un Reintentar que no arreglaba nada | Explicación, «Abrir Ajustes del Sistema» (panel Multimedia y Apple Music) y «Volver a comprobar». También se comprueba solo al volver a Presto |
| Permiso restringido | Igual que denegado | Pantalla propia: lo decide quien administra el Mac. No ofrece Ajustes, que no serviría |
| Mac sin sesión de Apple | Páginas con error y Reintentar | «No hay cuenta de Apple Music», con «Abrir Ajustes del Sistema» (cuenta de Apple) y «Reintentar» |
| Aviso de privacidad de Apple Music sin aceptar (nunca se abrió Música) | Error genérico | «Termina de configurar Apple Music», con «Abrir Música» y «Reintentar» |
| Sin suscripción | No se sabía hasta intentar reproducir | Se dice al conectar, con lo que se puede usar, y «Continuar» |
| Sin red en el primer arranque | Cada página con su error | Una sola pantalla con «Reintentar», que vuelve a pedirlo todo |
| No se consigue el token de la app (o Apple contesta mal) | Error genérico en cada página | «Apple Music no ha respondido», con «Reintentar» y la sugerencia de buscar una versión nueva |
| Biblioteca vacía | Álbumes y artistas decían «Aquí no hay nada todavía»; Canciones enseñaba título y cabeceras; Inicio, solo el título | Todas lo dicen |
| Primera sincronización | Sin señal ninguna: el avance se recibía y se tiraba | Aviso arriba a la derecha: «Sincronizando tu biblioteca», parte y «1.200 de 3.050». Si se corta, «en pausa» y «Reintentar». No tapa ni bloquea la app |
| Sesión cerrada en Ajustes | Barra sin cuenta y páginas con un Reintentar inútil; para volver había que ir a Ajustes | Pantalla «Has cerrado la sesión en Presto» con «Iniciar sesión» |

Quien ya ha entrado alguna vez no ve nada de esto ni espera: la ventana aparece como siempre. Sin red o sin token se enseña lo guardado.

## 2. Cómo está hecho

| Pieza | Dónde | Qué hace |
| --- | --- | --- |
| `FirstRunModel` | `PrestoUI/Onboarding` | La lógica de estados. Todo lo que pregunta al sistema va inyectado (`FirstRunProbes`) |
| `FirstRunScreen` | `PrestoUI/Onboarding` | `ContentUnavailableView`, `ProgressView` y botones estándar; los enlaces, con `openURL` |
| `FirstRunGate` | `PrestoUI/Onboarding` | Envuelve la ventana principal y pone el aviso de sincronización |
| `FirstRunLive` | `AppCore/Account` | Enchufa MusicKit, el cliente y la biblioteca |

Decisiones:

- **El permiso solo se pide desde la bienvenida.** Con el permiso sin decidir, las peticiones fallan con `MusicAccessUndecided`, que no cuenta como sesión cerrada y por tanto no borra nada.
- **La suscripción se mira al conectar** (primera vez, tras iniciar sesión y al recuperarse de un fallo), no en cada arranque: no retrasa el caso normal.
- **Un fallo de red no tapa la app a quien ya tiene datos guardados.**
- Fuera de la carpeta propia solo se ha tocado: el enganche en `PrestoScene.swift` (la puerta alrededor de `RootView`) y, en `Pages/PageView.swift`, el aviso de página vacía en Inicio y Canciones.

Cómo deshacer: quitar `FirstRunGate` de `PrestoScene.swift` devuelve la ventana de antes. El permiso seguiría sin pedirse solo, así que habría que revertir también el commit «El permiso ya no se pide solo».

## Accesibilidad

- El título de cada pantalla es un encabezado y se anuncia con VoiceOver al cambiar de estado.
- El botón principal responde a Retorno; todos son botones del sistema, alcanzables con el teclado.
- Todo sigue el tamaño de texto de la app. Probado al 200 % en la ventana mínima (760 × 480): la pantalla se desplaza; con dos botones, el segundo puede quedar bajo el borde.
- El aviso de sincronización es un solo elemento con etiqueta y valor; se anuncia al empezar y al pararse, no con cada cifra.
- Solo colores y materiales del sistema; con «Reducir movimiento» no hay fundido.
- Textos en inglés y español.

## 3. Pruebas

- `Tests/PrestoUITests/FirstRunTests.swift`: cada transición, incluido recuperar el permiso y la red, con un Mac de mentira.
- `Tests/AppCoreTests/FirstRunTests.swift`: el permiso no se pide solo, qué fallo lleva a qué pantalla, y la biblioteca y el cliente enchufados de verdad (avance, pausa, reintento, sesión cerrada).
- Autotest, parte `firstrun`: cada pantalla y sus botones por accesibilidad, Retorno, sincronización, texto grande y biblioteca vacía. Los enlaces se apuntan en vez de abrirse.
- A mano: `PRESTO_FIRSTRUN=<welcome|permissionDenied|…|syncing|syncPaused>` y `PRESTO_LIBRARY_EMPTY=1` en `UIPreview`.

## 4. Sin comprobar: hace falta un Mac limpio

- El diálogo de permiso de verdad, y si un cambio en Ajustes se nota sin reiniciar la app (la pantalla sugiere salir y volver a abrir).
- Que los dos enlaces de Ajustes del Sistema y `music://` abran donde deben. Los identificadores de los paneles se han leído de las extensiones del sistema, sin abrirlas.
- Qué errores da MusicKit sin sesión de Apple o sin haber abierto Música nunca.
- Sin suscripción: qué contesta `MusicSubscription` y si la tienda, el catálogo y la búsqueda funcionan. **El texto de la pantalla dice que sí se puede explorar y buscar: es una suposición.**
- Cómo suena con VoiceOver.
- Los guiones de medición y de reproducción ya no provocan el diálogo si el permiso está sin decidir: hay que concederlo antes desde la app.
