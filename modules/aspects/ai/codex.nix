{den, ...}: {
  den.aspects.ai.codex = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      lib,
      pkgs,
      inputs',
      ...
    }: let
      dir = "${config.xdg.configHome}/codex";
      toml = pkgs.formats.toml {};
      # `codex --profile <id>` loads $CODEX_HOME/<id>.config.toml. The key is read by auth.command at
      # run time, so it never enters the store. The model is the `codex` role when it names this provider.
      codexRole = lib.splitString "/" config.dotfiles.ai.roles.codex;
      providerProfile = id: p: {
        name = "codex/${id}.config.toml";
        value.source = toml.generate "codex-${id}.toml" ({
            model_provider = id;
            model_providers.${id} = {
              name = id;
              base_url = p.apis.openai-responses;
              wire_api = "responses";
              auth = {
                command = "cat";
                args = [p.apiKeyFile];
              };
            };
          }
          // lib.optionalAttrs (lib.head codexRole == id) {model = lib.concatStringsSep "/" (lib.tail codexRole);});
      };
      providers = lib.filterAttrs (_: p: p.apis.openai-responses != null) config.dotfiles.ai.providers;
    in {
      home.sessionVariables.CODEX_HOME = dir;
      home.packages = [
        ((import ./_wrap.nix) {inherit pkgs;} {
          name = "codex";
          pkg = inputs'.llm-agents.packages.codex;
          env.CODEX_HOME = dir;
        })
      ];
      xdg.configFile =
        {"codex/AGENTS.md".source = config.lib.mutableSources.source ./_agents/AGENTS.md;}
        // lib.mapAttrs' providerProfile providers;
    };
  };
}
