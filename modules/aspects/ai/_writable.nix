#  Home-relative files that stay editable. Mutable mode links the repo copy; otherwise each file is
#  copied once when absent and never overwritten, so runtime edits survive activation.
{
  config,
  lib,
}: name: files: let
  mutable = config.mutableSources.active;
in
  lib.mkMerge [
    (lib.mkIf mutable {
      home.file = lib.mapAttrs (_: src: {source = config.lib.mutableSources.source src;}) files;
    })
    (lib.mkIf (!mutable) {
      home.activation.${name} = lib.hm.dag.entryAfter ["writeBoundary"] (lib.concatStrings (lib.mapAttrsToList (rel: src: ''
          if [ ! -e "$HOME/${rel}" ]; then
            mkdir -p "$(dirname "$HOME/${rel}")"
            install -m 0644 ${src} "$HOME/${rel}"
          fi
        '')
        files));
    })
  ]
