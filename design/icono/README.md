# Icono de Presto

La idea: el símbolo habitual de «música» son dos corcheas unidas por **una** barra. Presto lleva dos
**semicorcheas**, unidas por **dos** barras: la misma nota, el doble de rápida.

- `propuestas.png`: las ocho propuestas, en clara, oscura y tintada, con sus tamaños pequeños.
- `en-contexto.png`: las tres que mejor funcionan, en un Dock y una barra de menús simulados.
- `paletas.png`: la favorita en seis familias de color.
- `tamanos.png`: todas a 512, 128, 64, 32 y 16 píxeles, en claro y en oscuro.

- `ronda-2-propuestas.png`, `ronda-2-en-contexto.png`, `ronda-2-paletas.png` y `ronda-2-tamanos.png`: lo mismo
  para la segunda ronda, la «P» con estela.

## Icono elegido

**2.1, Dos cuñas, en naranja**, afinado. Está en `App/AppIcon.icon`, conectado a la app en `project.yml`, y se ve
entero en `final.png`. El usuario eligió el dibujo y el naranja «por ahora»: antes de publicar se puede cambiar.
El color está en un solo sitio (`colorElegido` en `generar.swift`; `swift design/icono/generar.swift final`
regenera el icono y la hoja). La versión amarilla anterior queda en la etiqueta de git `icono-2.1-amarillo`, y
todas las propuestas de las dos rondas siguen en esta carpeta (`svg/`, `icon/`, `png/` y las hojas) para
recuperarlas si hace falta. Tras cambiar el color y compilar, el sistema puede seguir devolviendo el icono
antiguo desde su caché hasta que cambia la fecha del paquete (`touch Presto.app`).

**Qué se afinó** (antes y después, en `final.png`):

- Las dos cuñas miden casi lo mismo (antes la de abajo era bastante más corta), con la punta más roma y más
  separadas de la plica: se cuentan como dos, como las dos barras de la semicorchea.
- Barra más hueco mide justo dos píxeles de la rejilla de 16, y el canto de arriba cae en el borde de una fila. Las
  barras se empastan menos a 16 px: 39 % de separación frente al 26 % de antes, con el mismo color.
- El conjunto es algo más pequeño, con más aire alrededor. La cabeza y el ojo de la «P» apenas cambian.
- Centrado a medias entre la caja del dibujo y su centro de masas, porque la estela pesa menos que la letra.
- Las cuñas van en un segundo tono, más claro que en la ronda 2 en oscuro y en tintado para que no se apaguen. En esas
  dos apariencias y en la transparente el sistema añade su brillo al borde; en clara no, porque aclaraba el glifo negro.

**A 16 píxeles** se ve el mismo dibujo reducido: se reconocen la «P» y la cabeza, y las cuñas quedan en una mancha
tostada. No hay forma de dar otro dibujo a ese tamaño con un `.icon`: la documentación de Apple dice que el sistema genera
todos los tamaños «from your single Icon Composer file», y `ictool` no hizo caso de las claves de tamaño que probé (`size` y
`point-size`; la de apariencia, en la misma prueba, sí funcionó). Afecta sobre todo a pantallas sin Retina: con Retina,
16 puntos son 32 píxeles, y ahí las dos cuñas se distinguen.

**Cambiar el color:** en `generar.swift`, poner otro nombre en `colorElegido` («Turquesa» o «Naranja», o una paleta nueva
en `coloresFinales`), y después:

```sh
swift design/icono/generar.swift final   # App/AppIcon.icon, plantillas, svg/final/ y final.png
Scripts/build.sh Release
swift design/icono/generar.swift final   # otra vez, para que la hoja lleve el icono recién compilado
```

`App/AppIcon.icon` se borra y se reescribe cada vez: un retoque hecho a mano en Icon Composer se perdería.

**Plantillas de un color**, en SVG y PDF vectorial de 18 × 18 puntos, para la barra de menús y para dentro de la app:
`plantilla` (con cuñas) y `plantilla-sin-estela` (más limpia en pequeño). Aún no se usan en la app.

**Sin comprobar:** el Dock, el Finder y la barra de menús reales (los Docks de las hojas son simulados), y las apariencias
oscura, tintada y transparente en el sistema: están dibujadas con `ictool` con el aspecto de macOS 26. La imagen
«Icono que le da el sistema» sí la dibuja macOS (27) a partir de la app compilada, pero solo en clara. Tampoco hay una
comprobación de marcas registradas.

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

## Ronda 2: P con estela

La propuesta 8 (la nota que es una «P») con el rastro de velocidad de la 3. Las barras de la semicorchea son
los dos trazos horizontales de la panza; en 2.1 a 2.4 la estela sale de ellos, así que se mantiene el «dos».

| | Qué busca | ¿Letra y nota a la vez? Punto débil |
|---|---|---|
| **2.1 Dos cuñas** | Las dos barras siguen por detrás de la plica en dos cuñas sueltas, la de arriba más larga. 14° de inclinación. | Sí, las dos. A 16 px las cuñas son ruido. |
| **2.2 Insinuada** | La contenida: cada barra asoma en una punta corta, en la misma pieza. 10°, como la 8. | Sí, pero dos trazos que cruzan la plica recuerdan al símbolo del peso filipino (₱). |
| **2.3 Cortes** | Sin nada a la izquierda: una ranura en cada barra, como rayas de carreras. La más gruesa. | Antes letra que nota. En pequeño la ranura de arriba la acerca a una «B». |
| **2.4 Desvanecida** | Las dos barras se alargan hacia atrás y se pierden en transparencia. 16°. | Sí, las dos. En oscuro y tintado la estela se apaga, y a 32 px queda borrosa. |
| **2.5 A la carrera** | La más expresiva: tres rachas y 22° de inclinación. | Letra veloz antes que nota. Con tres rachas se pierde el «dos» y se acerca a un logotipo de mensajería. |
| **2.6 Haz** | Una sola estela ancha, del alto de la panza, que se desvanece. | Letra sí, nota a medias: la estela parece el haz de una linterna. |

