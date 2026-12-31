{den, ...}: {
  # Opt-in: hosts include den.aspects.ai.goose. Skills come from ~/.agents/skills, which goose scans.
  den.aspects.ai.goose = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      inputs',
      lib,
      ...
    }: let
      inherit (config.dotfiles.ai) roles providers;
      # goose sends model names as they are, so they carry the gateway's prefix.
      split = m: let
        parts = lib.splitString "/" m;
        provider = lib.head parts;
      in {
        inherit provider;
        model = (providers.${provider}.prefix or "") + lib.concatStringsSep "/" (lib.tail parts);
      };
      # Custom providers carry omp's provider ids.
      customProvider = id: p: {
        name = "goose/custom_providers/${id}.json";
        value.text = builtins.toJSON {
          engine =
            if p.apis.anthropic != null
            then "anthropic"
            else "openai";
          base_url =
            if p.apis.anthropic != null
            then p.apis.anthropic
            else "${p.apis.openai-chat}/chat/completions";
          name = id;
          display_name = id;
          requires_auth = true;
          supports_streaming = true;
          auth = {
            command = "cat";
            args = [p.apiKeyFile];
          };
          models = map (name: {
            inherit name;
            context_limit = 200000;
          }) (lib.unique (map (r: r.model) (lib.filter (r: r.provider == id) (map split (lib.attrValues roles)))));
        };
      };
      default = split roles.default;
    in {
      home.packages = [
        (config.lib.harness.wrap {
          name = "goose";
          pkg = inputs'.llm-agents.packages.goose-cli;
          env = {
            GOOSE_PROVIDER = default.provider;
            GOOSE_MODEL = default.model;
          };
        })
      ];
      xdg.configFile =
        {"goose/AGENTS.md".source = config.lib.mutableSources.source ./_agents/AGENTS.md;}
        // lib.mapAttrs' customProvider providers;
    };
  };
}
