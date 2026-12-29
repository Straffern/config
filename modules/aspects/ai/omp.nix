{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.omp-role-routing = {
    url = "github:Straffern/omp-role-routing";
    flake = false;
  };

  den.aspects.ai.omp = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }: let
      roles = pkgs.writeText "omp-roles.json" (builtins.toJSON (removeAttrs config.dotfiles.ai.roles ["codex"]));
      # omp speaks OpenAI Chat Completions to custom providers.
      providers = lib.filterAttrs (_: p: p.apis.openai-chat != null) config.dotfiles.ai.providers;
      # omp resolves its config root from PI_CONFIG_DIR (relative to $HOME). PI_CODING_AGENT_DIR would switch
      # it off the XDG layout, so it is unset; the XDG_* defaults make omp use its XDG data, state and cache dirs.
      omp = config.lib.harness.wrap {
        name = "omp";
        pkg = inputs'.llm-agents.packages.omp;
        env = {
          PI_CONFIG_DIR = ".config/omp";
          XDG_DATA_HOME = "$HOME/.local/share";
          XDG_STATE_HOME = "$HOME/.local/state";
          XDG_CACHE_HOME = "$HOME/.cache";
        };
        unset = ["PI_CODING_AGENT_DIR"];
      };
    in
      lib.mkMerge [
        {
          home.packages = [omp];
          dotfiles.ai.pstackFiles.".config/omp/agent/rules/pstack-models.md" = "roles";

          # omp uses its XDG data, state and cache dirs only when they already exist.
          home.activation.ompDirs = lib.hm.dag.entryAfter ["writeBoundary"] ''
            mkdir -p -m 0700 ${lib.escapeShellArgs [
              "${config.xdg.configHome}/omp"
              "${config.xdg.dataHome}/omp"
              "${config.xdg.stateHome}/omp"
              "${config.xdg.cacheHome}/omp"
            ]}
          '';

          xdg.configFile."omp/agent/extensions/role-routing.ts".source = "${inputs.omp-role-routing}/extensions/role-routing.ts";
        }
        {
          # config.yml is a copy so omp's runtime edits (e.g. /model) survive; modelRoles follow
          # dotfiles.ai.roles on every switch. After linkGeneration, which drops an old mutable-mode link.
          home.activation.ompConfig = lib.hm.dag.entryAfter ["linkGeneration"] ''
            f=${config.xdg.configHome}/omp/agent/config.yml
            [ -e "$f" ] || run install -D -m 0644 ${./_data/omp-config.yml} "$f"
            run ${lib.getExe pkgs.yq-go} -i '.modelRoles = load("${roles}")' "$f"
          '';
        }
        (lib.mkIf (providers != {}) {
          home.file.".config/omp/agent/models.yml".source = (pkgs.formats.yaml {}).generate "omp-models.yml" {
            providers =
              # Custom providers list no models without a `models` list or discovery.
              lib.mapAttrs (_: p: {
                baseUrl = p.apis.openai-chat;
                api = "openai-completions";
                apiKey = "!cat ${p.apiKeyFile}";
                discovery.type = "openai-models-list";
              })
              providers
              # CLIProxyAPI also speaks Anthropic Messages, which keeps Claude's prompt caching and thinking.
              // lib.optionalAttrs (providers ? cliproxy && providers.cliproxy.apis.anthropic != null) {
                cliproxy-claude = {
                  baseUrl = providers.cliproxy.apis.anthropic;
                  api = "anthropic-messages";
                  apiKey = "!cat ${providers.cliproxy.apiKeyFile}";
                  discovery.type = "openai-models-list";
                };
              };
          };
        })
      ];
  };
}
