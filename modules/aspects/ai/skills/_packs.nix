{
  pstack = {
    url = "github:backnotprop/pstack";
    # Skills a pack builds before linking: pkgs -> source path -> derivation.
    overrides = {
      # poteto-mode's launcher runs `bun install` inside its own directory on first use, which fails on
      # the read-only store. Ship the installed tree with the install key its bootstrap checks.
      poteto-mode = pkgs: src: let
        commander = pkgs.fetchurl {
          url = "https://registry.npmjs.org/commander/-/commander-14.0.0.tgz";
          hash = "sha512-2uM9rYjPvyq39NwLRqaiLtWHyDC1FvryJDa2ATTVims5YAS4PupsEQsDvP14FqhFr0P49CYDugi59xaxJlTXRA==";
        };
      in
        pkgs.runCommand "poteto-mode" {} ''
          cp -r ${src} $out
          chmod -R u+w $out
          scripts=$out/scripts
          mkdir -p $scripts/node_modules/commander
          tar -xzf ${commander} -C $scripts/node_modules/commander --strip-components=1
          { cat $scripts/package.json; printf '\0'; cat $scripts/bun.lock; } | sha256sum | cut -d' ' -f1 > $scripts/node_modules/.poteto-mode-tools-install-key
        '';
    };
    # Rule files the pack contributes, linked into .agents and every rule dir.
    rules = {
      "pstack-models.md" = ../_data/pstack-models.md;
    };
  };
}
