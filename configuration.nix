# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, lib, pkgs, inputs, ... }:

let
  home-manager = inputs.home-manager;
  secrets = import ./secrets.nix;
  homeSessionPath = [
    "/home/william/.william/etc/bin"
    "/home/william/.cargo/bin"
    "/home/william/go/bin"
    "/home/william/.npm/bin"
    "/home/william/.local/share/pnpm/bin"
  ];
  launcherRuntimePath = [
    "/home/william/.william/etc/bin"
    "/home/william/.local/share/pnpm/bin"
    "/run/wrappers/bin"
    "/var/lib/flatpak/exports/bin"
    "/home/william/.nix-profile/bin"
    "/run/current-system/sw/bin"
  ];
  lockSessionCommand = "${pkgs.systemd}/bin/loginctl lock-session";
  suspendCommand = "${pkgs.systemd}/bin/systemctl suspend";
  lockNowCommand = "${pkgs.procps}/bin/pidof hyprlock || ${pkgs.hyprlock}/bin/hyprlock --grace 0 --no-fade-in";
  lockIdleCommand = "${pkgs.procps}/bin/pidof hyprlock || ${pkgs.hyprlock}/bin/hyprlock --grace 5";
  displayOffCommand = "${pkgs.hyprland}/bin/hyprctl eval \"return hl.dispatch(hl.dsp.dpms({ action = 'off' }))\"";
  displayOnCommand = "${pkgs.hyprland}/bin/hyprctl eval \"return hl.dispatch(hl.dsp.dpms({ action = 'on' }))\" && ${pkgs.brightnessctl}/bin/brightnessctl -r";
in

