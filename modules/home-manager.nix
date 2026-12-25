{ ... }:

{
  # Home Manager se integra en la generación de NixOS y reutiliza el pkgs del host.
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;

    # Evita sobrescribir configuraciones preexistentes sin copia de seguridad.
    # Las apps de escritorio a veces regeneran archivos como mimeapps.list; si ya
    # existe un .hm-backup, sin overwriteBackup la activación falla siempre.
    backupFileExtension = "hm-backup";
    overwriteBackup = true;

    users.juan = import ../home/juan;
  };
}
