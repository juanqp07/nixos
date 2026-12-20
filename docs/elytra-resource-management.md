# Gestión de recursos de Elytra

Auditoría específica de **Elytra** (Lenovo LOQ Essential 15IRX11, Intel Core i5-13450HX, RTX 5050 Laptop, 16 GiB RAM). El sistema actual ejecuta **NixOS 27.05 Axolotl** con el kernel firmado de EACNix/Bazzite **7.2.9-ogc3.1.fc44.x86_64**. Los cambios de este documento se limitan al portátil; Titan y los servidores conservan su configuración.

La prioridad es mantener el escritorio KDE/Wayland fluido mientras se usan navegador, herramientas de desarrollo, compilaciones y juegos. Los registros del 12 de noviembre de 2026 y la captura del 15 de diciembre de 2026 sirven como línea base, no como prueba de que una única pieza sea la causa de todos los bloqueos.

## Revisión de memoria para gaming (18 de diciembre de 2026)

La política compartida de escritorio en `modules/desktop/gaming.nix` se ajusta tras un kill real de `earlyoom` sobre Overwatch 2 en Titan:

- ZRAM `zstd` al 50 % en ambos escritorios (16 GiB → ~8 GiB lógicos). Se elimina la excepción local de Titan al 25 % (~4 GiB), que se llenaba durante la partida.
- `earlyoom` conserva los umbrales comunes de 5 %/5 % (SIGKILL implícito al 2,5 %/2,5 %) y añade `--prefer '(firefox|Web|Discord)'`: si hay que matar, elige antes Firefox/Discord que el juego activo. No se usa `--ignore`, de modo que el juego sigue siendo candidato si no queda otro consumidor.
- Elytra deja de sobrescribir los umbrales locales a 10 %/10 %. Con 16 GiB y un juego de ~8 GiB, ese 10 % podía adelantar el SIGTERM al juego.
- Atlas y Pico no cambian: conservan `earlyoom` en 5 %/5 %, zram `lz4` al 75 % y 50 % respectivamente, y `vm.overcommit_memory = 1` solo en Atlas.

Esta revisión es solo de configuración hasta que se aplique y valide la generación; el monitor de Titan registró el kill con 4,74 % de memoria disponible y 0,01 % de swap libre, sin fallos de MCE/EDAC ni reinicios de `amdgpu`.

## Cambios de esta revisión

### 1. Nix: ejecutar compilaciones como carga de fondo

En `hosts/portatil/configuration.nix`:

```nix
nix.settings = {
  max-jobs = 2;
  cores = 2;
};

nix.daemonCPUSchedPolicy = "idle";
```

Antes Elytra permitía 4 derivaciones simultáneas y solicitaba 2 cores por derivación: hasta 8 cores de build para los builders que respetasen `NIX_BUILD_CORES`. Ahora se limita a 2 derivaciones y 2 cores por derivación: 4 cores solicitados como máximo.

Además, `nix.daemonCPUSchedPolicy = "idle"` hace que el daemon y sus procesos de compilación hereden la política de CPU `SCHED_IDLE`. El módulo de NixOS documenta expresamente este modo para equipos de escritorio y portátiles con periodos puntuales de compilación: los builds ceden CPU a las tareas interactivas. La contrapartida es que pueden tardar más si el equipo mantiene una carga interactiva continua.

No es una cuota rígida: `cores` se traduce en `NIX_BUILD_CORES`, y cada builder debe respetar esa sugerencia. `max-jobs` sí limita cuántas derivaciones se ejecutan en paralelo.

Referencias:
- https://nix.dev/manual/nix/2.34/advanced-topics/cores-vs-jobs.html
- https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/services/system/nix-daemon.nix

### 2. sched-ext / scx_cosmos: conservar el scheduler, con vigilancia

El módulo compartido activa `services.scx-loader` y selecciona `scx_cosmos`; Elytra utiliza el modo `Auto` desde `hosts/portatil/configuration.nix`. No se desactiva en esta revisión.

