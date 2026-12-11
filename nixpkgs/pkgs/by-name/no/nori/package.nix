{
  lib,
  appimageTools,
  fetchurl,
  glib-networking,
  nix-update-script,
  stdenv,
}:

let
  assets = {
    "x86_64-linux" = {
      arch = "x86_64";
      hash = "sha256-sRAe1Tezp37UAjM6sdwXFPVCT4mk4NR5KebKXLsLW9A=";
    };
    "aarch64-linux" = {
      arch = "aarch64";
      hash = "sha256-p5kzwr6PyBhf6WW7Q3PWqk/PUnt1GBcUvj4sgaqN/5s=";
    };
  };

  asset =
    assets.${stdenv.hostPlatform.system}
      or (throw "Nori is not supported on ${stdenv.hostPlatform.system}");
in
appimageTools.wrapType2 (finalAttrs: {
  pname = "nori";
  version = "1.3.3";

  src = fetchurl {
    url = "https://github.com/norifm/nori/releases/download/v${finalAttrs.version}/nori-desktop-${finalAttrs.version}-linux-${asset.arch}.AppImage";
    inherit (asset) hash;
  };

  # Nori intentionally uses the host WebKitGTK for its sign-in window.
  # Its AppImage also loads libsoup-3 dynamically at runtime.
  extraPkgs = pkgs: [
    pkgs.webkitgtk_4_1
    pkgs.libsoup_3
    glib-networking
  ];

  # WebKitGTK needs GIO's TLS backend to open HTTPS sign-in pages.
  # Make the backend discoverable inside the AppImage FHS environment.
  profile = ''
    export GIO_EXTRA_MODULES="${glib-networking}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}"
  '';

  extraInstallCommands = ''
    install -Dm444 "${finalAttrs.contents}/com.norifm.nori.desktop" \
      "$out/share/applications/com.norifm.nori.desktop"
    substituteInPlace "$out/share/applications/com.norifm.nori.desktop" \
      --replace-fail 'Exec=nori-desktop' 'Exec=nori'

    install -Dm444 "${finalAttrs.contents}/nori.png" \
      "$out/share/icons/hicolor/512x512/apps/nori.png"
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Music player for Navidrome, Subsonic and YouTube Music";
    homepage = "https://norifm.com/";
    changelog = "https://github.com/norifm/nori/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.agpl3Plus;
    maintainers = [ lib.maintainers.juanqp07 ];
    mainProgram = "nori";
    platforms = builtins.attrNames assets;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
})
