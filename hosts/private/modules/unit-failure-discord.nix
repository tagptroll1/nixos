# Posts to Discord when a systemd unit fails. Add to any unit with:
#   onFailure = [ "notify-discord@%n.service" ];
#
# The message deliberately carries no journal lines or `systemctl status`
# output: journals here may hold bank data (financio), and Discord is an
# external service. Read the journal on the host instead.
{ config, pkgs, hostConfig, ... }:
{
	systemd.services."notify-discord@" = {
		description = "Report the failure of %i to Discord";
		after = [ "network-online.target" ];
		wants = [ "network-online.target" ];
		path = [ pkgs.curl pkgs.jq ];
		serviceConfig = {
			Type = "oneshot";
			DynamicUser = true;
			LoadCredential = "webhook:${config.sops.secrets."discord/mail_webhook".path}";
		};
		scriptArgs = "%i";
		script = ''
			# systemd sets MONITOR_SERVICE_RESULT for units started by OnFailure=.
			msg="🔴 **${hostConfig.hostname}: $1 failed** (result: ''${MONITOR_SERVICE_RESULT:-unknown})"
			msg+=$'\n'"See \`journalctl -u $1\` on the host."

			jq -n --arg content "$msg" '{content: $content}' \
				| curl -fsS --max-time 20 --retry 5 --retry-all-errors \
					-H 'Content-Type: application/json' -d @- \
					"$(cat "$CREDENTIALS_DIRECTORY/webhook")"
		'';
	};
}
