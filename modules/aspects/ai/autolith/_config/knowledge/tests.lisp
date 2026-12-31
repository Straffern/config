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

(let* ((base (make-instance 'knowledge-base :pathname #p"test.sexp"))
       (source "/source/") (target "/target/"))
  (dolist (id '("platform-stack-status" "platform-merge-gate" "unrelated"))
    (knowledge--reduce #p"test.sexp" base
                       (procedure--definition-record source id "(lambda (&key) 42)" :now 1)))
  (let ((records (repository-seed-records base source target (first *repository-policies*))))
    (assert (= 1 (length records)))
    (assert (equal "platform-stack-status" (getf (rest (first records)) :id)))
    (knowledge--reduce #p"test.sexp" base (first records))
    (assert (null (repository-seed-records base source target (first *repository-policies*))))))

(load (merge-pathnames "evaluation.lisp" *load-truename*))
(assert (null (repository-policy #p"/unrelated/")))

(assert (null (rule-audit (make-instance 'knowledge-base :pathname #p"test.sexp") "/test/")))
(let ((one '(:premises (("x" "?a")) :conclusion ("y" "?a")))
      (two '(:premises (("x" "?b")) :conclusion ("y" "?b"))))
  (assert (equal (rule-shape one) (rule-shape two)))
  (assert (not (equal (rule-shape one) (rule-shape (list* :guards '((">" "?b" 0)) two))))))

(let* ((base (make-instance 'knowledge-base :pathname #p"test.sexp"))
       (snapshot (list :base base :workspace "/test/"))
       (source "(lambda (&key) 42)"))
  (knowledge--reduce #p"test.sexp" base (procedure--definition-record "/test/" "old" source :now 1))
  (flet ((allow (id text traces &optional (minimum 2))
           (review-addition-p (list :kind :procedure :action "define" :id id :source text :evidence traces)
                              snapshot minimum)))
    (assert (not (allow "new" "new" '("one" "two") 3)))
    (assert (allow "old" "revision" '("one")))
    (assert (not (allow "new" "new" '("one" "one"))))
    (assert (not (allow "new" source '("one" "two"))))
    (assert (allow "new" "new" '("one" "two")))))

(let* ((snapshot (list :base (make-instance 'knowledge-base :pathname #p"test.sexp") :workspace "/test/"))
       (policy '(:rule-minimum-traces 2))
       (proposal '(:id "new" :kind :rule :action "define" :evidence ("one" "two")
                   :rule (:premises #(#("missing" "?x")) :conclusion #("out" "?x"))))
       (retain '(:id "old" :kind :rule :action "retain"))
       (batch (list proposal retain)))
  (assert (equal (list retain) (admit-review batch snapshot policy)))
  (assert (equal batch (admit-review batch snapshot nil))))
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

(let ((rows '(("alpha workspace v1" "verification") ("ht.verified workspace v1" nil)
              ("ht.other workspace v1" "verification"))))
  (assert (equal (focus-symbolic-rows rows "ht.verified verification" 2)
                 (list (second rows) (first rows))))
  (assert (equal (focus-symbolic-rows rows "unrelated" 1) (list (first rows)))))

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
           (write-forms facts (list (list :lisp-procedure-defined :workspace workspace :id "example" :source "s")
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

(let* ((directory (merge-pathnames (format nil "autolith-knowledge-test-~D/" (get-internal-real-time))
                                   #p"/tmp/"))
       (configuration (setinka:make-configuration
                       :overrides (list :knowledge-mode :active
                                        :working-directory directory
                                        :data-root directory)))
       (original (symbol-function 'seed-repository-workspace))
       (calls nil))
  (unwind-protect
       (progn
         (setf (symbol-function 'seed-repository-workspace)
               (lambda (configuration policy source)
                 (push (list configuration policy source) calls)))
          (symbolic-knowledge-catalog-context
           (make-instance 'request-context :configuration configuration
                                           :conversation nil
                                           :tool-namespaces (vector "learn" "use")
                                           :compaction-p nil))
          (assert (= 1 (length calls)))
          (symbolic-knowledge-catalog-context
           (make-instance 'request-context :configuration configuration
                                           :conversation nil
                                           :tool-namespaces (vector "learn" "use")
                                           :compaction-p t))
          (assert (= 1 (length calls)))
          (symbolic-knowledge-catalog-context
           (make-instance 'request-context :configuration configuration
                                           :conversation nil
                                           :tool-namespaces #()
                                           :compaction-p nil))
          (assert (= 1 (length calls))))
    (setf (symbol-function 'seed-repository-workspace) original)
    (uiop:delete-directory-tree directory :validate t :if-does-not-exist :ignore)))

(assert (eq :value (review-return (format nil "Output:~%hello~%Values:~%NIL"))))