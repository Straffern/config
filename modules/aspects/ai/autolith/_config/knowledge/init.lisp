(in-package #:autolith)

(defparameter *foreground-guidance*
  (uiop:read-file-string (merge-pathnames "foreground.org" *load-truename*)))
(defparameter *review-guidance*
  (uiop:read-file-string (merge-pathnames "annealing.org" *load-truename*)))

(define-context-contributor foreground-knowledge (request)
  "Guide knowledge capture during ordinary tool-enabled work."
  (unless (or (request-context-compaction-p request)
              (zerop (length (request-context-tool-namespaces request))))
    (make-context-contribution :identifier "foreground-knowledge"
                               :instruction *foreground-guidance* :priority 30)))

(unless (sb-int:encapsulated-p 'annealing--review-task 'workspace-guidance)
  (sb-int:encapsulate 'annealing--review-task 'workspace-guidance
    (lambda (original)
      (format nil "~A~2%~A" (funcall original) *review-guidance*))))

;;; Reviewers sometimes annotate evidence IDs with commentary. Normalize before validation.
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

(defun review-procedure-index (snapshot)
  "Summarize active procedures absent from the review, using only its workspace snapshot."
  (let* ((shown (loop for key in '(:objects :catalog)
                      append (loop for item in (getf snapshot key)
                                   when (eq (getf item :kind) :procedure) collect (getf item :id))))
         (entries (knowledge-base-procedures (getf snapshot :base) (getf snapshot :workspace)))
         (rows (loop for entry in entries for id = (getf entry :id)
                     unless (or (getf entry :retired-p) (member id shown :test #'equal))
                       collect (knowledge-catalog--row id (handler-case (procedure-documentation entry)
                                                            (knowledge-error () nil)))))
         (limit (knowledge-catalog--description-budget rows 8192)))
    (when rows
      (with-output-to-string (out)
        (loop for (id doc) in rows do
          (format out "- ~A~@[: ~A~]~%" id (knowledge-catalog--description doc limit)))))))

(unless (sb-int:encapsulated-p 'annealing--review-context 'workspace-index)
  (sb-int:encapsulate 'annealing--review-context 'workspace-index
    (lambda (original snapshot facts)
      (let ((views (funcall original snapshot facts))
            (index (review-procedure-index snapshot)))
        (if index
            (append views (list (list :label "Other workspace procedures (summaries only)"
                                      :content index)))
            views)))))

(load (merge-pathnames "routing.lisp" *load-truename*))
(load (merge-pathnames "admission.lisp" *load-truename*))
(load (merge-pathnames "evaluation.lisp" *load-truename*))

(unless (sb-int:encapsulated-p 'annealing--review-context 'usage)
  (sb-int:encapsulate 'annealing--review-context 'usage
    (lambda (original snapshot facts)
      (let ((views (funcall original snapshot facts))
            (usage (handler-case (review-usage snapshot)
                     (error () "Procedure history unavailable."))))
        (if usage
            (append views (list (list :label "Checkout procedure usage and similar candidates"
                                      :content usage)))
            views)))))