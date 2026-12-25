{ config, pkgs, ... }:
let
  inherit (import ../../../lib/caddy.nix) acmeDnsGigahost gigahostPlugin;
in {
  services.caddy = {
    enable = true;
    package = pkgs.caddy.withPlugins gigahostPlugin;

    globalConfig = acmeDnsGigahost;

    virtualHosts =
      let
        # LAN + Tailscale CGNAT + loopback. Caddy uses these matchers to
        # 403 anything else, since *.ybmn.no resolves on split-DNS only.
        # 10.89.0.0/16 is the podman default bridge subnet — needed because
        # OpenCloud's proxy makes internal HTTPS callbacks to its own OIDC
        # userinfo endpoint via cloud.ybmn.no, and the source IP is the
        # container's bridge address (e.g. 10.89.0.x). Without this the
        # callback gets 403 and login appears to "succeed" but every API
        # call returns 401.
        trustedMatcher = extra: ''
          @trusted client_ip 10.2.0.0/24 10.2.10.0/24 192.168.0.0/24 100.64.0.0/10 127.0.0.1/8 10.89.0.0/16${extra}
        '';
        # Query the zone's authoritative nameservers (ns1/ns2/ns3.gigahost.no)
        # directly for the DNS-01 propagation check. Public anycast resolvers like
        # 1.1.1.1 have inconsistent cache state across POPs — the TXT
        # appears and disappears between polls, so Caddy never confirms
        # propagation and times out with `last error: <nil>`. Authoritative
        # servers always reflect the source of truth.
        tlsBlock = ''
          tls {
            dns gigahost {
              api_key {env.GIGAHOST_API_KEY}
            }
            resolvers 193.200.229.71 185.125.171.136 45.88.200.23
            propagation_delay 30s
            propagation_timeout 5m
          }
        '';
        gatedAllowing = extra: upstream: ''
          ${tlsBlock}
          ${trustedMatcher extra}
          handle @trusted {
            reverse_proxy ${upstream}
          }
          respond 403
        '';
        gated = gatedAllowing "";
      in {
      # The private VM too: hub chat's Mealie tools run there.
      "recipe.ybmn.no".extraConfig =
        gatedAllowing " ${(import ../../../lib/hosts.nix).private.ip}" "127.0.0.1:9925";
      "kcal.ybmn.no".extraConfig = gated "127.0.0.1:8095";
      "factorio.ybmn.no".extraConfig = gated "127.0.0.1:8090";
      "palworld.ybmn.no".extraConfig = gated "127.0.0.1:3939";
      "cloud.ybmn.no".extraConfig     = gated "127.0.0.1:9200";
      "collabora.ybmn.no".extraConfig = gated "127.0.0.1:9980";
      "wopi.ybmn.no".extraConfig      = gated "127.0.0.1:9300";
      # Cockpit needs the upstream to be HTTPS-or-tell-it-it's-encrypted;
      # the AllowUnencrypted=true cockpit setting plus ProtocolHeader handles
      # that on the cockpit side, so a plain reverse_proxy works here.
      # WebSocket upgrade is handled automatically by Caddy's reverse_proxy.
      "cockpit.ybmn.no".extraConfig   = gated "127.0.0.1:9090";
    };
  };

  systemd.services.caddy.serviceConfig = {
    EnvironmentFile = config.sops.secrets."caddy/gigahost_env".path;
  };
}
