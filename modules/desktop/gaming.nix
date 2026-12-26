{
  config,
  pkgs,
  inputs,
  lib,
  ...
}:

{
  # GAMING Y MANDOS
  # ============================================================

  programs.steam = {
    enable = true;

    remotePlay.openFirewall = true;
    gamescopeSession.enable = true;
  };

  hardware.steam-hardware.enable = true;
  hardware.xpadneo.enable = true;

  services.ratbagd.enable = true;

  services.power-profiles-daemon.enable = true;
  services.fstrim.enable = true;

  programs.gamemode = {
    enable = true;
    enableRenice = true;

    settings.general = {
      desiredgov = "performance";
      defaultgov = "powersave";
      renice = 10;
      inhibit_screensaver = 1;
      reaper_freq = 5;
    };
  };

  # ============================================================
  # OBSERVABILIDAD, APPIMAGE Y RGB
  # ============================================================

  programs.obs-studio = {
    enable = true;
    enableVirtualCamera = false;
  };

  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  services.hardware.openrgb.enable = true;

  # ============================================================
  # MEMORIA Y SCHEDULER
  # ============================================================

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    # Ambos escritorios tienen 16 GiB: 50 % son ~8 GiB lógicos de swap
    # comprimida. Es un límite lógico sin reserva física en el arranque; el
    # límite anterior de Titan (25 %, ~4 GiB) se llenaba durante las partidas.
    memoryPercent = 50;
  };

  # earlyoom conserva los umbrales comunes (5 % de memoria disponible y 5 % de
  # swap libre; SIGKILL implícito al 2,5 %). Con 16 GiB y un juego de ~8 GiB,
  # preferir Firefox y Discord hace que el fondo que consume GiB sea el primer
  # candidato antes que el juego. No se usa --ignore (excluye procesos del
  # candidato); el juego sigue siendo elegible si no queda otro consumidor.
  services.earlyoom.extraArgs = [
    "--prefer"
    "(firefox|Web|Discord)"
  ];

  # scx-loader sustituye al módulo services.scx eliminado en nixpkgs.
  # Gaming es el default compartido; Elytra selecciona Auto y Titan lo
  # desactiva en su host tras los runnable task stall de scx_cosmos 1.1.8.
  services.scx-loader = {
    enable = true;

    config = {
      default_sched = "scx_cosmos";
      default_mode = lib.mkDefault "Gaming";
    };
  };

  boot.kernel.sysctl = {
    # vm.max_map_count ya usa el valor 1048576 predeterminado en este pin NixOS.
    # vm.swappiness y vm.page-cluster se definen en el módulo común.
    "fs.inotify.max_user_watches" = 524288;
    "fs.inotify.max_user_instances" = 1024;
  };

  # ============================================================

}
