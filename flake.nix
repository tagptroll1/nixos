{
  description = "Tagps NixOS Config";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # Pangolin, gerbil and the pangolin NixOS module all come from this pinned
    # revision instead of the rolling one, so `nix flake update` cannot move
    # them. Two reasons they must not drift unattended: pangolin migrates its
    # sqlite db forward only (a bad bump cannot be rolled back by switching to
    # the previous generation), and the module hardcodes the badger traefik
    # plugin, which has to stay paired with the pangolin release. Bump this rev
    # by hand after checking the pairing in the pangolin tag's
    # config/traefik/traefik_config.yml.
    nixpkgs-pangolin.url = "github:nixos/nixpkgs/2fcb964de67fcf60b43471c55d5d99e61a9ccb5a";
    # only for claude-code: Opus/Sonnet 5.6 need >= 2.1.354. Bump it alone with
    # `nix flake update nixpkgs-claude`; drop when nixos-unstable catches up
    nixpkgs-claude.url = "github:NixOS/nixpkgs/master";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # hubd and its NixOS module. Fetched from Forgejo, so hosts that rebuild from
    # their own checkout can get it.
    hub = {
      url = "git+https://git.ybmn.no/tagp/hub";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nvim-config = {
      url = "github:tagptroll1/nvim";
      flake = false;
    };
    quadlet-nix = {
      url = "github:SEIAROTg/quadlet-nix";
    };
    simple-nixos-mailserver = {
      url = "gitlab:simple-nixos-mailserver/nixos-mailserver/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      sops-nix,
      quadlet-nix,
      simple-nixos-mailserver,
      ...
    }@inputs:
    let
      hosts = import ./lib/hosts.nix;
    in
    {
      # Exposed so the prophunt plugin's NuGet lock can be generated:
      #   nix build .#cs2-prophunt.fetch-deps && ./result pkgs/cs2-prophunt/deps.json
      packages.x86_64-linux.cs2-prophunt =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/cs2-prophunt
          { };
      # packages.x86_64-linux.kev-benchmark =
      #   nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/kev { };

      checks.x86_64-linux.sso-forgejo = import ./checks/sso-forgejo.nix {
        inherit (nixpkgs) lib;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        private = self.nixosConfigurations.private;
      };

      checks.x86_64-linux.ocr-whisper = import ./checks/ocr-whisper.nix {
        inherit (nixpkgs) lib;
        inherit inputs;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        ocr = self.nixosConfigurations.ocr;
        media = self.nixosConfigurations.media.config;
      };

      checks.x86_64-linux.hub-mealie = import ./checks/hub-mealie.nix {
        inherit (nixpkgs) lib;
        inherit inputs;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        private = self.nixosConfigurations.private;
        media = self.nixosConfigurations.media;
      };

      checks.x86_64-linux.hub-forge = import ./checks/hub-forge.nix {
        inherit (nixpkgs) lib;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        private = self.nixosConfigurations.private;
      };

      checks.x86_64-linux.hub-roles = import ./checks/hub-roles.nix {
        inherit (nixpkgs) lib;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        private = self.nixosConfigurations.private;
      };

      checks.x86_64-linux.hub-whisper= import ./checks/hub-whisper.nix {
        inherit (nixpkgs) lib;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        private = self.nixosConfigurations.private;
        ocr = self.nixosConfigurations.ocr;
      };

      checks.x86_64-linux.mail-relay-domains = import ./checks/mail-relay-domains.nix {
        inherit (nixpkgs) lib;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        public = self.nixosConfigurations.public;
        pangolin = self.nixosConfigurations.pangolin;
      };

      nixosConfigurations = {
        private = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.private;
          };
          modules = [
            sops-nix.nixosModules.sops
            quadlet-nix.nixosModules.quadlet
            ./hosts/private
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {
                inherit inputs;
                hostConfig = hosts.private;
              };
              home-manager.users.tagp = import ./home/tagp;
              home-manager.users.podman = import ./hosts/private/home-rootless.nix;
            }
          ];
        };

        public = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.public;
          };
          modules = [
            sops-nix.nixosModules.sops
            simple-nixos-mailserver.nixosModules.mailserver
            ./hosts/public
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {
                inherit inputs;
                hostConfig = hosts.public;
              };
              home-manager.users.tagp = import ./home/tagp;
            }
          ];
        };

        # VPS: Pangolin ingress + outbound mail relay for yesbutmaybe.no.
        pangolin = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.pangolin;
          };
          modules = [
            sops-nix.nixosModules.sops
            ./hosts/pangolin
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {
                inherit inputs;
                hostConfig = hosts.pangolin;
              };
              home-manager.users.tagp = import ./home/tagp;
            }
          ];
        };

        # Containers on home02. No home-manager on any of them - they run one job
        # apiece and have no interactive user worth a home profile.
        #
        # Each decrypts only its own secrets, with its own age key (.sops.yaml),
        # so taking one host yields nothing that unlocks another.
        ocr = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.ocr;
          };
          modules = [
            sops-nix.nixosModules.sops
            ./hosts/ocr
          ];
        };

        immich = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.immich;
          };
          modules = [
            sops-nix.nixosModules.sops
            ./hosts/immich
          ];
        };

        share = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.share;
          };
          modules = [
            sops-nix.nixosModules.sops
            ./hosts/share
          ];
        };

        media = nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit inputs;
            hostConfig = hosts.media;
          };
          modules = [
            sops-nix.nixosModules.sops
            ./hosts/media
            home-manager.nixosModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.extraSpecialArgs = {
                inherit inputs;
                hostConfig = hosts.media;
              };
              home-manager.users.tagp = import ./home/tagp;
            }
          ];
        };
      };
    };
}
