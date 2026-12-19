(in-package #:autolith)

(defun procedure-overlap (a b)
  "Dice similarity of procedure names and docs. Rank review candidates, never retire by score."
  (let ((size (+ (length a) (length b))))
    (if (zerop size) 0 (/ (* 2 (length (intersection a b :test #'equal))) size))))

(defun review-signature-terms (entry)
  (procedure-terms (format nil "~A ~A" (getf entry :id) (or (procedure-documentation entry) ""))))

(defun review-addition-p (decision snapshot minimum)
  "Apply the extra evidence requirement only to new background procedures."
  (or (not (and (eq (getf decision :kind) :procedure)
                (equal (getf decision :action) "define")))
      (let* ((base (getf snapshot :base)) (workspace (getf snapshot :workspace))
             (existing (knowledge-base-procedure base workspace (getf decision :id))))
        (or (and existing (not (getf existing :retired-p)))
            (and (>= (length (remove-duplicates (getf decision :evidence) :test #'equal)) minimum)
                 (not (find (getf decision :source) (knowledge-base-procedures base workspace)
                            :key (lambda (entry) (getf entry :source)) :test #'equal)))))))

(defun admission-rule-fields (rule)
  "Convert review JSON arrays to the lists used by the knowledge store."
  (labels ((visit (x)
             (if (and (vectorp x) (not (stringp x))) (map 'list #'visit x) x)))
    (loop for key in '(:premises :guards :bindings :conclusion)
          append (list key (visit (getf rule key))))))

(defun admit-review (decisions snapshot policy)
  "Check new rules against the pre-review workspace, once per batch."
  (let ((minimum (getf policy :minimum-traces))
        (threshold (getf policy :rule-minimum-traces))
        (base (getf snapshot :base)) (workspace (getf snapshot :workspace))
        (view nil) (shapes nil))
    (labels ((new-rule-p (item)
               (and threshold (eq :rule (getf item :kind)) (equal "define" (getf item :action))
                    (not (getf (knowledge-base-rule base (getf item :id) :workspace workspace) :active))))
             (acceptable (item)
               (unless view
                 (setf view (knowledge-evaluate base :workspace workspace)
                       shapes (loop for (nil nil rule) in (knowledge-base-active-rules base :workspace workspace)
                                    collect (rule-shape (rest rule)))))
               (let* ((fields (admission-rule-fields (getf item :rule)))
                      (shape (rule-shape fields)) (patterns (getf fields :premises)))
                 (and (not (view-incomplete view)) (not (view-errors view))
                      patterns (not (member shape shapes :test #'equal))
                      (every (lambda (p) (and (consp p) (datalisp:view-holds view p))) patterns)
                      (push shape shapes)))))
      (loop for item in decisions
            when (and (or (not minimum) (review-addition-p item snapshot minimum))
                      (or (not (new-rule-p item))
                          (and (>= (length (remove-duplicates (getf item :evidence) :test #'equal)) threshold)
                               (handler-case (acceptable item) (error () nil)))))
              collect item))))

(unless (sb-int:encapsulated-p 'annealing--decisions 'admission)
  (sb-int:encapsulate 'annealing--decisions 'admission
    (lambda (original value snapshot)
      (multiple-value-bind (decisions failure) (funcall original value snapshot)
        (values (admit-review decisions snapshot (repository-policy (getf snapshot :workspace)))
                failure)))))
