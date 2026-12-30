# Fase 8: menús y atajos de teclado

Rama `trabajo/fase-8-atajos-menus`, desde `9c86002`. Objetivo: que la barra de menús y los atajos sean los de Música para lo que Presto ya sabe hacer.

## Qué se ha hecho

| Qué | Dónde |
| --- | --- |
| «Ir a la canción actual» (⌘L) | Controles |
| «Vídeos musicales» (⌃⌘7) | Ir |
| Repetir es un submenú: Desactivado, Todo, Una | Controles |
| «Canción que suena»: favorito, biblioteca, playlist, álbum, artista y compartir | Canción |
| «Nueva › Playlist a partir de la selección…» (⇧⌘N) | Archivo |
| Menú del Dock: la canción, pausa, siguiente y anterior | Icono del Dock |
| Con la letra a pantalla completa, Atrás, Adelante, Buscar, Recargar y las secciones se apagan | Ir |

**⌘L** selecciona la canción en la lista que se ve y la lleva a la vista. Si no está en ella, abre su álbum. Música vuelve a la lista desde la que se puso; Presto no la guarda. Para desplazarse hace falta una línea en `Components/TrackRowView.swift` (`TrackKeyboard`).

**Silenciar** no tiene orden propia: Música tampoco. Es «Volumen al mínimo» (⇧⌘↓).

## 1. Lo que hay en Presto

Las rutas cuelgan de `Packages/PrestoKit/Sources/`. Los nombres son los de la interfaz en español. «Sistema» es lo que ponen SwiftUI o AppKit.

| Menú | Orden | Atajo | Dónde |
| --- | --- | --- | --- |
| Presto | Ajustes… | ⌘, | `AppCore/PrestoScene.swift:31` (escena `Settings`) |
| Presto | Acerca de, Servicios, Ocultar, Salir | ⌘H, ⌥⌘H, ⌘Q | Sistema |
| Archivo | Nueva › Playlist a partir de la selección… | ⇧⌘N | `PrestoUI/Support/AppMenus.swift:110` |
| Archivo | Cerrar | ⌘W | Sistema |
| Edición | Deshacer, rehacer, cortar, copiar, pegar, seleccionar todo | ⌘Z, ⇧⌘Z, ⌘X, ⌘C, ⌘V, ⌘A | Sistema |
| Visualización | Mostrar u ocultar la barra lateral | ⌃⌘S | `PrestoUI/RootView.swift:207` (`SidebarCommands`) |
| Visualización | Letra | ⌃⌘U | `PrestoUI/RootView.swift:209` |
| Visualización | A continuación | ⌥⌘U | `PrestoUI/RootView.swift:212` |
| Visualización | Letra a pantalla completa | ⇧⌘F | `PrestoUI/RootView.swift:215` |
| Visualización | Aumentar, reducir y tamaño real del texto | ⌘+, ⌘−, ⇧⌘0 | `PrestoUI/Support/TextSize.swift:130` |
| Visualización | Panel de rendimiento | ⇧⌘D | `PrestoUI/RootView.swift:221` |
| Ir | Atrás, Adelante | ⌘[, ⌘] | `PrestoUI/RootView.swift:173`, `:176` |
| Ir | Recargar la página | ⌘R | `PrestoUI/RootView.swift:179` |
| Ir | Buscar | ⌘F | `PrestoUI/RootView.swift:183` |
| Ir | Inicio, Novedades, Radio | ⌥⌘1 a ⌥⌘3 | `PrestoUI/Navigation/SectionMenu.swift:13` |
| Ir | Añadido recientemente, Artistas, Álbumes, Canciones, Vídeos musicales | ⌃⌘1 a ⌃⌘4 y ⌃⌘7 | `PrestoUI/Navigation/SectionMenu.swift:20` |
| Controles | Reproducir o pausar | Espacio | `PrestoUI/Player/PlayerCommands.swift:12` |
| Controles | Siguiente, Anterior | ⌘→, ⌘← | `PrestoUI/Player/PlayerCommands.swift:15`, `:18` |
| Controles | Ir a la canción actual | ⌘L | `PrestoUI/Player/PlayerCommands.swift:21` |
| Controles | Subir y bajar volumen | ⌘↑, ⌘↓ | `PrestoUI/Player/PlayerCommands.swift:25`, `:28` |
| Controles | Volumen al máximo y al mínimo | ⇧⌘↑, ⇧⌘↓ | `PrestoUI/Support/PlaybackMenu.swift:30` |
| Controles | Avanzar y retroceder 10 segundos | ⌥⌘→, ⌥⌘← | `PrestoUI/Support/PlaybackMenu.swift:46` |
| Controles | Aleatorio, Repetir ▸ | — | `PrestoUI/Support/PlaybackMenu.swift:51`, `:54` |
| Controles (vídeo delante) | Reproducir, ±10 s, volumen, delante del resto, abrir en Música | Espacio, ⌘→, ⌘←, ⌘↑, ⌘↓ | `PrestoUI/Video/VideoControls.swift:127`–`141` |
| Canción | La seleccionada: reproducir, cola, biblioteca, playlist, favorito, ir a, compartir, quitar | — | `PrestoUI/Components/MenuCommand.swift:250` |
| Canción | Canción que suena ▸ | — | `PrestoUI/Support/AppMenus.swift`, `NowPlayingSongMenu` |
| Ventana | Minirreproductor y cambiar a él | ⌥⌘M, ⇧⌘M | `PrestoUI/MiniPlayer/MiniPlayerCommands.swift:61`, `:63` |
| Ventana | Mantener el minirreproductor delante | — | `PrestoUI/MiniPlayer/MiniPlayerCommands.swift:66` |
| Ventana | Presto | ⌘0 | `PrestoUI/MiniPlayer/MiniPlayerCommands.swift:79` |
| Dock | Ahora suena, pausa, siguiente, anterior | — | `PrestoUI/Support/DockMenu.swift` |

