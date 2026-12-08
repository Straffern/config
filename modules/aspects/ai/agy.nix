_: {
  # Antigravity CLI. Opt-in: not in the default harness set, so a host or home includes
  # den.aspects.ai.agy explicitly. agy hard-codes $HOME/.gemini, so no HOME override is applied.
  den.aspects.ai.agy = {
    homeManager = {
      config,
      inputs',
      lib,
      ...
    }: {
      # agy hard-codes $HOME/.gemini: the cliproxy server reads this path to share the signed-in login.
      options.dotfiles.ai.agy.loginDir = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = "${config.home.homeDirectory}/.gemini/antigravity-cli";
        description = "agy's login directory, holding antigravity-oauth-token.";
      };

      config.home.packages = [inputs'.llm-agents.packages.antigravity-cli];
    };
  };
}
