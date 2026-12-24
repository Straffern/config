{den, ...}: {
  den.aspects.ai.claude-code.homeManager = {
    config,
    lib,
    pkgs,
    inputs',
    ...
  }: let
    dir = "${config.xdg.configHome}/claude";
    claude = (import ./_wrap.nix) {inherit pkgs;} {
      name = "claude";
      pkg = inputs'.llm-agents.packages.claude-code;
      env.CLAUDE_CONFIG_DIR = dir;
    };
    # `claude-<id>` runs claude against an Anthropic-speaking provider through a settings file.
    # Plain `claude` keeps its own login.
    providers = lib.filterAttrs (_: p: p.apis.anthropic != null) config.dotfiles.ai.providers;
    # The default role's model, when it is one of this provider's Claude models (omp's `<id>-claude`).
    defaultModel = id: let
      parts = lib.splitString "/" config.dotfiles.ai.roles.default;
    in
      lib.optionalAttrs (lib.head parts == "${id}-claude") {model = lib.concatStringsSep "/" (lib.tail parts);};
    providerWrapper = id: p: let
      settings = pkgs.writeText "claude-${id}-settings.json" (builtins.toJSON ({
          apiKeyHelper = "cat ${p.apiKeyFile}";
          env = {
            ANTHROPIC_BASE_URL = p.apis.anthropic;
            CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY = "1";
          };
        }
        // defaultModel id));
    in
      pkgs.writeShellScriptBin "claude-${id}" ''exec ${claude}/bin/claude --settings ${settings} "$@"'';
  in {
    home.sessionVariables.CLAUDE_CONFIG_DIR = dir;
    dotfiles.ai.skillRoots = [".config/claude/skills"];
    dotfiles.ai.pstackFiles.".config/claude/rules/pstack-models.md" = "models";
    home.packages = [claude] ++ lib.mapAttrsToList providerWrapper providers;
  };
}
