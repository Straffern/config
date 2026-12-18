(in-package #:autolith)

(defun procedure-audit (directory workspace)
  "Count retained top-level tool completions and procedure churn. DIRECTORY contains facts.sexp and conversations/."
  (let ((definitions (make-hash-table :test 'equal)) (used (make-hash-table :test 'equal))
        (calls (make-hash-table :test 'equal)) (ok 0) (failed 0) (missed 0)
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
    (let ((*read-eval* nil))
      (dolist (path (directory (merge-pathnames "conversations/*/*.sexp" directory)))
        (handler-case
            (with-open-file (stream path)
              (let ((header (read stream nil)))
                (when (and (eq (first header) :conversation)
                           (equal workspace (getf (rest header) :directory)))
                  (loop for record = (read stream nil) while record for fields = (rest record)
                        do (case (first record)
                             (:provider-item
                              (let ((wire (getf fields :wire-json)))
                                (when (and wire (search "function_call" wire))
                                  (let ((item (json-decode wire)))
                                    (when (and (json-object-p item) (gethash "call_id" item))
                                      (setf (gethash (gethash "call_id" item) calls)
                                            (gethash "arguments" item)))))))
                             (:tool-result
                              (when (equal "procedure.run" (getf fields :tool))
                                (let* ((args (gethash (getf fields :call-id) calls))
                                       (id (and args (gethash "id" (json-decode args)))))
                                  (cond ((not (eq :ok (getf fields :status))) (incf failed))
                                        ((not id) (incf missed))
                                        (t (incf ok) (incf (gethash id used 0))))))))))))
          (error () (incf unreadable)))))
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
