{
  inputs',
  pkgs,
}: let
  wrap = import ./_wrap.nix {inherit pkgs;};
in {
  # omp resolves its config root from PI_CONFIG_DIR (relative to $HOME). PI_CODING_AGENT_DIR would switch
  # it off the XDG layout, so it is unset; the XDG_* defaults make omp use its XDG data, state and cache dirs.
  omp = wrap {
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

  pi = wrap {
    name = "pi";
    pkg = inputs'.llm-agents.packages.pi;
    # pi reads PI_CODING_AGENT_DIR (its config root) rather than PI_CONFIG_DIR.
    env.PI_CODING_AGENT_DIR = "\${XDG_CONFIG_HOME:-$HOME/.config}/pi/agent";
  };
}