También probé una estela que salía de la cabeza de la nota. La descarté: suelta parecía una flecha hacia atrás, y
unida deformaba la cabeza hasta que dejaba de leerse como nota.

**Favorita de la ronda: 2.1, Dos cuñas.** Es la que mejor mantiene las dos lecturas, conserva el guiño de las
dos barras y la estela aguanta hasta 32 px. De color, el amarillo otra vez, por contraste; el violeta es la
alternativa, porque es donde más se separa la estela de la letra.

**Frente a la 2, Cursiva: sigo prefiriendo la Cursiva.** Se lee como música sin pensarlo, es la idea original
(la nota de siempre con el doble de barras) y no depende de un adorno. La 2.1 gana en dos cosas: lleva la inicial,
así que es más propia de Presto, y a 16 px se lee mejor. A cambio, una letra con rayas de velocidad es un recurso
muy visto, y lo que la salva de parecer una empresa de reparto es la cabeza de la nota.

**En pequeño.** A 16 px todas comparten la misma versión simplificada: la «P» sola, sin estela. Probé a dejar dos
trocitos de barra y la «P» se convertía en una «F». A 32 px las rayas de 2.1 y 2.5 todavía se distinguen; las
estelas de 2.4 y 2.6 quedan en un borrón.

| | 2.1 | 2.2 | 2.3 | 2.4 | 2.5 | 2.6 |
|---|---|---|---|---|---|---|
| Barras separadas a 16 px | 49 % | 46 % | 39 % | 24 % | 25 % | 13 % |
| Simplificada (la misma) | 69 % | 69 % | 69 % | 69 % | 69 % | 69 % |

**Parecidos.** Búsqueda rápida, hecha a ojo sobre los iconos de la App Store de una quincena de marcas con «P» o
de reparto; no es una comprobación de marcas registradas.

- PedidosYa (vi su icono navideño de estos días, no el habitual): una «P» blanca inclinada con la panza abierta por la izquierda, sobre rojo. Es el más cercano, sobre
  todo a 2.3 y algo a 2.2. No usaría ninguna de las dos en naranja o rojo.
- Pushover: una «P» cursiva blanca sobre azul claro. Evitar esa combinación; el celeste de aquí lleva la letra oscura.
- PhonePe: un carácter blanco parecido a una «P» sobre violeta. A tener en cuenta si se elige el violeta.
- DHL: rayas horizontales sobre amarillo, pero en rojo y con sus letras. No lo veo confundible.
- PayPal: dos «P» superpuestas. Por eso no hay ninguna variante con una «P» repetida como eco.
- Bancos de imágenes: abundan los logotipos de «P» con rayas de velocidad. Solo vi los títulos, no los dibujos.

## Tamaños pequeños

Estos datos son de la primera ronda.

Separación entre las dos barras en el icono de 16 px que genera Xcode (100 % = hueco limpio, 0 % =
empastadas). La mide `generar.swift`:

| | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| Normal | 3 % | 4 % | 16 % | 54 % | 22 % | 22 % | 13 % | 51 % |
| Simplificada | 63 % | 59 % | 84 % | no necesita | 72 % | 81 % | 60 % | 69 % |

A 32 px (lo que usa una pantalla Retina para 16 puntos) las dos barras se distinguen en todas.

**Límite importante:** un documento `.icon` lleva un solo dibujo para todos los tamaños (ver «Icono elegido»). La versión
simplificada sirve para sitios que controlamos nosotros (la barra de menús, dentro de la app). Para usarla
también en el icono de 16 px habría que volver al catálogo de imágenes clásico, con un PNG por tamaño, y
perder el cristal del sistema. No compensa: afecta solo a pantallas sin Retina.

## Archivos y cómo regenerarlos

```sh
swift design/icono/generar.swift final   # solo el icono elegido
swift design/icono/generar.swift 2       # solo la segunda ronda; con 1, solo la primera
swift design/icono/generar.swift         # todo
```

Todo tarda alrededor de minuto y medio, necesita Xcode y no abre ventanas. Produce, además de lo del icono elegido:

- `svg/NN-nombre/`: `claro`, `oscuro` y `monocromo`, y los mismos con `pequeno-` delante. Lienzo de
  1024 × 1024 sin recortar, con los grupos `fondo` y `glifo` (la 3 añade `estela`; la 5 usa `notas` y `barras`).
- `svg/ronda-2/` e `icon/ronda-2/`: lo mismo para la segunda ronda, en turquesa y en naranja.
- `icon/NN-nombre.icon`: documento de Icon Composer, con una capa por grupo y colores para cada apariencia.
- `png/`: cada apariencia a 1024 y los demás tamaños. No se guarda en el repositorio (unos 120 MB).
- Las hojas de cada ronda.

El cristal de las hojas no está imitado: lo dibuja `ictool`, la herramienta de Icon Composer, con el aspecto
de macOS 26. Los iconos de 16, 32 y 128 px en claro son los que genera `actool`, el compilador de Xcode; los
demás se reducen desde 1024.

En las propuestas con el glifo oscuro sobre fondo claro (1, 2, 4 y 7) están quitados el brillo y la
transparencia del glifo, porque lo aclaraban por dentro y se perdían las barras.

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
