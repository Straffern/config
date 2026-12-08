{
  den,
  inputs,
  ...
}: let
  port = 8317;
  stateDir = "/var/lib/cliproxyapi";
  secretsDir = inputs.self + "/secrets";
in {
  flake-file.inputs.cliproxy-antigravity = {
    url = "github:adeebahmad01/cliproxy-antigravity/v0.10.0";
    flake = false;
  };

  # The CLIProxyAPI host: one OpenAI/Anthropic/Gemini-compatible endpoint on loopback, reached by
  # clients through the loopback tunnel. It holds the provider logins (run as the cliproxyapi user, or as
  # the agy login's user when services.cliproxy.agyUser is set)
  # and publishes no provider itself: harnesses on this host keep their direct logins.
  den.aspects.services.cliproxy = {
    includes = [den.aspects.services.loopback-tunnel-server];

    nixos = {
      config,
      lib,
      pkgs,
      ...
    }: let
      system = pkgs.stdenv.hostPlatform.system;
      llmAgents = inputs.llm-agents.packages.${system};
      agy = "${llmAgents.antigravity-cli}/bin/agy";
      plugin = pkgs.callPackage ./_plugin.nix {src = inputs.cliproxy-antigravity;};
      agyUser = config.services.cliproxy.agyUser;
      shared = agyUser != null;
      unitUser =
        if shared
        then agyUser
        else "cliproxyapi";
      agyHome = config.users.users.${agyUser}.home;
      agyLoginDir = config.home-manager.users.${agyUser}.dotfiles.ai.agy.loginDir;
      agyAccount = pkgs.writeText "cliproxy-agy-account.json" (builtins.toJSON {
        type = "agy";
        label = agyUser;
        disabled = false;
        home = agyHome;
      });
      # secrets/<host>/cliproxy.yaml holds one `api_key` per client host; each is an accepted API key.
      clientNames = let
        dirs = lib.attrNames (lib.filterAttrs (_: type: type == "directory") (builtins.readDir secretsDir));
      in
        lib.filter (dir: dir != "shared" && builtins.pathExists (secretsDir + "/${dir}/cliproxy.yaml")) dirs;
      clientKeys = map (name: config.sops.placeholder."cliproxy_client_${name}") clientNames;
      # Stable server id: CLIProxyAPI keys its persisted state by it, so it must not change per deploy.
      serverId = let
        hash = builtins.hashString "sha256" "cliproxy-server:${config.networking.hostName}";
        s = builtins.substring;
      in "${s 0 8 hash}-${s 8 4 hash}-4${s 13 3 hash}-8${s 17 3 hash}-${s 20 12 hash}";
    in {
      options.services.cliproxy.agyUser = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          User whose signed-in agy login the proxy shares. The service then runs as that user with its
          home hidden except the agy login directory. Null runs the service as the dedicated cliproxyapi
          user with its own agy accounts.
        '';
      };

      config = {
        users.groups.cliproxyapi = lib.mkIf (!shared) {};
        users.users.cliproxyapi = lib.mkIf (!shared) {
          isSystemUser = true;
          group = "cliproxyapi";
          home = stateDir;
          description = "CLIProxyAPI server";
        };

        services.loopback-tunnel-server.ports = [port];

        sops.secrets = lib.listToAttrs (map (name:
          lib.nameValuePair "cliproxy_client_${name}" {
            sopsFile = secretsDir + "/${name}/cliproxy.yaml";
            key = "api_key";
            owner = unitUser;
          })
        clientNames);

        sops.templates."cliproxy-config" = {
          owner = unitUser;
          restartUnits = ["cliproxyapi.service"];
          content = ''
            config-version: 8
            server:
              server-id: "${serverId}"
              host: "127.0.0.1"
              port: ${toString port}
            management:
              allow-remote: false
              secret-key: ""
              disable-control-panel: true
              disable-auto-update-panel: true
            access:
              api-keys: [${lib.concatMapStringsSep ", " (key: "\"${key}\"") clientKeys}]
            # Under the service HOME (stateDir), this is the default auth dir the plugin uses at
            # registration, so accounts_dir signed-in homes are imported on start.
            oauth:
              auth-dir: "${stateDir}/.cli-proxy-api"
            routing:
              strategy: "round-robin"
            plugins:
              enabled: true
              dir: "${plugin}/lib"
              configs:
                cliproxy-antigravity:
                  enabled: true
                  binary_path: "${agy}"
                  workdir: "${stateDir}/antigravity"
                  accounts_dir: "${stateDir}/agy-accounts"
                  mode: "print"
                  sandbox: true
                  dangerously_skip_permissions: false
          '';
        };

        systemd.services.cliproxyapi = {
          description = "CLIProxyAPI";
          # Without a client key, api-keys would be empty and the proxy could be used unauthenticated: stay down.
          wantedBy = lib.optional (clientKeys != []) "multi-user.target";
          wants = ["network-online.target"];
          after = ["network-online.target"];
          serviceConfig = {
            User = unitUser;
            Group =
              if shared
              then config.users.users.${agyUser}.group
              else "cliproxyapi";
            # Shared mode's home stands in for agy's HOME: its .gemini is the mount parent of the login bind.
            StateDirectory =
              ["cliproxyapi"]
              ++ lib.optionals shared ["cliproxyapi/home" "cliproxyapi/home/.gemini"];
            StateDirectoryMode =
              if shared
              then "0700"
              else "0755";
            WorkingDirectory = stateDir;
            ExecStartPre =
              [
                "${pkgs.coreutils}/bin/install -d -m 0700 ${stateDir}/.cli-proxy-api ${stateDir}/agy-accounts ${stateDir}/antigravity"
                "${pkgs.coreutils}/bin/install -m 0600 ${config.sops.templates."cliproxy-config".path} ${stateDir}/config.yaml"
              ]
              ++ lib.optionals shared [
                "${pkgs.coreutils}/bin/install -m 0600 ${agyAccount} ${stateDir}/.cli-proxy-api/antigravity-${agyUser}.json"
              ];
            ExecStart = "${llmAgents.cli-proxy-api}/bin/cli-proxy-api --config ${stateDir}/config.yaml";
            Restart = "always";
            RestartSec = 5;
            # Provider logins run as this user with remote prompts driving agy: keep the filesystem closed.
            # Shared mode replaces the home with a persistent state dir and binds only the agy login directory
            # over it, read-write because agy refreshes its token. Other homes stay unreachable through read-only /home.
            ProtectHome =
              if shared
              then "read-only"
              else true;
            BindPaths = lib.optionals shared [
              "${stateDir}/home:${agyHome}"
              "-${agyLoginDir}:${agyHome}/.gemini/antigravity-cli"
            ];
            ProtectSystem = "strict";
            PrivateTmp = true;
          };
        };
      };
    };
  };
}
