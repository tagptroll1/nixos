{ modulesPath, ... }: {
	imports = [
		(modulesPath + "/profiles/qemu-guest.nix")
		./hardware-configuration.nix

		# Shared modules
		../../shared/modules/base.nix
		../../shared/modules/overlays.nix
		../../shared/modules/motd.nix
		../../shared/modules/sshd.nix

		# Host-specific modules
		./modules/networking.nix
		./modules/users.nix
		./modules/packages.nix
		./modules/podman.nix
		./modules/apps.nix
		./modules/uptime-kuma.nix
		./modules/filebrowser.nix
		./modules/changedetection.nix
		./modules/homepage.nix
		./modules/home-assistant.nix
		./modules/zigbee2mqtt.nix
		./modules/forgejo.nix
		./modules/restic.nix
		./modules/forgejo-runner.nix
		./modules/financio.nix
		./modules/mail-health.nix
		./modules/unit-failure-discord.nix
		./modules/kanidm.nix
		./modules/hub.nix
	];
	# set with e2label / mkfs.ext4 -L vmdata
	fileSystems."/mnt/data" = {
		device  = "LABEL=vmdata";   # kernel resolves this directly
		fsType  = "ext4";
		options = [ "nofail" "x-systemd.device-timeout=10s" ];
	};

	sops.age.keyFile = "/etc/age/host.key";
	sops.secrets = {
		"motd/secret" = {
			sopsFile = ./secrets/motdSecret.yaml;
			key = "secret";
			owner = "tagp";
		};
		"hello/secret" = {
			sopsFile = ./containers/hello/secret.yaml;
			owner = "podman";
			key = "secret";
		};
		# Dotenv for Caddy's EnvironmentFile: GIGAHOST_API_KEY=flux_live_..., a
		# Gigahost API key limited to DNS read-write.
		"caddy/gigahost_env" = {
			sopsFile = ./secrets/caddySecret.yaml;
			key = "gigahost_env";
			owner = "caddy";
		};
		"restic/password" = {
			sopsFile = ./secrets/resticSecret.yaml;
			key = "password";
		};
		"restic/ssh_key" = {
			sopsFile = ./secrets/resticSecret.yaml;
			key = "ssh_key";
			mode = "0400";
		};
		# A dotenv blob: NORDIGEN_CLIENT_ID, NORDIGEN_CLIENT_KEY and optionally
		# BANK_ACCOUNTS. Owned by financio so the units can read it.
		"financio/env" = {
			sopsFile = ./secrets/financioSecret.yaml;
			key = "env";
			owner = "financio";
		};
		# Dotenv for homepage: HOMEPAGE_VAR_PVE_TOKEN=homepage@pve!dash=<uuid>, a
		# PVEAuditor token on /storage only. Read by systemd as root through
		# EnvironmentFile, so it stays root-only.
		"homepage/env" = {
			sopsFile = ./secrets/homepageSecret.yaml;
			key = "env";
		};
		# Discord webhook URL that modules/mail-health.nix and
		# modules/unit-failure-discord.nix post to. Read by PID 1 through
		# LoadCredential, so it stays root-only.
		"discord/mail_webhook" = {
			sopsFile = ./secrets/discordSecret.yaml;
			key = "mail_webhook";
		};
		"forgejo/runner_token" = {
			sopsFile = ./secrets/forgejoSecret.yaml;
			key = "runner_token";
		};
		# The private half of the key media authorises for its
		# financio-ocr-deploy user. It can do exactly two things there - rsync
		# into the releases directory, and say a release is ready - because
		# media binds it to a forced command (hosts/media/modules/ocr.nix).
		# Owned by the runner, which is the only thing that uses it.
		"financio-ocr/deploy_key" = {
			sopsFile = ./secrets/financioOcrSecret.yaml;
			key = "deploy_key";
			owner = "forgejo-runner";
			mode = "0400";
		};
		# The private half of the key media authorises for its kcal-deploy
		# user. It can do exactly three things there - rsync into the releases
		# directory, say a release is ready, and read the health endpoint -
		# because media binds it to a forced command
		# (hosts/media/modules/kcal.nix). Owned by the runner, which is the only
		# thing that uses it.
		"kcal/deploy_key" = {
			sopsFile = ./secrets/kcalSecret.yaml;
			key = "deploy_key";
			owner = "forgejo-runner";
			mode = "0400";
		};
		# The hub_web client secret, read by Kanidm provisioning (as kanidm) and
		# by hubd.
		"hub-web-oidc-secret" = {
			sopsFile = ./secrets/hubSecret.yaml;
			owner = "kanidm";
			mode = "0400";
			restartUnits = [ "kanidm.service" "hubd-hub.service" ];
		};
		# JSON mapping runner service accounts to runner names. hubd reads it
		# itself, and only at start.
		"hub-runners.json" = {
			sopsFile = ./secrets/hubSecret.yaml;
			owner = "hubd";
			mode = "0400";
			restartUnits = [ "hubd-hub.service" ];
		};
		# Read-only deploy key hubd clones with. Root-only: systemd hands it to
		# the unit.
		"hub-git-ssh-key" = {
			sopsFile = ./secrets/hubSecret.yaml;
			restartUnits = [ "hubd-hub.service" ];
		};
		# Mealie API token, shared by all hub chat users. Root-only: systemd
		# hands it to the unit.
		"hub-mealie-token" = {
			sopsFile = ./secrets/hubSecret.yaml;
			restartUnits = [ "hubd-hub.service" ];
		};
		# Private key (PEM) of the GitHub App hubd reaches GitHub as. Root-only,
		# like the token above.
		"hub-github-app-key" = {
			sopsFile = ./secrets/hubSecret.yaml;
			restartUnits = [ "hubd-hub.service" ];
		};
		# Forgejo API token hubd opens sweep pull requests with. Root-only too.
		"hub-forge-forgejo" = {
			sopsFile = ./secrets/hubSecret.yaml;
			restartUnits = [ "hubd-hub.service" ];
		};
	};
}
