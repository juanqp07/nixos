{
  lib,
  stdenv,
  autoPatchelfHook,
  fetchurl,
  libgcc,
  systemdMinimal,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "easyanticheat_eos";
  version = "0-unstable-2026-12-03";

  # Epic's setup binary also implements the socket-activated service mode.
  # The installer mode is never run on NixOS; the service is declared below.
  src = fetchurl {
    url = "https://modules-cdn.eac-prod.on.epicgames.com/service/linux_x64/easyanticheat_eos_setup";
    hash = "sha256-98oWSxibiBl+2KcEG65UMQ9R2FntJoU8g3A+G+jUWAw=";
  };

  dontUnpack = true;

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [
    (lib.getLib systemdMinimal)
    libgcc
  ];

  installPhase = ''
    runHook preInstall
    install -Dm555 ${finalAttrs.src} $out/bin/easyanticheat_eos
    runHook postInstall
  '';

  meta = {
    description = "Easy Anti-Cheat (Epic Online Services) Linux v2 service";
    homepage = "https://easy.ac";
    license = lib.licenses.unfree;
    mainProgram = "easyanticheat_eos";
    platforms = [ "x86_64-linux" ];
  };
})
