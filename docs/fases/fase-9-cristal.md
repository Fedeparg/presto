# Fase 9 — El cristal lo decide quien usa el Mac

macOS 27 tiene en Ajustes del Sistema > Aspecto un control deslizante que va del cristal más transparente al más teñido. Presto lo sigue en todo lo que flota.

## Cómo se respeta

**No hay API para leerlo, ni hace falta.** El sistema se lo aplica él solo a su material, `glassEffect(.regular)`, y a los controles estándar. Lo que dice Apple:

- El aspecto de los dos cristales, normal y claro, cambia si la persona ha elegido otro en los ajustes ([Materials](https://developer.apple.com/design/human-interface-guidelines/materials)).
- Con componentes estándar la adaptación es automática; lo propio hay que probarlo con distintos ajustes ([Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)).

El valor se guarda en una preferencia interna (`NSGlassTintAmount`, de 0 a 1). **La app no la lee:** no está documentada. Solo se usa en las pruebas, como argumento del proceso, para ver cada superficie sin tocar los ajustes del Mac.

## Qué ha cambiado

- **Los avisos** («Añadida a la biblioteca») llevaban `.regularMaterial`, que no sigue el control. Ahora van en cristal.
- **Todo pasa por `floatingGlass`** (`Support/Glass.swift`): cápsula, letra a pantalla completa, controles del vídeo, botones sobre la foto del artista y avisos.
- **«Reducir transparencia»** los deja opacos a todos. Antes solo lo hacían la cápsula y la letra a pantalla completa.
- `SystemGlassTests` falla si alguien pone un desenfoque propio.

## Lo que se probó y no se hizo

Con el control en 0 se lee el texto de debajo de la cápsula. Un desenfoque fijo detrás (`.ultraThinMaterial`) lo borraba, pero también anulaba lo que se ha elegido. Quien quiera la cápsula más legible mueve el control, y cambia en todas las apps.

## La excepción

El velo del minirreproductor es un material fijo y no cambia con el control. No es un control que flota: funde la carátula con los botones y tiene que oscurecerla siempre lo mismo, porque encima va texto blanco.

## Comprobado

Interfaz de prueba en macOS 27.3, con el control en 0, 0,5 y 1: la cápsula, la página de un artista y la letra cambian; el minirreproductor, no.

Los avisos y los controles del vídeo, sobre colores lisos puestos a propósito como caso extremo, en claro y en oscuro:

- **Avisos:** se leen en todos los casos menos uno justo, 4,0:1 con el control en 0, en claro y sobre una foto casi negra. En ese sitio son 6,0 con 0,5 y 10,2 con 1.
- **Tiempos del vídeo:** iban en color secundario y se quedaban entre 2,0 y 3,1, también sobre negro. Ahora van en el principal; no se ha vuelto a medir el contraste.
- **Botones del vídeo:** sobre una escena blanca o amarilla, unos 2,0 con el control en 0 o en 0,5, y unos 5 con 1. Es el cristal del sistema y se deja así.

Las capturas del README se hacen con el control en 0,5, sea cual sea el del Mac.

**Sin comprobar:** mover el control con la app abierta, «Reducir transparencia» encendido y macOS 26, que no tiene este deslizante.
