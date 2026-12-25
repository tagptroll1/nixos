{ config, pkgs, ... }:
let
	tlsDir = "/var/lib/kanidm-tls";
in {
	services.kanidm = {
		package = pkgs.kanidmWithSecretProvisioning_1_12;

		server = {
			enable = true;
			settings = {
				origin      = "https://auth.ybmn.no";
				domain      = "auth.ybmn.no";
				# Loopback only: Caddy is the single client. No LDAP listener.
				bindaddress = "127.0.0.1:8443";
				tls_chain   = "${tlsDir}/cert.pem";
				tls_key     = "${tlsDir}/key.pem";

				online_backup.versions = 7;
			};
		};

		provision = {
			enable = true;
			instanceUrl = "https://127.0.0.1:8443";
			# The loopback listener uses the self-signed cert below, which no CA
			# vouches for.
			acceptInvalidCerts = true;

			persons.tagp.displayName = "tagp";
			persons.karoline.displayName = "Karoline";

			groups.hub_users.members = [ "tagp" ];
			# Hub logins that only get the chat page.
			groups.hub_chat_users.members = [ "karoline" ];
			# Runner service accounts are added by hand (the module cannot create
			# them), so provisioning must not reset the member list to empty.
			groups.hub_runners = {
				members = [ ];
				overwriteMembers = false;
			};

			# The web UI's login.
			systems.oauth2.hub_web = {
				displayName = "Hub";
				originUrl = "https://hub.ybmn.no/auth/callback";
				originLanding = "https://hub.ybmn.no/";
				basicSecretFile = config.sops.secrets."hub-web-oidc-secret".path;
				preferShortUsername = true;
				scopeMaps.hub_users = [ "openid" "profile" "hub_user" ];
				scopeMaps.hub_chat_users = [ "openid" "profile" "hub_user" ];
				# A scope map only allows the login; this claim decides the role.
				# `hub_role` must match oidcRoleClaim in hub.nix: without that option
				# a member of hub_chat_users would get full access.
				claimMaps.hub_role = {
					joinType = "array";
					valuesByGroup.hub_users = [ "full" ];
					valuesByGroup.hub_chat_users = [ "chat" ];
				};
			};

			# Audience of the tokens runners get by token exchange. Nobody logs in
			# through it, and `hubd runner` sends no client secret in the exchange,
			# so it is public. The URLs only satisfy the module's required options.
			systems.oauth2.hub = {
				displayName = "Hub runners";
				public = true;
				originUrl = "https://hub.ybmn.no/";
				originLanding = "https://hub.ybmn.no/";
				scopeMaps.hub_runners = [ "openid" "hub_runner" ];
			};
		};
	};

	# Kanidm refuses to run without TLS. The listener is loopback-only and the
	# browser-facing certificate is Caddy's, so a self-signed one generated on the
	# host is enough; it stays out of the store and git. Only created when
	# missing, so it is stable across rebuilds.
	systemd.services.kanidm-tls-selfsigned = {
		description = "Self-signed TLS certificate for the Kanidm loopback listener";
		wantedBy = [ "multi-user.target" ];
		before = [ "kanidm.service" ];
		path = [ pkgs.openssl pkgs.coreutils ];
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
		};
		script = ''
			if [ -s ${tlsDir}/cert.pem ] && [ -s ${tlsDir}/key.pem ]; then
				exit 0
			fi
			install -d -m 0755 ${tlsDir}
			openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
				-days 36500 -subj "/CN=auth.ybmn.no" \
				-addext "subjectAltName=DNS:auth.ybmn.no,IP:127.0.0.1" \
				-keyout ${tlsDir}/key.pem -out ${tlsDir}/cert.pem
			chown kanidm:kanidm ${tlsDir}/cert.pem ${tlsDir}/key.pem
			chmod 0644 ${tlsDir}/cert.pem
			chmod 0600 ${tlsDir}/key.pem
		'';
	};

	systemd.services.kanidm = {
		requires = [ "kanidm-tls-selfsigned.service" ];
		after = [ "kanidm-tls-selfsigned.service" ];
	};
}
