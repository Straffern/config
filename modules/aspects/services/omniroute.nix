{
  den,
  inputs,
  ...
}: let
  port = 20128;
  image = "docker.io/cheaperinference/omniroute:latest";
  # Restarting the service upgrades OmniRoute.
  pull = "newer";
  dataDir = "/var/lib/omniroute";
  # Capability token for the Codex app-server WebSocket, shared by both containers.
  codexTokenDir = "/var/lib/omniroute-codex";
  codexAppServer = "ws://127.0.0.1:1456";
  # The image runs as `node`.
  uid = "1000";
  # This host's SOPS file (secrets/<host>/default.yaml): the dashboard password and the admin key.
  secretsDir = inputs.self + "/secrets";
  # Each secrets/<host>/omniroute.yaml holds one `api_key`, imported as an OmniRoute key named `nix:<host>`.
  # Stable key id per client, so re-imports hit the same row.
  uuidFor = name: let
    hash = builtins.hashString "sha256" "omniroute-client:${name}";
    s = builtins.substring;
  in "${s 0 8 hash}-${s 8 4 hash}-4${s 13 3 hash}-8${s 17 3 hash}-${s 20 12 hash}";

  # The only providers whose models reach /v1/models, by OmniRoute provider id.
  providers = [
    "claude" # Claude Code subscription
    "anthropic"
    # ChatGPT plan: OpenAI's Sign in with ChatGPT plan usage for self-hosted apps, and the official
    # `codex app-server` holding its own login. The `codex` provider replays the CLI's token instead.
    "chatgpt"
    "codex-app-server"
    "openai"
    "gemini"
    "xai"
    "opencode-go"
    "opencode-zen"
  ];

  # Keyless providers are advertised without a connection, and their image and video models are
  # outside the allowlist's reach, so they are refused outright. A release that adds one shows up
  # in the model list: append its id here.
  keylessProviders = [
    "aihorde"
    "auggie"
    "cloudflare-playground"
    "devin-cli-agentic"
    "duckduckgo-web"
    "minimax-code"
    "uncloseai"
    "veoaifree-web"
    "zcode"
  ];

  settings = {
    modelVisibilityAllowlist = map (provider: "${provider}/*") providers;
    blockedProviders = keylessProviders;
    hideAutoCombos = true;
  };
