(in-package #:autolith)

;;; Providers that share one gateway. OWNED-BY selects a provider's models in the gateway's list, and
;;; PREFIX is what the gateway expects before their names. Models are listed without the prefix, so it
;;; goes back on in each request.

(defun gateway-credential-manager (name configuration)
  (api-key-credential-manager-create
   :provider-name name
   :pathname (configuration-api-keys-path configuration)))

(defun gateway-discover-models (configuration &key name models-endpoint owned-by prefix)
  (mapcar (lambda (model)
            (list* :name (subseq (getf model :name) (length prefix))
                   (uiop:remove-plist-key :name model)))
          (openai-compatible--fetch-models
           configuration
           :provider-name name
           :endpoint models-endpoint
           :credential-manager (gateway-credential-manager name configuration)
           :entry-predicate
           (lambda (entry)
             (and (equal owned-by (json-get entry "owned_by"))
                  (uiop:string-prefix-p prefix (json-get entry "id")))))))

(defclass gateway-chat-provider (openai-compatible-provider)
  ((prefix :initarg :prefix :reader gateway-chat-provider-prefix)))

(defmethod provider-reconfiguration-initargs append ((provider gateway-chat-provider))
  (list :prefix (gateway-chat-provider-prefix provider)))

(defmethod provider-request-object :around
    ((provider gateway-chat-provider) (conversation conversation) (tools vector)
     &key goal-context compaction-p)
  (declare (ignore goal-context compaction-p))
  (multiple-value-bind (request delivery) (call-next-method)
    (setf (gethash "model" request)
          (concatenate 'string
                       (gateway-chat-provider-prefix provider)
                       (config :model (provider-configuration provider))))
    (values request delivery)))

(defclass gateway-anthropic-provider (anthropic-api-key-provider)
  ((label :initarg :label :reader provider-account-label)))

(defmethod provider-reconfiguration-initargs append ((provider gateway-anthropic-provider))
  (list :label (provider-account-label provider)))

(defmethod provider-open-response-stream
    ((provider gateway-anthropic-provider) (request hash-table)
     &key credentials conversation)
  (declare (ignore conversation) (type oauth-credentials credentials))
  (provider-post-event-stream
   (config :provider-endpoint (provider-configuration provider))
   (json-encode-utf8 request)
   :headers
   (list (cons "Authorization"
               (format nil "Bearer ~A" (oauth-credentials-access-token credentials)))
         (cons "anthropic-version" *anthropic-api-version*)
         (cons "Content-Type" "application/json")
         (cons "Accept" "text/event-stream")
         (cons "User-Agent" (provider-user-agent)))))

(defun register-gateway-provider (name &key protocol endpoint models-endpoint owned-by prefix models)
  (register-provider
   name
   :description name
   :family (ecase protocol (:chat-completions :custom) (:anthropic-messages :anthropic))
   :models models
   :model-discovery
   (lambda (configuration)
     (gateway-discover-models configuration :name name :models-endpoint models-endpoint
                                            :owned-by owned-by :prefix prefix))
   ;; The model cache is keyed by this URL, which the providers share.
   :model-discovery-endpoint (format nil "~A#~A" models-endpoint name)
   :protocol protocol
   :endpoint endpoint
   :authenticator #'openai-compatible--authenticate
   :factory
   (lambda (configuration &key reasoning-summaries-p)
     (declare (ignore reasoning-summaries-p))
     (let ((common (list :configuration configuration
                         :credential-manager (gateway-credential-manager name configuration)
                         :session-id (make-identifier))))
       (ecase protocol
         (:chat-completions
          (apply #'make-instance 'gateway-chat-provider
                 :display-name name :family :custom :prefix prefix common))
         (:anthropic-messages
          (apply #'make-instance 'gateway-anthropic-provider :label name common)))))))
