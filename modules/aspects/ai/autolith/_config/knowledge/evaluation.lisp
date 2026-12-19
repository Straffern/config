(in-package #:autolith)

(load (merge-pathnames "usage.lisp" *load-truename*))
(load (merge-pathnames "audit.lisp" *load-truename*))

(defun procedure-audit (directory workspace)
  "Count retained top-level tool completions and procedure churn. DIRECTORY contains facts.sexp and conversations/."
  (let ((definitions (make-hash-table :test 'equal)) (used (make-hash-table :test 'equal))
        (ok 0) (failed 0) (missed 0)
        (revisions 0) (repeats 0) (retired 0) (reviews 0) (unreadable 0))
    (knowledge--map-log-records (merge-pathnames "facts.sexp" directory)
      (lambda (record)
        (let* ((fields (rest record)) (id (getf fields :id)))
          (when (equal workspace (getf fields :workspace))
            (case (first record)
              (:annealing-reviewed (incf reviews))
              (:lisp-procedure-retired (incf retired))
              (:lisp-procedure-defined
               (let ((old (gethash id definitions)) (source (getf fields :source)))
                 (when old (incf revisions))
                 (when (equal old source) (incf repeats))
                 (setf (gethash id definitions) source))))))))
    (multiple-value-bind (stats unmatched skipped) (review-call-stats directory workspace)
      (maphash (lambda (id row)
                 (incf ok (first row))
                 (incf failed (second row))
                 (when (plusp (first row)) (setf (gethash id used) t))) stats)
      (setf missed unmatched unreadable skipped))
    (list :reviews reviews :defined-ids (hash-table-count definitions) :redefinitions revisions
          :identical repeats :retirements retired :successful-calls ok :failed-calls failed
          :successful-ids (hash-table-count used) :unmatched missed :unreadable unreadable)))

(defun procedure-neighbors (base workspace &optional (minimum 1/2))
  (let ((entries (loop for e in (knowledge-base-procedures base workspace)
                       unless (getf e :retired-p) collect (cons (getf e :id) (review-signature-terms e)))))
    (sort (loop for (left . others) on entries
                append (loop for right in others
                             for score = (procedure-overlap (cdr left) (cdr right))
                             when (>= score minimum) collect (list score (car left) (car right))))
          #'> :key #'first)))
