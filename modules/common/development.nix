{ lib, pkgs, ... }:

{
  assertions = [
    {
      assertion = lib.versionAtLeast pkgs.rustc.version "1.95";
      message = "El entorno de desarrollo requiere Rust 1.95 o superior.";
    }
  ];

  # Herramientas de desarrollo disponibles directamente en los escritorios.
  # Los devShells del flake siguen permitiendo aislar dependencias por proyecto.
  environment.systemPackages = with pkgs; [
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

    # Compilación de extensiones y dependencias nativas.
    gcc
    clang
    mold
    pkg-config
    cmake
    gnumake

    # Mesa: herramientas de generación y bibliotecas de desarrollo X11/XCB/Wayland.
    ninja
    flex
    bison
    libxcb
    libxcb.dev
    libx11
    libx11.dev
    libxshmfence
    libxshmfence.dev
    libxrandr
    libxrandr.dev
    wayland
    wayland.dev

    # Importación y conversión de documentos.
    pandoc
  ];
}
