{den, ...}: let
  # Bare `home-manager switch --flake <flake>` picks `$USER@$(hostname)`, else `$USER`.
  # `alex@server` publishes as `alex`, so it is that fallback for any other machine.
  # Per-machine additions go in their own definition, e.g. den.aspects."alex@gronkilous".homeManager = {...};
  hosts = ["server" "gronkilous"];
  forHosts = f:
    builtins.listToAttrs (map (host: {
        name = "alex@${host}";
        value = f host;
      })
      hosts);
in {
  den.homes.x86_64-linux =
    forHosts (_: {})
    // {"alex@server".intoAttr = ["homeConfigurations" "alex"];};
  den.aspects = forHosts (host: {
    includes = [den.aspects.profiles.standalone-server];
    homeManager.services.rex.tailscale.hostname = host;
  });
}
