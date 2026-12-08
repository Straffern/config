{den, ...}: {
  den.aspects.tooling.client-key-onboard = {
    flake-parts = {pkgs, ...}: let
      onboard = pkgs.writeShellApplication {
        name = "client-key-onboard";
        runtimeInputs = [pkgs.coreutils pkgs.openssl pkgs.sops];
        text = ''
          service=''${1:?usage: nix run .#client-key-onboard -- <service> <host>}
          host=''${2:?usage: nix run .#client-key-onboard -- <service> <host>}
          case "$service" in
            ""|*[!a-z0-9-]*)
              echo "client-key-onboard: service must match [a-z0-9-]+" >&2
              exit 2
              ;;
          esac
          case "$host" in
            ""|*[!a-z0-9-]*)
              echo "client-key-onboard: host must match [a-z0-9-]+" >&2
              exit 2
              ;;
          esac
          [ -f flake.nix ] || {
            echo "client-key-onboard: run from the repository root" >&2
            exit 2
          }

          # Rules come from .sops.yaml, which is generated; regenerate so the new file gets current recipients.
          nix run .#sops-config >/dev/null
          file="secrets/$host/$service.yaml"
          if [ -e "$file" ]; then
            echo "client-key-onboard: $file exists; delete it first to rotate the key" >&2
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
          echo "client-key-onboard: wrote $file"
        '';
      };
    in {
      apps.client-key-onboard = {
        type = "app";
        program = pkgs.lib.getExe onboard;
      };
    };
  };
}
