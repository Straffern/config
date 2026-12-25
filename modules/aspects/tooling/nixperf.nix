# nixperf lints Nix for evaluation-performance pitfalls; tooling/dev-shell.nix ships it too.
# PERF078: the remaining separate nixpkgs pins are intentional (binary caches, newer toolchains).
# PERF079: wrappers are applied per `pkgs`, so the parameterized imports cannot be shared.
{
  inputs,
  self,
  ...
}: {
  flake-file.inputs.nixperf = {
    url = "github:ryantm/nixperf";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.tooling.nixperf.flake-parts = {pkgs, ...}: {
    checks.nixperf = pkgs.runCommand "nixperf-lint" {} ''
      ${inputs.nixperf.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/nixperf lint -fail-on warning -disable PERF078,PERF079 ${self} && touch $out
    '';
  };
}
