{lib, ...}: {
  # The published flake that unattended upgrades build from; append `#<output>`.
  options.repository.flake = lib.mkOption {
    type = lib.types.str;
    default = "github:Straffern/config/master";
  };
}
