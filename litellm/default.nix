{ config, pkgs, ... }:
let
  configDir = "${config.xdg.configHome}/litellm";
  oauthPython = pkgs.python3.withPackages (ps: [ ps.litellm ps.mcp ]);
  setupKey = pkgs.writeShellApplication {
    name = "litellm-set-openrouter-key";
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.openssl ];
    text = ''
      export LITELLM_CONFIG_DIR=${pkgs.lib.escapeShellArg configDir}
      ${builtins.readFile ./set-openrouter-key}
    '';
  };
  signIn = pkgs.writeShellApplication {
    name = "litellm-chatgpt-login";
    runtimeInputs = [ oauthPython ];
    text = ''
      export CHATGPT_TOKEN_DIR=${pkgs.lib.escapeShellArg "${configDir}/chatgpt"}
      ${builtins.readFile ./chatgpt-login}
    '';
  };
in
{
  home.packages = [ pkgs.litellm setupKey signIn ];
  xdg.configFile."litellm/config.yaml".source = ./config.yaml;

  systemd.user.services.litellm = {
    Unit = {
      Description = "Local LiteLLM gateway";
      PartOf = [ "graphical-session.target" ];
      ConditionPathExists = [ "${configDir}/credentials.env" "${configDir}/chatgpt/auth.json" ];
    };
    Service = {
      Type = "exec";
      UMask = "0077";
      Environment = [ "CHATGPT_TOKEN_DIR=${configDir}/chatgpt" "LITELLM_LOCAL_MODEL_COST_MAP=True" ];
      EnvironmentFile = "${configDir}/credentials.env";
      ExecStart = "${pkgs.litellm}/bin/litellm --config ${./config.yaml} --host 127.0.0.1 --port 4000 --num_workers 1";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
