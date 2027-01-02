# Sesión Niri + Noctalia

Titan y Elytra mantienen KDE Plasma como sesión predeterminada y añaden Niri
con Noctalia como sesión Wayland alternativa. Noctalia se inicia desde la
configuración de Niri, no como servicio global: no se carga al entrar en Plasma.

El agente de autenticación Polkit se inicia únicamente en Niri. No se instala
su entrada XDG global, por lo que KDE conserva su agente habitual. Niri también
incluye XWayland Satellite para aplicaciones X11 que lo necesiten.

## Seleccionar la sesión

1. Cierra la sesión actual.
2. En SDDM, abre el selector de sesiones.
3. Selecciona **Niri** para entrar en Niri + Noctalia.
4. Para volver a KDE, cierra sesión y selecciona **Plasma**.

Plasma sigue siendo la sesión predeterminada de SDDM. La configuración de Niri
se instala mediante Home Manager solo en los dos equipos de escritorio.

## Atajos principales

| Atajo | Acción |
| --- | --- |
| Super + Shift + / | Mostrar la chuleta de atajos |
| Super + Space o Super + D | Abrir el lanzador Noctalia |
| Super + S | Centro de control |
| Super + Shift + , | Ajustes de Noctalia |
| Super + Enter | Abrir Konsole |
| Super + E | Abrir Dolphin |
| Super + B | Abrir Firefox |
| Super + L | Bloquear sesión |
| Alt + Tab | Cambiar de ventana |
| Super + Q | Cerrar ventana |
| Super + flechas | Cambiar el foco |
| Super + Ctrl + flechas | Mover ventanas o columnas |
| Super + 1…9 | Cambiar de espacio de trabajo |
| Super + Ctrl + 1…9 | Mover la columna al espacio de trabajo |
| Super + R | Cambiar anchura de columna |
| Super + F | Maximizar columna |
| Super + Shift + F | Pantalla completa |
| Super + V | Alternar ventana flotante |
| Super (pulsar y soltar) | Mostrar Overview |

Las teclas de volumen y brillo del portátil utilizan los controles de Noctalia.
Las capturas usan Print, Ctrl + Print y Alt + Print para pantalla, monitor y ventana.

La chuleta de Niri muestra los atajos con título. Los atajos sin título siguen
funcionando, pero no se presentan como acciones destacadas.

## Validación y despliegue

El archivo KDL se valida durante la construcción con la misma versión de Niri
fijada por el Flake.

Desde el checkout actualizado:

    nix flake check --no-build --show-trace
    nixos-rebuild build --flake .#titan
    nixos-rebuild build --flake .#elytra

Después de revisar las construcciones, aplica en cada equipo:

    sudo nixos-rebuild switch --flake .#titan
    sudo nixos-rebuild switch --flake .#elytra

No se cambia el kernel, los controladores, el scheduler, la configuración de
energía ni las opciones específicas de GPU de ninguno de los dos equipos.
No se modifica la configuración de Atlas, Pico ni Palco.
