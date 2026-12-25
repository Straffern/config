;;;; Personal Autolith configuration, evaluated in the AUTOLITH package.

;;; Providers come from dotfiles.ai.providers (generated providers.lisp). Keys are stored with
;;; `autolith auth <provider>` by the autolith-auth-<provider> user units.
(let ((file (probe-file (uiop:xdg-config-home "autolith/providers.lisp"))))
  (when file
    (load file)))

(setf (config :prompt-cache-ttl) :1h)

;; Autolith 0.79.1 validates model changes against the outgoing provider.
;; Use the model command's paired validation for adjustable model settings.
(sb-int:unencapsulate 'application-apply-setting 'model-provider-switch)
(sb-int:encapsulate
 'application-apply-setting 'model-provider-switch
 (lambda (next application name value)
   (if (and (eq name :model) (stringp value)
            (application--setting-adjustable-p
             (configuration-setting (application-configuration application) :model)))
       (progn (application-set-model application value) nil)
       (funcall next application name value))))

(handler-case
    (load (or (probe-file (merge-pathnames "knowledge/init.lisp" *load-truename*))
              (uiop:xdg-config-home "autolith/knowledge/init.lisp")))
  (error (condition) (warn "Knowledge extension failed to load: ~A" condition)))

(define-context-contributor octen-web-search (request)
  "Route web search directly to Octen, outside the model gateway."
  (unless (or (request-context-compaction-p request)
              (zerop (length (request-context-tool-namespaces request))))
    (make-context-contribution
     :identifier "octen-web-search"
     :instruction "Use Octen MCP for all web searches. If its search tool is not exposed yet, activate it through mcp.search with query \"search\" and use Octen's search tool. For a known URL, use Octen extract or web_extra.gist. Octen's index can lag behind the web: for the current release or tag of a known repository, query the source directly (gh release view -R OWNER/REPO, or https://api.github.com/repos/OWNER/REPO/releases/latest) instead of trusting search results, and never call the top indexed hit the latest."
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

;;; Subdirectory AGENTS.md: the system prompt carries only the files from the project root down to
;;; the working directory. When a read or edit touches a file deeper than that, append each AGENTS.md
;;; between the working directory and the file to the tool result, once per conversation and again
;;; after compaction. The methods specialize ARGUMENTS on T, so they run inside the stock
;;; workspace-file :around methods (after authorization) without replacing them.
(defvar *nested-instructions-delivered* (make-hash-table :test #'equal :synchronized t)
  "Delivery key -> AGENTS.md truenames already delivered below the working directory.")

(defparameter *nested-instructions-limit* 24000
  "The characters of nested AGENTS.md text attached to one tool result.")

(defun nested-instructions--pending-files (working-directory pathname delivered)
  "Return undelivered AGENTS.md truenames between WORKING-DIRECTORY (exclusive) and PATHNAME,
outermost first. DELIVERED lists truenames already sent in the conversation."
  (let* ((root      (ignore-errors (truename (uiop:ensure-directory-pathname working-directory))))
         (directory (if (uiop:directory-pathname-p pathname)
                        pathname
                        (uiop:pathname-directory-pathname pathname)))
         (start     (ignore-errors (truename directory))))
    (when (and root start (uiop:subpathp start root) (not (equal start root)))
      (let ((files nil))
        (loop for current = start then (uiop:pathname-parent-directory-pathname current)
              until (or (equal current root)
                        (equal current (uiop:pathname-parent-directory-pathname current)))
              do (let ((candidate (ignore-errors (truename (merge-pathnames "AGENTS.md" current)))))
                   (when (and candidate (not (member candidate delivered :test #'equal)))
                     (push candidate files))))
        files))))

(defun nested-instructions-note (context pathname)
  "Return the undelivered AGENTS.md text that applies to PATHNAME under CONTEXT, or NIL.
Records each returned file as delivered to CONTEXT's conversation since its last compaction."
  (let* ((conversation (tool-context-conversation context))
         (key          (and conversation
                            (list (conversation-identifier conversation)
                                  (car (last (ignore-errors
                                              (conversation-compaction-sequences conversation)))))))
         (directory    (config :working-directory (tool-context-configuration context)))
         (files        (and key directory
                            (nested-instructions--pending-files
                             directory pathname (gethash key *nested-instructions-delivered*))))
         (sections     (loop for file in files
                             for text = (instruction-file-expanded-text file)
                             do (push file (gethash key *nested-instructions-delivered*))
                             when (non-empty-string-p text)
                               collect (format nil "From ~A:~2%~A" (namestring file) text))))
    (when sections
      (bounded-string
       (format nil "~2%---~%Instructions for this subdirectory, delivered once per conversation. ~
                    They refine the workspace AGENTS.md for work under it.~2%~{~A~^~2%~}"
               sections)
       :limit *nested-instructions-limit*))))

(defun nested-instructions--append (result resource context)
  "Append RESOURCE's undelivered subdirectory AGENTS.md text to successful text RESULT."
  (let ((note (ignore-errors
               (nested-instructions-note context (workspace-file-resource-pathname resource)))))
    (when (and note (tool-result-success-p result) (null (tool-result-content-blocks result)))
      (setf (slot-value result 'content) (concatenate 'string (tool-result-content result) note))))
  result)

(defmethod resource-tool-read :around
    ((resource workspace-file-resource) (tool resource-read-tool) (context tool-context) arguments)
  (declare (ignore tool arguments))
  (nested-instructions--append (call-next-method) resource context))

(defmethod resource-tool-edit :around
    ((resource workspace-file-resource) (tool resource-edit-tool) (context tool-context) arguments)
  (declare (ignore tool arguments))
  (nested-instructions--append (call-next-method) resource context))

;;; Sandbox: protect each workspace's metadata entry as what it is. A jj or git worktree has a
;;; `.git` file (a pointer), which upstream (cl-exec-sandbox 5011603) always mounts as a directory.
(in-package #:cl-exec-sandbox)

(defun rules--metadata-rules (policy)
  "Protect metadata at its actual file or directory. Keep masks for absent entries."
  (loop for root in (sandbox-policy-workspace-roots policy)
        append (loop for name in (sandbox-policy-protected-metadata-names policy)
                     for path = (merge-pathnames (uiop:parse-unix-namestring name) root)
                     for target = (probe-file path)
                     collect (rules--resolved-rule
                              (or target (uiop:ensure-directory-pathname path))
                              :read :protected-metadata))))

(in-package #:autolith)
