{
  den,
  inputs,
  config,
  ...
}: let
  inherit (config.repository) flake;
in {
  den.hosts.x86_64-linux.palantir.users.alex = {
    # Home Manager age key (security/sops.nix): home secrets such as supermaven decrypt with it, not the host key.
    sopsRecipient = "age1mhhyxs2lc9zunayk7qrunueympueysy5x80zqltjgr0ynud0vaus7pznc4";
  };

  den.hosts.x86_64-linux.palantir = {
    sopsRecipient = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBzoDrRqVUTZ22qCTAh9aIWr6QTPMPzgIj5PviwFRzOC";
    deployment = {
      enable = true;
      sshUser = "alex";
      activationTimeout = 600;
      confirmTimeout = 60;
    };

    vmSmoke = {
      allowedKernelErrors = [
        "kvm_intel: VMX not supported by CPU 0"
        "kvm_intel: VMX not supported by CPU 1"
      ];
    };
  };

  den.aspects.palantir = {
    includes = [
      den.aspects.profiles.server
      den.aspects.services.rex
      den.aspects.services.tern.remote
      # Adding or removing a gateway needs a Palantir deploy, consumer rebuilds, and one-time provider sign-ins.
      den.aspects.services.ai-gateway.cliproxy
      den.aspects.services.romm
      den.aspects.platform.user-limits
      den.aspects.services.cache-reclaim
      den.aspects.virtualization.podman
      den.aspects.platform.nix-ld
      den.aspects.platform.nh
      den.aspects.platform.boot-grub
      den.aspects.services.robomp-funnel
    ];
    # The gateway listens on this host's loopback already: its users reach it without a tunnel.
    excludes = [den.aspects.services.ai-gateway.client-tunnel];

    provides.alex = {
      includes = [
        den.aspects.profiles.development-core
        den.aspects.cli.ssh-forwarded-agent
        den.aspects.ai.agy
        den.aspects.ai.goose
        den.aspects.services.ai-gateway.client
      ];
      homeManager = {
        config,
        lib,
        ...
      }: {
        programs.zsh.sessionVariables.PATH = "$HOME/.local/bin:${config.xdg.cacheHome}/.bun/bin:$HOME/.npm-global/bin:$PATH";
        # Palantir's own GitHub key: ~/.ssh/github is generated here, passphrase-free and never leaves
        # the host, so T3 and other agents reach GitHub and sign while Alex is disconnected. Git
        # signs with the private key file because no agent holds it.
        home.file.".ssh/github.pub".text = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF+IwHs/v4N9J/usNHCA49toWB+GSWD+E0W3SxGbvETQ alex@flensborg.dev github palantir\n";
        programs.git.settings.user.signingkey = lib.mkForce "~/.ssh/github";
        # Keep the key out of whichever agent sonic forwards.
        programs.ssh.settings."github.com".AddKeysToAgent = lib.mkForce "no";
      };
    };

    nixos = {pkgs, ...}: {
      imports = [
        inputs.disko.nixosModules.disko
        ./_/disko.nix
        ./_/hardware-configuration.nix
      ];
      # Headless Chromium (Playwright) aborts in Skia without /etc/fonts/fonts.conf and at least one
      # font; the server profile disables fontconfig by default.
      fonts.fontconfig.enable = true;
      fonts.packages = [pkgs.liberation_ttf pkgs.dejavu_fonts pkgs.noto-fonts-color-emoji];
      # Shared libraries for T3 Code's bundled Playwright Chromium (`html_preview`, `preview_*`).
      programs.nix-ld.libraries = with pkgs; [
        alsa-lib
        at-spi2-atk
        at-spi2-core
        cairo
        cups
        dbus
        expat
        glib
        libdrm
        libgbm
        libxkbcommon
        nspr
        nss
        pango
        systemd
        xorg.libX11
        xorg.libXcomposite
        xorg.libXdamage
        xorg.libXext
        xorg.libXfixes
        xorg.libXrandr
        xorg.libxcb
      ];
      # Moved from the shared podman aspect so only palantir keeps rootful docker socket access.
      virtualisation.podman.dockerSocket.enable = true;
      users.users.alex.extraGroups = ["podman"];
      # Activation moves whatever unmanaged file is in the way of a new link to `<file>.hm-backup` instead of failing.
      home-manager.backupFileExtension = "hm-backup";
      services.journald.settings.Journal.SystemMaxUse = "500M";
      # A client that vanishes without closing (sleep, lost network) leaves its sshd-session alive, and
      # its forwarded agent socket then accepts connections and never answers. ~/.ssh/agent.sock still
      # points at it, so git signing and ssh hang instead of falling back to ~/.ssh/github. Ask the
      # client every 30 s and drop the session after three unanswered probes.
      services.openssh.settings = {
        ClientAliveInterval = 30;
        ClientAliveCountMax = 3;
      };
      # Shared loopback-tunnel public key: permits forwarding to the loopback ports that services on this
      # host declare (the matching private key lives in SOPS).
      services.loopback-tunnel-server.authorizedKeys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP+meqBkqaIuJrkxal6qpz/WNus3EB1vn+8uLEMHBkZP"];
      # Whichever gateway is included above shares this user's harness logins: CLIProxyAPI's agy login and
      # OmniRoute's claude, codex and nix profile mounts.
      services.ai-gateway.loginUser = "alex";
      # 7.6 GiB of RAM: agent dev servers and nix builds otherwise stall T3 threads or hit the OOM killer.
      # zram (priority 5) takes swap first; the disk swapfile (default priority -2) catches overflow.
      zramSwap.enable = true;
      swapDevices = [
        {
          device = "/var/lib/swapfile";
          size = 4096;
        }
      ];
      system.stateVersion = "26.05";
      system.autoUpgrade = {
        enable = true;
        flake = "${flake}#palantir";
        upgrade = false;
      };
      services.robomp = {
        # Off until the GitHub App exists: set app.*, add robomp_app_private_key to the sopsFile.
        enable = false;
        repositories = ["heretask/platform"];
        secrets.sopsFile = ../../../../secrets/palantir/robomp.yaml;
        # RomM owns 127.0.0.1:8080.
        listen.port = 8090;
        bot = {
          login = "heretask-robomp";
          maintainers = ["Straffern"];
        };
        settings = {
          ROBOMP_MAX_CONCURRENCY = 2;
          ROBOMP_PR_REVIEW_ENABLED = false;
          ROBOMP_QUESTION_AUTOCLOSE_ENABLED = false;
        };
      };
      services.cacheReclaim = {
        enable = true;
        # Dry run first: review `journalctl -u cache-reclaim` output before enabling deletion.
        apply = false;
        roots = [
          "/home/alex/.t3/worktrees"
          "/home/alex/.local/share/omp/wt"
        ];
      };
    };
  };
}
