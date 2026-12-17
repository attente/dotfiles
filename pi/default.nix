{ config, lib, pkgs, ... }:
let
  agentDir = "${config.home.homeDirectory}/.pi/agent";
in
{
  # Pi is installed from npm, so only its configuration is managed here.
  # Everything lives under ~/.pi/agent.
  home.file.".pi/agent/AGENTS.md".source = ./agent/AGENTS.md;
  home.file.".pi/agent/models.json".source = ./agent/models.json;

  # Pi rewrites settings.json at runtime (theme, lastChangelogVersion,
  # packages), so it cannot be a read-only store symlink. Merge only the keys
  # this repository owns and leave the rest of the file alone.
  home.activation.piSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD mkdir -p ${lib.escapeShellArg agentDir}
    if [ -n "$DRY_RUN_CMD" ]; then
      echo "would set pi default provider, model and thinking level"
    else
      settings=${lib.escapeShellArg "${agentDir}/settings.json"}
      [ -s "$settings" ] || echo '{}' > "$settings"
      ${lib.getExe pkgs.jq} --indent 2 '
        .defaultProvider = "litellm"
        | .defaultModel = "default"
        | .defaultThinkingLevel = "low"
      ' "$settings" > "$settings.tmp" && mv "$settings.tmp" "$settings"
    fi
  '';
}
