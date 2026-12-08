{
  den,
  inputs,
  lib,
  ...
}: let
  packs = import ./_packs.nix;
in {
  flake-file.inputs =
    lib.mapAttrs (_: pack: {
      inherit (pack) url;
      flake = false;
    })
    packs;

  # Every pack's skills are linked into each root the harnesses scan (dotfiles.ai.skillRoots). A pack
  # may build a skill before linking (overrides) and contribute rule files (rules).
  den.aspects.ai.skills = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      writable = import ../_writable.nix {inherit config lib;};
      inherit (config.dotfiles.ai) skillRoots ruleDirs;
      skillSources = lib.concatMap (pack: let
        dir = "${inputs.${pack}}/skills";
        overrides = packs.${pack}.overrides or {};
      in
        lib.mapAttrsToList (skill: _: {
          inherit skill;
          source = (overrides.${skill} or (_: src: src)) pkgs "${dir}/${skill}";
        }) (lib.filterAttrs (_: type: type == "directory") (builtins.readDir dir))) (lib.attrNames packs);
      names = map (s: s.skill) skillSources;
      rules = lib.concatMapAttrs (_: pack: pack.rules or {}) packs;
    in
      lib.mkMerge [
        {
          dotfiles.ai.skillRoots = [".agents/skills"];
          home.file = lib.throwIf (names != lib.unique names) "ai.skills: two packs ship a skill with the same name" (lib.listToAttrs (lib.concatMap ({
            skill,
            source,
          }:
            map (root: {
              name = "${root}/${skill}";
              value.source = source;
            })
            skillRoots)
          skillSources));
        }
        (let
          roots = [".agents"] ++ ruleDirs;
          ruleFiles = lib.listToAttrs (lib.concatMap (root:
            lib.mapAttrsToList (name: src: {
              name = "${root}/${name}";
              value = src;
            })
            rules)
          roots);
        in
          writable "ai-rules" ruleFiles)
      ];
  };
}
