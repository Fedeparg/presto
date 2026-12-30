# Icono de Presto: propuestas

La idea: el símbolo habitual de «música» son dos corcheas unidas por **una** barra. Presto lleva dos
**semicorcheas**, unidas por **dos** barras: la misma nota, el doble de rápida.

- `propuestas.png`: las ocho propuestas, en clara, oscura y tintada, con sus tamaños pequeños.
- `en-contexto.png`: las tres que mejor funcionan, en un Dock y una barra de menús simulados.
- `paletas.png`: la favorita en seis familias de color.
- `tamanos.png`: todas a 512, 128, 64, 32 y 16 píxeles, en claro y en oscuro.

Ningún icono está conectado a la app: falta elegir.

## Las propuestas

| | Qué busca | Punto débil |
|---|---|---|
| **1. Partitura** | La más sobria: proporciones de grabado musical, tinta azul sobre papel. | Plicas finas; a 16 px las barras se juntan. Transmite tradición más que velocidad. |
| **2. Cursiva** | La nota inclinada 13°, esquinas suaves, negro sobre amarillo. Velocidad sin adornos. | A 16 px necesita la versión simplificada. |
| **3. Estela** | La más veloz: 20° de inclinación y dos cuñas que prolongan las barras hacia atrás. | La más cargada. A 32 px la estela es una mancha. Su naranja es el color más cercano al rojo de otras apps de música. |
| **4. Dieciséis** | Dibujada sobre la rejilla de 16 px: barras horizontales de un píxel, con un píxel de hueco. | Rígida: sin inclinación, no sugiere velocidad. |
| **5. Dos cintas** | Las barras son piezas de color aparte, por encima de las plicas. La que más aprovecha las capas de macOS 26. | En tintado pierde el color que la distingue. Las barras sobresalen un poco de las plicas, y en notación no lo hacen. |
| **6. Un trazo** | Línea fina de grosor constante y un solo color. Pensada para barra de menús y modo tintado. | La menos llamativa en el Dock; fina en pequeño. |
| **7. Bloque** | Una masa maciza; las dos barras se leen por la rendija que las separa (espacio negativo). | La rendija es estrecha: a 32 px se ve justa. |
| **8. P de Presto** *(alternativa)* | Una sola semicorchea cuyas dos barras se cierran y forman una «P». | Se sale de la idea y de la notación: se lee antes como letra que como nota. |

## Recomendación

**Favorita: 2, Cursiva, en amarillo.** Se reconoce como nota al instante, las dos barras se ven bien desde
32 px y la inclinación basta para decir «rápido». El amarillo es la familia que mejor encaja con «rápido y
ligero»: es luminoso, se aleja del rojo y el rosa, y da un contraste alto con el glifo negro
(entre 11:1 y 13:1; el blanco sobre naranja o turquesa ronda 3:1 en la parte de arriba, donde van las barras).

**Segunda: 4, Dieciséis.** De las siete fieles a la idea, es la única que mantiene separadas las barras a
16 px sin una versión aparte.
Si importa más la nitidez en listas y pantallas sin Retina que la sensación de velocidad, es esta. El
celeste es la segunda familia que recomendaría.

## Tamaños pequeños

Separación entre las dos barras en el icono de 16 px que genera Xcode (100 % = hueco limpio, 0 % =
empastadas). La mide `generar.swift`:

| | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Normal | 3 % | 4 % | 16 % | 54 % | 22 % | 22 % | 13 % | 51 % |
| Simplificada | 63 % | 59 % | 84 % | no necesita | 72 % | 81 % | 60 % | 69 % |

A 32 px (lo que usa una pantalla Retina para 16 puntos) las dos barras se distinguen en todas.

**Límite importante:** un documento `.icon` lleva un solo dibujo para todos los tamaños. La versión
simplificada sirve para sitios que controlamos nosotros (la barra de menús, dentro de la app). Para usarla
también en el icono de 16 px habría que volver al catálogo de imágenes clásico, con un PNG por tamaño, y
perder el cristal del sistema. No compensa: afecta solo a pantallas sin Retina.

## Archivos y cómo regenerarlos

```sh
swift design/icono/generar.swift
```

Tarda alrededor de un minuto, necesita Xcode y no abre ventanas. Produce:

- `svg/NN-nombre/`: `claro`, `oscuro` y `monocromo`, y los mismos con `pequeno-` delante. Lienzo de
  1024 × 1024 sin recortar, con los grupos `fondo` y `glifo` (la 3 añade `estela`; la 5 usa `notas` y `barras`).
- `icon/NN-nombre.icon`: documento de Icon Composer, con una capa por grupo y colores para cada apariencia.
- `png/`: cada apariencia a 1024 y los demás tamaños. No se guarda en el repositorio (unos 50 MB).
- Las cuatro hojas.

El cristal de las hojas no está imitado: lo dibuja `ictool`, la herramienta de Icon Composer, con el aspecto
de macOS 26. Los iconos de 16, 32 y 128 px en claro son los que genera `actool`, el compilador de Xcode; los
demás se reducen desde 1024.

En las propuestas con el glifo oscuro sobre fondo claro (1, 2, 4 y 7) están quitados el brillo y la
transparencia del glifo, porque lo aclaraban por dentro y se perdían las barras.

## Para convertir la elegida en el icono real

1. Copiar `icon/NN-nombre.icon` a `App/AppIcon.icon`.
2. En `project.yml`, en los `settings` del destino `Presto`, añadir `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`.
3. Regenerar el proyecto con XcodeGen y compilar. No hace falta crear un `Assets.xcassets`: Xcode genera
   `AppIcon.icns` y `Assets.car` a partir del `.icon`. Comprobado en un proyecto de prueba aparte.
4. Abrirlo en Icon Composer para el ajuste fino (brillo, sombra, transparencia) y mirarlo en el Dock real,
   también en las apariencias transparente y tintada, y en macOS 27.
5. Si se quiere icono en la barra de menús, usar `svg/NN-nombre/pequeno-monocromo.svg` (en la 4,
   `monocromo.svg`) como imagen de plantilla, recortando el margen.

## Referencias

- Apple, [App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons): lienzo de
  1024 × 1024, capas cuadradas sin recortar, bordes definidos, fondo sencillo, sin sombras ni brillos
  propios, y los mismos rasgos en todas las apariencias.
- Apple, [Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer):
  capas en SVG, numeradas de atrás adelante, y un máximo de cuatro grupos.
- SMuFL, [engravingDefaults](https://w3c-cg.github.io/smufl/latest/specification/engravingdefaults.html):
  barra de 0,5 espacios y separación de 0,25, las proporciones de las que parte la 1.
- [Sixteenth note](https://en.wikipedia.org/wiki/Sixteenth_note): cabeza ovalada llena, plica hacia arriba a
  la derecha de la cabeza y dos corchetes, que al agrupar notas pasan a ser dos barras.

La geometría es propia: sale de las medidas escritas en `generar.swift`, no de calcar ningún símbolo.
