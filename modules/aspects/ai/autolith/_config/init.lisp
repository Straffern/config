;;;; Personal Autolith configuration, evaluated in the AUTOLITH package.

;;; Providers come from dotfiles.ai.providers (generated providers.lisp). Keys are stored with
;;; `autolith auth <provider>` by the autolith-auth-<provider> user units.
(let ((file (probe-file (uiop:xdg-config-home "autolith/providers.lisp"))))
  (when file
    (load file)))

(setf (config :prompt-cache-ttl) :1h)

;;; Annealing reviewers often cite evidence as "TRACE-ID: commentary", which the exact-ID check in
;;; annealing--decision rejects (unchanged through 0.76). Reduce such entries to the selected
;;; trace ID they contain before the stock validator runs; anything else passes through unchanged.
(defun annealing-evidence--normalize (entry trace-ids)
  "Return decision ENTRY with each evidence string that contains a selected trace ID replaced by it."
  (flet ((cited-id (cited)
           (or (find cited trace-ids :test #'equal)
               (and (stringp cited) (find-if (lambda (id) (search id cited)) trace-ids))
               cited)))
    (or (ignore-errors
         (cons (first entry)
               (mapcar (lambda (field)
                         (if (equal (first field) "evidence")
                             (list "evidence"
                                   (cons (first (second field))
                                         (remove-duplicates (mapcar #'cited-id (rest (second field)))
                                                            :test #'equal)))
                             field))
                       (rest entry))))
        entry)))

(unless (sb-int:encapsulated-p 'annealing--decision 'annotated-evidence)
  (sb-int:encapsulate 'annealing--decision 'annotated-evidence
                      (lambda (decide entry snapshot trace-ids)
                        (funcall decide (annealing-evidence--normalize entry trace-ids)
                                 snapshot trace-ids))))

(define-context-contributor octen-web-search (request)
  "Route web search directly to Octen, outside the model gateway."
  (unless (or (request-context-compaction-p request)
              (zerop (length (request-context-tool-namespaces request))))
    (make-context-contribution
     :identifier "octen-web-search"
     :instruction "Use Octen MCP for all web searches. If its search tool is not exposed yet, activate it through mcp.search with query \"search\" and use Octen's search tool. For a known URL, use Octen extract or web_extra.gist."
     :priority 30
     :lifetime :while-relevant)))

;;; Fits about 60 skills at the 200-character description limit (upstream default 3500).
(setf *skill-catalog-character-budget* 16000)

;;; pstack: see pstack.lisp. Control it with (pstack). Delete this form to remove it.
(let ((file (or (probe-file (uiop:xdg-config-home "autolith/pstack.lisp"))
                (probe-file (merge-pathnames "pstack.lisp" *load-truename*)))))
  (when file
    (handler-case (load file)
      (error (condition)
        (warn "pstack.lisp failed to load and is inactive: ~A" condition)))))

;;; AGENTS.md: ~/.agents/AGENTS.md (shared with other agents) precedes the workspace files, and a
;;; standalone `@path` line outside code fences imports that file (relative, ~/ or absolute).
(defparameter *instruction-import-depth-limit* 4
  "How many levels of `@path` imports instruction files may nest.")

(defun instruction-file--import-path (line directory)
  "Return the pathname a standalone `@path` LINE imports, resolved against DIRECTORY, or NIL."
  (let ((text (string-trim '(#\Space #\Tab #\Return) line)))
    (when (and (> (length text) 1)
               (char= (char text 0) #\@)
               (not (find-if (lambda (character) (member character '(#\Space #\Tab))) text)))
      (let ((target (subseq text 1)))
        (cond ((and (> (length target) 2) (string= "~/" target :end2 2))
               (merge-pathnames (subseq target 2) (user-homedir-pathname)))
              ((char= (char target 0) #\/)
               (uiop:parse-native-namestring target))
              (t
               (uiop:merge-pathnames* (uiop:parse-unix-namestring target) directory)))))))

(defun instruction-file-expanded-text (pathname &key (depth 0) (seen nil))
  "Return PATHNAME's text with `@path` lines replaced by the imported files, or NIL when unreadable.
Missing files, cycles and lines in fenced code blocks stay as written."
  (let* ((truename (ignore-errors (truename pathname)))
         (text     (and truename (ignore-errors (uiop:read-file-string truename)))))
    (when text
      (let ((directory (uiop:pathname-directory-pathname truename))
            (seen      (cons truename seen))
            (fenced    nil))
        (with-output-to-string (out)
          (with-input-from-string (in text)
            (loop for line = (read-line in nil)
                  while line
                  do (let* ((trimmed (string-left-trim '(#\Space #\Tab) line))
                            (fence   (and (>= (length trimmed) 3)
                                          (string= "```" trimmed :end2 3)))
                            (target  (and (not fenced)
                                          (not fence)
                                          (< depth *instruction-import-depth-limit*)
                                          (instruction-file--import-path line directory)))
                            (found   (and target (ignore-errors (truename target))))
                            (body    (and found
                                          (not (member found seen :test #'equal))
                                          (instruction-file-expanded-text
                                           found :depth (1+ depth) :seen seen))))
                       (when fence (setf fenced (not fenced)))
                       (if body
                           (format out "~A~&" body)
                           (format out "~A~%" line))))))))))

(defun system-prompt--workspace-instructions (configuration)
  "Return the user-global and workspace AGENTS.md instructions with imports expanded."
  (let* ((user     (uiop:file-exists-p (merge-pathnames ".agents/AGENTS.md" (user-homedir-pathname))))
         (paths    (system-prompt--instruction-paths (config :working-directory configuration)))
         (sections (loop for path in (if user (cons user paths) paths)
                         for contents = (instruction-file-expanded-text path)
                         when (non-empty-string-p contents)
                           collect (format nil "From ~A:~2%~A"
                                           (system-prompt--context-value (namestring path))
                                           contents))))
    (when sections
      (format nil "Instructions from ~A follow, user-global first, then the project root; ~
                   deeper files refine earlier ones. Respect them for work in this workspace.~2%~{~A~^~2%~}"
              (if (rest sections) "AGENTS.md files" "AGENTS.md")
              sections))))
