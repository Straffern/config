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
  # External hosts back standalone homes so `host` is a full Den host entity (hasAspect, sopsDir) with no OS config.
  den.hosts.x86_64-linux = builtins.listToAttrs (map (host: {
      name = host;
      value.class = "external";
    })
    hosts);
  # Standalone alex@gronkilous decrypts with its ~/.ssh/id_ed25519 (profiles/standalone-server.nix).
  # alex@server has no recipient yet: add its key here before it reads any secret.
  den.homes.x86_64-linux =
    forHosts (host:
      if host == "gronkilous"
      then {sopsRecipient = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM1slGLqSddViMkoXndsYpfXT2675lrZk74FUmZpSuh9";}
      else {})
    // {
      "alex@server" = {
        intoAttr = ["homeConfigurations" "alex"];
        # No gateway key for this home yet: secrets/server/gateway.yaml does not exist.
        excludes = [den.aspects.services.ai-gateway.client];
      };
    };
  den.aspects = forHosts (_host: {
    includes = [den.aspects.profiles.standalone-server];
  });
}
