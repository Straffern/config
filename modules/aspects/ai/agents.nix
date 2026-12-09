{den, ...}: {
  # ~/.agents is one link to ai/_agents: AGENTS.md, pstack-models.md and the skills. Immutable mode links a
  # store copy with the poteto-mode build fix-up applied; mutable mode links the checkout, and so do the per-skill
  # links into each skill root. Third-party provenance lives in ai/_licenses/, outside the linked tree.
  # Each skill root gets one link per skill, from the tree or contributed through dotfiles.ai.skills, into the same tree. Rule files are copied into the rule dirs.
  den.aspects.ai.agents = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      writable = import ./_writable.nix {inherit config lib;};
      inherit (config.dotfiles.ai) skillRoots ruleDirs;
      treeSkills = lib.genAttrs (lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir ./_agents/skills))) (skill: ./_agents/skills + "/${skill}");
      skills = treeSkills // config.dotfiles.ai.skills;
      commander = pkgs.fetchurl {
        url = "https://registry.npmjs.org/commander/-/commander-14.0.0.tgz";
        hash = "sha512-2uM9rYjPvyq39NwLRqaiLtWHyDC1FvryJDa2ATTVims5YAS4PupsEQsDvP14FqhFr0P49CYDugi59xaxJlTXRA==";
      };
      agents = pkgs.runCommand "agents" {} ''
        cp -r ${./_agents} $out
        chmod -R u+w $out
        ${lib.concatLines (lib.mapAttrsToList (skill: path: "cp -r ${path} $out/skills/${skill}") config.dotfiles.ai.skills)}
        # Build fix-up for one skill: poteto-mode's launcher runs `bun install` in its own directory on first
        # use, which fails on the read-only store. Ship the installed tree with the install key its bootstrap checks.
        scripts=$out/skills/poteto-mode/scripts
        mkdir -p $scripts/node_modules/commander
        tar -xzf ${commander} -C $scripts/node_modules/commander --strip-components=1
        { cat $scripts/package.json; printf '\0'; cat $scripts/bun.lock; } | sha256sum | cut -d' ' -f1 > $scripts/node_modules/.poteto-mode-tools-install-key
      '';
    in
      lib.mkMerge [
        {
          home.file =
            {
              ".agents".source = config.lib.mutableSources.built ./_agents agents;
            }
            // lib.listToAttrs (lib.concatMap (root:
              lib.mapAttrsToList (skill: path: {
                name = "${root}/${skill}";
                value.source = config.lib.mutableSources.built path "${agents}/skills/${skill}";
              })
              skills)
            skillRoots);
        }
        (writable "ai-rules" (lib.listToAttrs (map (root: {
            name = "${root}/pstack-models.md";
            value = ./_agents/pstack-models.md;
          })
          ruleDirs)))
      ];
  };
}
