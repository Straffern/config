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

(assert (equal (annealing-evidence--normalize
                '(:object ("evidence" (:array "abc: note" "abc" "other"))) '("abc"))
               '(:object ("evidence" (:array "abc" "other")))))

(let* ((example (find-if (lambda (line) (uiop:string-prefix-p "{" line))
                         (uiop:split-string *review-guidance* :separator '(#\Newline))))
       (base (make-instance 'knowledge-base :pathname #p"test.sexp"))
       (decision (list :kind :rule :id "failed-build-attempt" :action "define"
                       :rule (annealing--rule-source example)))
       (staged (annealing--stage (list :base base :workspace "test") (list decision)
                                 :now (get-universal-time))))
  (assert (search example (annealing--review-task)))
  (assert (= 1 (length (knowledge-base-active-rules staged :workspace "test")))))