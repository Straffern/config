{den, ...}: {
  den.aspects.ai.pi = {
    includes = [den.aspects.cli.jj.assistant den.aspects.cli.zsh.assistant];
    homeManager = {
      config,
      inputs',
      lib,
      ...
    }: let
      inherit (config.dotfiles.ai) roles;
      cliproxy = config.dotfiles.ai.providers.cliproxy or null;
      # Models of the roles routed through provider `id`, as pi has no discovery for custom providers.
      roleModels = id:
        map (id: {inherit id;}) (lib.unique (map (lib.removePrefix "${id}/") (lib.filter (lib.hasPrefix "${id}/") (lib.attrValues roles))));
    in {
      lib.harness.pi = config.lib.harness.wrap {
        name = "pi";
        pkg = inputs'.llm-agents.packages.pi;
        # pi reads PI_CODING_AGENT_DIR (its config root) rather than PI_CONFIG_DIR.
        env.PI_CODING_AGENT_DIR = "\${XDG_CONFIG_HOME:-$HOME/.config}/pi/agent";
      };
      home.packages = [config.lib.harness.pi];
      # Same provider ids as omp, so role values work as `pi --model`.
      xdg.configFile."pi/agent/models.json" = lib.mkIf (cliproxy != null) {
        text = builtins.toJSON {
          providers = {
            cliproxy = {
              baseUrl = cliproxy.apis.openai-chat;
              api = "openai-completions";
              apiKey = "!cat ${cliproxy.apiKeyFile}";
              models = roleModels "cliproxy";
            };
            cliproxy-claude = {
              baseUrl = cliproxy.apis.anthropic;
              api = "anthropic-messages";
              apiKey = "!cat ${cliproxy.apiKeyFile}";
              models = roleModels "cliproxy-claude";
            };
          };
        };
      };
    };
  };
}
