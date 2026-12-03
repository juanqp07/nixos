{
  config,
  lib,
  pkgs,
  ...
}:

let
  easyanticheat = pkgs.callPackage ../../packages/easyanticheat-eos.nix { };

  # Epic's Linux v2 service listens on an abstract AF_UNIX sequential-packet
  # socket. Keep it inside the EAC specialisation when one is used, so the
  # ordinary desktop boot does not expose or start the anti-cheat service.
  eacService = {
    boot.kernelParams = lib.mkAfter [
      "sysctl.kernel.kexec_load_disabled=1"
    ];

    environment.systemPackages = [ easyanticheat ];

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
in
{
  config = lib.mkIf config.eacnix.enable (
    if config.eacnix.mode == "specialisation" then
      {
        # eacnix itself defines this same specialisation with the vendor kernel,
        # lockdown, IOMMU and BPF settings. Nix merges both module definitions.
        specialisation.eac.configuration = eacService;
      }
    else
      # In system mode the vendor kernel is the everyday kernel as well.
      # Locally built xpadneo cannot load under lockdown, so disable it there.
      eacService
      // {
        hardware.xpadneo.enable = lib.mkForce false;
      }
  );
}
