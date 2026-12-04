# Domain glossary

NixOS dotfiles for three hosts — `frostmourne`, `palantir`, and `sonic` — on one Den entity system, `x86_64-linux`. Home Manager is host-integrated for Alex on Palantir and Sonic. Frostmourne declares Alex and Niko as home-less Den users. Standalone homes `alex` and `alex@gronkilous` are emitted as `homeConfigurations`.

## Entities and selection

- **host entity** — a `den.hosts.<system>.<name>` record: identity, deployment metadata, VM smoke eligibility, and the host aspect’s `includes` / `provides`.
- **user entity** — a person on a host. Identity aspects own SSH keys and person facts, not runtime groups.
- **aspect** — one concern with class payloads (`nixos`, `homeManager`, `user`, `packages`, `flake-parts`). Selection is `includes`; native NixOS/Home Manager options are the configuration interface.
- **profile** — a thin include-only aspect (`profiles.desktop`, `profiles.development`, …). Profiles do not own class configuration.
- **class** — a module system a payload is written for. Callers include whole aspects; they do not import another aspect’s class payload.
- **policy** — topology or routing. This repository adds none beyond package/output routing already in `modules/output-routing.nix`.
- **quirk / pipe** — structured data collected from selected aspects. `vmSmoke` is the quirk that carries VM probes and their VM-only fixture modules.

## Hosts

- **Sonic** — Framework laptop, graphical Niri and Hyprland sessions with one desktop shell on both (currently Noctalia). Selects `profiles.desktop` and `profiles.development` plus machine-specific concerns. The shell is selected directly: `desktop.noctalia` or `desktop.dms`, never both. Discord, Shotwell, Helium, and Slack are direct host includes; `services.omniroute-tunnel` forwards `127.0.0.1:20128` to Palantir over Tailscale rather than running a second OmniRoute instance. Brave, gamedev, and video application bundles are absent.
- **Palantir** — bare headless VPS dev box, reached over Tailscale with public SSH behind fail2ban. Selects `profiles.server`, the lean headless set shared with Frostmourne: no avahi, NetworkManager, or remote storage clients; systemd-networkd DHCP with LLMNR and mDNS off. Alex gets `profiles.development-core` and omp, without tmux: `services.rex` is the multiplexer. `services.tern-remote` runs a mutable `~/.local/share/tern` install as `tern remote serve --user`, UDP 8376 open on `tailscale0` only. `services.omniroute` runs the single OmniRoute + `codex app-server` instance in Podman on `127.0.0.1:20128`, with `services.omniroute-tunnel` accepting the shared restricted SSH tunnel key from Sonic and standalone servers. `services.romm` runs RomM + MariaDB in Podman on `127.0.0.1:8080`, published via Tailscale Funnel on `https://palantir.<tailnet>.ts.net:8443`; library at `/var/lib/romm/library/{roms,bios}/<platform>` (uid 1000 = alex). Sonic's `romm-add` (`cli.romm-add`) sorts ROMs into those platform folders with igir and rsyncs them in; RomM rescans on file changes.
- **standalone server homes** — `profiles.standalone-server`, applied by every home in `modules/entities/homes` to servers whose NixOS config lives elsewhere. `alex@gronkilous` is the Gronkilous build server; `alex` (declared as `alex@server`) is the generic one for any other machine. They hold zsh (with eza, bat and fzf), git, jj, gh, ssh, sops, and `programs.home-manager`, switched with `home-manager switch --flake github:Straffern/config/master` and no system rebuild: without `#name`, home-manager picks `$USER@$(hostname)`, else `$USER`. A daily `home-manager-auto-upgrade` user timer runs that same switch from `repository.flake` (`modules/repository.nix`), so no local clone is needed. Each server's own `~/.ssh/id_ed25519`, generated there and never copied off, logs in to GitHub, signs git and jj commits, and decrypts SOPS directly via `sops.age.sshKeyFile` (no `ssh-to-age` conversion): `secrets/homes/standalone-server.yaml` renders `~/.config/gh/hosts.yml` from `gh_token`, and `secrets/shared/omniroute.yaml`, shared with Sonic, supplies `palantir_omniroute_host` + `omniroute_tunnel_key` to `services.omniroute-tunnel`; `AddKeysToAgent` is off so it never lands in Sonic's forwarded agent. Same `agent.sock` forwarded-agent setup as Palantir. `services.rex-user` runs a personal `systemd --user` Rex server on both the private Unix socket (`ssh://`) and an embedded user-level Tailscale node named after the machine (systemd `%l`, so `<hostname>.<tailnet>.ts.net`), sharing the server `init.lua`; Rex is the multiplexer, so tmux is absent. Tools match Sonic: starship, zoxide, direnv with nix-direnv, television, Neovim.
- **Frostmourne** — k3s node, two home-less users. Selects `profiles.kubernetes`: `profiles.server` plus k3s and the NFS/iSCSI client tools.

