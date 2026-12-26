{
  config,
  pkgs,
  inputs,
  lib,
  ...
}:

{
  # Navegador predeterminado compartido por Titan y Elytra.
  # Firefox se instala como paquete nativo de Nixpkgs, sin Flatpak.
  programs.firefox.enable = true;

  # Abrir enlaces HTTP/HTTPS y documentos web con Firefox por defecto en Plasma.
  home-manager.users.juan.xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "firefox.desktop";
      "application/xhtml+xml" = "firefox.desktop";
      "x-scheme-handler/http" = "firefox.desktop";
      "x-scheme-handler/https" = "firefox.desktop";
    };
  };

  # FUENTES
  # ============================================================

  fonts.packages = with pkgs; [
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    liberation_ttf
    fira-code
    fira-code-symbols
    mplus-outline-fonts.githubRelease
    dina-font
    proggyfonts
  ];

  # ============================================================
  # PAQUETES DEL ESCRITORIO
  # ============================================================

  environment.systemPackages = with pkgs; [
    # CLI y diagnóstico propios de los escritorios.
    fastfetch
    nix-output-monitor

    # Comunicación, navegación y acceso remoto.
    openvpn
    wireguard-tools
    rustdesk-flutter
    telegram-desktop
    vesktop
    discord
    fluxer-bin
    pi-coding-agent
    chatgpt

    # Ofimática e idiomas.
    hunspell
    hunspellDicts.es_ES
    marktext

    # KDE y utilidades de escritorio.
    kdePackages.kate
    gedit
    kdePackages.kcalc
    kdePackages.filelight
    kdePackages.partitionmanager
    kdePackages.xdg-desktop-portal-kde
    wl-clipboard
    libnotify

    # Audio, vídeo y multimedia. pw-jack está disponible para clientes JACK.
    pipewire.jack
    vlc
    mpv
    jellyfin-desktop
    yt-dlp
    ffmpeg
    streamlink
    supersonic
    feishin
    musicpresence
    impression

    # Gaming.
    prismlauncher
    heroic
    hydralauncher
    eden
    mangohud
    gamescope
    protonplus
    protonup-qt
    protontricks
    glslang

    # Desarrollo: las herramientas base de Python y Rust se instalan
    # desde modules/common/development.nix; Bun, Go y Java siguen en devShells.
    # Node se instala en modules/common/development.nix (runtime del plugin
    # opencode-router).
    android-studio
    vscode
    antigravity-ide
    intellij-idea
    opencode
    opencode-desktop
    lmstudio
    android-tools
    zed-editor
    gnome-boxes

    # Servidor MCP para la app Anycubic Slicer Next instalada como Flatpak.
    (callPackage ../../packages/anycubic-slicer-mcp.nix { })

    # Contenedores y gestión de AppImage. appimage-run lo instala
    # programs.appimage (con las extraPkgs de cada host).
    distrobox
    lazydocker
    gearlever

    # Hardware, monitorización y dispositivos.
    openrgb-with-all-plugins
    rpi-imager
    procps # requisito de Homebrew en Linux (comando ps)
  ];

  # Homebrew se instala manualmente fuera de Nix en su prefijo Linux estándar.
  # Si está instalado, incorpora brew al PATH de Fish; si no, no altera el shell.
  home-manager.users.juan.programs.fish.interactiveShellInit = lib.mkAfter ''
    if test -x /home/linuxbrew/.linuxbrew/bin/brew
      eval (/home/linuxbrew/.linuxbrew/bin/brew shellenv fish)
    end
  '';

  # ============================================================
  # FLATPAK
  # ============================================================

  services.flatpak = {
    enable = true;

    remotes = [
      {
        name = "flathub";
        location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
      }
      {
        # Repositorio oficial de NVIDIA GeForce NOW para Linux.
        name = "geforcenow";
        location = "https://international.download.nvidia.com/GFNLinux/flatpak/geforcenow.flatpakrepo";
      }
      {
        # Repositorio comunitario de Anycubic Slicer Next para Linux (MineTech13).
        name = "anycubic-slicer";
        location = "https://minetech13.github.io/anycubic-slicer-next/anycubic-slicer.flatpakrepo";
      }
    ];

    packages = [
      "com.stremio.Stremio"
      "org.onlyoffice.desktopeditors"
      "dev.fredol.open-tv"
      "com.github.sdv43.whaler"
      "io.github.dvlv.boxbuddyrs"
      "io.github.totoshko88.RustConn"
      "app.xmcl.voxelum"
      "com.github.tchx84.Flatseal"
      "com.gopeed.Gopeed"
      "net.agalwood.Motrix"

      # Cliente nativo oficial de NVIDIA GeForce NOW para Linux.
      {
        appId = "com.nvidia.geforcenow";
        origin = "geforcenow";
      }

      # Anycubic Slicer Next (reempaquetado comunitario MineTech13, no oficial).
      {
        appId = "io.github.minetech13.AnycubicSlicer";
        origin = "anycubic-slicer";
      }
    ];

    # No hacer descargas durante cada nixos-rebuild switch: las activaciones
    # siguen siendo previsibles y pueden funcionar sin conexión.
    update.onActivation = false;
    update.auto = {
      enable = true;
      onCalendar = "weekly";
    };

    # No desinstala aplicaciones instaladas manualmente.
    uninstallUnmanaged = false;
  };

}
