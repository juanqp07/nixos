{
  description = "Configuracion Flake de Juan";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    # NixOS 26.11 estable: módulos declarativos revisados mediante PR; no cambiar de canal sin migración.
    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-26.11";

    # Paquetes de servidor: misma rama estable, refrescada por el temporizador
    # local sin modificar flake.lock ni descargar cambios de configuración.
    nixpkgs-server-packages.url = "github:nixos/nixpkgs/nixos-26.11";

    # Home Manager para hosts que siguen nixpkgs-unstable.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Home Manager alineado con nixos-26.11 para los servidores.
    home-manager-stable = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    nix-flatpak.url = "github:gmodena/nix-flatpak/?ref=latest";

    # Kernel firmado y módulos firmados de Bazzite para EAC Linux v2 en Elytra.
    # Se fija el commit revisado; eacnix comparte el nixpkgs principal del Flake.
    eacnix = {
      url = "github:samos667/eacnix/f9b97b448fa2e8cb806f3ba542bdb75addc94dcb";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-stable,
      nix-flatpak,
      nixos-hardware,
      home-manager,
      home-manager-stable,
      ...
    }@inputs:
    let
      # pkgsInput: nixpkgs (unstable) o nixpkgs-stable según el equipo.
      mkHost =
        pkgsInput: homeManagerInput: hostName: system: extraModules:
        pkgsInput.lib.nixosSystem {
          inherit system;

          specialArgs = {
            inherit inputs;
          };

          modules = [
            ./modules/common/system.nix
            homeManagerInput.nixosModules.home-manager
            ./modules/home-manager.nix
            ./hosts/${hostName}/configuration.nix
          ]
          ++ extraModules;
        };
    in
    {
      nixosConfigurations = {
        elytra = mkHost nixpkgs home-manager "portatil" "x86_64-linux" [
          inputs.eacnix.nixosModules.default
          ./modules/desktop/eac-linux-v2.nix
          ./modules/desktop/default.nix
          ./modules/common/development.nix
          nix-flatpak.nixosModules.nix-flatpak
        ];

        titan = mkHost nixpkgs home-manager "torre" "x86_64-linux" [
          inputs.eacnix.nixosModules.default
          ./modules/desktop/eac-linux-v2.nix
          ./modules/desktop/default.nix
          ./modules/common/development.nix
          ./modules/titan-interactive.nix
          nix-flatpak.nixosModules.nix-flatpak
        ];

        atlas = mkHost nixpkgs-stable home-manager-stable "servidor" "x86_64-linux" [
          ./modules/server/default.nix
        ];

        pico = mkHost nixpkgs-stable home-manager-stable "zimablade" "x86_64-linux" [
          ./modules/server/default.nix
        ];

        palco = mkHost nixpkgs home-manager "rpi4-bt" "aarch64-linux" [
          nixos-hardware.nixosModules.raspberry-pi-4
          "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix"
        ];
      };

      # Paquetes propios del Flake.
      packages.x86_64-linux =
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          # Epic's Linux EAC service is proprietary; allow unfree only in the
          # package output that exposes it, not in every package build.
          pkgsUnfree = import nixpkgs {
            system = "x86_64-linux";
            config.allowUnfreePredicate =
              pkg:
              builtins.elem (pkgs.lib.getName pkg) [
                "easyanticheat_eos"
              ];
          };
        in
        {
          nori = pkgs.callPackage ./packages/nori.nix { };
          nori-cli = pkgs.callPackage ./packages/nori-cli.nix { };
          easyanticheat-eos = pkgsUnfree.callPackage ./packages/easyanticheat-eos.nix { };
        };

      formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixfmt;

      formatter.aarch64-linux = nixpkgs.legacyPackages.aarch64-linux.nixfmt;

      # devShells por proyecto: `nix develop .#python` etc. o auto con direnv.
      # Complementan las herramientas base de Python y Rust instaladas en los
      # escritorios; Node, Go y Java siguen siendo opt-in por proyecto.
      devShells.x86_64-linux =
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
        in
        {
          python = pkgs.mkShell {
            packages = with pkgs; [
              python3
              python3Packages.pip
              uv
              ruff
              mkdocs
            ];
          };
          node = pkgs.mkShell {
            packages = with pkgs; [
              nodejs_24
              pnpm
              bun
            ];
          };
          go = pkgs.mkShell {
            packages = with pkgs; [
              go
            ];
          };
          # Java/Kotlin para DAM: ajusta el JDK a la versión que pida el curso.
          java = pkgs.mkShell {
            packages = with pkgs; [
              jdk21
              gradle
              kotlin
            ];
          };
          rust = pkgs.mkShell {
            packages = with pkgs; [
              rustc
              cargo
              rust-analyzer
              rustfmt
              clippy
              gcc
              clang
              mold
              pkg-config
              cmake
              gnumake
            ];
          };
        };
    };
}
