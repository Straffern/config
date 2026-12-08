{
  den,
  inputs,
  ...
}: {
  # Consumer side of the CLIProxyAPI host: publishes the proxy as one provider, reached over the
  # loopback tunnel. The harnesses map its API flavours; the key is this consumer's own client key.
  den.aspects.services.cliproxy-client = {
    includes = [den.aspects.services.loopback-tunnel];

    homeManager = {
      config,
      lib,
      ...
    }: let
      cfg = config.services.cliproxy-client;
      port = 8317;
      base = "http://127.0.0.1:${toString port}";
      keyFile = inputs.self + "/secrets/${cfg.dir}/cliproxy.yaml";
    in {
      # `dir` is the entity's secrets directory: standalone homes have no host to derive it from.
      options.services.cliproxy-client.dir = lib.mkOption {
        type = lib.types.str;
        description = "secrets/<dir> holding this consumer's cliproxy.yaml client key (the host name, or the home's host part).";
      };

      # Including the aspect is the switch; without this consumer's client key the provider stays
      # unpublished, so the host evaluates without it.
      config = lib.mkIf (builtins.pathExists keyFile) {
        services.loopback-tunnel = {
          enable = true;
          ports = [port];
        };
        sops.secrets.cliproxy_client = {
          sopsFile = keyFile;
          key = "api_key";
        };
        dotfiles.ai.providers.cliproxy = {
          apiKeyFile = config.sops.secrets.cliproxy_client.path;
          apis = {
            openai-chat = "${base}/v1";
            openai-responses = "${base}/v1";
            anthropic = base;
            gemini = base;
          };
        };
      };
    };
  };
}
