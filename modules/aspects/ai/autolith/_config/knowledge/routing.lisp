(in-package #:autolith)

(defparameter *repository-policies*
  '((:root "platform/" :prefix "ht." :minimum-traces 2 :rule-minimum-traces 2
     :readers ("platform-stack-status" "platform-pr-readiness" "platform-stack-restack-plan"
               "platform-stack-post-restack" "platform-worker-health" "platform-verification-plan"
               "platform-session-resume" "platform-blast-radius"))))

(defun procedure-terms (text)
  (remove-duplicates
   (loop for word in (uiop:split-string (string-downcase text)
                                        :separator '(#\Space #\Tab #\Newline #\- #\. #\? #\, #\/ #\:))
         when (and (>= (length word) 2)
                   (not (member word '("the" "is" "of" "and" "to" "in" "for" "on" "it" "my" "what" "can")
                                :test #'equal)))
           collect word)
   :test #'equal))

(defun repository-policy (workspace)
  "Match configured primary roots and jj pointers to their canonical repository."
  (when workspace
    (let* ((marker (merge-pathnames ".jj/repo" workspace))
           (repo (cond ((uiop:directory-exists-p marker) (truename (uiop:ensure-directory-pathname marker)))
                       ((uiop:file-exists-p marker)
                        (ignore-errors
                          (probe-file (uiop:ensure-directory-pathname
                                       (merge-pathnames (uiop:read-file-line marker)
                                                        (uiop:pathname-directory-pathname marker)))))))))
      (when repo
        (loop for policy in *repository-policies*
              for root = (merge-pathnames (getf policy :root) (user-homedir-pathname))
              when (equal repo (probe-file (merge-pathnames ".jj/repo/" root)))
                return (values policy (namestring root)))))))

(defun repository-seed-records (base source target policy)
  "Plan a first import. Preserve local definitions and retirements. Never import evidence or admission."
  (let ((view (knowledge--copy-base base)) (records nil))
    (flet ((stage (record)
             (when record
               (knowledge--reduce (knowledge-base-pathname view) view record)
               (push record records))))
      (dolist (id (getf policy :readers))
        (let ((entry (knowledge-base-procedure base source id)))
          (when (and entry (not (getf entry :retired-p))
                     (not (knowledge-base-procedure base target id)))
            (stage (procedure--definition-record target id (getf entry :source)
                                                 :now (get-universal-time))))))
      (loop for (scope owner name) being the hash-keys of (knowledge-base-schemas base)
            using (hash-value value)
            when (and (eq scope :workspace) (equal owner source)
                      (getf policy :prefix) (uiop:string-prefix-p (getf policy :prefix) name)
                      (zerop (knowledge--schema-version base (list :workspace target name))))
              do (stage (first (knowledge--plan-schema-definition view (first value)
                                                                  :scope :workspace :workspace target))))
      (loop for (entry version rule) in (knowledge-base-active-rules base :workspace source)
            for id = (getf entry :id)
            when (and version (equal source (getf entry :workspace))
                      (getf policy :prefix) (uiop:string-prefix-p (getf policy :prefix) id)
                      (not (knowledge-base-rule base id :workspace target)))
              do (stage (first (knowledge--plan-rule-definition view (rest rule) :scope :workspace
                                                               :workspace target :viewer target)))))
    (nreverse records)))

(defvar *seeded-workspaces* (make-hash-table :test 'equal :synchronized t))

(defun seed-repository-workspace (configuration policy source)
  (let* ((target (knowledge--workspace configuration))
         (key (list (configuration-fact-path configuration) target)))
    (when (and source (not (equal target source)) (not (gethash key *seeded-workspaces*)))
      (knowledge-transact configuration
        (lambda (base)
          (let ((records (repository-seed-records base source target policy)))
            (values records nil (not (null records))))))
      (setf (gethash key *seeded-workspaces*) t))))

(defvar *symbolic-intent* nil)

(defun focus-symbolic-rows (rows text limit)
  "Rank identifier hits above descriptions. Preserve source order on ties."
  (let ((terms (procedure-terms text)))
    (flet ((hits (s) (length (intersection terms (procedure-terms (or s "")) :test #'equal))))
      (let ((ranked (stable-sort
                     (loop for row in rows
                           for id = (first (uiop:split-string (first row)))
                           for local = (subseq id (1+ (or (position #\. id) -1)))
                           for score = (+ (* 4 (hits local)) (min 3 (hits (second row)))
                                          (if (search id text :test #'char-equal) 100 0))
                           collect (cons score row)) #'> :key #'car)))
        (mapcar #'cdr (subseq ranked 0 (min limit (length ranked))))))))

(unless (sb-int:encapsulated-p 'symbolic-knowledge-catalog-context 'focus)
  (sb-int:encapsulate 'symbolic-knowledge-catalog-context 'focus
    (lambda (original request)
      (let ((config (request-context-configuration request)))
        (multiple-value-bind (policy source) (repository-policy (knowledge--workspace config))
          (when (and (knowledge-active-p config)
                     (not (request-context-compaction-p request))
                     (not (zerop (length (request-context-tool-namespaces request)))))
            (handler-case (seed-repository-workspace config policy source)
              (error (e) (warn "Repository knowledge import failed: ~A" e))))))
      (let ((*symbolic-intent*
              (when (and (request-context-conversation request)
                         (not (request-context-compaction-p request)))
                (or (request-context-latest-user-text request) ""))))
        (funcall original request)))))

(dolist (name '(knowledge-catalog--rule-rows knowledge-catalog--predicate-rows))
  (unless (sb-int:encapsulated-p name 'focus)
    (let ((limit (if (eq name 'knowledge-catalog--rule-rows) 12 20)))
      (sb-int:encapsulate name 'focus
        (lambda (original base workspace)
          (let ((rows (funcall original base workspace)))
            (if (and *symbolic-intent* (> (length rows) limit))
                (focus-symbolic-rows rows *symbolic-intent* limit)
                rows)))))))