## 2. Lo que tiene Música

Leído del `MainMenu.nib` de Música en macOS 27.3 (sin abrirla) y contrastado con la [guía de funciones rápidas](https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac), consultada el 30-12-2026. Los nombres son los de su traducción al español.

| Menú | Órdenes y atajos |
| --- | --- |
| Archivo | Nueva ▸ Playlist ⌘N, Playlist a partir de la selección ⇧⌘N, Playlist inteligente ⌥⌘N, Carpeta, Genius · Abrir URL ⌘U · Importar ⌘O · Grabar ⌘S · Mostrar en el Finder ⇧⌘R · Imprimir ⌘P · Biblioteca ▸ |
| Canción | Añadir a la biblioteca · Añadir a playlist ▸ · Compartir ▸ · Reproducir a continuación · Añadir a la cola · Crear emisora · Obtener información ⌘I · Favorita · No me gusta · Valoración ▸ · Mostrar artista, álbum o en Apple Music · Eliminar de la playlist o de la biblioteca · Descargar |
| Visualización | Toda la música o solo descargada · Ordenar por ▸ · Filtrar · Opciones de visualización ⌘J · Buscar ⌥⌘F · Navegador de columnas ⌘B · Mostrar a continuación ⌥⌘U · Mostrar letra ⌃⌘U · Ilustración grande ⌥⌘A · Barra de estado ⌘/ |
| Controles | Reproducir Espacio · Detener ⌘. · Siguiente ⌘→ · Anterior ⌘← · Genius aleatorio ⌥Espacio · Ir a la canción actual ⌘L · Volumen ⌘↑ y ⌘↓, máximo ⇧⌘↑, mínimo ⇧⌘↓ · Aleatorio ▸ · Repetir ▸ · Atrás ⌘[ |
| Ventana | Música ⌘0 · Ecualizador ⌥⌘E · Minirreproductor ⌥⌘M · Actividad ⌥⌘L · Visualizador ⌘T · Cambiar a minirreproductor ⇧⌘M · Ahora suena ⇧⌘F |
| Sin verse | Buscar ⌘F · Secciones ⌥⌘1 a ⌥⌘3 y ⌃⌘1 a ⌃⌘8 · Avanzar y retroceder ⌥⌘→ y ⌥⌘← · Eliminar sin confirmación ⌘⌫ · Expulsar ⌘E |
| Dock | Ahora suena · Valoración, Favorita, No me gusta · Repetir ▸, Aleatorio ▸ · Reproducir, Siguiente, Anterior |

## 3. Diferencias

| Orden de Música | Presto |
| --- | --- |
| Reproducir, siguiente, anterior, volumen, avanzar y retroceder | Igual |
| Ir a la canción actual ⌘L | **Añadida.** Abre el álbum si no está a la vista |
| Aleatorio ▸, Repetir ▸ | Aleatorio es una marca; Repetir, **ahora un submenú** |
| Atrás ⌘[ | Igual, y además Adelante ⌘] |
| Buscar ⌘F, secciones, ⌃⌘7 | Igual; ⌃⌘7 **añadida** |
| A continuación, letra, minirreproductor, ventana | Igual |
| Ahora suena ⇧⌘F | Es la letra a pantalla completa, lo que Presto tiene |
| Pantalla completa de la ventana | La pone el sistema (sin comprobar: en segundo plano no sale en el menú) |
| Recargar ⌘R (guía) | Igual |
| Añadir a la biblioteca, playlist, favorita, cola, compartir, ir a, eliminar | Igual para la seleccionada; **añadidas** para la que suena |
| Playlist a partir de la selección ⇧⌘N | **Añadida** (una canción: no hay selección múltiple) |
| Menú del Dock: reproducir, siguiente, anterior | **Añadido.** Favorita, aleatorio y repetir no están en el del Dock |
| Suprimir, ⌘⌫, ⌥Suprimir en las listas | **Pendiente.** Las órdenes están en «Canción», sin tecla. Un atajo de menú sin ⌘ se adelantaría a la cola, que usa Suprimir: tiene que ir en la lista (`TrackRowView`, `onDeleteCommand`), con confirmación al quitar de una playlist |
| ⌥⌘→ en la ventana de vídeo | **Distinto.** Ahí Presto avanza con ⌘→. Cambiarlo es de `Video/` |
| Playlist vacía ⌘N, inteligente, carpeta | Falta la función |
| Detener ⌘. | Falta la función |
| Álbum siguiente y anterior ⌥→, ⌥← | Falta la función |
| Crear emisora, información ⌘I, no me gusta, valoración, descargar | Falta la función |
| Ordenar, filtrar, opciones ⌘J, buscar en la página ⌥⌘F, columnas ⌘B, barra de estado | Falta la función |
| Ilustración grande ⌥⌘A (en la ventana principal) | Falta la función |
| Géneros y Compositores ⌃⌘5 y 6, Películas y TV ⌃⌘8 | Falta la función |
| Ecualizador, visualizador, actividad, Genius, importar, grabar, Finder, URL, expulsar, imprimir, comprar, cuenta | Falta la función |
| Ayuda de Música ⌘? | Falta. SwiftUI pone «Ayuda de Presto», que no lleva a ningún sitio |

Orden de los menús: Música pone «Canción» antes de «Visualización». SwiftUI coloca los menús propios después, así que se queda como estaba.

## Teclado español ISO

Los atajos nuevos son letras y cifras (⌘L, ⇧⌘N, ⌃⌘7): salen con una sola tecla, sin ⌥ ni Mayúsculas añadidas, en «Spanish - ISO» y en «US» (`KeyboardLayoutTests`). No hay signos nuevos. ⌘[ y ⌘] los cambia el sistema por ⌘ñ y ⌘´, como ya contaba [la auditoría](fase-8-auditoria.md#atajos-de-música); el autotest lo ve así en el menú.

## Componentes

Todo son `Commands`, `Button`, `Menu` y `Picker` de SwiftUI. La única excepción es el menú del Dock (`NSMenu`), porque SwiftUI no tiene con qué ponerlo: está en la [tabla de excepciones](fase-8-integracion.md#excepciones-de-appkit-en-la-interfaz). Se monta al abrirlo y no observa ni guarda nada.

## Accesibilidad

Cada orden nueva es un elemento de menú del sistema, así que se alcanza con el teclado, VoiceOver y Control por voz. «Canción que suena» da sin ratón lo que hasta ahora pedía abrir el «…» de la barra. No se ha oído con VoiceOver.

## Pruebas

- `MenuCommandsTests`: cuándo se ofrece cada orden y qué hace, incluido el menú del Dock.
- `PRESTO_SELFTEST_ONLY=menubar`: la barra que monta SwiftUI (cada atajo, ninguno repetido), el menú del Dock pedido al delegado y ⌘L hasta ver la fila.

En segundo plano el sistema apaga en la barra todo lo que actúa sobre la ventana activa: el autotest no puede ver cómo se encienden.

## Sin comprobar

Con la app delante: pulsar cada atajo nuevo, que las órdenes se enciendan y apaguen en la barra, las marcas de Repetir, el submenú «Canción que suena» relleno y el diálogo de ⇧⌘N desde el menú. Con la app real: el menú del Dock (se ha pedido al delegado de UIPreview, que no sale en el Dock) y ⌘L contra la cuenta.

## Cómo deshacerlo

Cada cosa es un commit: `git revert` del suyo.
