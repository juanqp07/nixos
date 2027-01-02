{ pkgs, ... }:

{
  # Validar KDL con la versión de Niri fijada en el Flake.
  # Un error de sintaxis hace fallar la construcción, no la sesión.
  xdg.configFile."niri/config.kdl".source =
    pkgs.runCommand "niri-config-validated" {
      nativeBuildInputs = [ pkgs.niri ];
    } ''
      niri validate --config ${./niri/config.kdl}
      install -Dm644 ${./niri/config.kdl} "$out"
    '';
}
