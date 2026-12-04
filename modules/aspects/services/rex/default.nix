# Rex (Superlogical) login server: one root service that maps the caller's Tailscale
# identity to the account and hands off to that account's server. Account servers
# outlive login-server restarts and upgrades, so running programs survive deploys.
# Clients (iOS app, `rex -S`) connect to https://<host>.<tailnet>.ts.net through the
# host's own Tailscale Serve on port 7297; local and ssh:// use reach the same server.
# Lingering keeps the account server alive without a login session.
{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.rex = {
    url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.services.rex = {user}: {
    includes = [den.aspects.services.tailscale];
    nixos = {
      imports = [inputs.rex.nixosModules.default];
      services.rex.loginServer = {
        enable = true;
        accounts.${user.userName}.principals = ["tailscale:Straffern@github"];
        tailscaleServe.enable = true;
      };
      users.users.${user.userName}.linger = true;
    };
    # Read by the account server; apply edits with `rex config reload` on this host.
    homeManager = {config, ...}: {
      xdg.configFile."rex/init.lua".source = config.lib.mutableSources.source ./_config/init.lua;
    };
  };

  # Personal Rex server for standalone Home Manager servers without a system Tailscale daemon or
  # Rex login server. Runs as a systemd user service listening on the account's private Unix socket
  # (for local / ssh:// access) plus an embedded userspace Tailscale node (tsnet) that only the
  # enrolling Tailscale account can reach.
  den.aspects.services.rex-user.homeManager = {config, ...}: {
    imports = [inputs.rex.homeManagerModules.default];
    programs.rex.enable = true;
    services.rex = {
      enable = true;
      tailscale = {
        enable = true;
        # systemd expands %l to this machine's short hostname when the service starts.
        hostname = "%l";
      };
    };
    xdg.configFile."rex/init.lua".source = config.lib.mutableSources.source ./_config/init.lua;
  };
}
