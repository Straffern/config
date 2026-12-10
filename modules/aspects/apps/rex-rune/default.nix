# Rex Rune: unofficial native Linux client for Rex. Attaches to existing Rex servers only.
# The input keeps its own nixpkgs pin: it needs newer Rust/Zig. The local patch makes the build
# miss the rex-rune cache, so Rex Rune builds from source.
# The patch rereads imported themes on SIGUSR2; Noctalia's ghostty post_hook sends it, so a
# chrome theme of `ghostty:noctalia` follows the wallpaper.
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
      home.packages = [
        (inputs.rex-rune.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
          patches = (old.patches or []) ++ [./_patches/reload-theme-on-sigusr2.patch];
        }))
      ];
      # tmux-style keys: C-Space prefix, then p/w/r/m/y/s tables. Rex Rune never writes this file.
      xdg.configFile."rex-rune/shortcuts.json".source = config.lib.mutableSources.source ./_config/shortcuts.json;
    };
  };
}
