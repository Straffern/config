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
      writable = import ./_writable.nix {inherit config lib;};
      # omp speaks OpenAI Chat Completions to custom providers.
      providers = lib.filterAttrs (_: p: p.apis.openai-chat != null) config.dotfiles.ai.providers;
    in
      lib.mkMerge [
        {
          home.packages = [(import ./_packages.nix {inherit inputs' pkgs;}).omp];
          dotfiles.ai.ruleDirs = [".config/omp/agent/rules"];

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
        (writable "omp-config" {
          ".config/omp/agent/config.yml" = ./_data/omp-config.yml;
        })
        {
          # The copied config.yml keeps omp's runtime edits; modelRoles follow the repo on every switch.
          # A symlinked (mutable) config.yml already is the repo copy.
          home.activation.ompModelRoles = lib.hm.dag.entryAfter ["writeBoundary" "omp-config"] ''
            f=${config.xdg.configHome}/omp/agent/config.yml
            if [ -f "$f" ] && [ ! -L "$f" ]; then
              run ${lib.getExe pkgs.yq-go} -i '.modelRoles = load("${./_data/omp-config.yml}").modelRoles' "$f"
            fi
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
