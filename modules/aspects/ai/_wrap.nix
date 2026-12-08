{pkgs}: {
  name,
  pkg,
  var,
  sub,
}:
# Points a non-XDG harness at ~/.config/<sub> unless the caller already set <var>.
pkgs.symlinkJoin {
  name = "${name}-xdg";
  paths = [pkg];
  nativeBuildInputs = [pkgs.makeWrapper];
  postBuild = ''
    wrapProgram $out/bin/${name} --run 'export ${var}="''${${var}:-''${XDG_CONFIG_HOME:-$HOME/.config}/${sub}}"'
  '';
  passthru.unwrapped = pkg;
}
