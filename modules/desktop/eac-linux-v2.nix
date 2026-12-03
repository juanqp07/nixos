{
  config,
  lib,
  pkgs,
  ...
}:

let
  easyanticheat = pkgs.callPackage ../../packages/easyanticheat-eos.nix { };

  # Epic's Linux v2 service listens on an abstract AF_UNIX sequential-packet
  # socket. Keep it inside the EAC specialisation on Titan, so the ordinary
  # gaming boot neither starts the service nor exposes its socket.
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
  # Keep the mode conditions as mkIf definitions. A plain Nix if here reads
  # config.eacnix.mode while the module graph is still being assembled and
  # causes infinite recursion on hosts that import this module.
  config = lib.mkIf config.eacnix.enable (
    lib.mkMerge [
      (lib.mkIf (config.eacnix.mode == "specialisation") {
        # eacnix itself defines this specialisation with Fedora's signed kernel,
        # lockdown, IOMMU and BPF settings. NixOS merges both definitions.
        specialisation.eac.configuration = eacService;
      })

      (lib.mkIf (config.eacnix.mode == "system") (
        # In system mode the vendor kernel is the everyday kernel as well.
        # Locally built xpadneo cannot load under lockdown, so disable it there.
        eacService
        // {
          hardware.xpadneo.enable = lib.mkForce false;
        }
      ))
    ]
  );
}
