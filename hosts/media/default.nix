{ modulesPath, ... }: {
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    ./hardware-configuration.nix

    # Shared modules
    ../../shared/modules/base.nix
    ../../shared/modules/overlays.nix
    ../../shared/modules/sshd.nix
    ../../shared/modules/dns.nix
    (import ../../shared/modules/newt.nix {
      endpoint = "https://pangolin.yesbutmaybe.no";
      secretIdKey = "newt-id-media";
      secretSecretKey = "newt-secret-media";
    })

    # Host-specific modules
    ./modules/networking.nix
    ./modules/users.nix
    ./modules/packages.nix
    ./modules/memory.nix
    ./modules/storage.nix
    ./modules/tailscale.nix
    ./modules/caddy.nix
    ./modules/cockpit.nix
    ./modules/podman.nix
    # ./modules/cs2.nix  # disabled
    ./modules/factorio.nix
    ./modules/palworld.nix
    ./modules/zomboid.nix
    ./modules/valheim.nix
    ./modules/mealie.nix
    ./modules/kcal.nix
    ./modules/opencloud.nix
    ./modules/whisper.nix
  ];

  myServices.palworld.enable = false;
  myServices.factorio-server.enable = true;
  myServices.zomboid.enable = false;
  myServices.valheim.enable = false;

  sops.age.keyFile = "/etc/age/host.key";
  sops.secrets = {
    "opencloud/admin_env" = {
      sopsFile = ./secrets/opencloudSecret.yaml;
      key = "admin_env";
    };
    "opencloud/collabora_env" = {
      sopsFile = ./secrets/opencloudSecret.yaml;
      key = "collabora_env";
    };
    # Dotenv for Caddy's EnvironmentFile: GIGAHOST_API_KEY=flux_live_..., a
    # Gigahost API key limited to DNS read-write.
    "caddy/gigahost_env" = {
      sopsFile = ./secrets/caddySecret.yaml;
      key = "gigahost_env";
      owner = "caddy";
    };
    "newt-id-media" = {
      sopsFile = ./secrets/newtSecret.yaml;
      key = "newt-id-media";
    };
    "newt-secret-media" = {
      sopsFile = ./secrets/newtSecret.yaml;
      key = "newt-secret-media";
    };
    "cs2/rcon_pw" = {
      sopsFile = ./secrets/cs2Secret.yaml;
      key = "rcon_pw";
    };
    "cs2/server_pw" = {
      sopsFile = ./secrets/cs2Secret.yaml;
      key = "server_pw";
    };
    "cs2/api_key" = {
      sopsFile = ./secrets/cs2Secret.yaml;
      key = "api_key";
    };
    "palworld/server_pw" = {
      sopsFile = ./secrets/palworldSecret.yaml;
      key = "server_pw";
    };
    "palworld/admin_pw" = {
      sopsFile = ./secrets/palworldSecret.yaml;
      key = "admin_pw";
    };
    "palworld/panel_pw" = {
      sopsFile = ./secrets/palworldSecret.yaml;
      key = "panel_pw";
    };
    "zomboid/server_pw" = {
      sopsFile = ./secrets/zomboidSecret.yaml;
      key = "server_pw";
    };
    "zomboid/admin_pw" = {
      sopsFile = ./secrets/zomboidSecret.yaml;
      key = "admin_pw";
    };
    "zomboid/rcon_pw" = {
      sopsFile = ./secrets/zomboidSecret.yaml;
      key = "rcon_pw";
    };
    "valheim/server_pw" = {
      sopsFile = ./secrets/valheimSecret.yaml;
      key = "server_pw";
    };
  };

  services.qemuGuest.enable = true;
}
