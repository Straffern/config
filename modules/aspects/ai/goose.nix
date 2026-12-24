{den, ...}: {
  # Opt-in: hosts include den.aspects.ai.goose. Skills come from ~/.agents/skills, which goose scans.
  den.aspects.ai.goose = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }: let
      inherit (config.dotfiles.ai) roles;
      cliproxy = config.dotfiles.ai.providers.cliproxy or null;
      split = m: let
        parts = lib.splitString "/" m;
      in {
        provider = lib.head parts;
        model = lib.concatStringsSep "/" (lib.tail parts);
      };
      # Custom providers carry omp's provider ids, so a role value splits into --provider and --model.
      provider = id: engine: base_url: {
        name = "goose/custom_providers/${id}.json";
        value.text = builtins.toJSON {
          inherit engine base_url;
          name = id;
          display_name = id;
          requires_auth = true;
          supports_streaming = true;
          auth = {
            command = "cat";
            args = [cliproxy.apiKeyFile];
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
        ((import ./_wrap.nix) {inherit pkgs;} {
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
        // lib.optionalAttrs (cliproxy != null) (lib.listToAttrs [
          (provider "cliproxy" "openai" "${cliproxy.apis.openai-chat}/chat/completions")
          (provider "cliproxy-claude" "anthropic" cliproxy.apis.anthropic)
        ]);
    };
  };
}
