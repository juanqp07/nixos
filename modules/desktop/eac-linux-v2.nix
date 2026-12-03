{
  config,
  lib,
  pkgs,
  ...
}:

let
  easyanticheat = pkgs.callPackage ../../packages/easyanticheat-eos.nix { };
in
{
  config = lib.mkIf config.eacnix.enable {
    assertions = [
      {
        assertion = config.eacnix.mode == "system";
        message = "The Elytra EAC service module currently requires eacnix.mode = \"system\".";
      }
    ];

    # EAC checks this as a kernel boot option; a late sysctl is insufficient.
    boot.kernelParams = lib.mkAfter [
      "sysctl.kernel.kexec_load_disabled=1"
    ];

    # The shared gaming module enables xpadneo, an out-of-tree module built
    # locally without Universal Blue's accepted signature. Lockdown would
    # refuse it, so disable it only on Elytra's EAC system (Titan is unchanged).
    hardware.xpadneo.enable = lib.mkForce false;

    environment.systemPackages = [ easyanticheat ];

    # Epic's Linux v2 service listens on an abstract AF_UNIX sequential-packet
    # socket. Socket activation keeps the process stopped until a protected game
    # connects to it.
    systemd.sockets.easyanticheat_eos = {
      description = "Easy Anti-Cheat (Epic Online Services) socket";
      documentation = [ "https://easy.ac" ];
      socketConfig.ListenSequentialPacket = "@easyanticheat_eos";
      wantedBy = [ "sockets.target" ];
      upheldBy = [ "sockets.target" ];
    };

    systemd.services.easyanticheat_eos = {
      description = "Easy Anti-Cheat (Epic Online Services)";
      documentation = [ "https://easy.ac" ];
      requires = [ "easyanticheat_eos.socket" ];
      startLimitIntervalSec = 10;
      startLimitBurst = 20;
      environment.EAC_MODE_SERVICE = "1";

      serviceConfig = {
        ExecStart = lib.getExe easyanticheat;
        Type = "notify";
        NotifyAccess = "main";
        NonBlocking = true;
        TimeoutStartSec = 10;
        StateDirectory = "easyanticheat_eos";
      };
    };
  };
}
