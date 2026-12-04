{ config, pkgs, ... }:
let
  configDir = "${config.xdg.configHome}/litellm";
  bip39English = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/bitcoin/bips/master/bip-0039/english.txt";
    sha256 = "2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda";
  };
  proxyConfig = pkgs.runCommand "litellm-config" { } ''
    mkdir -p "$out"
    cp ${./config.yaml} "$out/config.yaml"
    cp ${./local_detectors.py} "$out/local_detectors.py"
    cp ${bip39English} "$out/bip39-english.txt"
  '';
  presidioService = role: port: digest: {
    Unit = {
      Description = "Local Presidio ${role} for LiteLLM";
      PartOf = [ "litellm.service" ];
    };
    Service = {
      ExecStart = "${pkgs.podman}/bin/podman run --rm --replace --name litellm-presidio-${role} --publish 127.0.0.1:${port}:3000 ghcr.io/data-privacy-stack/presidio-${role}@sha256:${digest}";
      ExecStop = "${pkgs.podman}/bin/podman stop --ignore litellm-presidio-${role}";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
  presidioUnits = [ "litellm-presidio.service" "litellm-presidio-anonymizer.service" ];
  # Upstream 1.102.1 re-raises transport errors mid-stream instead of raising
  # MidStreamFallbackError, so router fallbacks never fire when the ChatGPT
  # backend drops a Responses stream. See midstream-fallback.patch.
  litellm = pkgs.litellm.overridePythonAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./midstream-fallback.patch
      ./responses-stream-error.patch
    ];
  });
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
  home.packages = [ litellm setupKey signIn ];
  xdg.configFile."litellm/config.yaml".source = "${proxyConfig}/config.yaml";

  systemd.user.services.litellm-presidio = presidioService "analyzer" "15002"
    "036d2f9b3c274fb36497383acef8f2d5aea528a014801c2c3040fb067990c79c";
  systemd.user.services.litellm-presidio-anonymizer = presidioService "anonymizer" "15001"
    "b4d9ec900135c694b84353e03e1abd5127ccdfcd916d32db73002c28f0eaddc7";

  systemd.user.services.litellm = {
    Unit = {
      Description = "Local LiteLLM gateway";
      PartOf = [ "graphical-session.target" ];
      Wants = presidioUnits;
      After = presidioUnits;
      ConditionPathExists = [ "${configDir}/credentials.env" "${configDir}/chatgpt/auth.json" ];
    };
    Service = {
      Type = "exec";
      UMask = "0077";
      Environment = [
        "CHATGPT_TOKEN_DIR=${configDir}/chatgpt"
        "LITELLM_LOCAL_MODEL_COST_MAP=True"
        "GITLEAKS_BIN=${pkgs.gitleaks}/bin/gitleaks"
        "NOTIFY_SEND_BIN=${pkgs.libnotify}/bin/notify-send"
        "DBUS_SESSION_BUS_ADDRESS=unix:path=%t/bus"
        "PRESIDIO_ANALYZER_API_BASE=http://127.0.0.1:15002"
        "PRESIDIO_ANONYMIZER_API_BASE=http://127.0.0.1:15001"
      ];
      EnvironmentFile = "${configDir}/credentials.env";
      ExecStart = "${litellm}/bin/litellm --config ${proxyConfig}/config.yaml --host 127.0.0.1 --port 4000 --num_workers 1";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
