;;;; pstack.lisp -- the pstack (poteto-mode) workflow inside Autolith.
;;;;
;;;; init.lisp loads this file. It adds a short pstack hint to the primary
;;;; agent's requests and the poteto-mode worker.md rules to child agents'
;;;; requests. The pstack-autolith skill maps pstack's harness terms to
;;;; Autolith tools. Nothing enters conversation history.
;;;;
;;;; At the Autolith prompt:
;;;;   (pstack)          mode and event counts
;;;;   (pstack :on)      add the hints; :shadow only logs, :off does nothing.
;;;;                     Saved across restarts.
;;;;   (pstack :report)  the most recent events
;;;;
;;;; Mode:   ~/.local/state/autolith/pstack-modes.sexp
;;;; Events: ~/.local/state/autolith/pstack-events.sexp
;;;; Remove completely: delete the pstack form in init.lisp and restart.

(defpackage #:pstack-autolith
  (:use #:cl)
  (:local-nicknames (#:al #:autolith)))

(in-package #:pstack-autolith)


;;;; Mode and event log

(defparameter *state-directory*
  (merge-pathnames ".local/state/autolith/" (user-homedir-pathname)))

(defparameter *modes-file*  (merge-pathnames "pstack-modes.sexp" *state-directory*))
(defparameter *events-file* (merge-pathnames "pstack-events.sexp" *state-directory*))

(defvar *lock* (sb-thread:make-mutex :name "pstack"))

(defun read-mode ()
  "Return the saved mode, :shadow when none is saved."
  (or (getf (ignore-errors
             (with-open-file (in *modes-file* :if-does-not-exist nil)
               (and in (let ((*read-eval* nil)) (read in nil nil)))))
            :core)
      :shadow))

(defvar *mode* nil "The mode in effect; set from *modes-file* at load.")
(setf *mode* (read-mode))

(defun write-mode (mode)
  (ensure-directories-exist *modes-file*)
  (let ((temporary (make-pathname :type "tmp" :defaults *modes-file*)))
    (with-open-file (out temporary :direction :output :if-exists :supersede)
      (with-standard-io-syntax (prin1 (list :core mode) out)))
    (rename-file temporary *modes-file*))
  (setf *mode* mode))

(defun clip (string limit)
  (if (and (stringp string) (> (length string) limit))
      (subseq string 0 limit)
      string))

(defun note (kind &rest details)
  "Append one event to *events-file*. Never signals."
  (ignore-errors
   (sb-thread:with-mutex (*lock*)
     (ensure-directories-exist *events-file*)
     (with-open-file (out *events-file* :direction :output
                                        :if-exists :append :if-does-not-exist :create)
       (with-standard-io-syntax
         (let ((*print-readably* nil))
           (prin1 (list* :time (get-universal-time) :feature :core
                         :mode *mode* :kind kind details)
                  out)
           (terpri out)))))))

(defun read-events ()
  (ignore-errors
   (with-open-file (in *events-file* :if-does-not-exist nil)
     (when in
       (let ((*read-eval* nil))
         (loop for event = (ignore-errors (read in nil :eof))
               until (eq event :eof)
               when (consp event) collect event))))))


;;;; Hints

(defparameter *primary-instruction*
  "PSTACK (operator setup in ~/.config/autolith/pstack.lisp). For non-trivial work, call skill.load poteto-mode, follow its matching playbook, and call skill.load pstack-autolith to read pstack's harness terms as Autolith tools. skill.load is a round-trip barrier: issue one per response, as the last call; calls after it in the same response are rejected. Quick questions and one-line edits skip this.")

(defparameter *worker-file*
  (merge-pathnames ".agents/skills/poteto-mode/worker.md" (user-homedir-pathname)))

(defun worker-instruction ()
  "Return the current worker.md rules for a child agent, or NIL."
  (let ((text (ignore-errors (uiop:read-file-string *worker-file*))))
    (when text
      (format nil "PSTACK WORKER RULES (from ~A). They apply to you as a child agent:~2%~A"
              (namestring *worker-file*) (clip text 4000)))))

(defparameter *conversations-directory*
  (merge-pathnames ".local/share/autolith/conversations/" (user-homedir-pathname)))

(defun child-request-p (request)
  "True when the requesting participant's parent is an agent, not the person.
The primary agent's parent is the human participant, which has no conversation."
  (let* ((participant (ignore-errors (al::request-context-participant request)))
         (parent      (and (typep participant 'al::participant)
                           (al::participant-parent participant))))
    (and (stringp parent)
         (every #'alphanumericp parent)
         (probe-file (merge-pathnames (concatenate 'string parent "/")
                                      *conversations-directory*))
         t)))

(defvar *last-user-text* (make-hash-table :test 'equal :synchronized t)
  "Latest user text seen per conversation, so each message is logged once.")

(defun note-once-per-message (request kind &rest details)
  (let* ((conversation (ignore-errors
                        (al::conversation-identifier
                         (al::request-context-conversation request))))
         (text (ignore-errors (al::request-context-latest-user-text request)))
         (key  (princ-to-string conversation)))
    (unless (equal (gethash key *last-user-text*) text)
      (setf (gethash key *last-user-text*) text)
      (apply #'note kind :conversation key :user (clip text 80) details))))

(al::define-context-contributor pstack-core-context (request)
  "Contribute the pstack hint to primary requests and worker.md rules to children."
  (handler-case
      (let ((mode *mode*))
        (unless (or (eq mode :off)
                    (al::request-context-compaction-p request)
                    ;; Internal calls such as the permission classifier offer no tools.
                    (zerop (length (al::request-context-tool-namespaces request))))
          (let* ((child-p     (child-request-p request))
                 (identifier  (if child-p "pstack-worker" "pstack-core"))
                 (instruction (if child-p (worker-instruction) *primary-instruction*)))
            (when instruction
              (note-once-per-message request (if (eq mode :on) :injected :would-inject)
                                     :what identifier)
              (when (eq mode :on)
                (al::make-context-contribution
                 :identifier        identifier
                 :instruction       instruction
                 :priority          20
                 :class             :advice
                 :deduplication-key identifier))))))
    (error (condition)
      (note :error :message (princ-to-string condition))
      nil)))


;;;; Command

(defun event-counts ()
  (let ((counts (make-hash-table :test 'equal)))
    (dolist (event (read-events))
      (incf (gethash (getf event :kind) counts 0)))
    (loop for kind being the hash-keys of counts using (hash-value count)
          collect (list kind count))))

(defun al::pstack (&optional setting)
  "Inspect or change pstack.
(pstack) shows the mode and event counts. (pstack :report) shows recent events.
(pstack MODE) saves MODE (:on, :shadow or :off); it applies to the next request."
  (cond
    ((null setting)
     (list :mode *mode* :events (event-counts) :log (namestring *events-file*)))
    ((eq setting :report)
     (last (read-events) 20))
    (t
     (assert (member setting '(:on :shadow :off)) (setting)
             "Mode must be :on, :shadow or :off.")
     (write-mode setting)
     (note :mode-set)
     (al::pstack))))
