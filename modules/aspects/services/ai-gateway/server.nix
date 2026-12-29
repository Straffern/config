{
  den,
  inputs,
  ...
}: let
  secretsDir = inputs.self + "/secrets";
in {
  # The gateway host's side of the AI gateway. Every gateway includes it: it declares the options the gateways
  # share, gives the host the loopback tunnel ports of its gateways, and holds one key per client, which
  # backends read as gateway_client_<dir>.
  den.aspects.services.ai-gateway.server = {
    includes = [den.aspects.services.loopback-tunnel-server];

    nixos = {
      config,
      gateway,
      gateway-client,
      lib,
      ...
    }: {
      options.services.ai-gateway = {
        loginUser = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            User whose harness logins the gateways on this host share. Null runs CLIProxyAPI as its own
            cliproxyapi user with its own agy accounts.
          '';
        };
        clients = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          readOnly = true;
          internal = true;
          description = "Secrets directories of the clients whose keys this host accepts, each listed once.";
        };
      };

      config = {
        services.ai-gateway.clients = lib.unique (map (client: client.dir) gateway-client);
        services.loopback-tunnel-server.ports = map (g: g.port) gateway;
        sops.secrets = lib.listToAttrs (map (dir: {
            name = "gateway_client_${dir}";
            value = {
              sopsFile = secretsDir + "/${dir}/gateway.yaml";
              key = "api_key";
            };
          })
          config.services.ai-gateway.clients);
      };
    };
  };
}
