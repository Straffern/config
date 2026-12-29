# Tern (Stencil) multiplexing terminal, MIT since 1.0. Two aspects, like services.ai-gateway:
# - client: the GUI with tmux/Rex-style keys.
# - remote: `tern remote serve --user`, the daemon other machines attach to. Clients log in with the
#   user's SSH keys and reach it over UDP 8376 (tailnet only on NixOS hosts), else through Stencil's relay.
#   Standalone homes have no system Tailscale or firewall config, so they are reached by endpoint id
#   through the relay and need one `sudo loginctl enable-linger $USER`.
{den, ...}: let
  # tmux/Rex navigation: C-Space prefix, sub-tables p(ane) w(indow) r(esize) m(ove) s(ession).
  # A sequence ending in a focus or resize key repeats on that key alone for half a second,
  # like the sticky tmux resize table.
  dirs = {
    h = "left";
    j = "down";
    k = "up";
    l = "right";
  };
  perDir = f: builtins.listToAttrs (builtins.concatLists (builtins.attrValues (builtins.mapAttrs f dirs)));
  digits = map toString [1 2 3 4 5 6 7 8 9];
  p = "ctrl+space>";
  prefixed = binds:
    builtins.listToAttrs (map (key: {
      name = p + key;
      value = binds.${key};
    }) (builtins.attrNames binds));
  keybinds =
    perDir (key: dir: [
      {
        name = "ctrl+alt+${key}";
        value = "focus_pane:${dir}";
      }
      {
        name = "${p}p>${key}";
        value = "focus_pane:${dir}";
      }
      {
        name = "${p}r>${key}";
        value = "resize_split:${dir}";
      }
      {
        name = "${p}m>${key}";
        value = "move_pane:${dir}";
      }
    ])
    // builtins.listToAttrs (map (n: {
        name = "${p}w>${n}";
        value = "goto_tab:${n}";
      })
      digits)
    // prefixed {
      ":" = "palette";
      "p>v" = "split_right";
      "p>s" = "split_down";
      "p>x" = "close_pane";
      "p>z" = "zoom";
      "p>o" = "next_pane";
      "w>c" = "new_tab";
      "w>r" = "rename_tab";
      "w>x" = "close_tab";
      "w>h" = "previous_tab";
      "w>l" = "next_tab";
      "w>w" = "mission_control";
      "r>=" = "equalize";
      "s>s" = "switch_session";
      "s>r" = "rename_session";
    };
in {
  den.aspects.services.tern.client = {
    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      # Tern rewrites settings.json with its UI state, so activation deep-merges these keys into it,
      # keeping keybinds recorded in the UI. The store binary cannot update itself.
      settings = {
        auto_update = false;
        inherit keybinds;
      };
    in {
      home.packages = [(pkgs.callPackage ./_package {})];
      home.activation.ternSettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
        f=${config.xdg.configHome}/tern/settings.json
        run mkdir -p "$(dirname "$f")"
        [ -s "$f" ] || run sh -c "echo '{}' > $f"
        new=$(${lib.getExe pkgs.jq} --argjson m ${lib.escapeShellArg (builtins.toJSON settings)} '. * $m' "$f")
        run sh -c 'printf "%s\n" "$1" > "$2"' _ "$new" "$f"
      '';
    };
  };

  den.aspects.services.tern.remote = {user, ...}: {
    includes = [den.aspects.services.tailscale];
    nixos = {
      networking.firewall.interfaces.tailscale0.allowedUDPPorts = [8376];
      users.users.${user.userName}.linger = true;
    };
    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      tern = pkgs.callPackage ./_package {};
    in {
      # `tern remote pair|host-key|doctor --host` run on this machine.
      home.packages = [tern];
      # Tern logs clients in with ~/.ssh/authorized_keys and appends paired phones' keys to it, so it
      # stays writable: activation only adds the declared keys that are missing.
      home.activation.ternAuthorizedKeys = lib.hm.dag.entryAfter ["writeBoundary"] ''
        f=${config.home.homeDirectory}/.ssh/authorized_keys
        run install -d -m 700 "$(dirname "$f")"
        run touch "$f"
        run chmod 600 "$f"
        for k in ${lib.escapeShellArgs user.sshKeys}; do
          grep -qxF "$k" "$f" || run sh -c 'printf "%s\n" "$1" >> "$2"' _ "$k" "$f"
        done
      '';
      systemd.user.services.tern-remote = {
        Unit.Description = "Tern remote serve";
        Service = {
          ExecStart = "${lib.getExe tern} remote serve --user";
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = ["default.target"];
      };
    };
  };

  den.schema.user = {lib, ...}: {
    options.sshKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Public SSH keys that log in as this user, over SSH and Tern.";
    };
  };
}
