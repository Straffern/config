{
  den,
  lib,
  ...
}: let
  # The llm-agents package behind each AI harness aspect.
  harnessPackages = {
    agy = "antigravity-cli";
    autolith = "autolith";
    claude-code = "claude-code";
    codex = "codex";
    omp = "omp";
    opencode = "opencode2";
    pi = "pi";
  };
in {
  # Bumps the llm-agents input and reports every harness at the new pin, checking numtide's cache has it
  # (a miss means a source build, so the bump is not worth merging). A failed or interrupted run restores flake.lock.
  den.aspects.tooling.update-agents = {
    flake-parts = {
      pkgs,
      inputs',
      ...
    }: let
      # Packages of the harnesses that some host or home in the registry enables.
      entities = lib.attrValues den.hosts.x86_64-linux ++ lib.attrValues den.homes.x86_64-linux;
      packages = lib.unique (lib.attrValues (lib.filterAttrs (name: _: lib.any (e: e.hasAspect den.aspects.ai.${name}) entities) harnessPackages));
      update = pkgs.writeShellApplication {
        name = "update-agents";
        runtimeInputs = [pkgs.coreutils pkgs.nix pkgs.jq];
        text = ''
          [ -f flake.nix ] || {
            echo "update-agents: run from the repository root" >&2
            exit 2
          }

          backup=$(mktemp)
          cp flake.lock "$backup"
          complete=0
          trap 'if [ "$complete" = 0 ]; then cp "$backup" flake.lock; echo "update-agents: flake.lock restored" >&2; fi; rm -f "$backup"' EXIT
          trap 'exit 130' INT TERM

          nix flake update llm-agents
          rev=$(nix flake metadata --json | jq -r '.locks.nodes["llm-agents"].locked.rev')
          echo "update-agents: llm-agents at $rev"
          paths=$(nix eval --json "path:.#legacyPackages.x86_64-linux.update-agents-paths")

          status=0
          missed=
          for pkg in ${lib.escapeShellArgs packages}; do
            version=$(nix eval --raw "github:numtide/llm-agents.nix/$rev#packages.x86_64-linux.$pkg.version")
            path=$(jq -r --arg p "$pkg" '.[$p]' <<< "$paths")
            if nix path-info --store https://cache.numtide.com "$path" >/dev/null 2>&1; then
              cached=cached
            else
              cached=MISS
              status=1
              missed="$missed $pkg"
            fi
            echo "update-agents: $pkg $version $cached"
          done
          if [ "$status" != 0 ]; then
            echo "update-agents: no numtide cache hit for:$missed" >&2
            exit "$status"
          fi
          complete=1
        '';
      };
    in {
      legacyPackages.update-agents-paths = lib.genAttrs packages (pkg: inputs'.llm-agents.packages.${pkg}.outPath);
      apps.update-agents = {
        type = "app";
        program = pkgs.lib.getExe update;
      };
    };
  };
}
