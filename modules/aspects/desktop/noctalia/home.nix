{
  den,
  inputs,
  ...
}: {
  flake-file.inputs = {
    # The cachix branch tracks commits Noctalia's CI has cached; no nixpkgs follows, so the cache hits.
    noctalia.url = "github:noctalia-dev/noctalia/cachix";
    quickshell-overview = {
      url = "github:Shanu-Kumawat/quickshell-overview";
      flake = false;
    };
    quickshell = {
      url = "github:quickshell-mirror/quickshell/v0.3.2";
      inputs.nixpkgs.follows = "unstable";
    };
  };

  den.aspects.desktop.noctalia.homeManager = {
    config,
    host,
    lib,
    pkgs,
    ...
  }: let
    inherit (lib) mkAfter mkForce mkIf mkMerge;
    inherit (config.lib.mutableSources) source;

    niriEnabled = config.programs.niri.enable or false;
    hyprlandEnabled = host.hasAspect den.aspects.desktop.hyprland;
    configHome = config.xdg.configHome;
    quickshell = inputs.quickshell.packages.${pkgs.stdenv.hostPlatform.system}.default;

    # Template outputs that HM-managed configs include; seeded empty so includes resolve before the first render.
    themeFiles = {
      kitty = "${configHome}/kitty/themes/noctalia.conf";
      foot = "${configHome}/foot/themes/noctalia";
      alacritty = "${configHome}/alacritty/themes/noctalia.toml";
    };

    # Built-in templates for apps whose configs HM links read-only run hooks that append includes,
    # so render the same inputs as user templates and include their outputs declaratively instead.
    builtinTemplate = path: "${config.programs.noctalia.package}/share/noctalia/assets/templates/${path}";
    templates = (pkgs.formats.toml {}).generate "noctalia-templates.toml" {
      theme.templates = {
        enable_builtin_templates = true;
        builtin_ids = ["gtk3" "gtk4" "qt"];
        user =
          {
            kitty = {
              input_path = builtinTemplate "kitty/kitty.conf";
              output_path = themeFiles.kitty;
              post_hook = "pkill -USR1 kitty || true";
            };
            foot = {
              input_path = builtinTemplate "foot/foot";
              output_path = themeFiles.foot;
            };
            alacritty = {
              input_path = builtinTemplate "alacritty/alacritty.toml";
              output_path = themeFiles.alacritty;
            };
            ghostty = {
              input_path = builtinTemplate "ghostty/ghostty";
              output_path = "${configHome}/ghostty/themes/noctalia";
              # Reloads the systemd-owned instance (process name is .ghostty-wrapped, so pkill never matched).
              # Rex Rune reads this file as its `ghostty:noctalia` chrome theme and rereads it on SIGUSR2.
              post_hook =
                "bash ${builtinTemplate "ghostty/reload.sh"}"
                + lib.optionalString (host.hasAspect den.aspects.apps.rex-rune) "; pkill -USR2 -f '^[^ ]*/rex-rune( |$)' || true";
            };
          }
          // lib.optionalAttrs hyprlandEnabled {
            hyprland = {
              input_path = builtinTemplate "hyprland/hyprland.lua";
              output_path = "${configHome}/hypr/noctalia.lua";
              post_hook = ''[ -z "$HYPRLAND_INSTANCE_SIGNATURE" ] || hyprctl reload'';
            };
          }
          // lib.optionalAttrs (host.hasAspect den.aspects.apps.helium) {
            # Helium builds its chrome theme from this seed color, like Omarchy's surface-colored Chromium.
            # It watches the policy dir itself after a 5 s settle; the refresh flag applies it at once.
            helium = {
              input_path = pkgs.writeText "helium-policy.json" ''{"BrowserThemeColor": "{{colors.surface.default.hex}}"}'';
              output_path = "/etc/chromium/policies/managed/noctalia.json";
              post_hook = "pgrep -x helium >/dev/null && ${lib.getExe config.programs.helium.package} --refresh-platform-policy --no-startup-window || true";
            };
          }
          // lib.optionalAttrs niriEnabled {
            niri = {
              input_path = builtinTemplate "niri/niri.kdl";
              output_path = "${configHome}/niri/noctalia.kdl";
            };
          };
      };
    };
  in {
    imports = [inputs.noctalia.homeModules.default];
    config = mkMerge [
      {
        programs.noctalia = {
          enable = true;
          systemd.enable = true;
        };
        # Start under Niri or Hyprland, not gamescope.
        systemd.user.services.noctalia.Unit.ConditionEnvironment =
          lib.optional niriEnabled "|XDG_CURRENT_DESKTOP=niri"
          ++ lib.optional hyprlandEnabled "|XDG_CURRENT_DESKTOP=Hyprland";

        # `mutable on` links these to the repo, so Settings writes through settings.toml into ~/.dotfiles.
        xdg.configFile = {
          "noctalia/config.toml".source = source ./_config/config.toml;
          "noctalia/templates.toml".source = templates;
          "xdg-terminals.list".text = "com.mitchellh.ghostty.desktop\n";
        };
        xdg.stateFile."noctalia/settings.toml".source = source ./_config/settings.toml;

        programs.kitty.extraConfig = mkAfter "include themes/noctalia.conf";
        programs.foot.settings.main.include = themeFiles.foot;
        programs.alacritty.settings.general.import = [themeFiles.alacritty];

        home.activation.noctaliaThemeFiles = lib.hm.dag.entryAfter ["writeBoundary"] (
          lib.concatMapStrings (file: ''
            if [ ! -e ${lib.escapeShellArg file} ]; then
              $DRY_RUN_CMD ${pkgs.coreutils}/bin/install -Dm644 /dev/null ${lib.escapeShellArg file}
            fi
          '') (builtins.attrValues themeFiles)
        );

        # GTK apps need a real theme package; the gtk templates only overlay colors.
        home.packages = with pkgs; [
          adw-gtk3
          xdg-terminal-exec
          phinger-cursors
        ];
      }

      (mkIf hyprlandEnabled {
        xdg.configFile."hypr/shell.lua".source = source ./_config/hypr/shell.lua;

        # Noctalia has no Hyprland workspace overview; shell.lua binds SUPER+Tab to this one.
        xdg.configFile."quickshell/overview".source = inputs.quickshell-overview;
        home.packages = [quickshell];
        systemd.user.services.quickshell-overview = {
          Unit = {
            Description = "Quickshell workspace overview";
            PartOf = ["graphical-session.target"];
            After = ["graphical-session.target"];
            ConditionEnvironment = "XDG_CURRENT_DESKTOP=Hyprland";
          };
          Service = {
            ExecStart = "${lib.getExe' quickshell "qs"} -c overview";
            Restart = "on-failure";
          };
          Install.WantedBy = ["graphical-session.target"];
        };
      })

      (mkIf niriEnabled {
        xdg.configFile.niri-config.target = mkForce "niri/hm.kdl";
        xdg.configFile.niri-config-noctalia = {
          target = "niri/config.kdl";
          source = source ./_config/niri/config.kdl;
        };
      })
    ];
  };
}
