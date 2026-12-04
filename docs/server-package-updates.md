# Actualizaciones automáticas de paquetes estables en Atlas y Pico

## Objetivo

Atlas y Pico siguen usando la configuración declarativa versionada en
`/home/juan/nixos`, pero no necesitan ejecutar `git pull` cada día para
recibir actualizaciones de paquetes.

La política separa las revisiones de NixOS que definen la infraestructura de
los paquetes ordinarios:

- `nixpkgs-stable`: revisión fijada en `flake.lock`; aporta el árbol de
  módulos NixOS y los componentes críticos protegidos.
- `nixpkgs-server-packages`: misma rama estable `nixos-26.11`, consultada
  diariamente por el servicio local sin escribir `flake.lock`.

## Componentes protegidos

El módulo `modules/server/automatic-package-updates.nix` fija expresamente
estos componentes a la revisión revisada de `nixpkgs-stable`:

- `boot.kernelPackages`
- `systemd.package`
- `nix.package`
- `virtualisation.docker.package`

Además, antes de aplicar una actualización compara la clausura candidata con
la generación arrancada. Si cambian `kernel`, `kernel-modules`, `initrd` o
`systemd`, no aplica ninguna parte de esa actualización. La generación
pendiente se deja para una PR y un despliegue manual.

Los cambios de configuración, firewall, redes, almacenamiento, servicios,
migraciones y versiones de imágenes Arcane continúan por el flujo de PR y
`nix-maintain`. Arcane Manager y Agent siguen actualizándose juntos y con sus
copias de seguridad previas.

## Primera activación

La migración de 26.11 y la instalación del temporizador requieren un único
despliegue manual de esta configuración en cada servidor. Después de fusionar
la PR, sincroniza el checkout de cada servidor una vez y prepara la generación
con el mantenimiento habitual:

```bash
cd /home/juan/nixos
git pull --ff-only
nix-maintain
```

La primera generación de 26.11 puede cambiar kernel, initrd o systemd. En ese
caso se activa con un reinicio manual planificado. El temporizador de paquetes
solo empezará a ejecutarse cuando arranque la generación nueva. A partir de
entonces, las actualizaciones de paquetes no necesitan más `git pull`.

## Horarios

El temporizador ejecuta una comprobación diaria escalonada:

| Servidor | Hora local | Retraso aleatorio máximo |
|---|---:|---:|
| Atlas | 04:00 | 45 minutos |
| Pico | 05:30 | 45 minutos |

El temporizador es persistente: systemd intenta recuperar una ejecución
perdida cuando vuelve a estar disponible el servidor.

## Qué hace cada ejecución

1. Comprueba que `/home/juan/nixos` existe y que el checkout está limpio. No
   ejecuta `git pull`, no modifica Git y no escribe `flake.lock`.
2. Comprueba que no hay una generación manual pendiente de reinicio.
3. Resuelve la rama `nixos-26.11` una sola vez y conserva el SHA exacto para
   toda la ejecución.
4. Construye la clausura candidata completa del servidor.
5. Compara kernel, módulos, initrd y systemd con el sistema arrancado.
6. Si los componentes protegidos no cambian, ejecuta `nixos-rebuild switch`
   con esa misma revisión exacta de paquetes.
7. Si la construcción falla, no aplica nada. Si detecta un componente
   protegido diferente, deja la actualización sin aplicar para revisión manual.

No hay reinicio automático. Las actualizaciones de paquetes pueden reiniciar
servicios que los consuman; por eso los servicios importantes deben seguir
comprobándose después de cada ejecución.

## Diagnóstico

Consultar el temporizador y su próxima ejecución:

```bash
systemctl list-timers nixos-stable-package-update.timer
systemctl status nixos-stable-package-update.timer --no-pager
```

Consultar el último resultado:

```bash
systemctl status nixos-stable-package-update.service --no-pager
journalctl -u nixos-stable-package-update.service -n 200 --no-pager
```

Ejecutar una comprobación manual sin esperar al temporizador:

```bash
sudo systemctl start nixos-stable-package-update.service
```

Un mensaje `SKIP` indica una omisión intencionada, por ejemplo una generación
pendiente de reinicio o un cambio en los componentes protegidos. Un error de
construcción o de resolución se registra como fallo y no activa una generación.

## Mantenimiento manual

`nix-maintain`, `nix-apply-locked` y `nix-update` deben utilizar también el
input independiente `nixpkgs-server-packages` de 26.11 para no volver a una
revisión antigua de paquetes. Los cambios críticos continúan usando
`operation = "boot"` y el flujo de backup existente para Arcane.
