_: {
  den.aspects.tooling.dev-shell = {
    flake-parts = {
      inputs',
      pkgs,
      ...
    }: {
      devShells.default = pkgs.mkShell {
        NIX_CONFIG = "extra-experimental-features = nix-command flakes";
        packages = [
          pkgs.nh
          inputs'.nixos-anywhere.packages.nixos-anywhere
          inputs'.deploy-rs.packages.default
          pkgs.nixd
          inputs'.nixperf.packages.default
          pkgs.statix
          pkgs.deadnix
          pkgs.alejandra
          pkgs.git
          pkgs.sops
          pkgs.ssh-to-age
          pkgs.age
        ];
      };
    };
  };

  flake-file.inputs.nixos-anywhere = {
    url = "github:numtide/nixos-anywhere";
    inputs.nixpkgs.follows = "nixpkgs";
    inputs.nixos-stable.follows = "nixpkgs";
    inputs.disko.follows = "disko";
  };
}
