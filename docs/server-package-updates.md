# Actualizaciones automáticas de paquetes estables en Atlas y Pico

## Objetivo y límites

Atlas y Pico consultan diariamente las ramas estables declaradas en el flake (NixOS 26.11 y Home Manager release-26.11). El actualizador no sincroniza Git, no modifica `flake.lock`, no crea commits y no reinicia los servidores.

El temporizador consulta las ramas remotas, resuelve sus revisiones exactas y compara el sistema base con el candidato. Solo instala automáticamente una actualización cuando permanecen idénticas las derivaciones protegidas:

- Kernel, árbol de módulos e initrd.
- systemd.
- Docker Engine.
- systemd-boot y Nix.
- NetworkManager, NetBird, OpenSSH y herramientas de firewall/red.
- util-linux y e2fsprogs.

Si una de esas derivaciones cambia o no se puede evaluar, la actualización completa se aplaza. El objetivo es no reiniciar ni cambiar en caliente el motor de contenedores, la conectividad remota, el firewall, el arranque o las herramientas de almacenamiento. Los paquetes estables restantes se construyen y aplican mediante el flujo existente `nix-maintain`, con `switch`; no se reinicia el host.

Esto no es un filtro CVE: NixOS Stable entrega un conjunto coherente de paquetes y no permite seleccionar de forma general solo las derivaciones con una corrección de seguridad. Las ramas estables también incorporan correcciones de errores y actualizaciones conservadoras.

## Horario

- Atlas: diariamente a las 04:00, con `RandomizedDelaySec=45min`.
- Pico: diariamente a las 05:30, con `RandomizedDelaySec=45min`.

El temporizador es persistente: systemd puede recuperar una ejecución perdida tras volver a arrancar. Ambos equipos comparten un bloqueo en `/run/lock/nixos-maintenance.lock`, por lo que la tarea no se solapa con un mantenimiento manual.

## Guardas de seguridad

En la primera activación de esta política, después de desplegar la PR, ejecuta una vez `nix-maintain` en cada servidor. Ese mantenimiento registra el commit de configuración aprobado y la línea base de Nixpkgs/Home Manager. A partir de ahí, las actualizaciones de paquetes no requieren `git pull`.

El actualizador se detiene si:

- El checkout `/home/juan/nixos` no está limpio o no está en `main`.
- El commit local difiere del último commit de configuración aprobado mediante `nix-maintain`.
- Hay un reinicio pendiente o no se puede determinar su estado.
- `flake.lock` ha avanzado respecto de la línea base de la última actualización automática sin que se haya ejecutado antes el mantenimiento manual.
- Cambia una derivación protegida o no se puede evaluar.

Los aplazamientos y errores se guardan en `/var/lib/nixos-stable-update/status` y en el journal. Los archivos de revisiones aplicadas se comparten entre el servicio root y el usuario `juan` para que el mantenimiento manual no pueda degradar los paquetes. Los registros compartidos se publican mediante sustitución atómica y usan permisos `0660` dentro del directorio `2770`, de modo que ambos contextos puedan reemplazarlos sin depender de los permisos del archivo anterior.

```bash
systemctl list-timers nixos-stable-package-update.timer
systemctl status nixos-stable-package-update.service --no-pager
journalctl -u nixos-stable-package-update.service -n 100 --no-pager
sudo cat /var/lib/nixos-stable-update/status
```

El estado conserva las revisiones estables aplicadas para que un `nix-maintain` manual posterior no revierta accidentalmente los paquetes a una revisión anterior del lockfile. Si el lockfile estable cambia tras una PR revisada, el mantenimiento manual utiliza ese nuevo pin y establece una nueva línea base.

## Flujo para cambios de infraestructura

Los cambios de configuración siguen siendo manuales:

1. Revisar y fusionar la PR.
2. En Atlas y/o Pico, ejecutar `git pull --ff-only`.
3. Ejecutar `nix-maintain` para construir, validar y preparar la generación con `operation = "boot"`.
4. Revisar el resultado de `nix-reboot-check` y reiniciar manualmente cuando corresponda.

El actualizador automático no hace `git pull`. Si detecta que el checkout cambió y aún no se ha aprobado mediante `nix-maintain`, espera.

## Relación con el informe de PR

El workflow `nixos-check.yml` compara las derivaciones de la base y la rama candidata y publica un informe para Atlas y Pico. Distingue entre cambios de kernel/módulos/initrd/systemd que requieren reinicio y cambios en componentes protegidos que requieren revisión manual. El informe no despliega nada ni determina si un servicio real está sano.
