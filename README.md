# ❄️ Configuración NixOS de Juan (Flakes)

Este repositorio contiene la configuración centralizada de cinco equipos, gestionada mediante **Nix Flakes**. Incluye dos servidores del homelab (`atlas` y `pico`), dos equipos de escritorio (`elytra` y `titan`) y una Raspberry Pi dedicada a audio (`palco`).

## 📂 Estructura del Repositorio

* **flake.nix / flake.lock**: punto de entrada, hosts, dependencias fijadas y devShells.
* **hosts/**: ajustes específicos de cada equipo y su hardware.
    * `portatil/` (elytra): portátil Intel + NVIDIA RTX 5050.
    * `torre/` (titan): torre Ryzen + Radeon RX 6700 XT.
    * `servidor/` (atlas): servidor principal del homelab.
    * `zimablade/` (pico): servidor secundario del homelab.
    * `rpi4-bt/` (palco): Raspberry Pi dedicada a audio Bluetooth.
* **modules/**: configuración compartida agrupada por responsabilidad.
    * `common/`: base del sistema y herramientas de desarrollo.
    * `desktop/`: base, Plasma, audio/Bluetooth, virtualización, gaming, aplicaciones y compatibilidad binaria.
    * `server/`: base común y política SSH/Fail2ban compartida por Atlas y Pico.
    * `atlas/`: motor Docker, Arcane, firewall de contenedores y runners de GitHub Actions.
    * `palco/`: Bluetooth, PipeWire/DSP y mantenimiento del appliance.
    * `home-manager.nix`: integración de Home Manager con NixOS.
* **home/juan/**: preferencias personales, Fish, alias y configuración de Plasma mediante Home Manager.
* **packages/** y **nixpkgs/**: paquetes propios y expresiones preparadas para Nixpkgs.
* **scripts/** y **tests/**: mantenimiento, automatización y pruebas offline.
* **docs/**: procedimientos de despliegue, seguridad, mantenimiento y decisiones técnicas.
* **.github/**: CI, actualización de dependencias y reglas de automatización.

---

## 📦 Preparación para Nixpkgs

Las recetas candidatas de Nori están en `nixpkgs/pkgs/by-name/no/` y son las mismas que usan Elytra y Titan. Ambas incluyen `passthru.updateScript = nix-update-script { };`, para que el actualizador comunitario de Nixpkgs pueda proponer nuevas versiones una vez fusionado el paquete oficial.

El primer envío requiere una PR a `NixOS/nixpkgs` con las dos recetas y una entrada de mantenedor. Este repositorio prepara y compila los paquetes, pero no publica directamente dentro de Nixpkgs. Los artefactos oficiales actuales son binarios precompilados, por lo que sus metadatos indican `binaryNativeCode`.

Validación local:

```bash
nix build --no-link .#nori
nix build --no-link .#nori-cli
```

## 🧰 Herramientas y entornos de desarrollo

Elytra y Titan tienen disponibles globalmente los básicos de Python y Rust:
`python3`, `pip`, `uv`, `ruff`, `rustc`, `cargo`, `rust-analyzer`,
`rustfmt` y `clippy`. También incluyen Temurin JDK 25 completo (`java` y `javac`), además de
`gcc`, `clang`, `mold`, `pkg-config`, `cmake` y `gnumake` para compilar

dependencias nativas.
La versión de Rust procede del `nixpkgs` fijado en `flake.lock` (actualmente
1.99.1) y el módulo comprueba que sea al menos 1.95.

Los devShells siguen ofreciendo entornos aislados y reproducibles por proyecto.
Node/Bun y Go continúan activándose bajo demanda desde la raíz del
repositorio con los devShells del flake. Java 25 está disponible globalmente;
el devShell `.#java` conserva JDK 21 aislado para proyectos o ejercicios que
necesiten esa versión:

```bash
nix develop .#python  # Python, uv, Ruff y MkDocs
nix develop .#node    # Node.js 24, pnpm y Bun
nix develop .#go      # Go
nix develop .#rust    # Rust, Cargo, rust-analyzer, rustfmt y Clippy
nix develop .#java    # JDK 21, Gradle y Kotlin
```

Al salir del shell con `exit`, el entorno del proyecto deja de estar activo.
Para trabajar automáticamente al entrar en el directorio, el repositorio ya
incluye direnv + nix-direnv en el módulo común; puedes usar `direnv allow`
cuando el proyecto tenga un archivo `.envrc` con `use flake .#python`,
`use flake .#node`, etc.

## 🤖 OpenCode en los escritorios

**Elytra y Titan instalan tanto OpenCode CLI como OpenCode Desktop** desde el módulo compartido `modules/desktop/`. No hay diferencias por host: puedes trabajar desde Fish/terminal o abrir la aplicación gráfica en cualquiera de los dos equipos.

- `opencode`: CLI para terminal, scripts y sesiones rápidas.
- `opencode-desktop`: aplicación gráfica para gestionar sesiones, revisar cambios y trabajar con proyectos mediante su interfaz.

Los dos paquetes pueden coexistir: usan ejecutables distintos y Nixpkgs construye Desktop reutilizando la misma versión fijada del paquete `opencode`. Instalar Desktop no mantiene Electron ejecutándose en segundo plano; el consumo adicional de memoria aparece cuando abres la interfaz.

El módulo compartido activa `NIXOS_OZONE_WL` para que Electron utilice Ozone nativo en las sesiones Plasma Wayland de ambos equipos. No se añaden inputs ni repositorios externos.

## 🖥️ RustDesk en los escritorios

El cliente estándar `rustdesk-flutter` de Nixpkgs se instala en Elytra y Titan desde `modules/desktop/`. No se configura un servicio de sistema para acceso previo al inicio de sesión, ni la variante unattended/DRM. El relay autoalojado `hbbs`/`hbbr` de Atlas permanece independiente y sin cambios.

## 🏠 Home Manager

Home Manager está integrado como módulo de NixOS: los cambios del entorno personal se aplican junto con `nixos-rebuild switch`.

- `elytra`, `titan` y `palco` utilizan Home Manager `master`, siguiendo `nixpkgs-unstable`.
- `atlas` y `pico` utilizan `release-26.11`, siguiendo `nixpkgs-stable` 26.11. `home.stateVersion` se conserva en 26.05 para evitar migraciones implícitas.
- Las preferencias comunes de Fish y los alias personales se mantienen en `home/juan/`; Fastfetch solo se carga en los equipos de escritorio.
- Hardware, servicios, permisos, aplicaciones de sistema y configuración de Plasma continúan en los módulos de NixOS.

Después de incorporar los nuevos inputs por primera vez, ejecuta `nix flake lock` desde la raíz del repositorio y revisa/añade el `flake.lock` resultante antes de desplegar:

```bash
nix flake lock
git diff -- flake.lock
git add flake.lock
git commit -m "chore: lock Home Manager inputs"
```

## 🚀 Despliegue remoto del homelab

Atlas y Pico se actualizan desde Elytra o Titan mediante `nixos-rebuild --target-host`.
Para hacerlo, ejecuta manualmente estos comandos desde Elytra o Titan:

```bash
# Atlas
nixos-rebuild switch --flake .#atlas --target-host juan@192.168.1.143 --sudo --ask-sudo-password

# Pico
nixos-rebuild switch --flake .#pico --target-host juan@192.168.1.147 --sudo --ask-sudo-password
```

Actualiza y revisa `~/nixos` antes de ejecutar el comando. Cada servidor se
construye localmente y se activa por SSH de forma independiente.

## 🚀 Cómo aplicar cambios

Desde la carpeta `~/nixos`, ejecuta el comando según la máquina en la que estés:

### 💻 Portátil (elytra)
```bash
sudo nixos-rebuild switch --flake .#elytra
```

### 🖥️ PC Torre (titan)
```bash
sudo nixos-rebuild switch --flake .#titan
```

### 🗄️ Servidor principal · Atlas (Minisforum UN1250)
```bash
sudo nixos-rebuild switch --flake .#atlas
```

### 🧊 Servidor secundario · Pico (ZimaBlade)
```bash
sudo nixos-rebuild switch --flake .#pico
```

### 🔊 Raspberry Pi 4B (palco) — receptor Bluetooth → jack
```bash
# 1. Construir la imagen SD desde la torre (titan tiene binfmt aarch64):
nix build .#nixosConfigurations.palco.config.system.build.sdImage
# 2. Grabarla (sustituye /dev/mmcblk0 por tu lector SD):
zstdcat result/sd-image/*.img.zst | sudo dd of=/dev/mmcblk0 bs=4M status=progress conv=fsync
# 3. Arrancar la Pi, generar su hardware real y aplicarlo:
sudo nixos-generate-config --show-hardware-config > ~/nixos/hosts/rpi4-bt/hardware-configuration.nix
git add hosts/rpi4-bt/hardware-configuration.nix
sudo nixos-rebuild switch --flake .#palco
```

Primera puesta en marcha: entra por la consola local y ejecuta `passwd` para
establecer una contraseña propia antes de usar SSH. SSH sigue admitiendo
contraseñas; no se exige una clave SSH. La contraseña inicial no se almacena en
este repositorio público. Si ya tenías la Pi configurada, quitar el valor inicial
de la configuración no cambia una contraseña existente.

Uso en bolo (sin internet): la Pi arranca como `palco` visible por Bluetooth,
se empareja una vez desde el móvil y reconecta sola. Alias útiles en la Pi:
`palco-bolo` (apaga WiFi para estabilizar BT), `palco-config` (enciende WiFi
para mantenimiento), `palco-estado` (diagnóstico BT + audio).

---

## 🛠️ Instalación en una máquina nueva

1.  Instala NixOS con la ISO (Plasma o Mínima).
2.  Clona este repositorio: `git clone <URL_DEL_REPO> ~/nixos`.
3.  **Importante**: Copia el hardware generado por el instalador:
    `cp /etc/nixos/hardware-configuration.nix ~/nixos/hosts/<nombre-maquina>/`
4.  Si los Flakes no están activos:
    `export NIX_CONFIG="experimental-features = nix-command flakes"`
5.  Aplica la configuración con el comando de "rebuild" correspondiente.

---

## 🔄 Actualización y Mantenimiento

### Actualizar el sistema de forma controlada

1. Comprueba que no tienes cambios ajenos a la configuración y actualiza las dependencias:
   ```bash
   git status --short
   nix flake update
   git diff -- flake.lock
   ```
2. Evalúa las cinco configuraciones antes de desplegar:
   ```bash
   for host in elytra titan atlas pico palco; do
     nix eval --show-trace --raw ".#nixosConfigurations.$host.config.system.build.toplevel.drvPath" >/dev/null || exit 1
   done
   ```
3. Construye primero la configuración del equipo que vayas a actualizar y revisa el resultado:
   ```bash
   sudo nixos-rebuild build --flake .#elytra
   ```
   Cambia `elytra` por el host correspondiente. La compilación de la configuración de escritorio no sustituye las pruebas de hardware en el equipo real.
4. Aplica el cambio solo cuando hayas revisado las diferencias:
   ```bash
   sudo nixos-rebuild switch --flake .#elytra
   ```

Atlas y Pico tienen un actualizador diario de paquetes estables, escalonado a las 04:00 y 05:30 (con hasta 45 minutos de retraso aleatorio). No ejecuta `git pull`: consulta directamente las ramas estables de Nixpkgs y Home Manager declaradas en `flake.lock`, resuelve commits exactos y construye con ellos sin escribir el lockfile. Antes de aplicar usa `nix-maintain` y compara kernel, módulos, initrd, systemd, Docker, arranque, red, acceso remoto, firewall y almacenamiento. Si cualquiera cambia, aplaza la actualización y deja el motivo en `/var/lib/nixos-stable-update/status`; consulta `journalctl -u nixos-stable-package-update.service`. Si solo cambian paquetes no protegidos, los aplica con `switch`, sin reiniciar el servidor. Un reinicio pendiente, un checkout modificado o un cambio local de configuración detienen el actualizador. Los cambios de configuración que fusiones en GitHub requieren que sincronices el checkout y ejecutes `nix-maintain`; ese mantenimiento manual conserva `operation = "boot"` y no reinicia automáticamente.
---

## 🧹 Mantenimiento y Limpieza

La recolección de basura de NixOS se ejecuta semanalmente en Elytra, Titan, Atlas y Pico, eliminando generaciones con más de 14 días. El comando `nix-maintain` agrupa el mantenimiento habitual:

1. Conserva los inputs fijados en `flake.lock`, construye y valida la nueva generación y la aplica según la política del equipo.
2. Elimina las generaciones NixOS antiguas del sistema y las generaciones XDG del perfil del usuario, conservando el periodo de 14 días.
3. Actualiza Flatpak en las instalaciones del sistema y del usuario.
4. Desinstala runtimes y extensiones Flatpak que ya no utiliza ninguna aplicación, tanto en el ámbito del sistema como en el del usuario. No utiliza `--delete-data`, por lo que conserva los datos de las aplicaciones en `~/.var/app`.

La limpieza Nix se omite si Atlas o Pico tienen una generación pendiente de reinicio. Los errores de limpieza/actualización Flatpak se notifican, pero no invalidan una generación NixOS correctamente aplicada. Palco conserva su exclusión explícita de la recolección automática.

La deduplicación del Store ya está activada mediante `auto-optimise-store`: Nix enlaza incrementalmente los archivos idénticos al incorporar nuevas rutas. `sudo nix store optimise` queda como operación manual de mantenimiento profundo, no se repite en cada `nix-maintain` porque obliga a volver a recorrer todo el Store.

No uses `nix-collect-garbage -d` como rutina: elimina generaciones anteriores sin respetar el periodo de retención y reduce las posibilidades de volver a una configuración previa.

---

## ✅ Validación automática

GitHub Actions evalúa el `system.build.toplevel` de los cinco hosts, construye las clausuras completas de Atlas y Pico y ejecuta `nix flake check --no-build --show-trace`. El mismo workflow ejecuta primero formato, análisis estático, tests unitarios del actualizador de Nori, validación de workflows y detección de secretos; solo si todo pasa inicia las cinco evaluaciones NixOS, limitadas a tres runners simultáneos. Las recetas Nori se construyen cuando hay una actualización pendiente. Las clausuras completas de los escritorios se evalúan, pero no se construyen en cada PR por su tamaño. Estas comprobaciones no sustituyen las pruebas de hardware, Bluetooth, audio, GPU o contenedores. Consulta [docs/ci-security.md](docs/ci-security.md) para la configuración y protección recomendadas.

La auditoría de decisiones, compromisos y pruebas recomendadas por equipo está en [`docs/performance-stability-audit.md`](docs/performance-stability-audit.md).

La revisión de exposición de red, privilegios Docker y modularización de Atlas está en [`docs/security-review.md`](docs/security-review.md).

La configuración de Fortnite / Easy Anti-Cheat Linux v2 de Elytra y Titan, incluidas las especializaciones y los pasos de firmware, está en [`docs/eac-linux-v2.md`](docs/eac-linux-v2.md).

## 🔄 Actualización controlada de dependencias

El workflow `Update Flake inputs and container digests` revisa diariamente los inputs de `flake.lock` y fija mediante SHA-256 las imágenes OCI declaradas en los módulos de Atlas y Pico. Cuando encuentra cambios, abre o actualiza una PR y solicita la validación completa de los cinco hosts. No despliega cambios automáticamente. La validación publica en la PR un informe de reinicio para Atlas y Pico y señala cambios que requieren revisión manual. Consulta [docs/dependency-updates.md](docs/dependency-updates.md) para ejecutarlo manualmente y revisar los cambios.

El workflow `Update Arcane Manager and Agent` comprueba diariamente las releases estables y prepara una única PR con ambos digests, siempre en la misma versión principal. No despliega automáticamente. Tras fusionarla, Atlas y Pico preparan sus generaciones con `nix-maintain`; se reinicia primero Atlas y, tras verificar la versión del Manager, Pico. El agente v3 inicia conexiones salientes hacia Atlas por TCP/3552; no escucha ni publica TCP/3553. Consulta [docs/arcane-updates.md](docs/arcane-updates.md), [docs/dependency-updates.md](docs/dependency-updates.md) y [docs/arcane-v3-pico.md](docs/arcane-v3-pico.md).

## ⚠️ Notas de configuración
* **Git y Flakes**: los archivos nuevos deben estar añadidos a Git para que un flake basado en Git pueda verlos. Añade solo los archivos necesarios (por ejemplo, `git add modules/nuevo-modulo.nix`); los alias `nix-up` y `nix-update` no deben preparar automáticamente todos tus cambios.
* **NVIDIA**: `elytra` usa una RTX 5050 con PRIME offload; comprueba los controladores y el kernel en el hardware real antes de cambiar de rama.
* **Contenedores**: `elytra` y `titan` habilitan Docker para uso local; `atlas` y `pico` lo utilizan para sus servicios. `palco` es un appliance de audio Bluetooth y no necesita el stack de escritorio.
