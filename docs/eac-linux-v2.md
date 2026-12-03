# Easy Anti-Cheat Linux v2 en Elytra

## Diseño

Elytra utiliza la ruta de arranque de `eacnix` con el kernel firmado de Bazzite y los módulos NVIDIA Open firmados por Universal Blue.

Se elige `eacnix.mode = "system"` deliberadamente:

- La RTX 5050 necesita un módulo NVIDIA compatible y firmado. El controlador habitual de NixOS se compila localmente y no está firmado por una autoridad que EAC reconozca.
- Lanzaboote firma la cadena EFI/UKI, pero no convierte por sí solo todos los módulos externos de NixOS en módulos NVIDIA firmados y confiables.
- La ruta de Bazzite suministra kernel, árbol de módulos y controlador NVIDIA como un conjunto firmado por las autoridades que contempla eacnix.
- No se introduce una clave MOK propia. La única MOK añadida por esta solución es la de Universal Blue.

El módulo de gaming compartido activa `hardware.xpadneo`, que añade un módulo externo compilado localmente y sin una firma aceptada. El kernel de EAC lo rechazaría bajo lockdown; por eso esta configuración lo desactiva solo en Elytra. Titan conserva xpadneo. Los mandos Bluetooth que dependan específicamente de ese controlador pueden perder funciones o dejar de funcionar; hay que probarlos con el controlador HID estándar antes de darlo por bueno.

El compromiso es que **Elytra utiliza el kernel Bazzite OGC también para el uso normal**, no conserva `linuxPackages_latest` como kernel de diario. Titan y el resto de hosts no cambian.

## Versiones fijadas por eacnix

El commit fijado en el Flake usa actualmente:

| Componente | Versión fijada |
|---|---:|
| Bazzite / Fedora base | 44 |
| Kernel OGC | 7.2.9-ogc3.1 |
| NVIDIA Open | 615.78.08 |

Bazzite publicó posteriormente una versión estable 45 con kernel OGC 7.3.5 y NVIDIA Open 620.73.04. El pin de eacnix todavía no incorpora esa combinación. No se actualizan por separado: el kernel RPM, el árbol de módulos, la capa akmods, la configuración del kernel, la lista de módulos, el paquete NVIDIA y sus hashes deben corresponder exactamente entre sí.

Antes de desplegar en el portátil, confirma que los artefactos fijados siguen disponibles en GHCR. eacnix advierte que Universal Blue puede eliminar capas antiguas después de unos meses.

## Firmware y seguridad

La configuración Nix **no activa Secure Boot en el firmware ni modifica las claves UEFI automáticamente**. Haz la transición desde el menú UEFI del Lenovo:

1. Confirma que el equipo arranca en modo UEFI y que el TPM 2.0 está habilitado.
2. Habilita Intel VT-d / IOMMU en firmware. eacnix añade `intel_iommu=on` y `iommu.passthrough=0`.
3. Conserva las claves de Microsoft UEFI CA necesarias para validar el shim de Fedora. No elimines las claves de arranque de Microsoft ni la base de revocaciones dbx.
4. Mantén Secure Boot desactivado durante la primera compilación y activación de la nueva generación.
5. Tras instalar la generación, comprueba que existe la entrada UEFI **NixOS EAC**. La opción `addToBootOrder` la añade al final, no la convierte en la primera.
6. Ejecuta `sudo eacnix-enroll-mok`. Elige una contraseña temporal para la inscripción.
7. En el firmware, habilita Secure Boot y coloca **NixOS EAC** por delante de la entrada systemd-boot. Arranca mediante la entrada EAC (o usa `sudo eac-reboot` desde NixOS para seleccionar BootNext).
8. En MokManager, confirma la inscripción de la clave de Universal Blue con la contraseña temporal elegida. No inscribas claves MOK generadas localmente ni claves de DKMS.
9. Una vez iniciado NixOS desde el shim/grub de eacnix, ejecuta `sudo eacnix-check` y revisa que los controles publicados estén en estado `pass`. No des por válida la configuración si queda algún `fail` o `unknown` sin investigar.

La opción `hideFromBootMenu = false` conserva las entradas systemd-boot como recuperación. Esas entradas no pasan por shim/grub y **no cumplen la cadena medida que EAC exige**. Con Secure Boot activado, el firmware también puede rechazarlas. Úsalas solo después de desactivar Secure Boot.

## Requisitos cubiertos por eacnix

