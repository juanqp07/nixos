{ config, lib, pkgs, ... }:

let
  # The two 24/7 servers are deliberately staggered to avoid competing for
  # binary-cache bandwidth and build resources.
  schedule =
    if config.networking.hostName == "atlas" then
      "*-*-* 04:00:00"
    else
      "*-*-* 05:30:00";
in
{
  # Disable the stock updater: it would prepare an unguarded generation.
  # Manual nix-maintain still reads operation = "boot" from each host.
  system.autoUpgrade.enable = lib.mkForce false;

  # Manual nix-maintain records the approved config revision here before the
  # first automatic timer execution. Keep it writable by juan and root.
  systemd.tmpfiles.rules = [
    "d /var/lib/nixos-stable-update 0750 juan users -"
  ];

  systemd.services.nixos-stable-package-update = {
    description = "Guarded NixOS stable package updates";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];

    path = [
      pkgs.bash
      pkgs.coreutils
      config.virtualisation.docker.package
      pkgs.findutils
      pkgs.git
      pkgs.gnugrep
      pkgs.gnused
      pkgs.inetutils
      pkgs.gzip
      pkgs.gnutar
      pkgs.jq
      pkgs.nix
      pkgs.python3
      pkgs.sudo
      pkgs.systemd
      pkgs.util-linux
    ];

    serviceConfig = {
      Type = "oneshot";
      User = "root";
      Group = "users";
      StateDirectory = "nixos-stable-update";
      StateDirectoryMode = "0750";
      StateDirectoryUser = "juan";
      StateDirectoryGroup = "users";
      UMask = "0077";
      Nice = 10;
      IOSchedulingClass = "idle";
      TimeoutStartSec = "2h";
      ExecStart = "${pkgs.bash}/bin/bash ${../../scripts/nix-stable-auto-update.sh}";
    };
  };

  systemd.timers.nixos-stable-package-update = {
    description = "Daily guarded NixOS stable package update";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = schedule;
      RandomizedDelaySec = "45min";
      Persistent = true;
      Unit = "nixos-stable-package-update.service";
    };
  };
}
