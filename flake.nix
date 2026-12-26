{
  description = "Nix flake for running Modrinth API (Labrinth) and Website (Frontend) on NixOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    modrinth-code = {
      url = "github:modrinth/code";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      modrinth-code,
    }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      mkPackages =
        pkgs:
        let
          labrinth = pkgs.callPackage ./pkgs/labrinth.nix {
            inherit modrinth-code;
          };
          frontend = pkgs.callPackage ./pkgs/frontend.nix {
            inherit modrinth-code;
          };
        in
        {
          inherit labrinth frontend;
          default = labrinth;
        };

      modrinthModule = import ./modules/modrinth.nix {
        defaultLabrinthPackage = system: self.packages.${system}.labrinth;
        defaultFrontendPackage = system: self.packages.${system}.frontend;
      };
    in
    {
      overlays.default = final: _prev: {
        modrinth-labrinth = (mkPackages final).labrinth;
        modrinth-frontend = (mkPackages final).frontend;
      };

      packages = forAllSystems (
        system:
        mkPackages (import nixpkgs {
          inherit system;
        })
      );

      nixosModules = {
        modrinth = modrinthModule;
        default = modrinthModule;
      };

      nixosConfigurations.modrinth-vm = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          modrinthModule
          (
            { modulesPath, ... }:
            {
              imports = [ "${modulesPath}/virtualisation/qemu-vm.nix" ];

              networking.hostName = "modrinth";
              system.stateVersion = "25.11";

              services.modrinth = {
                enable = true;
                api = {
                  bindAddress = "0.0.0.0:8000";
                  openFirewall = true;
                };
                website = {
                  host = "0.0.0.0";
                  port = 3000;
                  openFirewall = true;
                };
                mailpit.enable = true;
              };

              virtualisation = {
                memorySize = 4096;
                cores = 4;
                diskSize = 8192;
                graphics = false;
                forwardPorts = [
                  {
                    from = "host";
                    host.port = 3000;
                    guest.port = 3000;
                  }
                  {
                    from = "host";
                    host.port = 8000;
                    guest.port = 8000;
                  }
                  {
                    from = "host";
                    host.port = 8025;
                    guest.port = 8025;
                  }
                  {
                    from = "host";
                    host.port = 8233;
                    guest.port = 8233;
                  }
                ];
              };

              services.getty.autologinUser = "root";
              users.users.root.password = "";
            }
          )
        ];
      };

      checks = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          vm-test = import ./tests/vm-test.nix {
            inherit pkgs modrinthModule;
          };
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              nixfmt
              nil
            ];
          };
        }
      );
    };
}
