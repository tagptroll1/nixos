{ config, pkgs, ... }:
let
	# Identifier shown next to the runner in Forgejo's admin UI when it was
	# created. Not a secret — the paired token is, and comes from sops via
	# systemd credentials.
	connectionUuid = "fbcb4239-66a5-4b28-839f-3f987bb1a700";

	settingsFormat = pkgs.formats.yaml { };

	configFile = settingsFormat.generate "forgejo-runner.yaml" {
		log.level = "info";

		runner = {
			capacity = 1;
			# `native` is the label, `host` the execution scheme — jobs run
			# directly on this host rather than in a container.
			labels = [ "native:host" ];
		};

		host.workdir_parent = "/var/lib/forgejo-runner/workdir";

		server.connections.private = {
			# Caddy's vhost is remote_ip restricted and answers 403 to requests
			# from localhost, so talk to Forgejo directly.
			url = "http://127.0.0.1:3000/";
			uuid = connectionUuid;
			# Substituted by the runner from the systemd credentials directory.
			token_url = "file:$CREDENTIALS_DIRECTORY/token";
		};
	};
in {
	# ocr is the host this runner deploys to besides its own, and it does it
	# over ssh. Pinning the host key here means the workflow needs no
	# StrictHostKeyChecking=no and no known_hosts of its own: a machine-in-the-
	# middle on the LAN cannot collect the deploy key.
	#
	# The address, not a name: private resolves through 8.8.8.8/1.1.1.1 and
	# cannot resolve a split-DNS *.ybmn.no name, so the workflow's DEPLOY_HOST
	# is the address and that is what has to match here.
	programs.ssh.knownHosts.ocr = {
		hostNames = [ "10.2.10.20" ];
		publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKAVN9FoAohjtN15R/Eiavsr6AO+MVHDzq4VBx7VFuVk";
	};

	# media: kcal deploys here over ssh, by address (10.2.10.10) for the same
	# reason as ocr above.
	programs.ssh.knownHosts.media = {
		hostNames = [ "media.ybmn.no" "10.2.10.10" ];
		publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE6+o4gslXAItJJmoop4c6aR6A/urVH/qYslEDPZw47z";
	};

	# A static user, not DynamicUser. Two reasons, both from the deploy path in
	# financio.nix: a dynamic uid cannot own /var/lib/financio-releases, and
	# DynamicUser puts the runner's own state under /var/lib/private, which is
	# 0700 root and therefore invisible to the financio service.
	#
	# Migration, once. Leaving DynamicUser makes systemd move the state
	# directory out of /var/lib/private, but it does not re-own it: the files
	# keep the old dynamic uid, which maps to nothing afterwards and lists as
	# `nobody nogroup`. The daemon starts regardless - registration is in the
	# config file below, not in the state directory - and then fails the first
	# job that writes a workdir. So, after the first switch:
	#   sudo chown -R forgejo-runner:forgejo-runner /var/lib/forgejo-runner
	users.users.forgejo-runner = {
		isSystemUser = true;
		group        = "forgejo-runner";
		home         = "/var/lib/forgejo-runner";
	};
	users.groups.forgejo-runner = {};

	systemd.services.forgejo-runner = {
		description = "Forgejo Actions runner";
		after = [ "network-online.target" "forgejo.service" ];
		wants = [ "network-online.target" ];
		wantedBy = [ "multi-user.target" ];

		# Native jobs get this PATH and nothing else. Anything a workflow calls
		# has to be listed here.
		path = with pkgs; [
			bash
			coreutils
			curl
			gawk
			gitMinimal
			gnused
			nodejs
			wget
			gnutar
			# cgo: mattn/go-sqlite3 compiles the amalgamation on every build.
			gcc
			gzip
			openssh
			nix
			go
			# The deploy verification step polls /api/health and reads the sha
			# out of it, then falls back to systemctl for the failure message.
			jq
			systemd
			pnpm
			# financio-ocr ships its binary to ocr over ssh.
			rsync
		];

		serviceConfig = {
			ExecStart = "${pkgs.forgejo-runner}/bin/forgejo-runner daemon --config ${configFile}";
			WorkingDirectory = "/var/lib/forgejo-runner";
			StateDirectory = "forgejo-runner";
			User  = "forgejo-runner";
			Group = "forgejo-runner";
			LoadCredential = [ "token:${config.sops.secrets."forgejo/runner_token".path}" ];
			Restart = "on-failure";
			RestartSec = 2;
		};
	};
}
