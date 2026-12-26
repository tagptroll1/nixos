# Forgejo's Kanidm login: tagp only, never registers an account, and never
# holds up Forgejo itself. The asserts hold under `nix flake check --no-build`;
# running the setup script needs a build.
{
  lib,
  pkgs,
  private,
}:
let
  provision = private.config.services.kanidm.provision;
  client = provision.systems.oauth2.forgejo;
  settings = private.config.services.forgejo.settings;
  services = private.config.systemd.services;
  forgejo = services.forgejo;
  needs = forgejo.requires ++ forgejo.wants ++ forgejo.bindsTo ++ forgejo.requisite;
  neededBy = services.forgejo-kanidm.requiredBy ++ services.kanidm.requiredBy;

  setup = services.forgejo-kanidm;
  # Without its indentation, to match across lines.
  script = lib.replaceStrings [ "\t" ] [ "" ] setup.script;

  lines = file: lib.splitString "\n" (builtins.readFile file);
  secret = lines private.config.sops.secrets."forgejo-oidc-secret".sopsFile;
  recipients = lib.concatMap (line: lib.drop 1 (lib.splitString "recipient: " line)) secret;
  # The public key .sops.yaml anchors under this name.
  key =
    name:
    let
      prefix = "  - &${name} ";
    in
    lib.removePrefix prefix (lib.findFirst (lib.hasPrefix prefix) null (lines ../.sops.yaml));

  # Stands in for `forgejo admin auth`: the sources are lines in a file. The
  # real one fetches the discovery URL, which a build cannot reach.
  stub = pkgs.writeShellScriptBin "forgejo" ''
    set -eu
    test "$1 $2" = "admin auth"
    command=$3
    shift 3
    if [ "$command" = list ]; then
      printf 'ID\tName\tType\tEnabled\n'
      cat sources
      exit
    fi
    echo "$command $*" >> calls
    id= name= secret=
    while [ $# -gt 0 ]; do
      case $1 in
        --id) id=$2 ;;
        --name) name=$2 ;;
        --secret) secret=$2 ;;
      esac
      shift 2
    done
    test "$secret" = test-secret
    case $command in
      add-oauth) printf '%s\t%s\tOAuth2\ttrue\n' "$(($(wc -l < sources) + 1))" "$name" >> sources ;;
      update-oauth) grep -qP "^$id\t$name\t" sources ;;
      *) exit 1 ;;
    esac
  '';
in
assert client.originUrl == "https://git.ybmn.no/user/oauth2/kanidm/callback";
assert lib.attrNames client.scopeMaps == [ "forgejo_users" ];
assert client.supplementaryScopeMaps == { };
assert provision.groups.forgejo_users.members == [ "tagp" ];
assert settings.service.DISABLE_REGISTRATION;
assert !settings.oauth2_client.ENABLE_AUTO_REGISTRATION;
assert settings.oauth2_client.ACCOUNT_LINKING == "login";
assert !lib.elem "forgejo-kanidm.service" needs;
assert !lib.elem "kanidm.service" needs;
assert !lib.elem "forgejo.service" neededBy;
# A second run has to update the source the first one added.
assert lib.hasInfix ''id=$(awk '$2 == "kanidm" { print $1 }' <<< "$sources")'' script;
assert lib.hasInfix ''
  if [ -n "$id" ]; then
  action=(update-oauth --id "$id")
  else
  action=(add-oauth)
  fi
'' script;
# Forgejo is restarted to load what the script wrote.
assert lib.hasSuffix "try-restart forgejo.service" setup.serviceConfig.ExecStartPost;
# The client secret is committed encrypted, to the admin and this host only.
assert lib.any (lib.hasPrefix "data: ENC[") secret;
assert lib.naturalSort recipients == lib.naturalSort [ (key "admin") (key "private") ];
# The unit's own script, twice, with the unit's PATH behind the stub:
# `nix build -L .#checks.x86_64-linux.sso-forgejo`.
pkgs.runCommand "sso-forgejo-run" { } ''
  export CREDENTIALS_DIRECTORY=$PWD
  echo test-secret > oidc-secret
  # A source whose name only starts the same must be left alone.
  printf '1\tkanidm-old\tOAuth2\ttrue\n' > sources

  for run in 1 2; do
    PATH=${stub}/bin:${setup.environment.PATH} ${setup.serviceConfig.ExecStart}
  done

  cat calls sources
  test "$(cut -d' ' -f1 calls)" = "$(printf 'add-oauth\nupdate-oauth')"
  grep -q '^update-oauth --id 2 --name kanidm ' calls
  test "$(grep -cP '\tkanidm\t' sources)" = 1
  touch $out
''
