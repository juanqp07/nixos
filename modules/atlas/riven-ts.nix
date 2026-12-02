{ pkgs, ... }:

let
  vfsMountPath = "/mnt/datos/AppData/RivenTS/vfs";
  mount = "${pkgs.util-linux}/bin/mount";
  mountpoint = "${pkgs.util-linux}/bin/mountpoint";
  coreutils = "${pkgs.coreutils}/bin";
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
}
