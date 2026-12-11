;;;; Site-owned dual-protocol CLIProxy provider extension.
(in-package #:autolith)

(defparameter *cliproxy-provider-name* "cliproxy")
(defparameter *cliproxy-openai-endpoint* @OPENAI_ENDPOINT@)
(defparameter *cliproxy-anthropic-endpoint* @ANTHROPIC_ENDPOINT@)
(defparameter *cliproxy-models-endpoint* @MODELS_ENDPOINT@)

(defun cliproxy-claude-model-p (name)
  "Recognize canonical Claude model IDs, without accepting gateway aliases."
  (and (stringp name)
       (some (lambda (prefix) (uiop:string-prefix-p prefix name))
             '("claude-opus-" "claude-sonnet-" "claude-haiku-"
               "claude-fable-" "claude-mythos-"))))

(defun cliproxy-credential-manager (configuration)
  "Use CLIProxy's single stored bearer credential for both wire protocols."
  (api-key-credential-manager-create
   :provider-name *cliproxy-provider-name*
   :pathname (configuration-api-keys-path configuration)))

(defun cliproxy-discover-models (configuration keep-claude-p)
  "Discover CLIProxy models and retain exactly one side of the Claude partition."
  (openai-compatible--fetch-models
   configuration
   :provider-name *cliproxy-provider-name*
   :endpoint *cliproxy-models-endpoint*
   :credential-manager (cliproxy-credential-manager configuration)
   :entry-predicate
   (lambda (entry)
     (eq keep-claude-p (cliproxy-claude-model-p (json-get entry "id"))))))

(defclass cliproxy-anthropic-provider (anthropic-api-key-provider) ()
  (:documentation "Anthropic Messages transport through CLIProxy using its bearer credential."))

(defmethod provider-account-label ((provider cliproxy-anthropic-provider))
  (declare (ignore provider))
  *cliproxy-provider-name*)

(defmethod provider-open-response-stream
    ((provider cliproxy-anthropic-provider) (request hash-table)
     &key credentials conversation)
  "Open CLIProxy's Anthropic Messages endpoint with bearer authentication."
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

(defun cliproxy-anthropic-provider-create (configuration &key reasoning-summaries-p)
  (declare (ignore reasoning-summaries-p))
  (make-instance 'cliproxy-anthropic-provider
                 :configuration configuration
                 :credential-manager (cliproxy-credential-manager configuration)
                 :session-id (make-identifier)))

(register-provider
 *cliproxy-provider-name*
 :description *cliproxy-provider-name*
 :family :custom
 :model-discovery (lambda (configuration) (cliproxy-discover-models configuration nil))
 :model-discovery-endpoint *cliproxy-models-endpoint*
 :protocol :chat-completions
 :endpoint *cliproxy-openai-endpoint*
 :authenticator #'openai-compatible--authenticate
 :factory
 (lambda (configuration &key reasoning-summaries-p)
   (declare (ignore reasoning-summaries-p))
   (openai-compatible-provider-create
    configuration :name *cliproxy-provider-name* :family :custom)))

(register-provider
 "cliproxy-claude"
 :description "cliproxy-claude"
 :family :anthropic
 :model-discovery (lambda (configuration) (cliproxy-discover-models configuration t))
 :model-discovery-endpoint *cliproxy-models-endpoint*
 :protocol :anthropic-messages
 :endpoint *cliproxy-anthropic-endpoint*
 :authenticator #'openai-compatible--authenticate
 :factory #'cliproxy-anthropic-provider-create)