## Keys and secrets

- **server key** — `~/.ssh/id_ed25519`, on Sonic only. Logs in to every host (authorized by the `alex` identity aspect) and is the human SOPS identity (`alex_ssh`). It asks for its passphrase on each use: never auto-added to the agent, no SSH control master. It stays registered on GitHub for login and signing, but ssh offers only the GitHub key there (`IdentitiesOnly`) and git signs with the GitHub key.
- **GitHub key** — `~/.ssh/github`, passphrase-protected, on Sonic. GitHub login and commit signing. `ssh-unlock`, or the first GitHub connection from a terminal (`AddKeysToAgent yes`), loads it into Sonic's agent once per login; the agent keeps identities without a lifetime. Until then agents on Sonic can't reach GitHub or sign, `git commit` asks for the passphrase per commit, and `jj git push` fails.
- **Palantir's GitHub key** — a separate passphrase-free `~/.ssh/github`, generated on Palantir and never copied off it, registered on GitHub as `github (palantir)`. Same path as Sonic's, so the shared ssh, git and jj config uses it; git signs with the private key file (`user.signingkey`), and `AddKeysToAgent` is off there so it never lands in a forwarded agent. T3 and other agents reach GitHub and sign while Alex is disconnected. `~/.ssh/github.pub` is its Home Manager-managed public half.
- **Palantir's agent** — `cli.ssh-forwarded-agent`, shared with the standalone server homes. Login shells, tmux and user services use `~/.ssh/agent.sock`; `~/.ssh/rc` points it at each terminal login's forwarded agent (logins without a tty leave it), so panes survive reconnects. Palantir runs no ssh-agent of its own.
- **signing** — on by default everywhere, so agents sign too: a signature means "from Alex's machines", not "typed by Alex". `git commit` signs; jj signs your unsigned commits at `jj git push` (`git.sign-on-push`, `behavior = "drop"`). `git commit --no-gpg-sign` is the escape hatch on Sonic while the key is locked.
- **host secrets** — `secrets/hosts/*.yaml` and `secrets/suites/*.yaml`, encrypted to the host key and the server key only.
- **home secrets** — `secrets/homes/<host>.yaml`, decrypted by Home Manager at login with the passphrase-free `~/.config/sops/age/home-manager.txt`. They hold only values the user's processes read anyway; anything root-only belongs in host secrets.

## Mutable sources and desktop shells

- `mutable on|off|status` switches Neovim Lua, AI-harness instructions, and Noctalia's config, Settings overrides, and compositor fragments between the integrated Home Manager generation's store files and links into `~/.dotfiles`. The mode flag lives under XDG state; the Home Manager system service restores the mutable child after a rebuild.
- The Hyprland `hyprland.lua` entry config links to the repo and requires `hypr/shell.lua`, which the selected shell aspect provides. Under Niri, the shell aspect owns `niri/config.kdl` and includes Home Manager's `niri/hm.kdl`.
- DMS owns writable compositor fragments under `niri/dms/` and `hypr/dms/`; its entry fragments always link to repo files. DMS starts under `graphical-session.target` only when the desktop is Niri or Hyprland, not gamescope; Noctalia follows the same rule.
- Noctalia renders terminal, GTK/Qt, and compositor colors through templates whose outputs Home Manager configs include. Noctalia Greeter preselects Hyprland when the host includes it.

## VM smoke

- **eligibility** — host-schema fields: `enable`, `skipReason`, `loginUser`, `sessionCommand`, resources, `allowedKernelErrors`.
- **host override** — a VM-only adapter that is truly host-private (for example Sonic’s virtio-gpu vs physical AMD).
- **aspect fixture** — a `vmSmoke` descriptor `module` owned by the aspect under test. Descriptor modules may read `vmSmoke` from NixOS `specialArgs` (the typed session contract: `loginUser`, `sessionCommand`, …).
- **producer** — `tooling.vm-smoke` maps eligible hosts to `checks.vm-smoke-<host>`. Instantiation still reuses the generated NixOS module list because `host.mainModule` omits Den’s host-instantiation effects (integrated Home Manager).

## Outputs

- **public packages** — the `packages` class of aspects included by `outputs.public-packages`. That aspect is the allowlist; `packages-to-flake-parts` consumes it. Tooling/check aspects stay on `den.schema.flake-parts.includes` beside it.
- **deployment** — host-schema `deployment.*` projected to `flake.deploy.nodes` for every host system that has enabled nodes. Palantir and Frostmourne are the remote deploy targets; Sonic may still declare a node.