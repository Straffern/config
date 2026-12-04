{den, ...}: let
  # A `user@host` home is picked by `home-manager switch --flake .` when user and hostname match;
  # `alex@server` is the generic fallback, selected explicitly with `#alex@server`. Per-machine
  # additions go in their own definition, e.g. den.aspects."alex@gronkilous".homeManager = {...};
  hosts = ["server" "gronkilous"];
  forHosts = f:
    builtins.listToAttrs (map (host: {
        name = "alex@${host}";
        value = f host;
      })
      hosts);
in {
  den.homes.x86_64-linux = forHosts (_: {});
  den.aspects = forHosts (host: {
    includes = [den.aspects.profiles.standalone-server];
    homeManager.services.rex.tailscale.hostname = host;
  });
}
