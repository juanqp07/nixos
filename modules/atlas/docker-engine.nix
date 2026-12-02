{ config, pkgs, ... }:

{
  virtualisation = {
    docker = {
      enable = true;
      # All persistent Docker metadata, named volumes and container data live
      # on the dedicated data disk, not on the NixOS system NVMe.
      daemon.settings = {
        "data-root" = "/mnt/datos/docker";
        "log-driver" = "journald";

        # Con stateVersion >= 24.11 el default es false: cada reinicio de dockerd
        # (p. ej. un switch que cambie Docker) paraba todos los contenedores.
        "live-restore" = true;

        features = {
          "containerd-snapshotter" = true;
        };
      };
      # Poda semanal: con ~70 contenedores + watchtower, las imágenes viejas
      # se acumulan en /. Mismo patrón que pico.
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };
  };

  # Docker's containerd snapshotter stores image content and snapshots outside
  # Docker's data-root (normally /var/lib/containerd). Bind-mount it to the data
  # disk as well, otherwise image layers would continue consuming the NVMe.
  fileSystems."/var/lib/containerd" = {
    device = "/mnt/datos/containerd";
    fsType = "none";
    # Keep boot available if the data disk is absent; docker.service explicitly
    # requires this mount and will therefore remain stopped until it is ready.
    options = [
      "bind"
      "nofail"
    ];
  };
}
