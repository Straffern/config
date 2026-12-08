;;;; Personal Autolith configuration, evaluated in the AUTOLITH package.

;;; Providers come from dotfiles.ai.providers (generated providers.lisp). Keys are stored with
;;; `autolith auth <provider>` by the autolith-auth-<provider> user units.
(let ((file (probe-file (uiop:xdg-config-home "autolith/providers.lisp"))))
  (when file
    (load file)))

;;; pstack trial: see pstack.lisp. Control it with (pstack). Delete this form to remove it.
(let ((file (or (probe-file (uiop:xdg-config-home "autolith/pstack.lisp"))
                (probe-file (merge-pathnames "pstack.lisp" *load-truename*)))))
  (when file
    (handler-case (load file)
      (error (condition)
        (warn "pstack.lisp failed to load and is inactive: ~A" condition)))))
