{
  lib,
  stdenvNoCC,
}: let
  images = builtins.attrNames (builtins.readDir ./wallpapers);
  stem = image: builtins.head (builtins.match "(.*)\\.[^.]*" image);
  names = map stem images;
  wallpapers = builtins.listToAttrs (map (image: {
      name = stem image;
      value = ./. + "/wallpapers/${image}";
    })
    images);
in
  stdenvNoCC.mkDerivation {
    pname = "wallpapers";
    version = "0.1.0";
    src = ./wallpapers;
    installPhase = ''
      mkdir -p $out/share/wallpapers
      cp -r $src/* $out/share/wallpapers/
    '';
    passthru = {inherit names;} // wallpapers;
  }
