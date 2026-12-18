(in-package #:autolith)

(defvar *review-call-cache* (make-hash-table :test 'equal :synchronized t))

(defun review-call-events (stream)
  "Keep only call identifiers, procedure names, outcomes and timestamps."
  (loop for record = (read stream nil) while record for fields = (rest record)
        for event =
          (case (first record)
            (:provider-item
             (let ((wire (getf fields :wire-json)))
               (when (and wire (search "function_call" wire) (search "procedure" wire))
                 (let* ((item (json-decode wire)) (args (gethash "arguments" item)))
                   (when (stringp args)
                     (let ((id (ignore-errors (gethash "id" (json-decode args)))))
                       (when (and (stringp id) (rule-name-p id))
                         (list :call (gethash "call_id" item) id))))))))
            (:tool-result
             (when (equal "procedure.run" (getf fields :tool))
               (list :result (getf fields :call-id) (getf fields :status) (getf fields :time)))))
        when event collect event))

(defun review-chunk (path workspace)
  (with-open-file (stream path)
    (let* ((*read-eval* nil) (header (read stream nil))
           (key (list workspace path)) (stamp (list (file-write-date path) (file-length stream)))
           (cached (gethash key *review-call-cache*)))
      (when (and (eq (first header) :conversation) (equal workspace (getf (rest header) :directory)))
        (unless (equal stamp (first cached))
          (setf cached (list stamp (getf (rest header) :id) (review-call-events stream))
                (gethash key *review-call-cache*) cached))
        cached))))

(defun review-call-stats (directory workspace)
  "Join across chunk boundaries, never across conversations. Return counts by ID and coverage gaps."
  (let ((pending (make-hash-table :test 'equal)) (stats (make-hash-table :test 'equal))
        (missed 0) (unreadable 0))
    (dolist (path (sort (directory (merge-pathnames "conversations/*/*.sexp" directory))
                        #'string< :key #'namestring))
      (handler-case
          (destructuring-bind (&optional stamp channel events) (review-chunk path workspace)
            (declare (ignore stamp))
            (loop for (kind call value time) in events for key = (cons channel call)
                  do (if (eq kind :call)
                         (setf (gethash key pending) value)
                         (let ((id (gethash key pending)))
                           (remhash key pending)
                           (if id
                               (let ((row (or (gethash id stats)
                                              (setf (gethash id stats) (list 0 0 0)))))
                                 (if (eq value :ok) (incf (first row)) (incf (second row)))
                                 (setf (third row) (max (third row) time)))
                               (incf missed))))))
        (error () (incf unreadable))))
    (values stats missed unreadable)))

(defun review-usage (snapshot)
  (let* ((base (getf snapshot :base)) (workspace (getf snapshot :workspace))
         (due (loop for item in (getf snapshot :objects) when (eq :procedure (getf item :kind))
                    collect (getf item :id))))
    (when due
      (multiple-value-bind (stats missed unreadable)
          (review-call-stats (uiop:pathname-directory-pathname (knowledge-base-pathname base)) workspace)
        (let ((neighbors (procedure-neighbors base workspace 2/5)))
          (with-output-to-string (out)
            (format out "Retained direct calls across versions. OK means tool completion only. Unmatched ~D, unreadable chunks ~D.~%" missed unreadable)
            (dolist (id due)
              (let ((related (loop for (score a b) in neighbors
                                   when (member id (list a b) :test #'equal)
                                     collect (if (equal id a) b a))))
                (format out "~A: ~A.~@[ Compare ~{~A~^, ~}.~]~%" id
                        (if (gethash id stats)
                            (destructuring-bind (ok failed last) (gethash id stats)
                              (multiple-value-bind (s m h day month year) (decode-universal-time last 0)
                                (declare (ignore s m h))
                                (format nil "~D OK, ~D failed, last ~D-~2,'0D-~2,'0D UTC" ok failed year month day)))
                            "no observed calls")
                        (subseq related 0 (min 2 (length related))))))))))))
