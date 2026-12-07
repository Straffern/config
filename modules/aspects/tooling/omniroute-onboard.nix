{den, ...}: {
  den.aspects.tooling.omniroute-onboard = {
    flake-parts = {pkgs, ...}: let
      onboard = pkgs.writeShellApplication {
        name = "omniroute-onboard";
        runtimeInputs = [pkgs.coreutils pkgs.openssl pkgs.sops];
        text = ''
          host=''${1:?usage: nix run .#omniroute-onboard -- <host>}
          case "$host" in
            ""|*[!a-z0-9-]*)
              echo "omniroute-onboard: host must match [a-z0-9-]+" >&2
              exit 2
              ;;
          esac
          [ -f flake.nix ] || {
            echo "omniroute-onboard: run from the repository root" >&2
            exit 2
          }

          # Rules come from .sops.yaml, which is generated; regenerate so the new file gets current recipients.
          nix run .#sops-config >/dev/null
          file="secrets/$host/omniroute.yaml"
          if [ -e "$file" ]; then
            echo "omniroute-onboard: $file exists; delete it first to rotate the key" >&2
            exit 1
          fi

          mkdir -p "secrets/$host"
          tmp=$(mktemp "$file.XXXXXX")
          trap 'rm -f "$tmp"' EXIT
          # The key goes from openssl into sops over a pipe and is never printed.
          printf 'api_key: sk-%s\n' "$(openssl rand -hex 24)" \
            | sops --encrypt --input-type yaml --output-type yaml --filename-override "$file" /dev/stdin > "$tmp"
          mv "$tmp" "$file"
          trap - EXIT
          echo "omniroute-onboard: wrote $file"
        '';
      };
    in {
      apps.omniroute-onboard = {
        type = "app";
        program = pkgs.lib.getExe onboard;
      };
    };
  };
}
