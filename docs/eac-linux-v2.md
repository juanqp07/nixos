# Easy Anti-Cheat Linux v2 en Elytra y Titan

## Titan — Fedora firmado en una especialización (Ryzen 5 5600X + Radeon RX 6700 XT)

Titan utiliza la ruta de Fedora de `eacnix`, no la de Bazzite:

```nix
eacnix = {
  enable = true;
  vendor = "fedora";
  mode = "specialisation";
  boot.addToBootOrder = true;
};
```

Esto es intencionado para el hardware AMD:

- Fedora aporta el kernel firmado y sus módulos AMDGPU integrados, además del shim y GRUB firmados. No hace falta sustituir el controlador AMD de NixOS por un módulo NVIDIA de terceros.
- El pin actual de `eacnix` usa Fedora 45, kernel `7.2.11-300.fc45`, GRUB `2.12-81.fc45` y shim `16.1-7`.
- El arranque normal de Titan conserva `pkgs.linuxPackages_latest`, `amd_pstate=active`, AMDGPU, Vulkan, OpenCL, LACT, overdrive y el scheduler compartido.
- La especialización `eac` activa el kernel Fedora, lockdown, IOMMU sin passthrough, BPF LSM, kexec deshabilitado y el servicio oficial de Epic. Se entra mediante `sudo eac-reboot`; el siguiente reinicio vuelve al arranque normal.
- No se habilita NVIDIA ni se necesita inscribir la MOK de Universal Blue. Mantén las claves UEFI de Microsoft/Fedora y no añadas claves MOK propias o de DKMS.
- `xpadneo` permanece en el sistema normal. eacnix excluye su módulo local sin firma del árbol de módulos de la especialización; un mando que dependa de xpadneo puede tener menos funciones al arrancar en modo EAC.

Antes de probar el juego, habilita AMD-Vi/IOMMU y TPM 2.0 en el firmware, activa Secure Boot con la política de verificación estricta y conserva las claves de Microsoft. Después de aplicar la generación:

```bash
sudo eac-reboot
sudo eacnix-check
```

Comprueba que todos los requisitos indiquen `pass`; no ignores un resultado `warn`, `fail` o `unknown`. La prueba de eacnix en una Radeon RX 7900 sobre una placa MSI X870 registró una advertencia de dominio IOMMU en passthrough. No demuestra que vaya a ocurrir en la RX 6700 XT, pero hace imprescindible comprobar `eacnix-check` en Titan; la CI no puede validar el estado IOMMU real ni el TPM de este PC.

## Elytra — Bazzite firmado como sistema normal (RTX 5050)

Elytra utiliza la ruta de arranque de `eacnix` con el kernel firmado de Bazzite y los módulos NVIDIA Open firmados por Universal Blue.

Se elige `eacnix.mode = "system"` deliberadamente:

- La RTX 5050 necesita un módulo NVIDIA compatible y firmado. El controlador habitual de NixOS se compila localmente y no está firmado por una autoridad que EAC reconozca.
- Lanzaboote firma la cadena EFI/UKI, pero no convierte por sí solo todos los módulos externos de NixOS en módulos NVIDIA firmados y confiables.
- La ruta de Bazzite suministra kernel, árbol de módulos y controlador NVIDIA como un conjunto firmado por las autoridades que contempla eacnix.
- No se introduce una clave MOK propia. La única MOK añadida por esta solución es la de Universal Blue.

El módulo de gaming compartido activa `hardware.xpadneo`, que añade un módulo externo compilado localmente y sin una firma aceptada. El kernel de EAC lo rechazaría bajo lockdown; por eso esta configuración lo desactiva solo en Elytra. Titan conserva xpadneo. Los mandos Bluetooth que dependan específicamente de ese controlador pueden perder funciones o dejar de funcionar; hay que probarlos con el controlador HID estándar antes de darlo por bueno.

El compromiso es que **Elytra utiliza el kernel Bazzite OGC también para el uso normal**, no conserva `linuxPackages_latest` como kernel de diario. Titan y el resto de hosts no cambian.

## Diagnóstico verificado el 15 de diciembre de 2026

Comprobaciones ejecutadas sin modificar el firmware ni las claves:

