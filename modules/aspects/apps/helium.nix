{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.helium-browser = {
    url = "github:oxcl/nix-flake-helium-browser";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.apps.helium.nixos.systemd.tmpfiles.rules = [
    # Keep long-running browsers reachable when /tmp is cleaned.
    "x /tmp/org.chromium.Chromium.*/SingletonCookie - - - -"
    # Users may write managed policy so Noctalia can set BrowserThemeColor, as Omarchy does.
    # Chromium enforces policy dir ownership only for snaps.
    "d /etc/chromium/policies/managed 0775 root users -"
  ];

  den.aspects.apps.helium.homeManager = {
    lib,
    host,
    pkgs,
    ...
  }: {
    imports = [inputs.helium-browser.homeModules.default];
    config = let
      # wrapGAppsHook uses a C wrapper, so shell parameter expansion becomes a
      # literal browser target. Use the platform-neutral Chromium flag directly.
      helium =
        inputs.helium-browser.packages.${pkgs.stdenv.hostPlatform.system}.helium.overrideAttrs
        (old: {
          preFixup =
            builtins.replaceStrings
            [
              ''--add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto}}"''
            ]
            [
              ''--add-flags "--ozone-platform-hint=auto"''
            ]
            old.preFixup;
        });
    in
      lib.mkMerge [
        {
          programs.helium = {
            enable = true;
            package = helium;
          };
        }
        (lib.optionalAttrs (host.hasAspect den.aspects.platform.impermanence) {
          home.persistence."/persist".directories = [
            ".config/helium"
            ".cache/helium"
          ];
        })
      ];
  };
}
