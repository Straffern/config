(in-package #:autolith)

(load (merge-pathnames "usage.lisp" *load-truename*))

(defun procedure-audit (directory workspace)
  "Count retained top-level tool completions and procedure churn. DIRECTORY contains facts.sexp and conversations/."
  (let ((definitions (make-hash-table :test 'equal)) (used (make-hash-table :test 'equal))
        (ok 0) (failed 0) (missed 0)
        (revisions 0) (repeats 0) (retired 0) (reviews 0) (unreadable 0))
    (labels ((visit (record)
               (let* ((fields (rest record)) (id (getf fields :id)))
                 (if (eq :transaction (first record))
                     (mapc #'visit (getf fields :records))
                     (when (equal workspace (getf fields :workspace))
                       (case (first record)
                         (:annealing-reviewed (incf reviews))
                         (:lisp-procedure-retired (incf retired))
                         (:lisp-procedure-defined
                          (let ((old (gethash id definitions)) (source (getf fields :source)))
                            (when old (incf revisions))
                            (when (equal old source) (incf repeats))
                            (setf (gethash id definitions) source)))))))))
      (sexp-store:log-map #'visit (merge-pathnames "facts.sexp" directory)))
    (multiple-value-bind (stats unmatched skipped) (review-call-stats directory workspace)
      (maphash (lambda (id row)
                 (incf ok (first row))
                 (incf failed (second row))
                 (when (plusp (first row)) (setf (gethash id used) t))) stats)
      (setf missed unmatched unreadable skipped))
    (list :reviews reviews :defined-ids (hash-table-count definitions) :redefinitions revisions
          :identical repeats :retirements retired :successful-calls ok :failed-calls failed
          :successful-ids (hash-table-count used) :unmatched missed :unreadable unreadable)))
