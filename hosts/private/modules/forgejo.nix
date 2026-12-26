{ config, lib, pkgs, ... }:
let
	cfg = config.services.forgejo;
	clientSecret = config.sops.secrets."forgejo-oidc-secret".path;
in {
	services.forgejo = {
		enable = true;

		# Repositories, the sqlite db and LFS objects live on the 2.7T vmdata
		# disk instead of the root filesystem, which also holds the nix store.
		stateDir = "/mnt/data/forgejo";

		lfs.enable = true;

		settings = {
			server = {
				DOMAIN   = "git.ybmn.no";
				ROOT_URL = "https://git.ybmn.no/";

				# Caddy is the only consumer of the web UI.
				HTTP_ADDR = "127.0.0.1";
				HTTP_PORT = 3000;

				# Built-in ssh server, so git-over-ssh never involves the host
				# sshd or an authorized_keys file managed outside nix.
				START_SSH_SERVER = true;
				SSH_LISTEN_PORT  = 2222;
				SSH_PORT         = 2222;
				SSH_DOMAIN       = "git.ybmn.no";

				# Defaults to RUN_USER, which is `forgejo` here — every client
				# and clone URL expects the conventional `git@`.
				BUILTIN_SSH_SERVER_USER = "git";
			};

			# Served over https only.
			session.COOKIE_SECURE = true;

			# Single-user forge: accounts are created by the admin, never signed up.
			service.DISABLE_REGISTRATION = true;

			# A Kanidm login never creates an account, and attaching it to an
			# existing one takes that account's password.
			oauth2_client = {
				ENABLE_AUTO_REGISTRATION = false;
				ACCOUNT_LINKING          = "login";
			};

			actions.ENABLED = true;
		};
	};

	services.kanidm.provision = {
		groups.forgejo_users.members = [ "tagp" ];

		# Forgejo sends PKCE, so allowInsecureClientDisablePkce is not needed.
		systems.oauth2.forgejo = {
			displayName = "Forgejo";
			# The last path segment but one is the auth source's name below.
			originUrl = "https://git.ybmn.no/user/oauth2/kanidm/callback";
			originLanding = "https://git.ybmn.no/";
			basicSecretFile = clientSecret;
			preferShortUsername = true;
			scopeMaps.forgejo_users = [ "openid" "profile" "email" ];
		};
	};

	# Read by Kanidm provisioning (as kanidm) and, through LoadCredential, by
	# forgejo-kanidm.
	sops.secrets."forgejo-oidc-secret" = {
		sopsFile = ../secrets/forgejoOidcSecret.yaml;
		key = "data";
		owner = "kanidm";
		mode = "0400";
		restartUnits = [ "kanidm.service" "forgejo-kanidm.service" ];
	};

	# Forgejo keeps auth sources in its database, so this adds or updates the
	# `kanidm` one. Forgejo does not depend on it: password login works without.
	systemd.services.forgejo-kanidm = {
		description = "Configure the Kanidm login in Forgejo";
		wantedBy = [ "multi-user.target" ];
		after = [ "forgejo.service" "kanidm.service" "caddy.service" ];
		path = [ cfg.package pkgs.gawk ];
		environment = {
			USER = cfg.user;
			HOME = cfg.stateDir;
			FORGEJO_WORK_DIR = cfg.stateDir;
			FORGEJO_CUSTOM = cfg.customDir;
		};
		# Retry for as long as it takes Kanidm and Caddy to answer.
		unitConfig.StartLimitIntervalSec = 0;
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
			User = cfg.user;
			Group = cfg.group;
			LoadCredential = [ "oidc-secret:${clientSecret}" ];
			# Restart so the server registers the source: until it has, a first
			# login goes out without PKCE and Kanidm refuses it. This also loads a
			# rotated secret. `+` runs this as root.
			ExecStartPost = "+${config.systemd.package}/bin/systemctl --no-block try-restart forgejo.service";
			Restart = "on-failure";
			RestartSec = 30;
		};
		script = ''
			sources=$(forgejo admin auth list)
			id=$(awk '$2 == "kanidm" { print $1 }' <<< "$sources")
			if [ -n "$id" ]; then
				action=(update-oauth --id "$id")
			else
				action=(add-oauth)
			fi
			# The CLI only takes the secret as an argument, so local users can
			# read it in /proc while this runs. Accepted on this host.
			forgejo admin auth "''${action[@]}" \
				--name kanidm \
				--provider openidConnect \
				--key forgejo \
				--secret "$(< "$CREDENTIALS_DIRECTORY/oidc-secret")" \
				--auto-discover-url https://auth.ybmn.no/oauth2/openid/forgejo/.well-known/openid-configuration \
				--scopes profile \
				--scopes email
		'';
	};
}
