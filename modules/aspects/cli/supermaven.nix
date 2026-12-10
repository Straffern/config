{inputs, ...}: {
  # One Supermaven account for every home: sm-agent reads its API key from ~/.supermaven/config.json
  # and does not rewrite it on start, so a read-only SOPS symlink skips the per-machine activation link.
  den.aspects.cli.supermaven.homeManager = {config, ...}: {
    sops.secrets.supermaven_config = {
      sopsFile = inputs.self + "/secrets/shared/supermaven.yaml";
      path = "${config.home.homeDirectory}/.supermaven/config.json";
    };
  };
}
