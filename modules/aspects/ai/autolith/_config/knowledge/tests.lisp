;;;; Load in a fresh Autolith Lisp worker. All test knowledge is in memory.
(in-package #:autolith)

(let ((init (merge-pathnames "init.lisp" *load-truename*)))
  (load init)
  (let ((task (annealing--review-task)))
    (load init)
    (assert (equal task (annealing--review-task)))))

(flet ((guide (tools compact)
         (foreground-knowledge (make-instance 'request-context :tool-namespaces tools
                                                               :compaction-p compact))))
  (assert (guide '("resource") nil))
  (assert (null (guide nil nil)))
  (assert (null (guide '("resource") t))))

(let* ((example (find-if (lambda (line) (uiop:string-prefix-p "{" line))
                         (uiop:split-string *review-guidance* :separator '(#\Newline))))
       (base (make-instance 'knowledge-base :pathname #p"test.sexp"))
       (decision (list :kind :rule :id "failed-build-attempt" :action "define"
                       :rule (annealing--rule-source example)))
       (staged (annealing--stage (list :base base :workspace "test") (list decision)
                                 :now (get-universal-time))))
  (assert (search example (annealing--review-task)))
  (assert (= 1 (length (knowledge-base-active-rules staged :workspace "test")))))

(let* ((base (make-instance 'knowledge-base :pathname #p"test.sexp"))
       (snapshot (list :workspace "test" :base base
                       :objects '((:kind :procedure :id "due"))
                       :catalog '((:kind :procedure :id "shown" :source "sample"))))
       (now (get-universal-time)))
  (assert (null (review-procedure-index snapshot)))
  (loop for (workspace id) in '(("test" "due") ("test" "shown") ("test" "hidden")
                                ("test" "obsolete") ("elsewhere" "foreign"))
        do (knowledge--reduce #p"test.sexp" base
                              (procedure--definition-record workspace id
                                "(lambda (&key) \"Example.\" :private-body)" :now now)))
  (knowledge--reduce #p"test.sexp" base (procedure--retirement-record "test" "obsolete" now))
  (let ((views (annealing--review-context snapshot nil)))
    (assert (= 3 (length views)))
    (assert (search "due: no observed calls" (getf (third views) :content)))
    (assert (equal (getf (second views) :content) (format nil "- hidden: Example.~%")))))

(let* ((directory (uiop:ensure-directory-pathname
                   (format nil "/tmp/autolith-rule-guard-test-~D-~D/" (get-universal-time) (random 1000000))))
       (configuration (progn (ensure-directories-exist directory)
                             (setinka:make-configuration
                              :overrides (list :working-directory directory :data-root directory))))
       (workspace (knowledge--workspace configuration)))
  (flet ((schema (name)
           (knowledge-make-schema :predicate name :arguments '((:name "target" :type :string))))
         (rule (id premises conclusion &optional (evidence '("one" "two")))
           (list :kind :rule :id id :action "define" :evidence evidence
                 :rule (annealing--rule-source
                        (json-encode (json-object "premises" premises "conclusion" conclusion))))))
    (unwind-protect
         (progn
           (dolist (name '("t.seen" "t.blocked" "t.never" "t.out"))
             (knowledge-define-schema configuration (schema name)))
           (knowledge-assert configuration (knowledge-make-proposition (schema "t.seen") '("a")) :basis :assumption)
           (knowledge-assert configuration (knowledge-make-proposition (schema "t.blocked") '("a") :negated t)
                             :basis :assumption)
           (let* ((seen (vector "t.seen" "?x")) (out (vector "t.out" "?x"))
                  (snapshot (list :base (knowledge-base-read configuration) :workspace workspace))
                  (good (rule "good" (vector seen) out))
                  (negated (rule "negated" (vector seen (vector "not" (vector "t.blocked" "?x"))) out))
                  (retain '(:kind :rule :id "old" :action "retain"))
                  (procedure '(:kind :procedure :id "p" :action "define" :evidence ("one"))))
             (assert (equal (list good negated retain procedure)
                            (admit-rules
                             (list good negated retain procedure
                                   (rule "renamed" (vector (vector "t.seen" "?y")) (vector "t.out" "?y"))
                                   (rule "one-trace" (vector seen) (vector "t.never" "?x") '("one" "one"))
                                   (rule "no-input" (vector (vector "t.never" "?x")) out))
                             snapshot)))
             (let ((staged (annealing--stage snapshot
                                             (list good (rule "dead" (vector (vector "t.never" "?x")) out))
                                             :now (get-universal-time))))
               (assert (equal '(("dead" :missing-input) ("good" :proved))
                              (sort (loop for row in (rule-audit staged workspace)
                                          collect (list (getf row :id) (getf row :state)))
                                    #'string< :key #'first))))))
      (uiop:delete-directory-tree directory :validate t :if-does-not-exist :ignore))))

(loop for (expected form) in '((t (shell.run :command "true"))
                               (t (mapcar #'shell.run xs))
                               (nil '(shell.run))
                               (nil #((shell.run)))
                               (nil `(shell.run :command ,x))
                               (nil `(a ,'(shell.run)))
                               (nil `(a `(b ,(shell.run))))
                               (t `(:out ,(shell.run :command x)))
                               (t `(:out ,@(shell.run)))
                               (t `(:out . ,(shell.run)))
                               (t `#(1 ,(shell.run)))
                               (t `(a `(b ,(c ,(shell.run))))))
      do (assert (eq expected (calls-tool-p (list form))) () "Wrong tool call result for ~S" form))

(let* ((directory (uiop:ensure-directory-pathname
                   (format nil "/tmp/autolith-admission-test-~D-~D/" (get-universal-time) (random 1000000))))
       (configuration (progn (ensure-directories-exist directory)
                             (setinka:make-configuration
                              :overrides (list :working-directory directory :data-root directory))))
       (workspace (knowledge--workspace configuration))
       (plan "(lambda (&key) \"Plan.\" (list :run '(shell.run :command \"true\")))")
       (work "(lambda (&key) \"Work.\" (let ((out (shell.run :command \"true\"))) out))"))
  (flet ((item (id source &optional (action "define"))
           (list :kind :procedure :id id :action action :source source :evidence '("one") :reason "why")))
    (unwind-protect
         (progn
           (procedure-define configuration "known" work)
           (procedure-define configuration "gone" work)
           (procedure-retire configuration "gone")
           (let* ((base (knowledge-base-read configuration))
                  (snapshot (list :base base :workspace workspace))
                  (kept (list (item "work" work) (item "known" plan) (item "old" "" "retain")
                              (item "broken" "(") '(:kind :rule :id "r" :action "define"))))
             (assert (equal kept (admit-procedures (append kept (list (item "plan" plan) (item "gone" plan)))
                                                   snapshot)))
             (assert (equal (list (list "plan" plan) (list "gone" plan))
                            (loop for row in (uiop:read-file-forms (procedure-rejections-pathname base))
                                  collect (list (getf row :id) (getf row :source))))))
           (loop for (id tool) in '(("live" "procedure.known") ("shell" "shell.run") ("job" "job.list")
                                    ("mcp" "mcp.example.search") ("legacy" "procedure.run")
                                    ("retired" "procedure.gone"))
                 do (knowledge-define-contract configuration :id id :tool tool :when (json-object)
                                                             :requires #() :effects #() :observes #()
                                                             :accepts #()))
           (assert (equal '(("legacy" "procedure.run") ("retired" "procedure.gone"))
                          (contract-audit (knowledge-base-read configuration) workspace))))
      (uiop:delete-directory-tree directory :validate t :if-does-not-exist :ignore))))
(load (merge-pathnames "evaluation.lisp" *load-truename*))
(load (merge-pathnames "probes.lisp" *load-truename*))
(assert (null (ignore-errors
                (repository-probe-payload (first *repository-probes*) "test." "owner/repo;exit"))))
(dolist (spec *repository-probes*)
  (destructuring-bind (contract diagnosis) (repository-probe-payload spec "test." "example/project")
    (when (member (first spec) '("ci-status" "pr-head") :test #'equal)
      (assert (search "-R example/project " (gethash "command" (gethash "when" contract)))))
    (assert (equal (gethash "command" (gethash "when" contract))
                   (gethash "command" (gethash "arguments" (aref (gethash "probes" diagnosis) 0)))))))

(let* ((args (json-encode (json-object "id" "example" "arguments" (json-object "text" "private"))))
       (wire (json-encode (json-object "type" "function_call" "namespace" "procedure" "name" "run"
                                       "call_id" "a" "arguments" args)))
       (records (list (list :provider-item :wire-json wire)
                      '(:tool-result :tool "procedure.run" :call-id "a" :status :ok :time 12))))
  (with-input-from-string (stream (format nil "~{~S~%~}" records))
    (assert (equal (review-call-events stream) '((:call "a" "example") (:result "a" :ok 12 :unknown))))))

(assert (eq :empty (review-return (format nil "Values:~%"))))
(assert (eq :value (review-return (format nil "Values:~%NIL"))))
(assert (eq :unknown (review-return "Values: ... 100 characters omitted")))

(let* ((call (lambda (call-id name args)
               (json-encode (json-object "type" "function_call" "namespace" "procedure"
                                         "name" name "call_id" call-id
                                         "arguments" (json-encode args)))))
       (records (list (list :provider-item :wire-json
                            (funcall call "b" "example" (json-object "text" "x")))
                      '(:tool-result :tool "procedure.example" :call-id "b" :category :success
                        :time 13 :output "Values:\nNIL")
                      (list :provider-item :wire-json
                            (funcall call "c" "broken" (json-object "text" "y")))
                      '(:tool-result :tool "procedure.broken" :call-id "c" :category :failure
                        :time 14 :output "failed"))))
  (with-input-from-string (stream (format nil "~{~S~%~}" records))
    (assert (equal (review-call-events stream)
                   '((:call "b" "example") (:result "b" :ok 13 :value)
                     (:call "c" "broken") (:result "c" :error 14 :unknown))))))

(let* ((call (lambda (call-id name args)
               (json-encode (json-object "type" "function_call" "namespace" "procedure"
                                         "name" name "call_id" call-id
                                         "arguments" (json-encode args)))))
       (records (list (list :provider-item :wire-json
                            (funcall call "d" "define" (json-object "id" "x" "source" "(lambda () 1)")))
                      '(:tool-result :tool "procedure.define" :call-id "d" :category :success
                        :time 15 :output "Values:\nNIL")
                      (list :provider-item :wire-json
                            (funcall call "e" "_define" (json-object)))
                      '(:tool-result :tool "procedure._define" :call-id "e" :category :success
                        :time 16 :output "Values:\nNIL"))))
  (with-input-from-string (stream (format nil "~{~S~%~}" records))
    (assert (equal (review-call-events stream)
                   '((:call "e" "define") (:result "e" :ok 16 :value))))))

(flet ((write-forms (path forms)
         (ensure-directories-exist path)
         (with-open-file (stream path :direction :output :if-exists :supersede :external-format :utf-8)
           (let ((*print-readably* t) (*print-circle* t))
             (dolist (form forms) (prin1 form stream) (terpri stream))))))
  (let* ((directory (merge-pathnames (format nil "autolith-knowledge-test-~D/" (get-internal-real-time))
                                     #p"/tmp/"))
         (workspace "/workspace/")
         (old-wire (json-encode (json-object "type" "function_call" "namespace" "procedure" "name" "run"
                                             "call_id" "a" "arguments"
                                             (json-encode (json-object "id" "example" "arguments" (json-object))))))
         (new-wire (json-encode (json-object "type" "function_call" "namespace" "procedure" "name" "example"
                                             "call_id" "b" "arguments" (json-encode (json-object)))))
         (chunk (merge-pathnames "conversations/chan/00000000000000000001.sexp" directory))
         (facts (merge-pathnames "facts.sexp" directory)))
    (unwind-protect
         (progn
           (write-forms facts (list (list :transaction :version 1 :records
                                          (list (list :lisp-procedure-defined :workspace workspace :id "example" :source "s")))
                                    (list :lisp-procedure-retired :workspace workspace :id "old")))
           (write-forms chunk (list (list :conversation :id "chan" :directory workspace)
                                    (list :provider-item :wire-json old-wire)
                                    (list :tool-result :tool "procedure.run" :call-id "a" :status :ok
                                          :category :success :time 12 :output "Values:\nNIL")
                                    (list :provider-item :wire-json new-wire)
                                    (list :tool-result :tool "procedure.example" :call-id "b" :category :neutral
                                          :time 13 :output "Values:\nNIL")))
           (multiple-value-bind (stats missed unreadable)
               (review-call-stats directory workspace '("example"))
             (declare (ignore unreadable))
             (assert (zerop missed))
             (assert (equal (gethash "example" stats) (list 1 0 13 0 0))))
           (let ((audit (procedure-audit directory workspace)))
             (assert (= 1 (getf audit :defined-ids)))
             (assert (= 1 (getf audit :retirements)))
             (assert (= 1 (getf audit :successful-calls)))
             (assert (= 0 (getf audit :failed-calls)))))
      (uiop:delete-directory-tree directory :validate t :if-does-not-exist :ignore))))

(assert (eq :value (review-return (format nil "Output:~%hello~%Values:~%NIL"))))