(in-package #:autolith)

(defparameter *repository-policies*
  '((:root "platform/" :prefix "ht." :minimum-traces 2 :rule-minimum-traces 2
     :readers ("platform-stack-status" "platform-pr-readiness" "platform-stack-restack-plan"
               "platform-stack-post-restack" "platform-worker-health" "platform-verification-plan"
               "platform-session-resume" "platform-blast-radius"))))

(defvar *preferred-readers* nil)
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
                  (if (and (member (getf entry :id) *preferred-readers* :test #'equal)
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

(unless (sb-int:encapsulated-p 'procedure-catalog-context 'intent)
  (sb-int:encapsulate 'procedure-catalog-context 'intent
    (lambda (original request)
      (let ((config (request-context-configuration request)))
        (multiple-value-bind (policy source) (repository-policy (knowledge--workspace config))
          (when (and (knowledge-active-p config) (not (request-context-compaction-p request))
                     (find "procedure" (request-context-tool-namespaces request) :test #'equal))
            (handler-case (seed-repository-workspace config policy source)
              (error (e) (warn "Repository knowledge import failed: ~A" e))))
          (let ((*preferred-readers* (getf policy :readers))
                (*procedure-intent* (when (request-context-conversation request)
                                      (request-context-latest-user-text request))))
            (funcall original request)))))))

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