- `bootctl status` y el efivar `SecureBoot` muestran **Secure Boot desactivado** (`SecureBoot=0`, `SetupMode=0`) en el arranque actual, aunque `BootCurrent` apunta a la entrada EAC (`NixOS EAC` → `\EFI\eacnix\shimx64.efi`). El cargador activo es GRUB 2.12 y la línea de comandos incluye `lockdown=integrity`.
- La RTX 5050 no tiene driver en uso y `nvidia-smi` no puede comunicarse con ella. El kernel registra `Lockdown: ... unsigned module loading is restricted` y rechaza los módulos NVIDIA Open de Bazzite; `nvidia-powerd` termina sin éxito. Los archivos `.ko.xz` están presentes, pero la confianza efectiva de la MOK de Universal Blue no se pudo verificar sin root (`mokutil` no está instalado y las variables MOK son root-only).
- `eacnix-check` sin root devuelve `fail` en **UEFI Secure Boot** y `unknown` en **Measured boot** y **Only well-known MOKs**; el resto de comprobaciones accesibles pasan (entrada separada, TPM 2.0, kernel y módulos firmados por claves conocidas, lockdown, kexec deshabilitado, BPF LSM, IOMMU). El código de salida es 1. El estado real de medición/MOK requiere ejecutarlo con `sudo`.
- **Causa y corrección compatible:** el arranque no está pasando por la ruta verificada de shim+GRUB con Secure Boot activado, por lo que el kernel aplica lockdown sin haber cargado la confianza MOK que necesitan los módulos de Universal Blue. No se corrige desactivando lockdown ni forzando módulos sin firma. Los pasos son los de la sección siguiente: habilitar Secure Boot en firmware, completar la inscripción de la MOK de Universal Blue si falta y arrancar desde la entrada **NixOS EAC**; después repetir `sudo eacnix-check` y comprobar que la dGPU y Prime funcionan. Es un pendiente de intervención física/firmware y reinicio, no algo que la generación Nix pueda resolver por sí sola.
- **Entrada de recuperación systemd-boot:** las variables EFI `LoaderEntryDefault` y `LoaderConfigTimeout` apuntan a `opensuse-tumbleweed-7.2.6-1-default-1.conf` y `8`, mientras la configuración Nix fija `timeout=0`. `/boot` no es legible sin root, así que no se pudo comprobar si esa entrada sigue existiendo. Queda pendiente revisar `/boot` y las variables EFI con root/firmware y limpiar una entrada obsoleta que podría ser seleccionada por error; no se modificó desde Nix.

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

## Epic Games Launcher nativo en Elytra y Titan

Elytra y Titan instalan `pkgs.epic-games-launcher`, el paquete mantenido en Nixpkgs. Ambos usan el mismo input `nixpkgs` del Flake; el `flake.lock` actual fija la versión del launcher en **0.122.0**. No se mantiene una receta local ni se añade otro input al Flake.

El paquete de Nixpkgs parte del `.deb` oficial de Epic, adapta sus bibliotecas al entorno NixOS y ejecuta el launcher dentro del runtime FHS multiarch de Steam. Ese runtime proporciona el entorno que necesita GE-Proton, que el launcher descarga por su cuenta. El paquete fija `EGL_DISABLE_SELF_UPDATE=1` para que las actualizaciones del launcher las controle Nixpkgs y configura Proton en modo WoW64 de 64 bits.

Esta instalación nativa evita el sandbox y el portal de documentos de Flatpak: el launcher y Proton usan rutas reales del usuario, no rutas exportadas como `/run/flatpak/doc/...`. Esto elimina esa fuente concreta de problemas de rutas, pero **no garantiza por sí solo que Fortnite arranque**; hay que validarlo en el hardware.

Epic distribuye el launcher Linux Preview como binario oficial, pero su documentación solo declara soporte para Ubuntu/Debian mediante `.deb` y Fedora mediante AppImage; NixOS no figura entre las distribuciones probadas oficialmente. El paquete de Nixpkgs adapta ese binario para NixOS, pero no convierte NixOS en una plataforma oficialmente soportada por Epic.

La declaración de Flatpak se retira de ambos hosts. Como `services.flatpak.uninstallUnmanaged = false`, esto no desinstala automáticamente `com.epicgames.launcher` ni borra sus datos o juegos: la instalación anterior queda como aplicación Flatpak no administrada hasta que se decida retirarla manualmente. Heroic continúa disponible como alternativa.

Este cambio solo sustituye el método de instalación del launcher. No altera Secure Boot, eacnix, el kernel Bazzite, NVIDIA ni el servicio systemd de EAC. La configuración EAC sigue siendo específica de Elytra; instalar el launcher en Titan **no habilita por sí solo EAC Linux v2 en Titan**.

## Validación de juego

Epic anunció el 2 de diciembre de 2026 la beta de Fortnite con EAC Linux v2. En Elytra, la validación debe hacerse con el Epic Games Launcher de Nixpkgs y GE-Proton; Heroic sigue instalado como alternativa. No se da por validado el juego hasta comprobar que se inicia y que activa el servicio EAC en la RTX 5050 concreta. El launcher instalado en Titan es independiente de la configuración EAC, que no forma parte de este cambio.

Fuentes:
- [Epic: EAC Linux v2 ya está en beta para Fortnite](https://onlineservices.epicgames.com/news/eac-linux-v2-brings-fortnite-to-linux-in-beta)
- [eacnix: requisitos, limitaciones y versiones fijadas](https://github.com/samos667/eacnix)
- [eacnix: confirmación de prueba con Fortnite y servicio systemd](https://github.com/samos667/eacnix/issues/3)
- [Bazzite stable 45: changelog de kernel y NVIDIA](https://bazzite.gg/)
