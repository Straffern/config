{pkgs}: {
  name,
  pkg,
  # Shell values exported unless the caller has already set the variable.
  env ? {},
  # Variables removed from the environment before the harness starts.
  unset ? [],
  # Arguments placed before the caller's own, so a later user flag of the same name still wins.
  args ? [],
  # Strings the unwrapped binary must still contain. The build fails if one is gone, since the wrapper depends on it.
  requires ? [],
}:
pkgs.symlinkJoin {
  name = "${name}-xdg";
  paths = [pkg];
  nativeBuildInputs = [pkgs.makeWrapper];
  postBuild = ''
    ${pkgs.lib.concatMapStrings (s: ''
        grep -qaF -- ${pkgs.lib.escapeShellArg s} ${pkg}/bin/${name} || {
          echo "${name}: upstream binary no longer contains '${s}', which the XDG wrapper depends on" >&2
          exit 1
        }
      '')
      requires}
    wrapProgram $out/bin/${name} ${pkgs.lib.escapeShellArgs (
      pkgs.lib.concatLists (pkgs.lib.mapAttrsToList (var: value: ["--run" "export ${var}=\"\${${var}:-${value}}\""]) env)
      ++ pkgs.lib.concatMap (var: ["--unset" var]) unset
      ++ pkgs.lib.optionals (args != []) ["--add-flags" (pkgs.lib.escapeShellArgs args)]
    )}
  '';
  passthru.unwrapped = pkg;
}