in {
  den.aspects.services.omniroute = {user}: {
    includes = [den.aspects.virtualization.podman den.aspects.services.loopback-tunnel-server];

    nixos = {
      config,
      host,
      lib,
      pkgs,
      ...
    }: let
      home = config.users.users.${user.userName}.home;
      hostSecretsFile = secretsDir + "/${host.name}/default.yaml";
      # ACP detects and spawns agent CLIs from PATH. The user's imperative `nix profile` holds them;
      # its links resolve through the shared store, so upgrades reach the container without a restart.
      profile = "${home}/.local/state/nix";
      quote = value: "'${lib.replaceStrings ["'"] ["''"] value}'";
      # OmniRoute keeps its settings as JSON rows and rereads them within a minute.
      seed = pkgs.writeText "omniroute-settings.sql" ''
        INSERT OR REPLACE INTO key_value (namespace, key, value) VALUES
        ${lib.concatStringsSep ",\n" (lib.mapAttrsToList (key: value: "  ('settings', ${quote key}, ${quote (builtins.toJSON value)})") settings)};
      '';
      clientNames = let
        dirs = lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir secretsDir));
      in
        lib.filter (dir: dir != "shared" && builtins.pathExists (secretsDir + "/${dir}/omniroute.yaml")) dirs;
    in {
      services.loopback-tunnel-server.ports = [port];
      sops.secrets =
        lib.genAttrs ["omniroute_dashboard_password" "omniroute_admin_key"] (_: {sopsFile = hostSecretsFile;})
        // lib.listToAttrs (map (name:
          lib.nameValuePair "omniroute_client_${name}" {
            sopsFile = secretsDir + "/${name}/omniroute.yaml";
            key = "api_key";
            owner = user.userName;
          })
        clientNames);
      # Palantir's own client key is the OmniRoute provider its harnesses route through.
      home-manager.users.${user.userName}.dotfiles.ai.providers = lib.optionalAttrs (lib.elem host.name clientNames) {
        omniroute = {
          apis.openai-chat = "http://127.0.0.1:${toString port}/v1";
          apiKeyFile = config.sops.secrets."omniroute_client_${host.name}".path;
        };
      };
      sops.templates."omniroute-env" = {
        restartUnits = ["podman-omniroute.service"];
        content = ''
          INITIAL_PASSWORD=${config.sops.placeholder.omniroute_dashboard_password}
          OMNIROUTE_API_KEY=${config.sops.placeholder.omniroute_admin_key}
        '';
      };
      systemd.tmpfiles.rules = [
        "d ${dataDir} 0700 ${uid} ${uid} -"
        "d ${codexTokenDir} 0700 ${uid} ${uid} -"
      ];

      virtualisation.oci-containers.containers.omniroute = {
        inherit image pull;
        ports = ["127.0.0.1:${toString port}:${toString port}"];
        volumes = [
          "${dataDir}:/app/data"
          "/nix/store:/nix/store:ro"
          "${profile}:${profile}:ro"
          # The image's `node` shares the user's uid, so the CLIs reuse and refresh the host logins.
          "${home}/.config/claude:/home/node/.config/claude"
          "${home}/.config/codex:/home/node/.config/codex"
          "${codexTokenDir}:/run/codex-appserver:ro"
        ];
        environmentFiles = [config.sops.templates."omniroute-env".path];
        environment = {
          # CLI logins live under XDG; CLAUDE_CONFIG_DIR and CODEX_HOME point the containers at the mounts above.
          # The dashboard password and admin key come from omniroute-env.
          PATH = "${profile}/profile/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
          CLAUDE_CONFIG_DIR = "/home/node/.config/claude";
          CODEX_HOME = "/home/node/.config/codex";
          OMNIROUTE_CODEX_APPSERVER_WS = codexAppServer;
          OMNIROUTE_CODEX_APPSERVER_WS_TOKEN_FILE = "/run/codex-appserver/token";
        };
      };

      # The user's `codex app-server`, inside OmniRoute's network namespace so it stays on loopback.
      virtualisation.oci-containers.containers.omniroute-codex = {
        inherit image pull;
        dependsOn = ["omniroute"];
        extraOptions = ["--network=container:omniroute"];
        volumes = [
          "/nix/store:/nix/store:ro"
          "${profile}:${profile}:ro"
          "${home}/.config/codex:/home/node/.config/codex"
          "${codexTokenDir}:/run/codex-appserver"
        ];
        environment.CODEX_HOME = "/home/node/.config/codex";
        entrypoint = "/bin/sh";
        cmd = [
          "-c"
          ''
            token=/run/codex-appserver/token
            [ -s "$token" ] || node -e 'require("fs").writeFileSync(process.argv[1], require("crypto").randomBytes(32).toString("hex"), {mode: 0o600})' "$token"
            exec ${profile}/profile/bin/codex app-server --listen ${codexAppServer} --ws-auth capability-token --ws-token-file "$token"
          ''
        ];
      };
      # It lives in OmniRoute's network namespace, so it must restart with it.
      systemd.services.podman-omniroute-codex.partOf = ["podman-omniroute.service"];

      systemd.services.omniroute-settings = {
        description = "Apply the OmniRoute provider policy";
        after = ["podman-omniroute.service"];
        partOf = ["podman-omniroute.service"];
        wantedBy = ["podman-omniroute.service"];
        path = [pkgs.sqlite];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = uid;
          TimeoutStartSec = 300;
        };
        # OmniRoute refuses to boot from a database it did not create, so wait for its first migration.
        script = ''
          db=${dataDir}/storage.sqlite
          until [ -e "$db" ] && [ -n "$(sqlite3 "$db" "SELECT 1 FROM sqlite_master WHERE name = 'key_value'")" ]; do
            sleep 2
          done
          sqlite3 -cmd '.timeout 10000' "$db" < ${seed}
        '';
      };

      # OmniRoute keeps the first password it hashes and ignores INITIAL_PASSWORD after that. Dropping
      # the stored hash before each start makes the SOPS password the one that counts.
      systemd.services.omniroute-password = {
        description = "Set the OmniRoute dashboard password from SOPS";
        before = ["podman-omniroute.service"];
        partOf = ["podman-omniroute.service"];
        wantedBy = ["podman-omniroute.service"];
        path = [pkgs.sqlite];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = uid;
        };
        # First boot has no database yet; the image hashes INITIAL_PASSWORD then.
        script = ''
          db=${dataDir}/storage.sqlite
          if [ -e "$db" ] && [ -n "$(sqlite3 "$db" "SELECT 1 FROM sqlite_master WHERE name = 'key_value'")" ]; then
            sqlite3 -cmd '.timeout 10000' "$db" "DELETE FROM key_value WHERE namespace = 'settings' AND key = 'password';"
          fi
        '';
      };

      # Each client's key is imported as `nix:<host>`; `nix:` keys no longer declared are removed.
      # Ids derive from the host name, so re-runs are idempotent.
      systemd.services.omniroute-keys = {
        description = "Import per-host OmniRoute API keys";
        after = ["podman-omniroute.service"];
        partOf = ["podman-omniroute.service"];
        wantedBy = ["podman-omniroute.service"];
        path = [pkgs.curl pkgs.jq];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          RuntimeDirectory = "omniroute-keys";
          RuntimeDirectoryMode = "0700";
          TimeoutStartSec = 300;
        };
        script = ''
          base=http://127.0.0.1:${toString port}
          auth="$RUNTIME_DIRECTORY/auth"
          (umask 077 && printf 'Authorization: Bearer %s' "$(tr -d '[:space:]' < ${config.sops.secrets.omniroute_admin_key.path})" > "$auth")
          api() { curl -fsS -H @"$auth" -H 'Content-Type: application/json' "$@"; }

          until api "$base/api/keys?limit=1" >/dev/null 2>&1; do sleep 2; done

          importKey() { # name id keyfile
            body=$(jq -n --arg id "$2" --arg name "nix:$1" --rawfile key "$3" '{id: $id, name: $name, key: ($key | gsub("\\s"; ""))}')
            status=$(printf '%s' "$body" | curl -sS -o /dev/null -w '%{http_code}' -H @"$auth" -H 'Content-Type: application/json' --data-binary @- "$base/api/keys/import")
            case "$status" in
              200|201) ;;
              409)
                # Same id, different key: a rotation. Replace the row.
                api -X DELETE "$base/api/keys/$2" >/dev/null
                printf '%s' "$body" | api -X POST --data-binary @- "$base/api/keys/import" >/dev/null
                ;;
              *)
                echo "omniroute-keys: importing nix:$1 failed with HTTP $status" >&2
                exit 1
                ;;
            esac
          }
          ${lib.concatMapStrings (name: ''
              importKey ${lib.escapeShellArg name} ${lib.escapeShellArg (uuidFor name)} ${config.sops.secrets."omniroute_client_${name}".path}
            '')
            clientNames}

          declared=${lib.escapeShellArg (builtins.toJSON (map (name: "nix:${name}") clientNames))}
          api "$base/api/keys?limit=1000" | jq -r --argjson declared "$declared" '.keys[] | select(.name | startswith("nix:")) | select(.name as $n | $declared | index($n) | not) | .id' | while read -r id; do
            api -X DELETE "$base/api/keys/$id" >/dev/null
          done
        '';
      };
    };
  };
}
