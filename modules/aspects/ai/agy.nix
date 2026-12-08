_: {
  # Antigravity CLI. Opt-in: not in the default harness set, so a host or home includes
  # den.aspects.ai.agy explicitly. agy defaults to $HOME/.gemini; the wrapper moves its whole state tree
  # under XDG with the undocumented --gemini_dir flag.
  den.aspects.ai.agy = {
    homeManager = {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }: let
      root = "${config.xdg.configHome}/antigravity";
      # --gemini_dir is undocumented: the build fails if an upstream bump drops it, rather than letting
      # agy fall back to ~/.gemini.
      agy = (import ./_wrap.nix) {inherit pkgs;} {
        name = "agy";
        pkg = inputs'.llm-agents.packages.antigravity-cli;
        args = ["--gemini_dir=${root}"];
        requires = ["gemini_dir" "Path where Gemini files are stored"];
      };
    in {
      # Login directory the cliproxy server reads: shared mode binds it onto agy's fixed $HOME/.gemini path.
      options.dotfiles.ai.agy.loginDir = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = "${root}/antigravity-cli";
        description = "agy's login directory, holding antigravity-oauth-token.";
      };

      config.home.packages = [agy];
    };
  };
}
