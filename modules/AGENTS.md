# Modules knowledge base

`modules/` is the Den aspect/entity tree. Aspects own one concern and compose
through explicit `includes`; entities select the aspects that apply to a host
or integrated user. Native NixOS and Home Manager options are the public
configuration interface.

## Structure

- `aspects/cli/` — shells, editors, multiplexers, terminals, and tools.
- `aspects/desktop/` — graphical environment and desktop services.
- `aspects/platform/`, `security/`, `hardware/`, and `network/` — system
  foundations.
- `aspects/profiles/` — thin composition aspects: `common`, `desktop`,
  `server`, `development`, `development-core`, `gaming`, `kubernetes`, and
  `standalone-server`.
- `aspects/services/` — service aspects.
- `entities/hosts/` — `frostmourne`, `palantir`, and `sonic` host entities.
- `entities/homes/` — standalone Home Manager homes (`alex`, `alex@gronkilous`),
  all built from `profiles.standalone-server`.
- `_` directories — subordinate expressions/assets owned by their parent
  aspect; they have no independent export semantics.

## Where to look

| Task | Location |
| --- | --- |
| Add a capability | `modules/aspects/<concern>/` |
| Add a host | `modules/entities/hosts/` |
| Add a standalone home | `modules/entities/homes/` |
| Add integrated Alex configuration | the Palantir or Sonic host entity |
| Add a profile | `modules/aspects/profiles/` |
| Add a colocated package | the owning aspect's `_package/` |
| Add secret wiring | the owning service/security aspect |

## Conventions

Keep aspects narrow and use native option paths. One aspect represents one
concern and may expose multiple class outputs such as `nixos` and
`homeManager`; do not split aspect identities merely by output class. Compute
alternate-input or custom packages as lexical values and pass them explicitly
to the consuming option; do not mutate the shared package set to create aliases.
Use ordinary `pkgs.callPackage` for local `_package` expressions.

The entity system is only `x86_64-linux`. Home Manager is integrated for Alex
on Palantir and Sonic. Frostmourne declares Alex and Niko as home-less Den
users (`classes = ["user"]`). The only standalone Home Manager outputs are
`homeConfigurations` `alex` (declared as `alex@server`) and `alex@gronkilous`. Their hosts are declared in `den.hosts` with `class = "external"`, so `host` is a full Den host entity (`hasAspect`, `sopsDir`) without emitting a NixOS configuration.

## Anti-patterns

- Do not add an implicit output contract based on a directory name.
- Do not publish alternate output families.
- Do not hardcode user paths; use `config.home.homeDirectory` where applicable.
- Do not inline secrets or print decrypted values.
- Do not modify the generated root `flake.nix` by hand; update declaration
  aspects and run `nix run .#write-flake`.
