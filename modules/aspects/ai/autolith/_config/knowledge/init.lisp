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