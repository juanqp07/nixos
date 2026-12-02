{ pkgs, ... }:

let
  vfsMountPath = "/mnt/datos/AppData/RivenTS/vfs";
  mount = "${pkgs.util-linux}/bin/mount";
  mountpoint = "${pkgs.util-linux}/bin/mountpoint";
  coreutils = "${pkgs.coreutils}/bin";

  rivenVfsFix = pkgs.writeShellApplication {
    name = "riven-vfs-fix";
    runtimeInputs = with pkgs; [
      coreutils
      docker
      fuse3
      systemd
      util-linux
    ];
    text = ''
      if (( EUID != 0 )); then
        printf 'Ejecuta este comando con sudo: sudo riven-vfs-fix\\n' >&2
        exit 1
      fi

      readonly vfs="${vfsMountPath}"

      echo "==> Comprobando el almacenamiento de Atlas..."
      systemctl start mnt-datos.mount

      if stat "$vfs" >/dev/null 2>&1; then
        echo "El VFS ya responde; no hace falta desmontar nada."
        exit 0
      fi

      echo "==> Deteniendo Riven para liberar el montaje..."
      if docker container inspect riven >/dev/null 2>&1; then
        if [[ "$(docker inspect --format '{{.State.Running}}' riven)" == "true" ]]; then
          docker stop --time 15 riven >/dev/null
        fi
      fi

      echo "==> Retirando el montaje FUSE desconectado..."
      if findmnt --mountpoint "$vfs" --noheadings >/dev/null 2>&1; then
        if ! fusermount3 -uz "$vfs"; then
          umount --lazy "$vfs"
        fi

        # Si sigue inaccesible, retirar también el bind mount antiguo.
        if ! stat "$vfs" >/dev/null 2>&1; then
          umount --lazy "$vfs"
        fi
      fi

      echo "==> Recreando la preparación rshared..."
      systemctl restart riven-ts-vfs-mount.service

      if ! stat "$vfs" >/dev/null 2>&1; then
        echo "ERROR: el directorio VFS sigue sin estar accesible." >&2
        exit 1
      fi

      propagation="$(findmnt --mountpoint "$vfs" --noheadings --output PROPAGATION)"
      case "$propagation" in
        shared*) ;;
        *)
          printf 'ERROR: propagación esperada shared; recibida: %s\\n' "$propagation" >&2
          exit 1
          ;;
      esac

      echo "VFS recuperado correctamente."
      printf 'Propagación: %s\\n' "$propagation"
      echo "Ya puedes redesplegar el proyecto riven desde Arcane."
    '';
  };
in
{
  # Riven TS mounts its FUSE VFS inside Docker and shares it back to the host.
  # The host bind mount must be shared before Docker creates the Riven container.
  systemd.services.riven-ts-vfs-mount = {
    description = "Prepare shared mount propagation for Riven TS VFS";
    wantedBy = [ "multi-user.target" ];
    before = [ "docker.service" ];

    # Do not create the VFS directory on the root filesystem if /mnt/datos is
    # unavailable. The storage mount is already a prerequisite for Docker.
    unitConfig.RequiresMountsFor = vfsMountPath;

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      set -eu

      ${coreutils}/mkdir -p "${vfsMountPath}"

      # Riven's container runs as UID/GID 1000. Set ownership before creating
      # the self-bind mount; skip this when the path is already mounted (for
      # example, if the unit is restarted while the FUSE mount is active).
      if ! ${mountpoint} -q "${vfsMountPath}"; then
        ${coreutils}/chown 1000:1000 "${vfsMountPath}"
        ${mount} --bind "${vfsMountPath}" "${vfsMountPath}"
      fi

      ${mount} --make-rshared "${vfsMountPath}"
    '';
  };

  # Start the preparation unit before Docker, but do not make a failed Riven
  # mount take down the rest of Atlas's Docker workloads.
  systemd.services.docker = {
    wants = [ "riven-ts-vfs-mount.service" ];
    after = [ "riven-ts-vfs-mount.service" ];
  };

  # Host-wide recovery command for a stale/disconnected Riven FUSE mount.
  environment.systemPackages = [ rivenVfsFix ];
}
