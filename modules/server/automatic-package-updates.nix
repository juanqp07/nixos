{ config, inputs, ... }:

let
  system = "x86_64-linux";
  packageConfig = {
    allowUnfree = true;
  };
  stablePkgs = import inputs.nixpkgs-stable {
    inherit system;
    config = packageConfig;
    overlays = config.nixpkgs.overlays;
  };
  updatedPkgs = import inputs.nixpkgs-server-packages {
    inherit system;
    config = packageConfig;
  };
  updateTime = if config.networking.hostName == "atlas" then "04:00" else "05:30";
in
{
  nixpkgs.pkgs = updatedPkgs;
  boot.kernelPackages = stablePkgs.linuxPackages;
  systemd.package = stablePkgs.systemd;
  nix.package = stablePkgs.nixVersions.stable;
  virtualisation.docker.package = stablePkgs.docker;

  system.autoUpgrade = {
    enable = false;
    operation = "boot";
  };

  systemd.services.nixos-stable-package-update = {
    description = "Apply reviewed NixOS stable package updates";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [
      config.system.build.nixos-rebuild
      config.nix.package
      updatedPkgs.git
      updatedPkgs.jq
      updatedPkgs.util-linux
      updatedPkgs.coreutils
      updatedPkgs.inetutils
    ];

    environment = {
      NIXOS_FLAKE_DIR = "/home/juan/nixos";
      NIXOS_SERVER_PACKAGES_REF = "github:NixOS/nixpkgs/nixos-26.11";
    };

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${updatedPkgs.bash}/bin/bash ${../../scripts/nix-stable-package-update.sh}";
      TimeoutStartSec = "2h";
      Nice = 10;
      UMask = "0077";
    };
  };

  systemd.timers.nixos-stable-package-update = {
    description = "Daily NixOS stable package update check";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = updateTime;
      RandomizedDelaySec = "45min";
      Persistent = true;
      Unit = "nixos-stable-package-update.service";
    };
  };
}
