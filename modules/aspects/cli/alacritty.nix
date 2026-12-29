{den, ...}: {
  den.aspects.cli.alacritty = {
    homeManager = {
      programs.alacritty = {
        enable = true;
        settings = {
          shell.program = "zsh";
          window = {
            padding = {
              x = 30;
              y = 30;
            };
            decorations = "none";
          };
          selection.save_to_clipboard = true;
          mouse_bindings = [
            {
              mouse = "Right";
              action = "Paste";
            }
          ];
          env.TERM = "xterm-256color";
        };
      };
    };
  };
}
