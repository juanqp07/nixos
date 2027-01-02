{ pkgs, ... }:

{
  # Niri + Noctalia es una sesión alternativa, no reemplaza Plasma.
  # Conservamos KDE como sesión predeterminada en SDDM.
  services.displayManager.defaultSession = "plasma";

  programs.niri.enable = true;

  programs.noctalia = {
    enable = true;

    # NM, Bluetooth y PPD ya están habilitados en los módulos compartidos.
    # Esto añade UPower para las integraciones de energía de Noctalia.
    recommendedServices.enable = true;
  };

  # Niri necesita XWayland Satellite para aplicaciones X11 heredadas.
  environment.systemPackages = [
    pkgs.xwayland-satellite
  ];

  # Este módulo solo se importa en Titan y Elytra.
  home-manager.users.juan.imports = [
    ../../home/juan/niri.nix
  ];
}
