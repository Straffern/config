{den, ...}: let
  lazyjournal = pkgs:
    pkgs.buildGoModule (finalAttrs: {
      pname = "lazyjournal";
      version = "0.8.3";

      src = pkgs.fetchFromGitHub {
        owner = "Lifailon";
        repo = "lazyjournal";
        rev = finalAttrs.version;
        hash = "sha256-fWFj76qaqhTgkI9EepRo88H0HMzzfmCIXgJABAbW9RU=";
      };

      vendorHash = "sha256-Wl8DmEBt1YtTk9QEvWybSWRQm0Lnfd5q3C/wg+gP33g=";
      ldflags = ["-s" "-w"];
      doCheck = false;

      meta = with pkgs.lib; {
        description = "TUI for journalctl, file system logs, Docker and Podman containers";
        homepage = "https://github.com/Lifailon/lazyjournal";
        license = licenses.mit;
        mainProgram = "lazyjournal";
      };
    });
in {
  den.aspects.cli.lazyjournal = {
    homeManager = {pkgs, ...}: {
      home.packages = [(lazyjournal pkgs)];
    };
    packages = {pkgs, ...}: {
      lazyjournal = lazyjournal pkgs;
    };
  };
}
