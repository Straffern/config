{
  inputs,
  den,
  lib,
  ...
}: {
  # A client: every gateway in the fleet becomes a provider named by its id, reached on this host's loopback
  # with this client's own key, which the gateway hosts accept. client-tunnel forwards those ports from the
  # gateway host; a client on the gateway host itself excludes it.
  den.aspects.services.ai-gateway.client = {
    includes = [
      den.aspects.services.ai-gateway.client-tunnel
      den.aspects.services.ai-gateway.client-id-user
      den.aspects.services.ai-gateway.client-id-home
    ];

    homeManager = {
      config,
      gateway,
      gateway-client,
      lib,
      ...
    }: let
      dirs = lib.unique (map (client: client.dir) gateway-client);
      dir = assert lib.assertMsg (builtins.length dirs == 1) "AI gateway client has several secrets dirs: ${lib.concatStringsSep ", " dirs}";
        lib.head dirs;
    in {
      sops.secrets.gateway_client = {
        sopsFile = inputs.self + "/secrets/${dir}/gateway.yaml";
        key = "api_key";
      };
      dotfiles.ai.providers = lib.listToAttrs (map (g:
        lib.nameValuePair g.id {
          apiKeyFile = config.sops.secrets.gateway_client.path;
          apis = lib.mapAttrs (_: path: "http://127.0.0.1:${toString g.port}${path}") g.flavours;
        })
      gateway);
    };
  };

  den.aspects.services.ai-gateway.client-tunnel = {
    includes = [den.aspects.services.loopback-tunnel];
    homeManager = {gateway, ...}: {
      services.loopback-tunnel = {
        enable = true;
        ports = map (g: g.port) gateway;
      };
    };
  };

  # A client's secrets directory is its entity's sopsDir (see den.schema in tooling/sops-config.nix). A host user
  # takes it from its host; a home takes it from itself. A standalone home's host is synthetic and has no sopsDir,
  # so the host piece is inert there.
  den.aspects.services.ai-gateway.client-id-user = {host, ...}:
    lib.optionalAttrs (host ? sopsDir) {gateway-client = {dir = host.sopsDir;};};
  den.aspects.services.ai-gateway.client-id-home = {home, ...}: {
    gateway-client = {dir = home.sopsDir;};
  };
}
