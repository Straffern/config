{pkgs}: {
  name,
  pkg,
  # Shell values exported unless the caller has already set the variable.
  env ? {},
  # Variables removed from the environment before the harness starts.
  unset ? [],
}:
pkgs.symlinkJoin {
  name = "${name}-xdg";
  paths = [pkg];
  nativeBuildInputs = [pkgs.makeWrapper];
  postBuild = ''
    wrapProgram $out/bin/${name} ${pkgs.lib.escapeShellArgs (
      pkgs.lib.concatLists (pkgs.lib.mapAttrsToList (var: value: ["--run" "export ${var}=\"\${${var}:-${value}}\""]) env)
      ++ pkgs.lib.concatMap (var: ["--unset" var]) unset
    )}
  '';
  passthru.unwrapped = pkg;
}
