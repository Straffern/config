(in-package #:autolith)
(defparameter *platform-readers*
  '("platform-stack-status" "platform-pr-readiness" "platform-stack-restack-plan"
    "platform-stack-post-restack" "platform-worker-health" "platform-verification-plan"
    "platform-session-resume" "platform-blast-radius"))


(defun procedure-terms (text)
  (remove-duplicates
   (loop for word in (uiop:split-string (string-downcase text)
                                        :separator '(#\Space #\Tab #\Newline #\- #\. #\? #\, #\/ #\:))
         when (and (>= (length word) 2)
                   (not (member word '("the" "is" "of" "and" "to" "in" "for" "on" "it" "my" "what" "can")
                                :test #'equal)))
           collect word)
   :test #'equal))

(defun rank-procedures (entries text)
  "Prefer matching identifiers, then documentation. Preserve catalog order on ties."
  (let ((terms (procedure-terms text)))
    (labels ((hits (s) (length (intersection terms (procedure-terms s) :test #'equal)))
             (score (entry)
               (+ (* 4 (hits (getf entry :id)))
                  (if (and (member (getf entry :id) *platform-readers* :test #'equal)
                           (plusp (hits (getf entry :id)))) 3 0)
                  (min 3 (hits (or (and (getf entry :source)
                                        (ignore-errors (procedure-documentation entry))) ""))))))
      (mapcar #'cdr (stable-sort (loop for e in entries collect (cons (score e) e)) #'> :key #'car)))))

(defvar *procedure-intent* nil)

(unless (sb-int:encapsulated-p 'knowledge-base-procedures 'intent)
  (sb-int:encapsulate 'knowledge-base-procedures 'intent
    (lambda (original base workspace)
      (let ((entries (funcall original base workspace)))
        (if *procedure-intent* (rank-procedures entries *procedure-intent*) entries)))))

(defun platform-primary (workspace)
  "Recognize sibling jj workspaces by their actual repository, not a name prefix."
  (let* ((primary (merge-pathnames "platform/" (user-homedir-pathname)))
         (repo (merge-pathnames ".jj/repo/" primary))
         (marker (merge-pathnames ".jj/repo" workspace)))
    (when (and (uiop:directory-exists-p repo)
               (equal (uiop:pathname-parent-directory-pathname primary)
                      (uiop:pathname-parent-directory-pathname workspace))
               (uiop:file-exists-p marker)
               (equal (truename repo)
                      (probe-file (uiop:ensure-directory-pathname
                                   (merge-pathnames (uiop:read-file-line marker)
                                                    (uiop:pathname-directory-pathname marker))))))
      (namestring primary))))


(defun platform-seed-records (base source target)
  "Plan a first import. Preserve local definitions and retirements. Never import evidence or admission."
  (let ((view (knowledge--copy-base base)) (records nil))
    (flet ((stage (record)
             (when record
               (knowledge--reduce (knowledge-base-pathname view) view record)
               (push record records))))
      (dolist (id *platform-readers*)
        (let ((entry (knowledge-base-procedure base source id)))
          (when (and entry (not (getf entry :retired-p))
                     (not (knowledge-base-procedure base target id)))
            (stage (procedure--definition-record target id (getf entry :source)
                                                 :now (get-universal-time))))))
      (loop for (scope owner name) being the hash-keys of (knowledge-base-schemas base)
            using (hash-value value)
            when (and (eq scope :workspace) (equal owner source) (uiop:string-prefix-p "ht." name)
                      (zerop (knowledge--schema-version base (list :workspace target name))))
              do (stage (first (knowledge--plan-schema-definition view (first value)
                                                                  :scope :workspace :workspace target))))
      (loop for (entry version rule) in (knowledge-base-active-rules base :workspace source)
            for id = (getf entry :id)
            when (and version (equal source (getf entry :workspace)) (uiop:string-prefix-p "ht." id)
                      (not (knowledge-base-rule base id :workspace target)))
              do (stage (first (knowledge--plan-rule-definition view (rest rule) :scope :workspace
                                                               :workspace target :viewer target)))))
    (nreverse records)))

(defvar *seeded-workspaces* (make-hash-table :test 'equal :synchronized t))

(defun seed-platform-workspace (configuration)
  (let* ((target (knowledge--workspace configuration))
         (key (list (configuration-fact-path configuration) target)))
    (unless (gethash key *seeded-workspaces*)
      (let ((source (platform-primary (pathname target))))
        (when source
          (knowledge-transact configuration
            (lambda (base)
              (let ((records (platform-seed-records base source target)))
                (values records nil (not (null records))))))
          (setf (gethash key *seeded-workspaces*) t))))))

(unless (sb-int:encapsulated-p 'procedure-catalog-context 'intent)
  (sb-int:encapsulate 'procedure-catalog-context 'intent
    (lambda (original request)
      (let ((config (request-context-configuration request)))
        (when (and (knowledge-active-p config) (not (request-context-compaction-p request))
                   (find "procedure" (request-context-tool-namespaces request) :test #'equal))
          (handler-case (seed-platform-workspace config)
            (error (e) (warn "Platform knowledge import failed: ~A" e))))
        (let ((*procedure-intent* (when (request-context-conversation request)
                                    (request-context-latest-user-text request))))
          (funcall original request))))))
