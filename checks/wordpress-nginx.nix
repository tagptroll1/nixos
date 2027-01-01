# The WordPress vhosts' regex locations have to be rendered before the PHP
# handler: nginx takes the first match. The asserts hold under
# `nix flake check --no-build`.
{
  lib,
  pkgs,
  public,
}:
let
  # The host can leave the WordPress module out, so add it here. The module
  # system imports it only once when the host has it too.
  wordpress = public.extendModules {
    modules = [ ../hosts/public/modules/wordpress.nix ];
  };
  php = "~ \\.php$";
  denied = [
    "~* /wp-content/uploads/.*\\.php$"
    "~* ^/wp-includes/.*\\.php$"
  ];
  guarded =
    vhost:
    let
      inherit (wordpress.config.services.nginx.virtualHosts.${vhost}) locations;
      otherRegex = lib.filterAttrs (name: _: lib.hasPrefix "~" name && name != php) locations;
    in
    assert locations ? ${php};
    assert lib.all (name: lib.hasInfix "deny all;" locations.${name}.extraConfig) denied;
    assert lib.all (location: location.priority < locations.${php}.priority) (lib.attrValues otherRegex);
    true;
in
assert guarded "wordpress-pangolin";
assert guarded "admin.sletteposten.no";
pkgs.emptyFile
