# The root hubd (task store, UI, API), behind hub.ybmn.no (networking.nix). The
# module and its options come from the hub flake; see its docs/ops.md.
#
# Manual, once after the first deploy: claude login, git identity and ssh host
# keys for the hubd user. None of them can live in the store or be declared here.
{
  config,
  inputs,
  pkgs,
  ...
}:
let
  issuer = client: "https://auth.ybmn.no/oauth2/openid/${client}";
  secret = name: config.sops.secrets.${name}.path;
  # Newer than nixos-unstable's, see the nixpkgs-claude input in flake.nix.
  claude-code =
    (import inputs.nixpkgs-claude {
      inherit (pkgs.stdenv.hostPlatform) system;
      config.allowUnfreePredicate = pkg: pkgs.lib.getName pkg == "claude-code";
    }).claude-code;
  # The sonnet/opus aliases still resolve to 5.5 in 2.1.355: point them at 5.6.
  hubClaude = pkgs.symlinkJoin {
    name = "claude-code-hub";
    paths = [ claude-code ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/claude \
        --set-default ANTHROPIC_DEFAULT_SONNET_MODEL claude-sonnet-5-6 \
        --set-default ANTHROPIC_DEFAULT_OPUS_MODEL claude-opus-5-6
    '';
  };
in
{
  imports = [ inputs.hub.nixosModules.hubd ];

  services.hubd-hub = {
    enable = true;
    package = inputs.hub.lib.mkHubd { claude = hubClaude; };
    mode = "root";
    # Task state, clones, claude login (claude/) and projects.json are siblings
    # under /var/lib/hubd: hubd refuses clones inside the state dir.
    stateDir = "/var/lib/hubd/state";

    autoDeploy = {
      enable = true;
      flake = "git+https://github.com/tagptroll1/nixos";
    };

    clones = "/var/lib/hubd/clones";
    # https for public repos: no key needed. GitHub allows a deploy key on
    # only one repo, so ssh covers just the private repo it is added to.
    cloneAllow = [
      "git@github.com:tagptroll1/"
      "https://github.com/tagptroll1/"
      "ssh://git@git.ybmn.no:2222/"
      "https://git.ybmn.no/tagp/"
    ];
    gitSshKeyFile = secret "hub-git-ssh-key";
    # One App for all GitHub access instead of a deploy key per repo: repos and
    # rights are picked in the hub UI. id is the App's Client ID, not a secret.
    githubApp = {
      id = "Iv23liUnGDYcDCxDgz0o";
      keyFile = secret "hub-github-app-key";
    };
    # Forgejo clones over ssh; the token is for opening sweep pull requests.
    forgeTokens."git.ybmn.no" = secret "hub-forge-forgejo";

    # Speech-to-text stays on: dictation goes to the GPU whisper server on ocr
    # for its language, English or Norwegian (hosts/ocr/modules/whisper.nix),
    # while that is healthy. Otherwise it goes to the package's own model on
    # this host's CPU, which an unset whisperModel or whisperModelNo means:
    # unquantized, unlike ocr's.
    whisperUrl = "http://${(import ../../../lib/hosts.nix).ocr.ip}:8178";
    whisperUrlNo = "http://${(import ../../../lib/hosts.nix).ocr.ip}:8179";

    # Recipe tools in hub chats, against Mealie on the media VM.
    mealie = {
      url = "https://recipe.ybmn.no";
      keyFile = secret "hub-mealie-token";
      mcp = "${inputs.hub.packages.${pkgs.stdenv.hostPlatform.system}.mealie-mcp-server}/bin/mealie-mcp-server";
    };

    # 75% of the VM's 4 vCPUs, shared by hubd and nix-daemon (below).
    resources.cpuQuota = "300%";

    root = {
      runnerAddr = "127.0.0.1:8392";
      runnerHosts = [ "hub.ybmn.no" ];
      runnersFile = secret "hub-runners.json";
      # Kanidm has one issuer per client: runners' tokens come from `hub`,
      # web logins from `hub_web`.
      oidcIssuer = issuer "hub";

      publicAddr = "127.0.0.1:8394";
      publicHosts = [ "hub.ybmn.no" ];
      oidcWebIssuer = issuer "hub_web";
      oidcClient = "hub_web";
      oidcSecretFile = secret "hub-web-oidc-secret";
      oidcRedirect = "https://hub.ybmn.no/auth/callback";
      # profile gives the UI a user name instead of an id.
      oidcScope = "openid profile hub_user";
      # full or chat, from hub_web's claim map of this name (kanidm.nix).
      oidcRoleClaim = "hub_role";

      chatRunner = "desktop";
    };
  };

  # nix builds (nix-build checks, nix develop) run in nix-daemon, outside hubd's
  # cgroup: same slice so the cap covers them. Also caps auto-deploy builds.
  systemd.services.nix-daemon.serviceConfig.Slice = "hub.slice";

  # hubd calls Kanidm itself (login code exchange, signing keys). Through
  # loopback, because this host's own address is outside the LAN allowlist of
  # the auth.ybmn.no vhost.
  networking.hosts."127.0.0.1" = [
    "auth.ybmn.no"
    "git.ybmn.no"
  ];

  # For the manual `claude` login as hubd; the service brings its own on PATH.
  environment.systemPackages = [ claude-code ];
}