- Kernel Bazzite firmado y módulos firmados por Universal Blue.
- MOK de Universal Blue, reconocida por Epic.
- Secure Boot y cadena medida a través de shim y GRUB.
- TPM 2.0 y mediciones PCR.
- Intel IOMMU activa y passthrough desactivado.
- Kernel Lockdown en modo integrity.
- BPF LSM activo.
- Kexec deshabilitado también desde la línea de arranque mediante `sysctl.kernel.kexec_load_disabled=1`.
- El módulo de eacnix comprueba que no haya módulos extra locales sin firma. La configuración actual de Elytra tiene `boot.extraModulePackages = [ ]`; el módulo Realtek RTL8852BE y `kvm-intel` están en la lista del kernel Bazzite fijado.

Lockdown impide la hibernación. Después de cambiar el kernel, prueba Wi-Fi, PRIME/NVIDIA, suspensión/reanudación, KDE Wayland y sched-ext antes de dar el sistema por validado.

## Servicio oficial de EAC Linux v2

Epic distribuye el ejecutable `easyanticheat_eos_setup` desde su CDN. La receta Nix lo descarga con SHA-256 fijado y aplica `autoPatchelfHook`; no almacena ni redistribuye el binario en Git.

Ese mismo ejecutable ofrece el modo de servicio. El módulo declara el socket abstracto `@easyanticheat_eos` y un servicio systemd activado por socket. El proceso no arranca hasta que un juego protegido se conecta.

Después del primer arranque satisfactorio desde la entrada EAC, autoriza el usuario local:

```bash
sudo easyanticheat_eos authorizeuser --uid="$(id -u juan)"
```

La autorización registra el UID en el directorio de estado `/var/lib/easyanticheat_eos`. No ejecutes el instalador upstream: intenta escribir unidades y binarios bajo `/usr`, rutas que NixOS no administra.

Comprueba el servicio y los registros cuando el juego intente iniciarlo:

```bash
systemctl status easyanticheat_eos.socket
systemctl status easyanticheat_eos.service
journalctl -u easyanticheat_eos.service -b
```

## Epic Games Launcher nativo en Elytra

Elytra instala `pkgs.epic-games-launcher`, el paquete mantenido en Nixpkgs. En el `flake.lock` actual, el paquete está fijado en la versión 0.122.0. No se mantiene una receta local duplicada.

El paquete de Nixpkgs usa el .deb oficial de Epic, adapta sus bibliotecas al entorno NixOS y ejecuta el launcher dentro del runtime FHS multiarch de Steam, que proporciona el entorno que necesita el script GE-Proton descargado por Epic. También desactiva el auto-updater del launcher para que las actualizaciones las controle Nixpkgs.

La instalación nativa evita el sandbox y el portal de documentos de Flatpak. El launcher y Proton pueden acceder a las rutas reales del usuario sin convertirlas en `/run/flatpak/doc/...`. No se modifica la configuración de EAC, el kernel Bazzite ni los módulos NVIDIA.

Epic publica el .deb para Ubuntu/Debian y el AppImage para Fedora; NixOS no figura entre las distribuciones oficialmente soportadas. El paquete de Nixpkgs adapta el binario oficial para NixOS, pero Fortnite debe validarse en el equipo. La versión 0.122.0 del pin actual es anterior a la 0.127.0 publicada por Epic; una actualización de nixpkgs podrá incorporar una versión más reciente cuando el paquete upstream se actualice.

La migración no desinstala automáticamente el Flatpak ni elimina su directorio de datos o los juegos instalados. Como `services.flatpak.uninstallUnmanaged = false`, el Flatpak existente permanece disponible para rollback; Titan conserva además su entrada Flatpak declarativa. Tras validar el launcher nativo y localizar la biblioteca de Fortnite, se puede retirar el Flatpak manualmente.

## Validación de juego

Epic anunció el 2 de diciembre de 2026 la beta de Fortnite con EAC Linux v2. En Elytra, inicia Fortnite con el Epic Games Launcher nativo y GE-Proton. Heroic sigue instalado como alternativa. La confirmación de un usuario de eacnix en su issue #3 demuestra que la ruta y el servicio propuestos llegaron a iniciar una partida, pero no sustituye la validación en la RTX 5050 concreta de Elytra.

Fuentes:
- [Epic: EAC Linux v2 ya está en beta para Fortnite](https://onlineservices.epicgames.com/news/eac-linux-v2-brings-fortnite-to-linux-in-beta)
- [eacnix: requisitos, limitaciones y versiones fijadas](https://github.com/samos667/eacnix)
- [eacnix: confirmación de prueba con Fortnite y servicio systemd](https://github.com/samos667/eacnix/issues/3)
- [Bazzite stable 45: changelog de kernel y NVIDIA](https://bazzite.gg/)
