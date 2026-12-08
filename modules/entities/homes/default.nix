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
  # Standalone alex@gronkilous decrypts with its ~/.ssh/id_ed25519 (profiles/standalone-server.nix).
  # alex@server has no recipient yet: add its key here before it reads any secret.
  den.homes.x86_64-linux =
    forHosts (host:
      if host == "gronkilous"
      then {sopsRecipient = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM1slGLqSddViMkoXndsYpfXT2675lrZk74FUmZpSuh9";}
      else {})
    // {"alex@server".intoAttr = ["homeConfigurations" "alex"];};
  den.aspects = forHosts (host: {
    includes = [den.aspects.profiles.standalone-server];
    # The client key lives in secrets/<host>/cliproxy.yaml, named for the home's host part.
    homeManager.services.cliproxy-client.dir = host;
  });
}
