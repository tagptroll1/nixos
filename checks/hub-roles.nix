# Hub web logins and their roles: full for tagp, chat only for Karoline. The
# asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  provision = private.config.services.kanidm.provision;
  web = provision.systems.oauth2.hub_web;
  claim = private.config.services.hubd-hub.root.oidcRoleClaim;
  roles = web.claimMaps.${claim}.valuesByGroup;
  hubGroupsOf =
    person:
    lib.attrNames (
      lib.filterAttrs (
        name: group: lib.hasPrefix "hub_" name && lib.elem person group.members
      ) provision.groups
    );
in
assert claim == "hub_role";
assert roles.hub_users == [ "full" ];
assert roles.hub_chat_users == [ "chat" ];
# A group that can log in without a role would be refused by hubd.
assert lib.all (group: roles ? ${group}) (lib.attrNames web.scopeMaps);
assert web.scopeMaps.hub_chat_users == web.scopeMaps.hub_users;
assert provision.persons ? karoline;
assert provision.groups.hub_chat_users.members == [ "karoline" ];
assert hubGroupsOf "karoline" == [ "hub_chat_users" ];
assert lib.elem "tagp" provision.groups.hub_users.members;
pkgs.emptyFile
