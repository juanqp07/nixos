{ pkgs, ... }:

let
  # Lanzamos el agente solo desde Niri, en vez de instalar su .desktop global:
  # así KDE conserva únicamente su propio agente Polkit.
  polkitAgent = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
  configText = builtins.replaceStrings [ "@POLKIT_GNOME_AGENT@" ] [ polkitAgent ] (
    builtins.readFile ./niri/config.kdl
  );
  configFile = pkgs.writeText "niri-config.kdl" configText;
in
{
  # Validar KDL con la versión de Niri fijada en el Flake.
  # Un error de sintaxis hace fallar la construcción, no la sesión.
  xdg.configFile."niri/config.kdl".source =
    pkgs.runCommand "niri-config-validated"
      {
        nativeBuildInputs = [ pkgs.niri ];
      }
      ''
        niri validate --config ${configFile}
        install -Dm644 ${configFile} "$out"
      '';
}
