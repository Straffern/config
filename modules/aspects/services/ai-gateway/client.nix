{
  inputs,
  den,
  lib,
  ...
}: {
  # A client: every upstream of every gateway in the fleet becomes a provider named by its id, reached on this
  # host's loopback with this client's own key, which the gateway hosts accept. client-tunnel forwards those
  # ports from the gateway host; a client on the gateway host itself excludes it.
  den.aspects.services.ai-gateway.client = {
    includes = [
      den.aspects.services.ai-gateway.client-tunnel
      den.aspects.services.ai-gateway.client-id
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
      dotfiles.ai.providers = lib.mkMerge (map (g:
        lib.mapAttrs (_: upstream: {
          inherit (upstream) ownedBy prefix;
          apiKeyFile = config.sops.secrets.gateway_client.path;
          apis = lib.mapAttrs (_: path: "http://127.0.0.1:${toString g.port}${path}") upstream.flavours;
        })
        g.upstreams)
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

  # A client's secrets directory is its host's sopsDir (see den.schema in tooling/sops-config.nix).
  den.aspects.services.ai-gateway.client-id = {host, ...}: {
    gateway-client = {dir = host.sopsDir;};
  };
}
