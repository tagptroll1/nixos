# The relay on pangolin hands mail for every domain hosted on public to the
# tunnel. The asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  public,
  pangolin,
}:
let
  hosted = public.config.mailserver.domains;
  postfix = pangolin.config.services.postfix;
  routes = map (line: lib.filter (field: lib.isString field && field != "") (builtins.split "[[:space:]]+" line)) (
    lib.splitString "\n" postfix.transport
  );
  routed = domain: lib.any (route: lib.take 2 route == [ domain "smtp:[127.0.0.1]:25" ]) routes;
  sorted = lib.sort lib.lessThan;
in
assert sorted postfix.settings.main.relay_domains == sorted hosted;
assert lib.all routed hosted;
pkgs.emptyFile
