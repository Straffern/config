# Rex Rune: unofficial native Linux client for Rex. Attaches to existing Rex servers only.
# The input keeps its own nixpkgs pin: it needs newer Rust/Zig, and the rex-rune cache
# only hits with that pin.
{inputs, ...}: {
  flake-file.inputs.rex-rune.url = "github:shuv1337/rex-rune";

  den.aspects.apps.rex-rune = {
    nixos.nix.settings = {
      substituters = ["https://rex-rune.cachix.org"];
      trusted-public-keys = ["rex-rune.cachix.org-1:a4YAUumUdnqntmKL5x1x7tg5v6JQ7Th2S8oBIZlO71E="];
    };
    homeManager = {
      config,
      pkgs,
      ...
    }: {
      home.packages = [inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.default];
      # tmux-style keys: C-Space prefix, then p/w/r/m/y/s tables. Rex Rune never writes this file.
      xdg.configFile."rex-rune/shortcuts.json".source = config.lib.mutableSources.source ./_config/shortcuts.json;
    };
  };
}