Hay una incidencia upstream de `scx_cosmos` (#3247) que registró un `runnable task stall` y un hilo de KWin ejecutándose con clase real-time. El mantenedor explicó que el servidor de deadlines de sched_ext del kernel 7.0 mitigaba ese caso. Elytra no usa `linuxPackages_latest`: `eacnix.mode = "system"` fija el kernel firmado de Bazzite `7.2.9-ogc3.1.fc44.x86_64`, que incluye sched_ext y supera el 7.0 citado. Por eso esa incidencia concreta no justifica retirar ahora sched-ext, pero no garantiza que cualquier versión o configuración de sched-ext esté libre de regresiones.

Si vuelve a haber una congelación, hay que conservar el journal de `scx_loader` y buscar mensajes `runnable task stall`, reinicios del scheduler o avisos del watchdog antes de atribuir el problema a ZRAM o a NVIDIA.

Referencias:
- https://github.com/sched-ext/scx/issues/3247
- https://github.com/sched-ext/scx/blob/main/scheds/rust/scx_cosmos/README.md
- https://github.com/NixOS/nixpkgs/blob/master/pkgs/top-level/linux-kernels.nix

### 3. ZRAM: conservarla hasta tener evidencia contraria

Elytra tiene `zramSwap.enable = true`, algoritmo `zstd`, una capacidad lógica máxima predeterminada del 50 % (8 GiB) y ningún dispositivo de swap en disco (`swapDevices = [ ]`). Ese 50 % es un límite lógico; no reserva 8 GiB de RAM física al arrancar.

En el informe aportado se observaron aproximadamente 3,3 GiB de datos almacenados en ZRAM y 935 MiB comprimidos. La presión de memoria PSI era 0 en la captura y quedaban unos 3,4 GiB disponibles. No estaba cerca de la capacidad máxima lógica y no hay evidencia de que ZRAM estuviera provocando presión sostenida en ese momento. El 15 de diciembre de 2026, sin swap en disco, ZRAM figuraba activa con zstd, 7,7 GiB de capacidad lógica y uso de 0 B en la muestra, con PSI de memoria 0.

Desactivarla ahora dejaría a Elytra sin swap. Con 16 GiB y cargas de desarrollo, navegador y emuladores, eso podría adelantar situaciones de OOM en lugar de resolver los bloqueos. Se conserva `zstd`, el límite del 50 %, `vm.swappiness = 100` y `vm.page-cluster = 0`. No se cambia el algoritmo o la política de intercambio sin comparar presión de memoria, latencia y compresión durante una carga reproducible.

Referencia: https://docs.kernel.org/admin-guide/blockdev/zram.html

## Decisiones que se mantienen

| Área | Configuración | Motivo |
|---|---|---|
| earlyoom | Umbrales comunes de 5 %/5 % y `--prefer '(firefox|Web|Discord)'` | La revisión del 18 de diciembre dejó de usar 10 %/10 % en Elytra y protege al juego de un kill prematuro; SIGKILL implícito al 2,5 % |
| systemd-oomd | Política existente | PSI de memoria a cero en la captura; no hay base para hacerla más agresiva |
| ZRAM | zstd, máximo lógico 50 % | Hay uso real de swap comprimido y no existe swap en disco |
| Swappiness / page-cluster | 100 / 0 | Ajustes coherentes con swap comprimido; no se han medido beneficios de alterarlos |
| Nix builds | 2 trabajos × 2 cores solicitados + `SCHED_IDLE` | Priorizar la respuesta del escritorio durante `nix-maintain` |
| Scheduler | `scx_cosmos`, modo `Auto` | El kernel fijado es EACNix/Bazzite 7.2.9-ogc3.1; se conserva y se vigila el watchdog |
| Kernel | EACNix/Bazzite 7.2.9-ogc3.1 (`eacnix.mode = "system"`) | Es la selección firmada que exige la ruta EAC; no se sustituye por `linuxPackages_latest` por separado |
| NVIDIA | PRIME offload y Dynamic Boost | No se ha demostrado un problema de potencia sostenida ni de temperatura; hallazgo de Secure Boot pendiente en `docs/eac-linux-v2.md` |
| Térmicas | thermald + perfiles PowerDevil | CPU a unos 64 °C en la captura del 12 de noviembre y 51-57 °C el 15 de diciembre, sin evidencia de throttling |

### Por qué no se cambia systemd-oomd

El diagnóstico anterior mostró PSI de memoria a cero y no registró eventos OOM/OOM-kill. Las unidades de la sesión tenían vigilancia de presión de memoria, pero no se observó el umbral mantenido necesario para que systemd-oomd actuara. Se conserva la política actual en vez de terminar procesos de forma más agresiva.

## Hallazgos del diagnóstico del 12 de noviembre de 2026

Estos datos son históricos y corresponden al estado de entonces, cuando Waterfox era el navegador principal. El repositorio migró después a Firefox como navegador por defecto en Titan y Elytra; las conclusiones de entonces no se atribuyen a Firefox.

- **Waterfox fue el proceso más llamativo.** Un proceso `WebExtensions` rondaba 4,2 GiB RSS y aproximadamente el 37 % de un core lógico; otros procesos de Waterfox también consumían CPU y memoria. El porcentaje de `ps` es por core, no porcentaje de toda la CPU del equipo. Esto merece revisión desde `about:processes` y `about:memory`; no se modifica la configuración del navegador a ciegas ni se atribuye el consumo a una extensión sin identificarla.
- **RAM/ZRAM:** había memoria disponible y PSI de memoria a cero. El uso de ZRAM no demuestra por sí mismo thrashing.
- **CPU:** la temperatura del paquete rondaba 64 °C, sin señal clara de throttling térmico en esa muestra.
- **NVIDIA:** la RTX 5050 estaba en P8 con unos 3,5 W en reposo; el límite actual reportado era 50 W (por defecto 35 W, máximo 65 W). No estaba demostrado que se quedase bloqueada en 35 W. Los avisos ACPI/SBIOS del arranque no bastan para justificar overrides de ACPI, cambios de límites de potencia o parámetros forzados.
- **Almacenamiento:** la raíz estaba al 83 % con unos 76 GB libres. Las muestras no mostraron espera de E/S sostenida que justifique cambiar ahora la optimización del almacén Nix.

Estos datos son una captura puntual. Para encontrar la causa de un bloqueo hay que repetir la recogida mientras ocurre y conservar los registros del kernel y del scheduler.

## Estado verificado el 15 de diciembre de 2026

Comprobaciones ejecutadas en el portátil:

- **Sistema:** NixOS 27.05 Axolotl, kernel EACNix/Bazzite `7.2.9-ogc3.1.fc44.x86_64`, KDE Plasma/Wayland, Firefox instalado tras la retirada de Waterfox.
- **CPU/térmicas/scheduler:** microcódigo `0x137`, `scx_loader` activo con `scx_cosmos 1.1.8` en modo `Auto` y `sched_ext` habilitado; paquete a 51-57 °C y sin throttling evidente en la muestra. Wi-Fi RTL8852BE (`rtw89_8852be`) conectado; Bluetooth activo.
- **Memoria:** ZRAM zstd activa, 7,7 GiB de capacidad lógica y 0 B usados en la muestra; PSI de memoria 0. Sin swap en disco.
- **Almacenamiento:** raíz NVMe ext4 al 93 % con unos 32 GiB libres; `/boot` al 44 %. La cifra del 83 % del 12 de noviembre ya no representa el estado actual.
- **Java:** `java` y `javac` disponibles en `/run/current-system/sw/bin/`; Temurin JDK 25.0.5.1+2 LTS (`javac 25.0.5.1`), instalado por `temurin-bin-25` en `modules/common/development.nix`. No es solo un JRE.
- **Lock de mantenimiento:** `/run/lock/nixos-maintenance.lock` es `0660 root:users`; el usuario `juan` pertenece al grupo `users` y `flock -n` sobre el lock funciona. Las reglas tmpfiles del repositorio mantienen propietario y permisos; no requiere cambios.
- **Secure Boot y NVIDIA:** Secure Boot está desactivado en el firmware (`SecureBoot=0`, `SetupMode=0`) y el arranque actual entra por GRUB de EACNix con `lockdown=integrity`; los módulos NVIDIA firmados por Universal Blue no están siendo aceptados y la dGPU no está en uso. Es un pendiente de intervención en firmware/claves documentado en `docs/eac-linux-v2.md`; no se desactiva el lockdown ni se cargan módulos sin firma.
- **GameMode:** `gamemoded -t` fallaba al aplicar el gobernador `performance` y `split_lock_mitigate` porque `juan` no pertenecía al grupo `gamemode`, cuyo acceso sin contraseña concede la regla polkit. Esta rama añade `users.users.juan.extraGroups = [ "gamemode" ];` en la configuración de Elytra. Requiere activar la generación y volver a iniciar sesión (o reiniciar) para que el proceso de usuario reciba el grupo.
- **Servicio Horizon:** `horizon-native-mod-sdk.service` fallaba al arrancar antes de que Wi-Fi tuviera DNS (`Could not resolve hostname`). Esta rama añade reintento con límite para que no bloquee el arranque con `NetworkManager-wait-online` y que un fallo persistente quede visible. El cambio se aplicará al construir/activar la nueva generación.
- **Entrada por defecto de systemd-boot:** la variable EFI `LoaderEntryDefault` apunta a `opensuse-tumbleweed-7.2.6-1-default-1.conf` y `LoaderConfigTimeout=8`, pese a que la configuración Nix fija `timeout=0`. Queda pendiente revisar `/boot` y las variables EFI con root/firmware y corregir la entrada de recuperación; no se modifica desde Nix.

## Recogida de datos si vuelve a ocurrir

Ejecutar durante la carga problemática:

```sh
zramctl
swapon --show
free -h
vmstat 1
cat /proc/pressure/cpu
cat /proc/pressure/memory
cat /proc/pressure/io
cat /sys/kernel/sched_ext/state
systemctl show nix-daemon.service -p CPUSchedulingPolicy
systemctl status scx_loader.service earlyoom.service systemd-oomd.service
journalctl -b -k -g 'sched_ext|runnable task stall|NVRM|Xid|oom|Out of memory|i915' --no-pager
journalctl -b -u scx_loader.service -u nix-daemon.service --no-pager
```

En el navegador actual (Firefox), abrir `about:processes` y ordenar por CPU y memoria. Anotar la pestaña o extensión asociada al proceso que crece; no basta con mirar el consumo total del navegador.

Para comparar el cambio de Nix, repetir el mismo mantenimiento con las mismas entradas del flake. Registrar duración, respuesta del escritorio, CPU, memoria disponible y PSI. La configuración reduce la concurrencia y baja la prioridad de las compilaciones; no promete que una aplicación con un proceso descontrolado deje de consumir recursos.

## Pendiente de medir

- Identificar qué pestaña o extensión del navegador actual provoca uso elevado de memoria o CPU.
- Comparar latencia y frametimes con el mismo juego y escena, sin cambiar simultáneamente scheduler, GameMode o perfil energético.
- Medir el uso de ZRAM y PSI durante una compilación que reproduzca el problema.
- Comprobar el límite de potencia de NVIDIA bajo una carga CPU+GPU sostenida, no solo en reposo (requiere antes resolver el arranque con Secure Boot/MOK para que la dGPU cargue).
- Medir consumo y autonomía del Wi-Fi antes de retirar las opciones de ahorro/ASPM de rtw89.
- Completar la transición de Secure Boot/MOK y verificar la entrada systemd-boot de recuperación.

## Alcance

- Cambios de configuración limitados a Elytra.
- Titan conserva sus límites de build, su scheduler y su configuración de ZRAM.
- No se alteran los límites de potencia NVIDIA, ACPI, kernel parameters de memoria, extensiones del navegador ni los parámetros de OOM sin evidencia reproducible.
- No se ejecuta `nixos-rebuild switch` ni se despliega automáticamente.