{
  nix.settings = {
    auto-optimise-store = true;
    experimental-features = [ "nix-command" "flakes" ];
  };

  nixpkgs.config.allowUnfree = true;

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.kernel.sysctl = {
    "fs.inotify.max_user_watches" = 65536;
  };

  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # Set your time zone.
  time.timeZone = "America/Toronto";

  console = {
    keyMap = "us";
    font = "cozette12x26";
    packages = [ pkgs.cozette ];
  };

  # Select internationalisation properties.
  i18n.defaultLocale = "en_CA.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_CA.UTF-8";
    LC_IDENTIFICATION = "en_CA.UTF-8";
    LC_MEASUREMENT = "en_CA.UTF-8";
    LC_MONETARY = "en_CA.UTF-8";
    LC_NAME = "en_CA.UTF-8";
    LC_NUMERIC = "en_CA.UTF-8";
    LC_PAPER = "en_CA.UTF-8";
    LC_TELEPHONE = "en_CA.UTF-8";
    LC_TIME = "en_CA.UTF-8";
  };

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  fonts = {
    enableDefaultPackages = true;

    packages = with pkgs; [
      cantarell-fonts
      nerd-fonts.noto
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-monochrome-emoji
      roboto
    ];
  };

  users.mutableUsers = false;

  users.defaultUserShell = pkgs.zsh;

  users.users.root.hashedPassword = secrets.users.root.hashedPassword;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.william = {
    uid = 1000;
    isNormalUser = true;
    linger = true;
    description = "William Hua";
    hashedPassword = secrets.users.william.hashedPassword;
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEJDbwYv/HQpTJJ/OoqLDCOIl/8/OB6PquYTQ1t8I8z4 william@helium"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILL5GUQhsPlfsxHbpWnJ4XrLuzD1zchWKzfBO7kIxn0P platinum"
    ];
    extraGroups = [
      "docker"
      "kvm"
      "libvirtd"
      "networkmanager"
      "render"
      "video"
      "wheel"
    ];
    packages = with pkgs; [];
  };

  # Dedicated account for the software factory's rootless Podman engine, so its
  # builds cannot see or replace william's images and containers. The subordinate
  # ID ranges are what rootless containers need; without them podman cannot
  # unpack an image. Keep this declarative so an activation cannot drop them.
  users.groups.factory = { };
  users.users.factory = {
    uid = 985;
    group = "factory";
    isSystemUser = true;
    home = "/var/lib/factory";
    createHome = true;
    subUidRanges = [
      {
        startUid = 200000;
        count = 65536;
      }
    ];
    subGidRanges = [
      {
        startGid = 200000;
        count = 65536;
      }
    ];
  };

  # The factory home is what its rootless Podman reads as that account. Pin the
  # ownership because createHome leaves an existing directory alone, and keep
  # the proxy allowlist there rather than in tmpfs, so a reboot needs no
  # re-provisioning.
  systemd.tmpfiles.rules = [
    "d /var/lib/factory 0700 factory factory -"
    "d /var/lib/factory/proxy 0700 factory factory -"
    "C /var/lib/factory/proxy/squid.conf 0644 factory factory - ${./factory/squid.conf}"
  ];

  home-manager.users.william = {
    imports = [ inputs.hermes-agent.homeManagerModules.default ./litellm ./pi ];

    programs.home-manager.enable = true;
    programs.hermes-agent.enable = true;

    # The Nix package builds every pm/lock.json tool and puts it on PATH, but
    # it never records pm's facts entry, so every dispatch warns "install out
    # of sync" (upstream issue #160249). Adopt those builds as pm's install of
    # record: link each pinned tool into pm's store under the entry name pm
    # uses and record its fact with the lockfile's identity. Referencing the
    # derivations here also keeps them out of the garbage collector's reach.
    home.activation.hermesAdoptPinnedTools =
      let
        system = pkgs.stdenv.hostPlatform.system;
        lock = builtins.fromJSON (builtins.readFile "${inputs.hermes-agent}/pm/lock.json");
        target = "linux-x64";
        adopt = [
          "ffmpeg"
          "node"
          "npm"
          "pnpm"
          "ripgrep"
        ];
        rows = map (
          name:
          let
            pin = lock.packages.${name};
            entry = "${name}-${builtins.head (lib.splitString "+" pin.version)}";
            found = pin.artifacts.${target} or pin.artifacts.any;
          in
          {
            inherit name entry;
            drv = inputs.hermes-agent.packages.${system}."pm-${name}";
            fact = {
              inherit entry target;
              version = pin.version;
              env = { };
              artifacts = map (a: a.sha256) (if builtins.isList found then found else [ found ]);
            };
          }
        ) adopt;
      in
      inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [ -n "$DRY_RUN_CMD" ]; then
          echo "would adopt the pinned hermes tools into ~/.hermes/tools"
        else
          ${pkgs.python3}/bin/python3 ${./hermes-pinned-tools.py} '${builtins.toJSON rows}'
        fi
      '';

    services.hermes-agent = {
      enable = true;
      gateway.enable = true;
      workingDirectory = "/home/william/.hermes/workspace";
      settings.providers.litellm = {
        api = "http://127.0.0.1:4000/v1";
        key_env = "LITELLM_MASTER_KEY";
        transport = "codex_responses";
        default_model = "default";
        models = {
          default = { };
          "chatgpt-gpt-6.2-sol-low" = { };
          "chatgpt-gpt-6.2-sol-medium" = { };
          "chatgpt-gpt-6.2-sol-high" = { };
          "chatgpt-gpt-6.2-sol-xhigh" = { };
          "chatgpt-gpt-6.2-sol-max" = { };
          "chatgpt-gpt-6.2-sol-ultra" = { };
          "chatgpt-gpt-6.2-astra-low" = { };
          "chatgpt-gpt-6.2-astra-medium" = { };
          "chatgpt-gpt-6.2-astra-high" = { };
          "chatgpt-gpt-6.2-astra-xhigh" = { };
          "chatgpt-gpt-6.2-astra-max" = { };
          "chatgpt-gpt-6.2-astra-ultra" = { };
          "chatgpt-gpt-6.3-astra-low" = { };
          "chatgpt-gpt-6.3-astra-medium" = { };
          "chatgpt-gpt-6.3-astra-high" = { };
          "chatgpt-gpt-6.3-astra-xhigh" = { };
          "chatgpt-gpt-6.3-astra-max" = { };
          "chatgpt-gpt-6.3-astra-ultra" = { };
          "chatgpt-gpt-6.3-astra-persistent" = { };
          "openrouter-deepseek-v4.1-flash-1214-none" = { };
          "openrouter-deepseek-v4.1-flash-1214-low" = { };
          "openrouter-deepseek-v4.1-flash-1214-high" = { };
          "openrouter-deepseek-v4.1-flash-1214-max" = { };
        };
      };
      settings.model = {
        provider = "custom:litellm";
        default = "default";
      };
      settings.agent.reasoning_effort = "low";
      settings.delegation = {
        provider = "custom:litellm";
        model = "default";
        reasoning_effort = "low";
      };
      # Handoff needs a home channel; /sethome cannot persist it while Hermes is managed.
      settings.platforms.telegram = {
        enabled = true;
        home_channel = {
          platform = "telegram";
          chat_id = "68617103";
          name = "William Hua";
        };
      };
      environmentFiles = [ "/home/william/.config/hermes/env" ];
    };

    programs.neovim = {
      enable = true;
      viAlias = true;
      vimAlias = true;
      withPython3 = false;
      withRuby = false;
      plugins = with pkgs.vimPlugins; [
        cmp-buffer
        cmp-nvim-lsp
        cmp-nvim-lsp-signature-help
        cmp-path
        cmp_luasnip
        fzf-vim
        luasnip
        nvim-cmp
        nvim-lspconfig
        nvim-treesitter-context
        nvim-treesitter.withAllGrammars
        plenary-nvim
        rust-vim
        telescope-nvim
        tokyonight-nvim
        vim-gitgutter
        vimwiki
      ];
      initLua = ''
        vim.o.expandtab = true
        vim.o.list = true
        vim.o.listchars = 'tab:•·'
        vim.o.mouse = '''
        vim.o.number = true
        vim.o.shiftwidth = 2 -- indent size
        vim.o.softtabstop = -1 -- tab size when typing, -1 = use shiftwidth
        vim.o.splitbelow = true
        vim.o.splitright = true
        vim.o.termguicolors = true
        vim.o.updatetime = 100

        vim.opt.clipboard:append("unnamedplus")

        vim.cmd 'colorscheme tokyonight'

        local cmp = require 'cmp'
        local cmp_nvim_lsp = require 'cmp_nvim_lsp'
        local luasnip = require 'luasnip'
        local nvim_treesitter = require 'nvim-treesitter'
        local telescope = require 'telescope.builtin'
        local treesitter_context = require 'treesitter-context'

        -- nvim-cmp is a completion plugin
        -- cmp-nvim-lsp is an nvim-cmp source for neovim's native lsp client
        -- cmp_luasnip is an nvim-cmp source for luasnip snippets
        -- luasnip is a snippet plugin
        -- nvim-lspconfig is a repo of predefined lsp configs
        -- nvim-treesitter is an interface to the tree-sitter parser
        -- telescope is a fuzzy finder over lists
        -- treesitter-context is a context plugin

        cmp.setup {
          mapping = cmp.mapping.preset.insert {
            ['<Tab>'] = cmp.mapping.confirm({ select = true }),
          },
          sources = cmp.config.sources({
            { name = 'nvim_lsp_signature_help' },
          }, {
            { name = 'nvim_lsp' },
          }, {
            { name = 'luasnip' },
          }, {
            { name = 'buffer' },
          }, {
            { name = 'path' },
          }),
          snippet = {
            expand = function (args)
              luasnip.lsp_expand(args.body)
            end,
          },
        }

        local capabilities = cmp_nvim_lsp.default_capabilities()

        local options = { noremap = true, silent = true }
        vim.keymap.set('n', '[d', vim.diagnostic.goto_prev, options)
        vim.keymap.set('n', ']d', vim.diagnostic.goto_next, options)
        vim.keymap.set('n', '<space>fd', telescope.diagnostics, options)
        vim.keymap.set('n', '<space>ff', telescope.find_files, options)
        vim.keymap.set('n', '<space>fg', telescope.live_grep, options)

        local on_attach = function (client, buffer)
          local options = { noremap = true, silent = true, buffer = buffer }
          vim.keymap.set('n', 'K', vim.lsp.buf.hover, options)
          vim.keymap.set('n', 'gd', telescope.lsp_definitions, options)
          vim.keymap.set('n', 'gr', telescope.lsp_references, options)
          vim.keymap.set('n', '<space>D', telescope.lsp_type_definitions, options)
          vim.keymap.set('n', '<space>rn', vim.lsp.buf.rename, options)
          vim.keymap.set('n', '<space>f', function () vim.lsp.buf.format { async = true } end, options)
        end

        vim.lsp.config('*', {
          capabilities = capabilities,
          on_attach = on_attach,
        })

        vim.lsp.enable('gopls')
        vim.lsp.enable('rust_analyzer')
        vim.lsp.enable('ts_ls')

        nvim_treesitter.setup {}

        local treesitter_group = vim.api.nvim_create_augroup('treesitter', { clear = true })

        vim.api.nvim_create_autocmd('FileType', {
          group = treesitter_group,
          pattern = '*',
          callback = function(args)
            local ok = pcall(vim.treesitter.start, args.buf)
            if ok then
              vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
            end
          end,
        })

        local filetype_group = vim.api.nvim_create_augroup('filetype-options', { clear = true })

        vim.api.nvim_create_autocmd('FileType', {
          group = filetype_group,
          pattern = 'go',
          callback = function(args)
            vim.bo[args.buf].expandtab = false
            vim.bo[args.buf].softtabstop = 8
            vim.bo[args.buf].shiftwidth = 8
          end,
        })

        treesitter_context.setup {
          multiwindow = true,
          mode = 'topline',
          trim_scope = 'inner',
        }
      '';
    };

    programs.git = {
      enable = true;

      settings = {
        user = {
          name = "William Hua";
          email = "william@attente.ca";
        };

        # Every repository on this machine uses the pre-push guard in this repo,
        # which scans the commits a push would publish and refuses if it finds a
        # secret. Per-repository hooks still work: git only uses this path when the
        # repository has not set its own core.hooksPath.
        core = {
          hooksPath = "/home/william/.config/git/hooks";
        };

        gpg = {
          ssh = {
            defaultKeyCommand = "ssh-add -L";
            allowedSignersFile = "/home/william/.config/git/allowed_signers";
          };
        };

        pull = {
          rebase = true;
        };

        push = {
          useForceIfIncludes = true;
        };

        merge = {
          autoStash = true;
          conflictStyle = "zdiff3";
          tool = "nvimdiff";
        };

        rebase = {
          autoSquash = true;
          autoStash = true;
        };

        log = {
          abbrevCommit = false;
        };

        advice = {
          skippedCherryPicks = false;
        };

        url = {
          "ssh://git@github.com/0xPolygon" = {
            insteadOf = "https://github.com/0xPolygon";
          };
          "ssh://git@github.com/0xsequence" = {
            insteadOf = "https://github.com/0xsequence";
          };
          "ssh://git@github.com/horizon-games" = {
            insteadOf = "https://github.com/horizon-games";
          };
        };
      };

      lfs.enable = true;

      signing.format = "ssh";
    };

    programs.delta = {
      enable = true;
      enableGitIntegration = true;
    };

    programs.mercurial = {
      enable = true;
      userName = "William Hua";
      userEmail = "william@attente.ca";
      extraConfig.extensions = {
        purge = "";
        share = "";
      };
    };

    programs.fzf = {
      enable = true;
      enableZshIntegration = true;
      defaultCommand = "fd -L 2>/dev/null";
      changeDirWidget.command = "fd -L -t d 2>/dev/null";
      fileWidget.command = "fd -L -t f -t l 2>/dev/null";
    };

    programs.tmux = {
      enable = true;
      prefix = "C-a";
      keyMode = "vi";
      baseIndex = 1;
      mouse = false;
      extraConfig = ''
        set-option -ga terminal-overrides ",xterm-256color:Tc"
        set -as terminal-features 'xterm*:extkeys'
        set-option -g extended-keys on
        set-option -g extended-keys-format csi-u
        set-option -g automatic-rename on
        set-option -g automatic-rename-format "#{?#{==:#{pane_current_path},#{HOME}},~,#{b:pane_current_path}}#{?#{==:#{pane_current_command},zsh},,:#{pane_current_command}}"
      '';
    };

    programs.zsh = {
      enable = true;
      enableCompletion = true;
      autosuggestion.enable = true;
      syntaxHighlighting.enable = true;
      oh-my-zsh = {
        enable = true;
        theme = "robbyrussell";
        extraConfig = ''
          DISABLE_MAGIC_FUNCTIONS=true
        '';
      };
      initContent = ''
        autoload -Uz add-zsh-hook

        function __tmux_update_current_path() {
          [ -n "$TMUX" ] || return 0
          [ "$__tmux_current_path" != "$PWD" ] || return 0
          __tmux_current_path="$PWD"

          printf '\033]7;file://%s%s\033\\' "''${HOSTNAME:-$(hostname)}" "$(${pkgs.vte}/libexec/vte-urlencode-cwd)"

          if [ -n "''${commands[tmux]}" ]; then
            tmux refresh-client -S >/dev/null 2>&1 || true
          fi
        }

        add-zsh-hook precmd __tmux_update_current_path
        add-zsh-hook chpwd __tmux_update_current_path

        if [ -n "''${commands[fzf]}" ]; then
          bindkey "^I" $fzf_default_completion
        fi

        if [ -n "''${commands[rg]}" ] && [ -n "''${commands[fzf]}" ]; then
          function __rg_fzf_edit_widget() {
            emulate -L zsh
            setopt localoptions pipefail no_aliases

            local selection file line editor rg_cmd
            rg_cmd="rg --vimgrep --color=always --smart-case --hidden --glob '!.git/*'"
            selection=$(
              fzf --ansi --phony --query "" --prompt "rg> " \
                --bind "start:reload:''${rg_cmd} -- {q} || true" \
                --bind "change:reload:''${rg_cmd} -- {q} || true"
            ) || return

            file="''${selection%%:*}"
            line="''${selection#*:}"
            line="''${line%%:*}"
            editor="''${EDITOR:-nvim}"
            BUFFER="''${editor} +''${line} ''${(q)file}"
            CURSOR=''${#BUFFER}
          }

          zle -N __rg_fzf_edit_widget
          bindkey "^F" __rg_fzf_edit_widget
        fi
      '';
    };

    programs.direnv = {
      enable = true;
      nix-direnv.enable = true;
    };

    programs.herdr.enable = true;

    programs.alacritty = {
      enable = true;
      settings = builtins.fromTOML (builtins.readFile ./alacritty/alacritty.toml);
    };

    programs.eww = {
      enable = true;
      yuckConfig = builtins.readFile ./eww/eww.yuck;
      scssConfig = builtins.readFile ./eww/eww.scss;
      systemd = {
        enable = true;
        target = "hyprland-session.target";
      };
    };

    programs.hyprlock = {
      enable = true;
      package = null;
      settings = {
        general.ignore_empty_input = true;

        label = [
          {
            text = "cmd[update:1000] date +'%A, %B %-d, %Y'";
            text_align = "center";
            font_size = 32;
            font_family = "TeX Gyre Pagella";
            position = "0, 400";
            halign = "center";
            valign = "center";
            shadow_passes = 3;
            shadow_size = 10;
          }
          {
            text = "cmd[update:1000] date +'%l:%M:%S %P'";
            text_align = "center";
            font_size = 96;
            font_family = "TeX Gyre Pagella";
            position = "0, 200";
            halign = "center";
            valign = "center";
            shadow_passes = 3;
            shadow_size = 10;
          }
          {
            text = "cmd[update:300000] ${pkgs.python3}/bin/python3 $HOME/.config/eww/scripts/weather.py text";
            text_align = "center";
            font_size = 20;
            font_family = "TeX Gyre Pagella";
            position = "0, 80";
            halign = "center";
            valign = "center";
            shadow_passes = 3;
            shadow_size = 10;
          }
          {
            text = "$ATTEMPTS";
            text_align = "center";
            font_size = 16;
            font_family = "TeX Gyre Pagella";
            position = "-100, 100";
            halign = "right";
            valign = "bottom";
            shadow_passes = 3;
            shadow_size = 10;
          }
        ];

        "input-field" = [
          {
            monitor = "";
            fade_on_empty = false;
            placeholder_text = "🔒";
            fail_text = "❌";
            outline_thickness = 8;
            capslock_color = "rgb(255, 0, 0)";
            position = "0, -100";
            shadow_passes = 5;
            shadow_size = 1;
            shadow_color = "rgb(128, 128, 128)";
          }
        ];

        background = [
          {
            path = "screenshot";
            blur_passes = 4;
            blur_size = 4;
          }
        ];
      };
    };

    programs.wofi = {
      enable = true;
      settings = {
        allow_images = true;
        allow_markup = true;
        insensitive = true;
        parse_search = true;
        prompt = "";
        term = "alacritty";
      };
      style = ./wofi/style.css;
    };

    services.dunst = {
      enable = true;
      iconTheme = {
        package = pkgs.adwaita-icon-theme;
        name = "Adwaita";
        size = "64x64";
      };
      settings = {
        global = {
          monitor = 0;
          follow = "keyboard";
          width = 400;
          height = 200;
          origin = "top-center";
          offset = "0x32";
          scale = 0;
          notification_limit = 4;
          progress_bar = true;
          progress_bar_height = 10;
          progress_bar_frame_width = 1;
          progress_bar_min_width = 150;
          progress_bar_max_width = 300;
          progress_bar_corner_radius = 0;
          icon_corner_radius = 32;
          indicate_hidden = true;
          transparency = 0;
          separator_height = 2;
          padding = 8;
          horizontal_padding = 8;
          text_icon_padding = 0;
          frame_width = 0;
          frame_color = "#aaaaaa";
          gap_size = 8;
          separator_color = "frame";
          sort = true;
          font = "Sans 10";
          line_height = 0;
          markup = "full";
          format = "<b>%s</b>\\n%b";
          alignment = "left";
          vertical_alignment = "center";
          show_age_threshold = 60;
          ellipsize = "middle";
          ignore_newline = false;
          stack_duplicates = true;
          hide_duplicate_count = false;
          show_indicators = true;
          enable_recursive_icon_lookup = true;
          icon_theme = "Adwaita";
          icon_position = "left";
          min_icon_size = 64;
          max_icon_size = 64;
          sticky_history = true;
          history_length = 20;
          dmenu = "${pkgs.wofi}/bin/wofi --dmenu --prompt dunst:";
          browser = "${pkgs.xdg-utils}/bin/xdg-open";
          always_run_script = true;
          title = "Dunst";
          class = "Dunst";
          corner_radius = 8;
          ignore_dbusclose = false;
          force_xwayland = false;
          force_xinerama = false;
          mouse_left_click = "do_action, close_current";
          mouse_middle_click = "none";
          mouse_right_click = "close_current";
        };

        experimental.per_monitor_dpi = false;

        urgency_low = {
          background = "#222222e0";
          foreground = "#888888e0";
          timeout = 10;
        };

        urgency_normal = {
          background = "#285577e0";
          foreground = "#ffffffe0";
          timeout = 10;
        };

        urgency_critical = {
          background = "#900000e0";
          foreground = "#ffffff";
          frame_color = "#ff0000e0";
          timeout = 0;
        };
      };
    };

    services.hypridle = {
      enable = true;
      settings = {
        general = {
          lock_cmd = lockNowCommand;
          before_sleep_cmd = lockSessionCommand;
          after_sleep_cmd = displayOnCommand;
          inhibit_sleep = 3;
          ignore_dbus_inhibit = false;
          ignore_systemd_inhibit = false;
        };

        listener = [
          {
            timeout = 300;
            on-timeout = lockIdleCommand;
          }
          {
            timeout = 600;
            on-timeout = displayOffCommand;
            on-resume = displayOnCommand;
          }
        ];
      };
    };

    services.walker = {
      enable = true;
      systemd.enable = true;
      settings = builtins.fromTOML (builtins.readFile ./walker/config.toml);
    };

    systemd.user.services.eww-idle-inhibit = {
      Unit = {
        Description = "Inhibit automatic locking and screen-off from Eww";
        PartOf = [ "eww.service" "hyprland-session.target" ];
      };

      Service = {
        Type = "exec";
        ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=idle --mode=block --who=Eww --why='Prevent automatic lock and screen off' ${pkgs.coreutils}/bin/sleep infinity";
      };
    };

    systemd.user.services.eww-status = {
      Unit = {
        Description = "Open Eww status windows";
        Requires = [ "eww.service" ];
        After = [ "eww.service" ];
        PartOf = [ "hyprland-session.target" ];
      };

      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = pkgs.writeShellScript "eww-open-status" ''
          set -eu

          open_window() {
            local window="$1"

            for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
              if ${pkgs.eww}/bin/eww open "$window" >/dev/null 2>&1; then
                return 0
              fi
              ${pkgs.coreutils}/bin/sleep 0.25
            done

            ${pkgs.eww}/bin/eww open "$window"
          }

          open_window status-0
          open_window status-1
          open_window status-2
        '';
      };

      Install.WantedBy = [ "hyprland-session.target" ];
    };

    wayland.windowManager.hyprland = {
      enable = true;
      package = null;
      portalPackage = null;
      configType = "lua";
      systemd.variables = [
        "DISPLAY"
        "HYPRLAND_INSTANCE_SIGNATURE"
        "SSH_AUTH_SOCK"
        "WAYLAND_DISPLAY"
        "XDG_CURRENT_DESKTOP"
        "XDG_SESSION_TYPE"
      ];
      settings =
        let
          lua = lib.generators.mkLuaInline;
          bind = keys: dispatcher: {
            _args = [
              (lua keys)
              (lua dispatcher)
            ];
          };
          bindOpts = keys: dispatcher: opts: {
            _args = [
              (lua keys)
              (lua dispatcher)
              opts
            ];
          };
          workspaceBinds = lib.concatMap (n: [
            (bind ''mainMod .. " + ${toString (lib.mod n 10)}"'' "hl.dsp.focus({ workspace = ${toString n} })")
            (bind ''mainMod .. " + SHIFT + ${toString (lib.mod n 10)}"'' "hl.dsp.window.move({ workspace = ${toString n}, follow = false })")
          ]) (lib.range 1 10);
        in
        {
          mainMod = { _var = "SUPER"; };

          config = {
            general = {
              gaps_in = 4;
              gaps_out = 8;
              border_size = 1;
              col = {
                active_border = {
                  colors = [
                    "rgba(33ccffee)"
                    "rgba(00ff99ee)"
                  ];
                  angle = 45;
                };
                inactive_border = "rgba(595959aa)";
              };
              layout = "dwindle";
            };

            decoration = {
              rounding = 4;
              blur = {
                enabled = true;
                size = 3;
                passes = 1;
              };
              shadow = {
                enabled = true;
                range = 4;
                render_power = 3;
                color = "rgba(1a1a1aee)";
              };
            };

            animations.enabled = true;

            # Let XWayland clients render at native resolution on HiDPI displays.
            xwayland.force_zero_scaling = true;

            dwindle = {
              force_split = 2;
              preserve_split = true;
            };

            master.new_status = "master";

            binds.movefocus_cycles_fullscreen = false;

            input = {
              kb_layout = "us";
              kb_variant = "";
              kb_model = "";
              kb_options = "";
              kb_rules = "";
              follow_mouse = 1;
              touchpad.natural_scroll = true;
              sensitivity = 0;
            };
          };

          monitor = {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = 2;
          };

          env = {
            _args = [
              "XCURSOR_SIZE"
              "24"
            ];
          };

          curve = [
            {
              _args = [
                "myBezier"
                {
                  type = "bezier";
                  points = [
                    [
                      0.05
                      0.9
                    ]
                    [
                      0.1
                      1.05
                    ]
                  ];
                }
              ];
            }
          ];

          animation = [
            {
              leaf = "windows";
              enabled = true;
              speed = 7;
              bezier = "myBezier";
            }
            {
              leaf = "windowsOut";
              enabled = true;
              speed = 7;
              bezier = "default";
              style = "popin 80%";
            }
            {
              leaf = "border";
              enabled = true;
              speed = 10;
              bezier = "default";
            }
            {
              leaf = "borderangle";
              enabled = true;
              speed = 8;
              bezier = "default";
            }
            {
              leaf = "fade";
              enabled = true;
              speed = 7;
              bezier = "default";
            }
            {
              leaf = "workspaces";
              enabled = true;
              speed = 6;
              bezier = "default";
            }
          ];

          device = {
            name = "epic-mouse-v1";
            sensitivity = -0.5;
          };

          workspace_rule = [
            {
              workspace = "name:special";
              gaps_out = 40;
              gaps_in = 20;
            }
            # Drop gaps on maximized windows so they fill the monitor, but keep
            # the border so focused maximized windows stay framed. Keep corners
            # square since they are flush against the screen edge.
            {
              workspace = "f[1]";
              gaps_out = 0;
              gaps_in = 0;
              no_rounding = true;
            }
          ];

          on = [
            {
              _args = [
                "hyprland.start"
                (lua ''
                  function()
                    hl.exec_cmd("awww-daemon && awww img ~/.william/wallpapers/default.jpg")
                    hl.exec_cmd("fcitx5")
                    hl.exec_cmd("audio-output resume")
                  end
                '')
              ];
            }
            # Compensate XWayland pointer speed without changing Wayland apps.
            {
              _args = [
                "window.active"
                (lua ''
                  function(window)
                    local speed = window and window.xwayland and 1.0 or 0
                    if hl.get_config("input.sensitivity") ~= speed then
                      hl.config({ input = { sensitivity = speed } })
                    end
                  end
                '')
              ];
            }
            {
              _args = [
                "config.reloaded"
                (lua ''
                  function()
                    local window = hl.get_active_window()
                    local speed = window and window.xwayland and 1.0 or 0
                    if hl.get_config("input.sensitivity") ~= speed then
                      hl.config({ input = { sensitivity = speed } })
                    end
                  end
                '')
              ];
            }
          ];

          bind =
            [
              (bind ''mainMod .. " + Q"'' ''hl.dsp.exec_cmd([[alacritty]])'')
              (bind ''mainMod .. " + C"'' "hl.dsp.window.close()")
              (bind ''mainMod .. " + M"'' "hl.dsp.exit()")
              (bind ''mainMod .. " + E"'' ''hl.dsp.exec_cmd([[waypipe --no-gpu ssh phosphorus 'chromium --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-wayland-ime']])'')
              (bind ''mainMod .. " + V"'' ''hl.dsp.window.float({ action = "toggle" })'')
              (bind ''mainMod .. " + R"'' ''hl.dsp.exec_cmd([[walker]])'')
              (bind ''mainMod .. " + P"'' "hl.dsp.window.pseudo()")
              (bind ''mainMod .. " + S"'' ''hl.dsp.layout("togglesplit")'')
              (bind ''mainMod .. " + space"'' ''hl.dsp.exec_cmd([[dictate start]])'')
              (bindOpts ''mainMod .. " + space"'' ''hl.dsp.exec_cmd([[dictate stop]])'' { release = true; })
              (bind ''mainMod .. " + F"'' ''hl.dsp.window.fullscreen({ mode = "maximized" })'')
              (bind ''mainMod .. " + escape"'' ''hl.dsp.exec_cmd([[${lockSessionCommand}]])'')
              (bind ''mainMod .. " + SHIFT + escape"'' ''hl.dsp.exec_cmd([[${suspendCommand}]])'')
              (bind ''"CTRL + ALT + delete"'' ''hl.dsp.exec_cmd([[reboot]])'')
              (bind ''"XF86AudioMute"'' ''hl.dsp.exec_cmd([[pactl set-sink-mute @DEFAULT_SINK@ toggle && pactl set-sink-volume @DEFAULT_SINK@ 80%]])'')
              (bind ''"XF86AudioLowerVolume"'' ''hl.dsp.exec_cmd([[pactl set-sink-volume @DEFAULT_SINK@ -10%]])'')
              (bind ''"XF86AudioRaiseVolume"'' ''hl.dsp.exec_cmd([[pactl set-sink-volume @DEFAULT_SINK@ +10%]])'')
              (bind ''"XF86AudioMicMute"'' ''hl.dsp.exec_cmd([[pactl set-source-mute @DEFAULT_SOURCE@ toggle && pactl set-source-volume @DEFAULT_SOURCE@ 80%]])'')
              (bind ''"XF86MonBrightnessDown"'' ''hl.dsp.exec_cmd([[brightnessctl set 25%-]])'')
              (bind ''"XF86MonBrightnessUp"'' ''hl.dsp.exec_cmd([[brightnessctl set +25%]])'')
              (bind ''"print"'' ''hl.dsp.exec_cmd([[grim -g "`hyprctl activewindow -j | jq -r '"\(.at[0]-4),\(.at[1]-4) \(.size[0]+8)x\(.size[1]+8)"'`" "/home/william/screenshots/`date --rfc-3339=seconds`.png"]])'')
              (bind ''"CTRL + print"'' ''hl.dsp.exec_cmd([[grim -g "`slurp`" "/home/william/screenshots/`date --rfc-3339=seconds`.png"]])'')
              (bind ''mainMod .. " + W"'' ''hl.dsp.exec_cmd([[chromium --enable-features=UseOzonePlatform --ozone-platform=wayland --enable-wayland-ime --remote-debugging-port=9222]])'')
              (bind ''mainMod .. " + left"'' ''hl.dsp.focus({ direction = "left" })'')
              (bind ''mainMod .. " + right"'' ''hl.dsp.focus({ direction = "right" })'')
              (bind ''mainMod .. " + up"'' ''hl.dsp.focus({ direction = "up" })'')
              (bind ''mainMod .. " + down"'' ''hl.dsp.focus({ direction = "down" })'')
              (bind ''mainMod .. " + SHIFT + left"'' ''hl.dsp.window.move({ direction = "left" })'')
              (bind ''mainMod .. " + SHIFT + right"'' ''hl.dsp.window.move({ direction = "right" })'')
              (bind ''mainMod .. " + SHIFT + up"'' ''hl.dsp.window.move({ direction = "up" })'')
              (bind ''mainMod .. " + SHIFT + down"'' ''hl.dsp.window.move({ direction = "down" })'')
              (bind ''mainMod .. " + H"'' ''hl.dsp.focus({ direction = "left" })'')
              (bind ''mainMod .. " + L"'' ''hl.dsp.focus({ direction = "right" })'')
              (bind ''mainMod .. " + K"'' ''hl.dsp.focus({ direction = "up" })'')
              (bind ''mainMod .. " + J"'' ''hl.dsp.focus({ direction = "down" })'')
              (bind ''mainMod .. " + SHIFT + H"'' ''hl.dsp.window.move({ direction = "left" })'')
              (bind ''mainMod .. " + SHIFT + L"'' ''hl.dsp.window.move({ direction = "right" })'')
              (bind ''mainMod .. " + SHIFT + K"'' ''hl.dsp.window.move({ direction = "up" })'')
              (bind ''mainMod .. " + SHIFT + J"'' ''hl.dsp.window.move({ direction = "down" })'')
              (bind ''mainMod .. " + minus"'' "hl.dsp.workspace.toggle_special()")
              (bind ''mainMod .. " + SHIFT + minus"'' ''hl.dsp.window.move({ workspace = "special", follow = false })'')
              (bind ''mainMod .. " + mouse_down"'' ''hl.dsp.focus({ workspace = "e+1" })'')
              (bind ''mainMod .. " + mouse_up"'' ''hl.dsp.focus({ workspace = "e-1" })'')
              (bindOpts ''mainMod .. " + mouse:272"'' "hl.dsp.window.drag()" { mouse = true; })
              (bindOpts ''mainMod .. " + mouse:273"'' "hl.dsp.window.resize()" { mouse = true; })
            ]
            ++ workspaceBinds;
        };
    };

    gtk = {
      enable = true;
      colorScheme = "dark";
    };

    xdg.dataFile = {
      "icons/hicolor/16x16/devices/cpu-symbolic.svg".source =
        "${pkgs.papirus-icon-theme}/share/icons/Papirus/16x16/symbolic-up-to-20/devices/cpu-symbolic.svg";
      "icons/hicolor/16x16/devices/freon-gpu-temperature-symbolic.svg".source =
        "${pkgs.papirus-icon-theme}/share/icons/Papirus/16x16/symbolic-up-to-20/status/freon-gpu-temperature-symbolic.svg";
    };

    xdg.configFile = {
      "gtk-4.0/settings.ini".force = true;
      "eww/scripts/package.json".source = ./eww/scripts/package.json;
      "eww/scripts/bun.lockb".source = ./eww/scripts/bun.lockb;
      "eww/scripts/volume.sh".source = ./eww/scripts/volume.sh;
      "eww/scripts/weather.py".source = ./eww/scripts/weather.py;
      "eww/scripts/workspaces.ts".source = ./eww/scripts/workspaces.ts;
      "walker/themes/default.css".source = ./walker/themes/default.css;
      "walker/themes/default.toml".source = ./walker/themes/default.toml;
      "walker/themes/default_window.toml".source = ./walker/themes/default_window.toml;
      "git/allowed_signers".text = ''
        william@attente.ca namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEJDbwYv/HQpTJJ/OoqLDCOIl/8/OB6PquYTQ1t8I8z4 william@helium
      '';
    };

    home.sessionPath = homeSessionPath;

    home.sessionVariables = {
      GOPATH = "/home/william/go";
      NPM_CONFIG_PREFIX = "/home/william/.npm";
      NPM_CONFIG_USERCONFIG = "/home/william/.config/npm/npmrc";
      PNPM_HOME = "/home/william/.local/share/pnpm";
    };

    home.activation.ensureMutableNodeConfig = home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD mkdir -p "$HOME/.config/npm" "$HOME/.local/share/pnpm/bin"
      $DRY_RUN_CMD touch "$HOME/.config/npm/npmrc"
      $DRY_RUN_CMD chmod 600 "$HOME/.config/npm/npmrc"

      if [ -e "$HOME/.config/pnpm/auth.ini" ]; then
        $DRY_RUN_CMD chmod 600 "$HOME/.config/pnpm/auth.ini"
      fi
    '';

    home.packages = with pkgs; [
      ansifilter
      awww
      bandwhich
      baobab
      bat
      biome
      bottom
      brightnessctl
      bubblewrap
      bun
      d-spy
      devenv
      docker-compose
      dust
      eog
      evince
      exiftool
      fd
      fdupes
      ffmpeg
      file
      firefox
      gcc
      gh
      gitg
      gitleaks
      glib
      gnumake
      gnupg
      go
      gopls
      grim
      hypridle
      imagemagick
      inkscape
      inotify-tools
      jq
      kdePackages.kdeconnect-kde
      keepassxc
      lazydocker
      ldns
      libnotify
      libreoffice
      linode-cli
      lldb
      lm_sensors
      lsd
      man-pages
      mosh
      nautilus
      nodejs_latest
      openssl
      pandoc
      pavucontrol
      pi-coding-agent
      pkg-config
      plex-desktop
      pnpm
      poppler-utils
      postgresql
      procs
      pulseaudio
      python3
      qt5.qtwayland
      rclone
      ripgrep
      rtk
      sd
      shellcheck
      slurp
      sqlite
      subversion
      tealdeer
      tree
      tree-sitter
      typescript-language-server
      ungoogled-chromium
      unzip
      vlc
      wabt
      waypipe
      weechat
      wf-recorder
      wget
      (whisper-cpp.override { rocmSupport = true; })
      wireshark
      wl-clipboard
      wtype
      xdg-utils
      yq-go
      zip
    ];

    # The pre-push secret guard, kept in this repository so it is versioned with
    # everything else. core.hooksPath in the git settings above points at this
    # directory, so every repository on the machine gets it.
    home.file.".config/git/hooks/pre-push" = {
      source = ./git-hooks/pre-push;
      executable = true;
    };

    home.pointerCursor = {
      enable = true;
      package = pkgs.adwaita-icon-theme;
      name = "Adwaita";
      size = 64;
      gtk.enable = true;
    };

    xdg.desktopEntries = {
      youtube-music = {
        name = "YouTube Music";
        exec = "chromium --enable-features=UseOzonePlatform --ozone-platform=wayland --user-data-dir=/home/william/.config/youtube-music --app=https://music.youtube.com";
      };
    };
  };

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
  #  vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
  #  wget
    neovim
  ];

  environment.shellAliases = {
    nix-shell = "nix-shell --command zsh";
    vi = "nvim";
  };

  environment.shellInit = ''
    export EDITOR=nvim
    export VISUAL=nvim
    export COREPACK_ENABLE_AUTO_PIN=0
  '';

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  programs.command-not-found.enable = false;
  programs.nix-index = {
    enable = true;
    enableZshIntegration = true;
  };

  programs.zsh.enable = true;

  programs.hyprland.enable = true;
  programs.hyprlock.enable = true;

  programs.ssh.startAgent = true;

  programs.virt-manager.enable = true;

  # AppImage support. `appimage-run foo.AppImage` always works (it extracts the
  # image into a FUSE-free FHS sandbox); enabling binfmt additionally lets the
  # kernel execute AppImages directly, so `./foo.AppImage` just works too.
  # AppImages needing extra libraries can be covered with:
  #   package = pkgs.appimage-run.override {
  #     extraPkgs = p: [ p.ffmpeg p.imagemagick ];
  #   };
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  # List services that you want to enable:

  services.tlp = {
    enable = true;

    settings = {
      CPU_SCALING_GOVERNOR_ON_AC = "powersave";
      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";
    };
  };

  services.fwupd.enable = true;

  services.logind.settings.Login = {
    RuntimeDirectoryInodesMax = "1000000000";
    RuntimeDirectorySize = "25%";
  };

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    settings.publish = {
      "disable-publishing" = false;
      "disable-user-service-publishing" = false;
      "publish-addresses" = true;
      "publish-domain" = true;
    };
  };

  services.tailscale.enable = true;
  services.resolved.enable = true;
  networking.networkmanager.dns = "systemd-resolved";

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;
  services.openssh.settings = {
    PasswordAuthentication = false;
  };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  services.gvfs.enable = true;

  services.pcscd.enable = true;

  # Sandboxed apps. Steam and the EA App (via Bottles) run inside a bubblewrap
  # sandbox and talk to the host through XDG portals (hyprland + gtk portals are
  # already active).
  services.flatpak = {
    enable = true;

    remotes = [ { name = "flathub"; location = "https://dl.flathub.org/repo/flathub.flatpakrepo"; } ];

    packages = [
      "com.valvesoftware.Steam"
      "com.usebottles.bottles"
      "com.github.tchx84.Flatseal"
    ];

    update.onActivation = true;
  };

  # udev rules for Steam hardware (controllers, Steam Input, HTC Vive).
  hardware.steam-hardware.enable = true;

  # Host-side GameMode daemon; the Steam flatpak talks to it over D-Bus per game.
  programs.gamemode = {
    enable = true;
    enableRenice = true;
  };

  virtualisation = {
    containers = {
      enable = true;
      containersConf.settings.containers.default_network = "bridge";
    };

    docker.enable = true;

    podman = {
      enable = true;
      dockerCompat = false;
    };

    libvirtd.enable = true;
  };

  services.elephant.enable = true;

  systemd.user.services.elephant.environment.PATH =
    lib.mkForce (lib.concatStringsSep ":" launcherRuntimePath);

  services.ollama = with pkgs; {
    enable = true;
    package = ollama-rocm;
    rocmOverrideGfx = "10.3.0";
  };

  services.trezord.enable = true;
}
