# Fase 10 — Conciertos cerca, en Inicio

Rama `trabajo/fase-10-conciertos`, sobre `trabajo/fase-10-portada-datos`. La fila de Conciertos de Música, con la ubicación del Mac o con una ciudad escrita en Ajustes. Sin ninguna de las dos, Inicio es el de antes y no se pide nada.

## 1. La regla

La decidió el dueño. Está en una sola función sin efectos, `ConcertLocation.choose`:

| Interruptor en Presto | Permiso de macOS | Zona que se usa |
| --- | --- | --- |
| Encendido | Dado | **Siempre la ubicación**, aunque haya ciudad. La ciudad se conserva, y Ajustes dice que manda la ubicación |
| Encendido | Negado, retirado o sin contestar | La ciudad, si la hay |
| Apagado | El que sea | La ciudad, si la hay |
| Sin ubicación y sin ciudad | | Ninguna: Inicio, sin la fila y sin pedirla |

Retirar el permiso en Ajustes del Sistema con Presto abierto lo aplica en el momento: lo avisa `CLLocationManagerDelegate`. Si se retira con Presto cerrado, al abrirlo se olvida dónde estaba y se borran los conciertos guardados; al devolverlo se lee otra posición, aunque no hayan pasado seis horas. Al abrir, macOS puede tardar en decir si hay permiso, o no decirlo: hasta su primer aviso vale lo guardado, sin escribir ni olvidar nada ([§ 10](#10-abrir-presto-no-espera-a-locationd)).

**Con permiso, pero sin una posición nueva** (acaba de abrirse, no hay wifi), vale **la última conocida**. Estar en otra ciudad es lo raro, y usar la escrita unos segundos en cada arranque cambiaría la fila dos veces. Si nunca ha habido ninguna, mientras tanto vale la ciudad, y Ajustes lo dice.

## 2. Permiso y privacidad

- El permiso se pide **al encender el interruptor** o con el botón «Permitir…» de Ajustes, nunca al abrir. Con el interruptor apagado ni siquiera se crea el gestor de ubicación.
- Una lectura con precisión reducida (`kCLLocationAccuracyReduced`), sin seguimiento. Se repite como mucho cada 6 h, al abrir o al volver a la app; tras un fallo, a los 15 min.
- La posición se convierte al llegar en una **zona de unos 39 × 20 km** (un geohash de cuatro caracteres, lo que admite la API: con seis contesta 400). Ninguna coordenada se guarda.
- **La posición aproximada se le da a Mapas de Apple** para saber cómo se llama el sitio, una vez por lectura ([§ 11](#11-ajustes-dice-dónde-estás)). El pie de Ajustes dice qué recibe cada uno, qué se queda en el Mac y cuándo se borra. Hasta el 1-1-2027 no se le daba a nadie.
- La zona solo viaja en la petición de la fila. No va en la de la portada, ni en la ficha de un concierto, ni en la clave de la caché, ni en el panel de rendimiento. Al imprimir los tipos que la llevan no se ve.
- La clave de la caché lleva un identificador al azar que cambia con la zona. No es un resumen (hash) de ella: con cuatro caracteres se probarían todos en un momento.
- **Lo que sí queda en el Mac, sin cifrar:** en las preferencias, la ciudad y la última zona, con el nombre del sitio; en la caché, los conciertos recibidos, con sus salas y ciudades. Apagar la ubicación o perder el permiso borra la última zona y su nombre. Cambiar de zona borra los conciertos guardados. Cerrar la sesión borra los conciertos y las páginas que se hayan abierto, pero no la ciudad, que es un ajuste.
- Lo que se escribe para buscar la ciudad va a Mapas de Apple (`MKLocalSearchCompleter`), y Ajustes lo dice. La ciudad ya elegida no se vuelve a enviar al abrir Ajustes.

README, `SECURITY.md` y este documento dicen lo mismo.

## 3. La petición

Va aparte de la portada (`HomeRecipe`), por dos motivos: tarda más (0,8–1,2 s) y así la portada no la espera, y la zona no sale de ahí. Si falla, Inicio sale igual, sin error. La fila se pone donde Apple deja su hueco (la cuarta, el 31-12-2026). Lo que contesta la API está en [`API-SIN-DOCUMENTAR.md`](../API-SIN-DOCUMENTAR.md#conciertos).

Al cambiar de zona, `LivePageSource.searchConcerts(_:)` quita la fila de antes en el momento, descarta lo que aún viniera en camino y pide la nueva. Lo demás de Inicio no se mueve.

La portada no espera a los conciertos ni la primera vez ni al actualizarla: se da por cargada sin ellos (`PageRecipe.isSettled`). Mientras llegan se siguen viendo los que había y, si no había, la fila ocupa ya su sitio con la misma altura, para que al rellenarse no se mueva nada. Lo de debajo solo se mueve si cambia que haya fila o no: si al final no hay ninguno, o fallan sin nada guardado (también si lo que falla es la portada, como al abrir sin red), el hueco se quita; y si antes no había ninguno, no se guarda hueco, y la fila aparece si los hay.

## 4. Qué se ve

- **La fila:** foto del artista con una hoja de calendario, artista, sala, y ciudad con día y hora. La hora es la de la sala; si Apple no dice su zona horaria, sale la fecha sin la hora. De varios días, las dos fechas. Lo que no viene no se inventa.
- **Los que ya han pasado** salen de la fila y de «Ver todo», y su página lo dice y no ofrece entradas. Sin hora de acabar se cuentan seis horas desde que empieza.
- **«Ver todo»:** los mismos 20 en rejilla. Apple no da más.
- **La página de un concierto:** artista (lleva a su página), fecha, lugar y los enlaces de venta. Se abren en el navegador, y solo si son `https`. Presto no vende nada ni les añade datos.
- **Ajustes › Conciertos:** el interruptor, qué manda ahora o qué falta, y la ciudad con las propuestas de Mapas debajo.

VoiceOver lee la fecha completa y la hoja de calendario no se repite. Todo crece con el tamaño del texto.

## 5. La firma

Con el runtime reforzado, macOS niega la ubicación sin preguntar si la firma no lleva `com.apple.security.personal-information.location`. Está en `App/Presto.entitlements`, sola, y se usa en las dos variantes y al volver a firmar en `Scripts/release.sh`. No necesita certificado de desarrollador. `Scripts/comprueba-publicacion.sh` exige ahora **exactamente** ese permiso: falla si falta y falla si hay otro.

El texto de la pregunta está en `Info.plist`, en los dos idiomas.

**Aviso:** la app publicada va firmada *ad hoc*, y macOS puede tomar cada versión por una app distinta y olvidar el permiso. En ese caso Ajustes ofrece «Permitir…» y mientras tanto se usa la ciudad. No está comprobado.

## 6. Pruebas

- `swift test` entero: 2358 pruebas, en verde. Cubren la regla en todas sus combinaciones, también retirar y devolver el permiso con la app abierta o cerrada; que abrir Ajustes no pregunta nada a Mapas; que Inicio no espera a los conciertos; la conversión; que un fallo de los conciertos no estropea Inicio; y que al cambiar de zona la fila de antes se va, no vuelve si llega tarde y se borra de la caché.
- Autotest de Ajustes en segundo plano: sin fallos. Los atajos y los clics en la barra lateral piden la ventana delante, y no se han probado.
- Vista previa, con datos inventados: la fila y su hueco, «Ver todo», la página (también la de uno ya celebrado) y Ajustes, en claro y oscuro, en los dos idiomas y con la letra al 200 %. Ahí se vio que el menú de entradas no crecía; ya crece.
- App real, con `PRESTO_CONCERTS_ZONE=eycs` (Lisboa) y una carpeta de datos aparte: «Ver todo» enseña los conciertos de esa zona, con foto, fecha, sala y ciudad, y la página de uno de ellos, la dirección y el menú de entradas. La fila de Inicio queda por debajo de lo que cabe en la captura: con datos reales no se ha visto.
- Compilación pública: pasa `comprueba-publicacion.sh`. Lleva solo el permiso de la ubicación, los textos en los dos idiomas y el runtime reforzado.
- VoiceOver no se ha escuchado: solo se ha comprobado qué textos recibe.

## 7. Límites

- **Cancelados o aplazados:** Apple no lo dice. En las respuestas leídas (fila, «Ver todo» y ficha) solo vienen nombre, principio, final, zona horaria, enlace, entradas y de quién son los datos. Si alguno se cancela, Presto lo enseña como los demás.
- **Varios días** son veinticuatro horas o más entre el principio y el final: muchos conciertos acaban de madrugada y no duran dos días.
- **Sin zona horaria**, el día es el de la zona del Mac. Como los conciertos son de cerca, casi siempre es el mismo.
- **Con la hora del Mac mal puesta** se ocultan o se enseñan a destiempo los conciertos que ya han pasado y los directos.

## 8. Por comprobar en el Mac del dueño

No se ha pedido el permiso ni se ha aceptado ningún diálogo. Falta:

1. Abrir Presto: no debe preguntar nada.
2. Ajustes › Conciertos: escribir una ciudad, elegirla y ver la fila en Inicio.
3. Encender la ubicación: sale la pregunta de macOS con el texto de Presto. Al aceptar, Ajustes dice que manda la ubicación y la fila cambia.
4. Con Presto abierto, quitarle el permiso en Ajustes del Sistema › Privacidad y seguridad › Localización: vuelve la ciudad. Darlo otra vez: vuelve la ubicación.
5. Apagar el interruptor: vuelve la ciudad.
6. Abrir un concierto y pulsar una entrada: se abre en el navegador.
7. Cerrar y abrir Presto con la ubicación encendida: la fila sale con los de cerca desde el principio, sin pasar por los de la ciudad.
8. Al instalar la versión siguiente, mirar si macOS vuelve a preguntar.

## 9. Cómo deshacerlo todo

Sin tocar código: apagar el interruptor y borrar la ciudad. Del todo: revertir los commits de la rama; las claves `concerts.*` de las preferencias se quedan sin uso.

## 10. Abrir Presto no espera a `locationd`

Rama `trabajo/fase-10-arranque-sin-ubicacion`.

**Qué pasaba.** El 1-1-2027 Presto estuvo 56 segundos abierto sin ventana. Con la ubicación encendida, `ConcertLocation.init` creaba el `CLLocationManager` y leía `authorizationStatus`. Lo hacía al construir `AppEnvironment.shared`: en el hilo principal y antes de pintar nada.

**Por qué.** Crear el gestor y leer el permiso son llamadas síncronas a otro proceso, `locationd`, por `com.apple.locationd.desktop.synchronous`. Casi siempre son unos milisegundos. Esa vez `locationd` registró la app en unos 18 ms, pero no aceptó la conexión síncrona hasta 56 s después. En cuanto contestó, Presto siguió. Su registro no dice por qué tardó. Se ve que siguió haciendo otras cosas, y que justo antes de contestar despachó de golpe decenas de avisos de Bluetooth atrasados; de ahí no se saca la causa. Presto no lo puede evitar, así que lo que tiene que hacer es no esperarlo.

**Qué hace ahora.**

- `CoreLocationSystem` se crea, se consulta, se usa y se suelta en un hilo propio con su bucle de eventos (`RunLoopThread`, en `LocationReader.swift`). El hilo principal le deja encargos y no espera ni a que arranque. Sin la ubicación encendida no hay hilo.
- `LocationReading` ya no tiene `permission`: no hay a quién preguntárselo en el acto. El permiso solo llega por `onPermissionChange`, y hasta entonces `ConcertLocation.permission` es `nil`.
- **Hasta el primer aviso** vale lo guardado: la misma búsqueda y la misma última posición, sin escribir nada ni llamar a `onChange`. Si `locationd` no contesta nunca, se queda así y lo demás de la app no se entera.
- **Permiso retirado con Presto cerrado:** se olvida la posición al llegar el aviso. Hasta entonces se ven los conciertos guardados de esa zona. Antes se olvidaba antes de pintar, a cambio de esperar.
- **Al encenderla en Ajustes** se pregunta solo si el primer aviso dice que no se ha contestado. Lo que llegue después de apagarla no vale, aunque se vuelva a encender.
- **Ajustes, mientras no se sabe:** «Se está usando tu ubicación» si hay una posición guardada, y «Buscando tu ubicación…» si no. Nunca que falta el permiso.
- Al abrir, la posición se sigue leyendo con la primera página ya pintada, aunque el aviso llegue antes.

**Por qué un hilo y no las API asíncronas.** `CLServiceSession`, la que da el permiso sin gestor, no existe en macOS (`API_UNAVAILABLE(macos)`). `CLLocationUpdate.liveUpdates` solo lo dice poniéndose a seguir la posición, y aquí se quiere una lectura cada seis horas.

**Comprobado en macOS 27.3.1** con un programa aparte que no pide nada: con el gestor en otro hilo y el principal parado a propósito, el aviso llega. En el registro del sistema, todas sus llamadas a Core Location, también la síncrona, salen de ese otro hilo o de los de la propia biblioteca, y ninguna del principal.

**Pruebas.** `LocationReaderTests` pone un `locationd` de mentira que no contesta hasta que la prueba se lo dice, y se lo dice con `ConcertLocation` ya creada y en uso. No mira el reloj. `ConcertLocationTests` cubre lo demás: lo guardado hasta el aviso, el permiso retirado, encender, apagar sin respuesta y lo que dice Ajustes. Contra el código de antes, con el mismo punto de prueba, fallan. `AppCoreTests`, 884 en verde. `PrestoUITests`, 1120 con un fallo, `theSidebarCanBeHiddenAsSoonAsItIsBack`, que también falla sin estos cambios.

**Por comprobar en el Mac del dueño:** abrir Presto con la ubicación encendida, y apagarla y volverla a encender en Ajustes. La pregunta de macOS, pedida desde el otro hilo, no se ha visto salir.

**Cómo deshacerlo:** revertir los commits de la rama. No cambia nada de lo guardado.

## 11. Ajustes dice dónde estás

**Qué pasaba.** Con la ubicación encendida y leída, y sin ciudad escrita, el campo de la ciudad se quedaba vacío. Parecía que Presto no la había conseguido.

**Qué hace ahora.** El campo enseña el nombre del sitio con el símbolo de la ubicación. No está escrito en él: no es la ciudad elegida, no tiene ✕, no se busca en Mapas y no cambia la zona. Al pulsar se quita y se escribe como siempre; si no se elige ninguna, vuelve. Con una ciudad elegida, el campo es suyo y el sitio se dice en el aviso de encima, que lo dice siempre.

| Situación | Campo sin ciudad | Aviso |
| --- | --- | --- |
| Leyendo la posición, o esperando el nombre | «Buscando tu ubicación…» | Lo mismo |
| Con el nombre | El nombre | «Se está usando tu ubicación: …», o «(…) en lugar de la ciudad» |
| Mapas falla, no sabe o lleva 10 s sin contestar | «Ubicación aproximada» | «Se está usando tu ubicación.» |
| Falla la lectura, sin permiso o apagada | Vacío, como antes | Como antes |

**De dónde sale el nombre.** De `MKReverseGeocodingRequest` (`MapPlaces.swift`), que sustituye a `CLGeocoder` en macOS 26. Con la posición aproximada que da macOS y no con el centro de la zona, que en 39 × 20 km puede caer en el pueblo de al lado. Las coordenadas van dentro de `LocationFix`, que no deja leerlas, y se sueltan al contestar Mapas o al apagar la ubicación. La petición se crea fuera del hilo principal y los conciertos no la esperan.

**Cuándo se pregunta.** Una vez por lectura. El nombre se guarda con la última lectura, sale en el acto al abrir y se borra con ella. Si falló, o si la lectura es de una versión anterior y no tiene nombre, hay que leer otra vez la posición, porque no se guardó: al abrir, o al volver a la app con 15 min de margen. Si Mapas contesta que ahí no hay ciudad, no se insiste.

**Comprobado.** `ConcertLocationTests`, con un Mapas de mentira: llega, no llega, llega tarde, falla, llega con la ubicación ya apagada o sin permiso, con ciudad escrita y con una lectura guardada sin nombre. El campo, en una ventana de prueba, con el foco y escribiendo. Capturas de la vista previa en claro y oscuro, en los dos idiomas y al 200 % con un nombre largo: en el campo se corta, como una ciudad escrita, y en el aviso sale entero. Con Mapas de verdad, solo con el centro de ciudades conocidas: contesta en unos 0,1 s, 0,5 la primera vez. **Por comprobar en el Mac del dueño:** el nombre que sale con su posición, y oírlo con VoiceOver.

**Cómo deshacerlo:** revertir su commit. Las lecturas guardadas valen para las dos versiones.
