{ lib, pkgs, ... }:

let
  # PengVIn compila su RADV parcheado con el gcc y el pkg-config del sistema.
  # En NixOS los headers y los .pc de los outputs dev no están en las rutas
  # globales del compilador, así que se exponen explícitamente a sus builds.
  pengvinMesaDevPackages = with pkgs; [
    libxcb
    libx11
    libxshmfence
    libxrandr
    libxrender
    libxext
    libxau
    libxdmcp
    libffi
    wayland
    wayland-scanner
    libdrm
    expat
    zlib
    zstd
  ];

  pengvinMesaDataPackages = with pkgs; [
    xorgproto
    wayland-protocols
  ];

  # Bibliotecas que PengVIn abre con dlopen en tiempo de ejecución (winit,
  # Vulkan, audio, fuentes). El binario instalado en ~/.local/share/PengVIn
  # usa el intérprete dinámico de Nix, así que nix-ld no interviene y hay que
  # exponerlas en LD_LIBRARY_PATH.
  pengvinRuntimePackages = with pkgs; [
    alsa-lib
    fontconfig
    libglvnd
    libpulseaudio
    libx11
    libxcb
    libxcursor
    libxi
    libxkbcommon
    libxrandr
    pipewire
    vulkan-loader
    wayland
  ];

  pengvinPkgConfigPath = lib.concatStringsSep ":" [
    (lib.makeSearchPathOutput "dev" "lib/pkgconfig" pengvinMesaDevPackages)
    (lib.makeSearchPathOutput "dev" "share/pkgconfig" pengvinMesaDevPackages)
    (lib.makeSearchPathOutput "out" "share/pkgconfig" pengvinMesaDataPackages)
  ];

  pengvinIncludePath = lib.concatStringsSep ":" [
    (lib.makeSearchPathOutput "dev" "include" pengvinMesaDevPackages)
    (lib.makeSearchPathOutput "out" "include" pengvinMesaDataPackages)
  ];

  pengvinLibraryPath = lib.concatStringsSep ":" [
    (lib.makeSearchPathOutput "out" "lib" pengvinMesaDevPackages)
    (lib.makeLibraryPath pengvinRuntimePackages)
  ];
in
{
  assertions = [
    {
      assertion = lib.versionAtLeast pkgs.rustc.version "1.95";
      message = "El entorno de desarrollo requiere Rust 1.95 o superior.";
    }
  ];

  # Herramientas de desarrollo disponibles directamente en los escritorios.
  # Los devShells del flake siguen permitiendo aislar dependencias por proyecto.
  environment = {
    sessionVariables = {
      PKG_CONFIG_PATH = pengvinPkgConfigPath;
      CPATH = pengvinIncludePath;
      LD_LIBRARY_PATH = pengvinLibraryPath;
    };

    systemPackages = with pkgs; [
      # Python.
      python3
      python3Packages.pip
      uv
      ruff

      # Rust.
      rustc
      cargo
      rust-analyzer
      rustfmt
      clippy

      # Java: JDK 25 completo para compilar/ejecutar prácticas y herramientas DAM.
      temurin-bin-25

      # JavaScript: `node` debe estar en PATH porque el plugin
      # @s-berdia/opencode-router lanza su CLI con este runtime.
      nodejs_24

      # Go.
      go

      # Compilación de extensiones y dependencias nativas.
      gcc
      clang
      mold
      pkg-config
      cmake
      gnumake

      # Mesa: herramientas de generación para el build de RADV de PengVIn.
      ninja
      flex
      bison
      wayland-scanner

      # Importación y conversión de documentos.
      pandoc
    ];
  };
}
