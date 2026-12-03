{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  wrapGAppsHook3,
  steam,
  webkitgtk_4_1,
  libsoup_3,
  gtk3,
  glib,
  glib-networking,
  cairo,
  gdk-pixbuf,
  libx11,
  libxi,
  dbus,
  libGL,
  libayatana-appindicator,
  gsettings-desktop-schemas,
  gst_all_1,
  extraPkgs ? pkgs: [ ],
  extraLibraries ? pkgs: [ ],
  extraEnv ? { },
}:

let
  pname = "epic-games-launcher";
  version = "0.127.0";
  # Build identifier from Epic's versioned CDN URL.
  build = "gc5cf008";

  src = fetchurl {
    url = "https://content-download-egs.distro.on.epicgames.com/Builds/EGLv2/${version}%2B${build}/Linux/EpicGamesLauncher-x86_64.deb";
    hash = "sha256-JwnWF6nRKBdjOgPq731xD/EGrSW4RhhoG3ybaa0D4EE=";
  };

  # Epic's .deb contains the native launcher and its EOS SDK. Keep the
  # upstream binaries intact and resolve their shared libraries from Nix.
  unwrapped = stdenv.mkDerivation {
    pname = "${pname}-unwrapped";
    inherit version src;

    nativeBuildInputs = [
      dpkg
      autoPatchelfHook
      wrapGAppsHook3
    ];

    buildInputs = [
      webkitgtk_4_1
      libsoup_3
      gtk3
      glib
      glib-networking
      cairo
      gdk-pixbuf
      libx11
      dbus
      gsettings-desktop-schemas
      stdenv.cc.cc.lib
    ]
    ++ (with gst_all_1; [
      gst-plugins-base
      gst-plugins-good
      gst-plugins-bad
      gst-libav
    ]);

    # These are loaded dynamically by the launcher.
    runtimeDependencies = [
      libayatana-appindicator
      libGL
      libxi
    ];

    installPhase = ''
      runHook preInstall

      mkdir -p $out
      cp -r usr/{bin,lib,share} $out/
      rm -r $out/share/doc
      substituteInPlace $out/share/applications/epic-games-launcher.desktop \
        --replace-fail 'Exec=EpicGamesLauncher' 'Exec=epic-games-launcher'

      runHook postInstall
    '';
  };
in
# The launcher downloads GE-Proton and starts its proton script itself.
# GE-Proton expects a Steam-like FHS runtime (including Python and the
# multiarch loader), so keep it inside Steam's runtime environment.
steam.buildRuntimeEnv {
  inherit pname version;

  extraPkgs =
    pkgs:
    with pkgs;
    [
      python3
      xrandr
      gamemode
      mangohud
      SDL2
      libxcomposite
      libxxf86vm
      libgcrypt
    ]
    ++ extraPkgs pkgs;
  inherit extraLibraries;

  # Nix owns launcher upgrades; GE-Proton uses the modern 64-bit WoW64 mode.
  extraEnv = {
    EGL_DISABLE_SELF_UPDATE = "1";
    PROTON_USE_WOW64 = "1";
  }
  // extraEnv;

  runScript = "${unwrapped}/bin/EpicGamesLauncher";
  privateTmp = false;

  extraInstallCommands = ''
    mkdir -p $out/share
    ln -s ${unwrapped}/share/applications $out/share
    ln -s ${unwrapped}/share/icons $out/share
  '';

  passthru = {
    inherit src unwrapped;
  };

  meta = {
    description = "Native Epic Games Launcher Preview for Linux";
    homepage = "https://launcher.epicgames.com/";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "epic-games-launcher";
  };
}
