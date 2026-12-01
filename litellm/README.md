# Local LiteLLM gateway

NixOS installs LiteLLM from nixpkgs and manages its configuration and user unit through William's Home Manager configuration.
The `litellm.service` systemd user unit follows `graphical-session.target`, not the lingering user manager.
It listens only on `127.0.0.1:4000` and requires both credential files before it starts.

## First-time setup

Apply the NixOS configuration with `sudo nixos-rebuild switch --flake .#oxygen` from the repository root on oxygen (use `.#phosphorus` on phosphorus).
Enable device-code login in ChatGPT security settings (or ask your workspace admin).
Run these commands in a terminal and follow the ChatGPT browser sign-in prompt:

```bash
litellm-set-openrouter-key
litellm-chatgpt-login
systemctl --user start litellm.service
curl -fsS http://127.0.0.1:4000/health/liveliness
```

Set your client's OpenAI-compatible base URL to `http://127.0.0.1:4000/v1`, model to `chat`, and API key to the value of `LITELLM_MASTER_KEY` in `~/.config/litellm/credentials.env`.
Keep that file and `chatgpt/auth.json` private and out of git.
Restart the service after rotating the OpenRouter key.
Edit `litellm/config.yaml` in the repository and rebuild to change the managed configuration.

## Routing and privacy limits

`chat` prefers ChatGPT Codex OAuth and uses paid OpenRouter on eligible failures, not just quota exhaustion.
A rate-limited deployment goes into cooldown; the configured interval is five minutes, not a prediction of the subscription's usage reset.
OpenRouter spending is not capped by this service; set a limit on that key in OpenRouter.
If your plan does not support the configured ChatGPT model, change the `chatgpt/` model in `config.yaml`.

The default-on local pre-call filter substitutes text placeholders for recognized credential formats and some structured PII.
It does not reliably identify names, addresses, unlabeled passwords, or secrets in files, images, or untested payload fields.
It is not a guarantee against data leakage: do not send real secrets or use the gateway as a privacy boundary for untrusted clients.

```bash
systemctl --user status litellm.service
journalctl --user -u litellm.service -n 40 --no-pager
```
