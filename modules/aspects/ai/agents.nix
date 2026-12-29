{den, ...}: {
  # ~/.agents is one link to ai/_agents: AGENTS.md and the skills. Immutable mode links a store copy with the
  # poteto-mode build fix-up and the generated pstack-models.md; mutable mode links the checkout, and so do the
  # per-skill links into each skill root. Third-party provenance lives in ai/_licenses/, outside the linked tree.
  # Each skill root gets one link per skill, from the tree or contributed through dotfiles.ai.skills, into the same tree.
  # pstack-models.md files are rendered from dotfiles.ai.pstack and written over on every switch.
  den.aspects.ai.agents = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      inherit (config.dotfiles.ai) skillRoots roles;
      inherit (lib) concatStringsSep splitString tail unique;
      # `roles`: omp `@role`s that omp-role-routing resolves. `models`: the model ids behind them.
      pstackFile = kind:
        pkgs.writeText "pstack-models-${kind}.md" (lib.concatLines ([
            "---"
            "description: pstack per-role model choices"
            "alwaysApply: true"
            "---"
          ]
          ++ lib.optionals (kind == "roles") [
            "# Each value is an omp model role. Pass it verbatim as the subagent `model` (e.g. `model: \"@slow\"`); omp-role-routing resolves it."
            "# /setup-pstack in omp: the models behind these roles are chosen in /model → Roles."
          ]
          ++ ["# defaults: 3"]
          ++ lib.mapAttrsToList (setting: rs: "${setting}: ${concatStringsSep ", " (unique (map (r:
            if kind == "roles"
            then "@${r}"
            else concatStringsSep "/" (tail (splitString "/" roles.${r})))
          rs))}")
          config.dotfiles.ai.pstack));
      treeSkills = builtins.mapAttrs (skill: _: ./_agents/skills + "/${skill}") (lib.filterAttrs (_: type: type == "directory") (builtins.readDir ./_agents/skills));
      skills = treeSkills // config.dotfiles.ai.skills;
      commander = pkgs.fetchurl {
        url = "https://registry.npmjs.org/commander/-/commander-14.0.0.tgz";
        hash = "sha512-2uM9rYjPvyq39NwLRqaiLtWHyDC1FvryJDa2ATTVims5YAS4PupsEQsDvP14FqhFr0P49CYDugi59xaxJlTXRA==";
      };
      agents = pkgs.runCommand "agents" {} ''
        cp -r ${./_agents} $out
        chmod -R u+w $out
        ${lib.concatLines (lib.mapAttrsToList (skill: path: "cp -r ${path} $out/skills/${skill}") config.dotfiles.ai.skills)}
        cp ${pstackFile "models"} $out/pstack-models.md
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
        {
          # Copies, so /setup-pstack can edit them until the next switch. After linkGeneration, which drops old links.
          home.activation.pstackModels = lib.hm.dag.entryAfter ["linkGeneration"] (lib.concatLines (lib.mapAttrsToList (rel: kind: ''
              run rm -f "$HOME/${rel}"
              run install -D -m 0644 ${pstackFile kind} "$HOME/${rel}"
            '')
            config.dotfiles.ai.pstackFiles));
        }
      ];
  };
}
