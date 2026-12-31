{
  config,
  pkgs,
  lib,
  ...
}:

{
  # Workarounds temporales para el pin de nixpkgs del 24/12/2026:
  # - Python 3.14.11: la documentación falla porque Sphinx resuelve
  #   html_search_scorer respecto al directorio de compilación. Corregido en
  #   NixOS/nixpkgs#607275 (12ac6567e2f5).
  # - gnustep-base 1.29.0: falla al compilar con Clang 23. Corregido en
  #   NixOS/nixpkgs#607236 (4b62218817f7).
  # - ollama-vulkan 0.40.26: intenta descargar shaderc en el sandbox; se
  #   preparan las fuentes locales como en NixOS/nixpkgs#606755.
  # Retirar cuando el pin de nixos-unstable incluya esos cambios.
  nixpkgs.overlays = [
    (final: prev: {
      python3 = prev.python3.overrideAttrs (old: {
        passthru = old.passthru // {
          doc =
            if old.version == "3.14.11" then
              old.passthru.doc.overrideAttrs (_: {
                preBuildSphinx = "ln -s Doc/tools tools";
              })
            else
              old.passthru.doc;
        };
      });

      gnustep-base = prev.gnustep-base.overrideAttrs (old: {
        patches =
          let
            current = old.patches or [ ];
            fixes = [
              {
                url = "https://github.com/gnustep/libs-base/commit/bace6f54fd5fb882cb3adc79c87cc82d5c6d9c70.patch";
                hash = "sha256-+dYOpMulyB2A4O2yILrE0EhrerEmhmN1jY4xwgdxcYo=";
              }
              {
                url = "https://github.com/gnustep/libs-base/commit/4a61eee44f537e5f83f68d447c29a6e5b6e40fdc.patch";
                hash = "sha256-f3v4JxHnUnIoyfecXx4B051OKyWXLLpHrUZbP9N4WYI=";
              }
            ];
            missing = builtins.filter (
              fix: !(builtins.any (patch: (patch.url or "") == fix.url) current)
            ) fixes;
          in
          current ++ map (fix: prev.fetchpatch { inherit (fix) url hash; }) missing;
      });

      # Ollama 0.40.26 con Vulkan intenta descargar shaderc en el sandbox;
      # preparamos las fuentes locales como en NixOS/nixpkgs#606755 con las
      # revisiones que fija llama.cpp en ggml-vulkan/cmake/shaderc/sources.json.
      ollama-vulkan = prev.ollama-vulkan.overrideAttrs (
        old:
        if old.version != "0.40.26" then
          { }
        else
          let
            shadercSrc = prev.fetchFromGitHub {
              owner = "google";
              repo = "shaderc";
              rev = "b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc";
              hash = "sha256-T9+bpLgBQc3XmyMKL3l2Us6ZJ2d7LZJL/FpSCgA3OfE=";
            };
            glslangSrc = prev.fetchFromGitHub {
              owner = "KhronosGroup";
              repo = "glslang";
              rev = "e1b562a8bed273a02f30b59b66a5d499793cede5";
              hash = "sha256-Dg51nelPWj19Ug1Eo2NFerDoSxEB0mo8VWsRWkNgcn8=";
            };
            spirvToolsSrc = prev.fetchFromGitHub {
              owner = "KhronosGroup";
              repo = "SPIRV-Tools";
              rev = "ef96ed763b43b59b33b31b362f09a02b729fa1c9";
              hash = "sha256-EYMtZe3gcskWKgJ1VTS89poc/RyuzmcnJiOys5qfrwU=";
            };
            spirvHeadersSrc = prev.fetchFromGitHub {
              owner = "KhronosGroup";
              repo = "SPIRV-Headers";
              rev = "04fd3caa1e8267e4d95c806cad901181728e1006";
              hash = "sha256-RFOwYoGsiGKwUWQqhq2cruLM5oZZPALShn2cR7aUwGw=";
            };
            shadercDeps = prev.runCommand "llama-cpp-shaderc-deps" { } ''
              mkdir -p $out/third_party
              cp -r ${shadercSrc}/* $out/
              chmod -R +w $out
              ln -s ${glslangSrc} $out/third_party/glslang
              ln -s ${spirvToolsSrc} $out/third_party/spirv-tools
              ln -s ${spirvHeadersSrc} $out/third_party/spirv-headers
            '';
          in
          {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.python3 ];
            cmakeFlags = (old.cmakeFlags or [ ]) ++ [
              "-DGGML_VULKAN_SHADERC_SOURCE_DIR=${shadercDeps}"
            ];
          }
      );
    })
  ];

  # ============================================================
  # BOOT (x86_64 con UEFI; en Pi 4 lo gestiona extlinux + U-Boot)
  # ============================================================

  boot.loader.systemd-boot.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isx86_64;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault pkgs.stdenv.hostPlatform.isx86_64;

  # Evita que /boot se llene con generaciones antiguas (los hosts pueden sobrescribirlo).
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 10;

  boot.loader.systemd-boot.edk2-uefi-shell.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isx86_64;
  # ============================================================
  # RED Y KERNEL
  # ============================================================

  boot.kernel.sysctl = {
    # --- Seguridad de red ---
    # La ruta inversa (rp_filter) se configura en networking.firewall por host:
    # los equipos con VPN necesitan tolerar rutas asimétricas.
    # Keep explicit hardening where it changes the kernel defaults. IPv6
    # forwarding and ICMP echo replies retain their kernel defaults (0).
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.all.accept_source_route" = 0;

    # --- Memoria ---
    # Todos los hosts usan zram; afinar más exige medir presión de RAM y carga.
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
  }
  // lib.optionalAttrs (config.networking.hostName == "palco") {
    # Preservar el valor anterior del host fuera del alcance de esta auditoría.
    "vm.max_map_count" = lib.mkForce 262144;
  };

  # ============================================================
  # ESTABILIDAD
  # ============================================================

  services.earlyoom = {
    enable = true;
    # Host-specific thresholds can override these without mkForce.
    freeMemThreshold = lib.mkDefault 5;
    freeSwapThreshold = lib.mkDefault 5;
  };

  security.pam.loginLimits = [
    {
      domain = "*";
      type = "soft";
      item = "nofile";
      value = "65536";
    }
    {
      domain = "*";
      type = "hard";
      item = "nofile";
      value = "65536";
    }
  ];

  # ============================================================
  # RED Y LOCALIZACIÓN
  # ============================================================

  networking.networkmanager.enable = true;

  time.timeZone = "Europe/Madrid";

  i18n.defaultLocale = "es_ES.UTF-8";

  console.keyMap = lib.mkDefault "es";

  # Servicios base
  # NOTA: netbird NO va aquí. Cada host lo habilita explícitamente
  # (modules/desktop/, servidor, zimablade). Palco no lo usa.
  # fwupd no tiene sentido en Pi 4 (sin UEFI/LVFS útil aquí)
  services.fwupd.enable = pkgs.stdenv.hostPlatform.isx86_64;

  # ============================================================
  # USUARIO
  # ============================================================

  users.users.juan = {
    isNormalUser = true;
    description = "juan";
    shell = pkgs.fish;
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
  };

  # nix-maintain se ejecuta como juan y el actualizador de Atlas/Pico como root.
  # Ambos comparten el mismo inode para que flock impida mantenimientos simultáneos.
  # f lo crea en el arranque; z corrige también propietario y permisos si ya existía.
  systemd.tmpfiles.rules = [
    "f /run/lock/nixos-maintenance.lock 0660 root users -"
    "z /run/lock/nixos-maintenance.lock 0660 root users -"
  ];

  # Mostrar asteriscos al introducir contraseñas en las solicitudes de sudo.
  # Afecta a todos los hosts que importan este módulo común.
  security.sudo.extraConfig = ''
    Defaults pwfeedback
  '';

  # Fish es el shell del sistema; las preferencias personales viven en Home Manager.
  programs.fish.enable = true;

  # SSH con contraseña se mantiene deliberadamente para no depender de claves
  # que puedan perderse. Root no debe autenticarse directamente por SSH.
  services.openssh.settings.PasswordAuthentication = lib.mkDefault true;
  services.openssh.settings.PermitRootLogin = lib.mkDefault "no";
  services.openssh.settings.MaxAuthTries = lib.mkDefault 3;
  services.openssh.settings.LoginGraceTime = lib.mkDefault "30s";

  # direnv + nix-direnv: activa devShells al hacer `cd` (sin esto el
  # paquete direnv solo no integra el shell).
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  # ============================================================
  # EDITOR CLI GLOBAL
  # ============================================================

  # Micro es el editor predeterminado en terminales locales y sesiones SSH.
  # EDITOR cubre la mayoría de herramientas; VISUAL cubre las que priorizan
  # un editor visual de pantalla completa.
  environment.variables = {
    EDITOR = "micro";
    VISUAL = "micro";
  };

  # ============================================================
  # NIX
  # ============================================================

  nixpkgs.config.allowUnfree = true;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    auto-optimise-store = true;

    # Límite conservador; cada host define un presupuesto adecuado a su hardware.
    max-jobs = lib.mkDefault 2;
    cores = lib.mkDefault 1;

    allowed-users = [
      "@wheel"
    ];
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    # 14d conserva margen para rollback sin acumular generaciones indefinidamente.
    # Pico hereda esta política; Palco desactiva la recolección deliberadamente.
    options = lib.mkDefault "--delete-older-than 14d";
  };

  # ============================================================
  # PAQUETES CLI
  # ============================================================

  environment.systemPackages =
    with pkgs;
    [
      # Git y red
      git
      gh
      curl
      wget
      rsync
      dnsutils
      openssl
      mtr

      # Terminal y monitorización
      micro
      btop
      tmux

      # Archivos y búsqueda
      ripgrep
      fd
      fzf
      bat
      tree
      jq
      file
      ncdu

      # Administración y hardware
      lsof
      pciutils
      lshw
      usbutils
      lm_sensors

      # NixOS
      nvd

      # Diagnóstico y archivos comprimidos
      stress-ng
      zip
      unzip
      unar
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [
      rar
    ];

}
