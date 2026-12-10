;;;; Site Autolith configuration, loaded by terminal clients and the world server
;;;; in the AUTOLITH package via AUTOLITH_SITE_CONFIG_ROOT.

(handler-bind ((style-warning #'muffle-warning))
  (defmethod screen-panel-event :around ((panel world-sidebar) event)
    "Bind Ctrl-X to delete the selected channel in the sidebar."
    (call-next-method panel (if (equal event '(:control #\x)) ':delete event)))

  (defun world-sidebar--legend (focused-p)
    "Return the key hints for a focused sidebar, or how to reach it."
    (if focused-p
        (list (terminal-span ':legend-accent " Ctrl-X")
              (terminal-span ':legend-dim " delete  ")
              (terminal-span ':legend-accent "Esc")
              (terminal-span ':legend-dim " back"))
        (list (terminal-span ':legend-accent " Ctrl-Space")
              (terminal-span ':legend-dim " focus  ")
              (terminal-span ':legend-accent "Ctrl-S")
              (terminal-span ':legend-dim " hide")))))
