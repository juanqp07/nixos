{
  config,
  pkgs,
  lib,
  ...
}: # Añadimos 'lib' aquí

{

  imports = [ ./hardware-configuration.nix ];
  networking.hostName = "titan";

  # La torre tiene más margen térmico y 16 GiB actuales (2×8); se conserva el
  # paralelismo moderado sin saturar sus 12 hilos. Conviene no lanzar builds
  # pesados mientras se juega; revisar max-jobs si se observa presión de RAM.
  nix.settings = {
    max-jobs = 6;
    cores = 2;
  };
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Mantener mitigaciones de CPU activadas: el aumento de rendimiento al
  # desactivarlas depende de la carga y no justifica asumirlo sin benchmarks.
  # amd_pstate activo usa el control CPPC/EPP de Ryzen cuando el firmware lo soporta.
  boot.kernelParams = [
    "amd_pstate=active"
  ];

  # Permite construir la imagen SD de palco (aarch64) desde la torre.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  # Firmware redistribuible necesario para AMDGPU y para que la declaración
  # de microcódigo AMD del hardware-configuration.nix se active por mkDefault.
  hardware.enableRedistributableFirmware = true;

  # ---------------------------------------------------------
  # 1. OPTIMIZACIÓN CPU (Ryzen 5 5600X)
  # ---------------------------------------------------------
  # ---------------------------------------------------------
  # 2. GRÁFICOS Y GPU (Radeon RX 6700 XT)
  # ---------------------------------------------------------
  hardware.amdgpu = {
    initrd.enable = true; # carga amdgpu en el initrd (antes: boot.initrd.kernelModules)
    opencl.enable = true; # ROCm OpenCL (antes: rocmPackages.clr y clr.icd a mano)
  };
  services.xserver.videoDrivers = [ "amdgpu" ];

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  # El launcher precompilado de VODKA usa el cargador ELF tradicional de Linux.
  # nix-ld le proporciona bibliotecas GTK/WebKit sin alterar el binario upstream.
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      gtk3
      webkitgtk_4_1
      libsoup_3
      glib
      dbus
      gdk-pixbuf
      cairo
    ];
  };

  environment.variables = {
    "HSA_OVERRIDE_GFX_VERSION" = "10.3.0";
  };

  # scx_cosmos 1.1.8 sufrió dos "runnable task stall" con el kernel 7.3.9:
  # el 25/12 a las 13:15 (watchdog sin responder 5 s, durante una partida) y
  # el 26/12 a las 19:52 (hilo sin ejecutarse 6,742 s, con pageflip timeout de
  # KWin y cuelgue temporal del escritorio). gaming.nix lo mantiene para
  # Elytra; en Titan volvemos al scheduler por defecto del kernel.
  services.scx-loader.enable = lib.mkForce false;

  # ---------------------------------------------------------
  # 3. SERVICIOS Y PAQUETES
  # scx/gamemode/zram/inotify/bluetooth heredados de modules/desktop/:
  # zram zstd al 50 % (~8 GiB lógicos sobre los 16 GiB actuales) y earlyoom
  # con preferencia por Firefox/Discord antes que el juego activo.
  # ---------------------------------------------------------

  # Inferencia local en la RX 6700 XT (RDNA2): ROCm no incluye este modelo
  # en su lista oficial de GPU soportadas; usamos el backend Vulkan de Ollama.
  # El paquete activa OLLAMA_VULKAN=1 y el módulo concede acceso al grupo
  # render y a /dev/dri sin ejecutar el servicio como root.
  services.ollama = {
    enable = true;
    package = pkgs.ollama-vulkan;
    host = "127.0.0.1";
    port = 11434;
    openFirewall = false;

    # Guardar los modelos en el SSD dedicado, no en la partición raíz.
    modelsDir = "/mnt/juegos/ollama";

    # Usuario persistente para que el directorio externo tenga permisos
    # estables entre reinicios (no usar UID dinámico para datos persistentes).
    user = "ollama";
    group = "ollama";
  };

  # La versión de nixpkgs fijada en flake.lock mantiene DynamicUser=true
  # aunque se configure un usuario estático. Forzamos el modo estático para
  # evitar errores de permisos al escribir modelos en /mnt/juegos.
  # Vulkan necesita CAP_PERFMON para consultar la VRAM y planificar la carga.
  systemd.services.ollama = {
    unitConfig.RequiresMountsFor = [ "/mnt/juegos/ollama" ];

    serviceConfig = {
      DynamicUser = lib.mkForce false;
      AmbientCapabilities = [ "CAP_PERFMON" ];
      CapabilityBoundingSet = lib.mkForce [ "CAP_PERFMON" ];
    };
  };

  services.openssh.enable = true;

  # LM Studio API: permitir el acceso al puerto 1234 únicamente por NetBird.
  # Mantener la autenticación por API activada en LM Studio; no abrir el puerto globalmente.
  networking.firewall.interfaces."wt0".allowedTCPPorts = [ 1234 ];

  services.sunshine = {
    enable = true;
    autoStart = true;
    capSysAdmin = true;
    openFirewall = true;
  };

  # fstrim está habilitado en modules/desktop/.
  services.smartd.enable = true;

  environment.systemPackages = with pkgs; [
    headsetcontrol
    lunar-client
    clinfo
    vulkan-tools
    amdgpu_top

    # VODKA Linux: UMU ejecuta el runtime Windows a través de Proton.
    umu-launcher
    # Instala el compilador D3D verificado que requiere VODKA.
    cabextract

    # Aplicación declarativa compartida con Elytra.
    (callPackage ../../packages/nori.nix { })
    # Cliente de terminal de Nori.
    (callPackage ../../packages/nori-cli.nix { })
    # Epic Games Launcher nativo, empaquetado y actualizado por Nixpkgs.
    epic-games-launcher
  ];

  # ---------------------------------------------------------
  # 4. CONFIGURACIÓN HEADSET (Usando Timers, no scripts infinitos)
  # ---------------------------------------------------------
  services.udev.packages = [ pkgs.headsetcontrol ];

  systemd.services.headset-led-off = {
    description = "Apagar LEDs del Headset (Ejecución única)";
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      ExecStart = "${pkgs.headsetcontrol}/bin/headsetcontrol -l 0 -s 0";
    };
  };

  systemd.timers.headset-led-off = {
    description = "Timer para apagar LEDs del Headset cada 30s";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1m";
      OnUnitActiveSec = "30s";
      Unit = "headset-led-off.service";
    };
  };

  # ---------------------------------------------------------
  # 5. SSD DE JUEGOS (1 TB, ext4)
  # ---------------------------------------------------------

  fileSystems."/mnt/juegos" = {
    device = "/dev/disk/by-uuid/c1e5373f-923c-4cad-98fa-187a01897700";
    fsType = "ext4";
    options = [
      "defaults"
      "noatime"
    ];
  };

  # Preparar las bibliotecas y garantizar que juan pueda escribir en ellas.
  # tmpfiles se ejecuta después de montar los sistemas de archivos locales.
  systemd.tmpfiles.rules = [
    # Crear los directorios si faltan.
    "d /mnt/juegos 0775 juan users -"
    "d /mnt/juegos/Games 0775 juan users -"
    "d /mnt/juegos/Games/Steam 0775 juan users -"
    "d /mnt/juegos/Games/Heroic 0775 juan users -"
    "d /mnt/juegos/Downloads 0775 juan users -"
    "d /mnt/juegos/Data 0775 juan users -"
    # Directorio de modelos de Ollama: solo el servicio dedicado puede escribir.
    "d /mnt/juegos/ollama 0750 ollama ollama -"

    # Corregir también propietario y permisos si los directorios ya existían.
    "z /mnt/juegos 0775 juan users -"
    "z /mnt/juegos/Games 0775 juan users -"
    "z /mnt/juegos/Games/Steam 0775 juan users -"
    "z /mnt/juegos/Games/Heroic 0775 juan users -"
    "z /mnt/juegos/Downloads 0775 juan users -"
    "z /mnt/juegos/Data 0775 juan users -"
    "z /mnt/juegos/ollama 0750 ollama ollama -"
  ];

  # ---------------------------------------------------------
  # 5. CONTROL GPU (LACT)
  # ---------------------------------------------------------
  # El módulo services.lact instala el paquete y arranca lactd (antes se hacía a mano).
  services.lact.enable = true;

  # En AMD hace falta para que LACT pueda aplicar overclock/undervolt (requiere reiniciar;
  # el kernel puede marcarse como alterado, como con cualquier modo overdrive).
  hardware.amdgpu.overdrive.enable = true;

  # EAC Linux v2: Titan usa el kernel Fedora firmado solo en una especialización.
  # El arranque diario conserva linuxPackages_latest y el stack AMDGPU actual.
  # Fedora usa la cadena Microsoft -> shim -> GRUB -> kernel, sin MOK de terceros.
  eacnix = {
    enable = true;
    vendor = "fedora";
    mode = "specialisation";
    boot.addToBootOrder = true;
  };

  # GameMode necesita este grupo para autorizar cambios temporales de governor y split-lock.
  users.users.juan.extraGroups = [ "gamemode" ];

  system.stateVersion = "25.11";
}
