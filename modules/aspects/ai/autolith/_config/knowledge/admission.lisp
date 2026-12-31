(in-package #:autolith)

(defun calls-tool-p (form &optional (depth 0))
  "Return true if evaluated code in FORM calls or references a tool function such as shell.run.
DEPTH counts the backquotes around FORM. Only code at depth zero is evaluated."
  (flet ((tool-name-p (x) (and (symbolp x) (find #\. (symbol-name x)))))
    (cond ((sb-int:comma-p form) (calls-tool-p (sb-int:comma-expr form) (1- depth)))
          ((and (plusp depth) (simple-vector-p form))
           (some (lambda (x) (calls-tool-p x depth)) form))
          ((atom form) nil)
          ((eq 'sb-int:quasiquote (first form)) (calls-tool-p (second form) (1+ depth)))
          ((and (zerop depth) (eq 'quote (first form))) nil)
          ((and (zerop depth)
                (or (tool-name-p (first form))
                    (and (eq 'function (first form)) (tool-name-p (second form)))))
           t)
          (t (loop for rest = form then (cdr rest)
                   while (consp rest)
                     thereis (calls-tool-p (car rest) depth)
                   finally (return (calls-tool-p rest depth)))))))

(defun procedure-rejections-pathname (base)
  (merge-pathnames "procedure-rejections.sexp" (knowledge-base-pathname base)))

(defun log-procedure-rejection (item snapshot)
  "Append ITEM with its source to the rejection log beside the knowledge store."
  (with-open-file (out (procedure-rejections-pathname (getf snapshot :base))
                       :direction :output :if-exists :append :if-does-not-exist :create
                       :external-format :utf-8)
    (with-standard-io-syntax
      (format out "~S~%" (list :time (get-universal-time) :workspace (getf snapshot :workspace)
                               :id (getf item :id) :reason (getf item :reason)
                               :evidence (getf item :evidence) :source (getf item :source))))))

(defun admit-procedures (decisions snapshot)
  "Drop and log new procedures that call no tool. Leave unreadable sources to Autolith's verifier."
  (flet ((rejected-p (item)
           (and (eq :procedure (getf item :kind)) (equal "define" (getf item :action))
                (let ((entry (knowledge-base-procedure (getf snapshot :base) (getf snapshot :workspace)
                                                       (getf item :id))))
                  (or (null entry) (getf entry :retired-p)))
                (handler-case (not (calls-tool-p (cdddr (procedure-form (getf item :source)))))
                  (knowledge-error () nil)))))
    (loop for item in decisions
          if (rejected-p item) do (log-procedure-rejection item snapshot)
          else collect item)))

(unless (sb-int:encapsulated-p 'annealing--decisions 'procedure-guard)
  (sb-int:encapsulate 'annealing--decisions 'procedure-guard
    (lambda (original value snapshot)
      (multiple-value-bind (decisions failure) (funcall original value snapshot)
        (values (admit-procedures decisions snapshot) failure)))))

(defvar *built-in-tool-names* nil)

(defun built-in-tool-names ()
  (or *built-in-tool-names*
      (let ((registry (task-augment-tool-registry (make-default-tool-registry))))
        (unwind-protect (setf *built-in-tool-names* (tool-registry-canonical-names registry))
          (tool-registry-close-runtime-state registry)))))

(defun contract-audit (base workspace)
  "Return (ID TOOL) for visible contracts whose tool does not exist. Skip MCP tools, which come and go."
  (flet ((exists-p (tool)
           (or (uiop:string-prefix-p "mcp." tool)
               (member tool (built-in-tool-names) :test #'equal)
               (and (uiop:string-prefix-p "procedure." tool)
                    (let* ((id (review-procedure-id (subseq tool (length "procedure."))))
                           (entry (and id (knowledge-base-procedure base workspace id))))
                      (and entry (not (getf entry :retired-p))))))))
    (sort (loop for entry being the hash-values of (knowledge-base-contracts-table base)
                for (nil . fields) = (getf entry :contract)
                when (and fields
                          (knowledge-visible-p (getf entry :scope) (getf entry :workspace) workspace)
                          (not (exists-p (getf fields :tool))))
                  collect (list (getf fields :id) (getf fields :tool)))
          #'string< :key #'first)))

(define-context-contributor contract-tools (request)
  "Warn about contracts that can never match a call."
  (unless (zerop (length (request-context-tool-namespaces request)))
    (let* ((base (knowledge-catalog--base request))
           (dead (and base (contract-audit base (knowledge--workspace
                                                 (request-context-configuration request))))))
      (when dead
        (make-context-contribution
         :identifier "contract-tools" :priority 60
         :instruction (format nil "These contracts name missing tools and never match. Redefine or retire them: ~{~{~A (~A)~}~^, ~}." dead))))))
