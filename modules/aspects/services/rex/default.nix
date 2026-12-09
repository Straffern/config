# Rex (Superlogical) multiplexer: an account's server holds its sessions and programs, so work
# survives client disconnects. One aspect covers the two setups that use it:
# - NixOS server with a root login server (Sonic, Palantir): the login server maps the caller's
#   Tailscale login to the account and hands off to that account's server, reachable at
#   https://<host>.<tailnet>.ts.net:7297 through Tailscale Serve. Lingering keeps the account
#   server running without a login session.
# - Nix-enabled home without root (standalone Home Manager): the account server runs as a systemd
#   user service on the private Unix socket, plus an embedded Tailscale node (tsnet) named after the
#   machine. Lingering needs one `loginctl enable-linger` as root.
# On a host whose login server is running, the account server is still supervised by a user unit
# on the same socket the login server reuses, and no second Tailscale node is started. The login
# server waits at start for that socket, so a client admitted at boot cannot make it spawn its own
# account server first, which would hold the socket and keep the unit from binding.
{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.rex = {
    url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.services.rex = {user, ...}: {
    includes = [den.aspects.services.tailscale];
    nixos = {pkgs, ...}: let
      # The account server's socket lives under the user's runtime directory, /run/user/<uid>. The uid
      # is resolved when the unit starts, so nothing depends on a fixed uid being configured.
      waitForSocket = pkgs.writeShellScript "rex-wait-for-socket" ''
        for _ in $(${pkgs.coreutils}/bin/seq 150); do
          [ -S "$1" ] && exit 0
          ${pkgs.coreutils}/bin/sleep 0.2
        done
        echo "rex-login-server: $1 not ready after 30s; starting anyway" >&2
      '';
    in {
      imports = [inputs.rex.nixosModules.default];
      services.rex.loginServer = {
        enable = true;
        accounts.${user.userName}.principals = ["tailscale:${user.tailscale.login}"];
        tailscaleServe.enable = true;
      };
      users.users.${user.userName}.linger = true;
      # Never fails the unit: on timeout the login server starts as before, and a broken user unit
      # shows up in its own status.
      systemd.services.rex-login-server.serviceConfig.ExecStartPre = [
        (pkgs.writeShellScript "rex-login-wait-${user.userName}" ''
          exec ${waitForSocket} "/run/user/$(${pkgs.coreutils}/bin/id -u ${user.userName})/rex/server.sock"
        '')
      ];
    };
    homeManager = {
      config,
      osConfig ? null,
      ...
    }: let
      # Standalone homes have no osConfig; the login server's own Tailscale Serve already fronts the host.
      loginServerOnHost = osConfig != null && (osConfig.services.rex.loginServer.enable or false);
    in {
      imports = [inputs.rex.homeManagerModules.default];
      programs.rex.enable = true;
      services.rex = {
        enable = true;
        tailscale = {
          enable = !loginServerOnHost;
          # systemd expands %l to this machine's short hostname when the service starts.
          hostname = "%l";
        };
      };
      # Read by the account server; apply edits with `rex config reload` on this host.
      xdg.configFile."rex/init.lua".source = config.lib.mutableSources.source ./_config/init.lua;
      # Stub `rex skill setup` would install. ~/.agents is read-only, so the config ships it; refresh when rex-stub changes.
      dotfiles.ai.skills.rex = ./_skill;
    };
  };
}
