{den, ...}: {
  den.aspects.ai.pi = {
    includes = [den.aspects.cli.jj.assistant den.aspects.cli.zsh.assistant];
    homeManager = {
      config,
      inputs',
      lib,
      ...
    }: let
      inherit (config.dotfiles.ai) roles providers;
      # Models of the roles routed through provider `id`, as pi has no discovery for custom providers. pi sends
      # ids as they are, so they carry the gateway's prefix.
      roleModels = id: prefix:
        map (role: {id = prefix + lib.removePrefix "${id}/" role;}) (lib.unique (lib.filter (lib.hasPrefix "${id}/") (lib.attrValues roles)));
    in {
      lib.harness.pi = config.lib.harness.wrap {
        name = "pi";
        pkg = inputs'.llm-agents.packages.pi;
        # pi reads PI_CODING_AGENT_DIR (its config root) rather than PI_CONFIG_DIR.
        env.PI_CODING_AGENT_DIR = "\${XDG_CONFIG_HOME:-$HOME/.config}/pi/agent";
      };
      home.packages = [config.lib.harness.pi];
      # Same provider ids as omp, so values of roles without a gateway prefix work as `pi --model`.
      xdg.configFile."pi/agent/models.json" = lib.mkIf (providers != {}) {
        text = builtins.toJSON {
          providers = lib.mapAttrs (id: p:
            {
              apiKey = "!cat ${p.apiKeyFile}";
              models = roleModels id p.prefix;
            }
            // (
              if p.apis.anthropic != null
              then {
                baseUrl = p.apis.anthropic;
                api = "anthropic-messages";
              }
              else {
                baseUrl = p.apis.openai-chat;
                api = "openai-completions";
              }
            ))
          providers;
        };
      };
    };
  };
}
