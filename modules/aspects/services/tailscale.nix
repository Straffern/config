{den, ...}: {
  # Each user's Tailscale login, declared on the Den user entity so aspects that map tailnet
  # callers to local accounts (services.rex) derive principals from one place. No default: an
  # aspect that reads it for a user without one fails evaluation naming the unset option.
  den.schema.user = {lib, ...}: {
    options.tailscale.login = lib.mkOption {
      type = lib.types.str;
      example = "alice@github";
      description = "Tailscale login name of this user, as shown by `tailscale whois`.";
    };
  };

  den.aspects.services.tailscale.nixos = {
    lib,
    host,
    ...
  }: {
    # Several aspects include this one; the key keeps a single copy of the list entry.
    imports = lib.optional (host.hasAspect den.aspects.platform.impermanence) {
      key = "tailscale-persistence";
      environment.persistence."/persist".directories = ["/var/lib/tailscale"];
    };
    services.tailscale.enable = true;
    systemd.services.tailscaled = {
      environment.TS_DEBUG_HEALTH_LOGS = "false";
      serviceConfig.LogLevelMax = "notice";
    };
  };
}
