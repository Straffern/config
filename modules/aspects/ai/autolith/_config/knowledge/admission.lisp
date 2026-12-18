(in-package #:autolith)

(defun procedure-overlap (a b)
  "Dice similarity of procedure names and docs. Rank review candidates, never retire by score."
  (let ((size (+ (length a) (length b))))
    (if (zerop size) 0 (/ (* 2 (length (intersection a b :test #'equal))) size))))

(defun review-signature-terms (entry)
  (procedure-terms (format nil "~A ~A" (getf entry :id) (or (procedure-documentation entry) ""))))

(defun review-addition-p (decision snapshot)
  "Apply the extra evidence requirement only to new background procedures."
  (or (not (and (eq (getf decision :kind) :procedure)
                (equal (getf decision :action) "define")))
      (let* ((base (getf snapshot :base)) (workspace (getf snapshot :workspace))
             (existing (knowledge-base-procedure base workspace (getf decision :id))))
        (or (and existing (not (getf existing :retired-p)))
            (and (rest (remove-duplicates (getf decision :evidence) :test #'equal))
                 (not (find (getf decision :source) (knowledge-base-procedures base workspace)
                            :key (lambda (entry) (getf entry :source)) :test #'equal)))))))

(unless (sb-int:encapsulated-p 'annealing--decisions 'admission)
  (sb-int:encapsulate 'annealing--decisions 'admission
    (lambda (original value snapshot)
      (multiple-value-bind (decisions failure) (funcall original value snapshot)
        (values (if (or (equal (getf snapshot :workspace)
                               (namestring (merge-pathnames "platform/" (user-homedir-pathname))))
                        (and (getf snapshot :workspace)
                             (platform-primary (pathname (getf snapshot :workspace)))))
                    (remove-if-not (lambda (item) (review-addition-p item snapshot)) decisions)
                    decisions)
                failure)))))
