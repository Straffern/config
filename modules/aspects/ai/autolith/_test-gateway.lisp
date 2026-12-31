(in-package #:autolith)

;;; Load the generated providers.lisp first.

(labels ((provider (name model)
           (let ((configuration (configuration-copy (configuration-create)
                                                    :provider-validation-p nil
                                                    :model-provider name
                                                    :model model)))
             (values (funcall (provider-registration-factory (provider-registration-find name))
                              configuration)
                     configuration)))
         (reconfigured (provider configuration)
           (apply #'make-instance (class-of provider)
                  :configuration configuration
                  (provider-reconfiguration-initargs provider)))
         (wire-model (name model)
           (multiple-value-bind (provider configuration) (provider name model)
             (let ((conversation (conversation-create configuration)))
               (conversation-append-user-message conversation "hi")
               (json-get (provider-request-object (reconfigured provider configuration)
                                                  conversation #())
                         "model"))))
         (header (name headers)
           (rest (assoc name headers :test #'string-equal))))
  ;; Requests carry the gateway's prefix, also after the provider is reconfigured.
  (loop for (name model expected) in '(("cc" "claude-opus-5-6" "claude-opus-5-6")
                                       ("cx" "gpt-6-luna" "gpt-6-luna")
                                       ("agy" "gemini-4-neon" "agy/gemini-4-neon")
                                       ("go" "glm-5.4" "opencode-go/glm-5.4")
                                       ("zen" "gpt-5" "opencode-zen/gpt-5")
                                       ("fw" "kimi-k3" "fireworks/kimi-k3"))
        do (assert (equal expected (wire-model name model))))
  ;; Discovery keeps one upstream's models and drops the prefix.
  (let ((original (symbol-function 'openai-compatible--fetch-models))
        (body (json-encode
               (json-object
                "data" (vector (json-object "id" "gpt-6-luna" "owned_by" "openai")
                               (json-object "id" "opencode-go/glm-5.4" "owned_by" "opencode-go"
                                            "context_length" 1000))))))
    (unwind-protect
         (progn
           (setf (symbol-function 'openai-compatible--fetch-models)
                 (lambda (configuration &key entry-predicate &allow-other-keys)
                   (declare (ignore configuration))
                   (openai-compatible--decode-model-list body :entry-predicate entry-predicate)))
           (assert (equal '((:name "glm-5.4" :context-window 1000))
                          (funcall (provider-registration-model-discovery
                                    (provider-registration-find "go"))
                                   (configuration-create)))))
      (setf (symbol-function 'openai-compatible--fetch-models) original)))
  ;; Anthropic Messages requests use the gateway's bearer key, never x-api-key.
  (let ((original (symbol-function 'provider-post-event-stream)) url headers)
    (unwind-protect
         (progn
           (setf (symbol-function 'provider-post-event-stream)
                 (lambda (request-url body &key ((:headers request-headers)) &allow-other-keys)
                   (declare (ignore body))
                   (setf url request-url headers request-headers)
                   (values nil 200 nil)))
           (provider-open-response-stream
            (provider "cc" "claude-opus-5-6") (json-object)
            :credentials (make-instance 'oauth-credentials :access-token "test-token"
                                                           :account-id "api-key/cc"))
           (assert (uiop:string-suffix-p url "/v1/messages"))
           (assert (string= "Bearer test-token" (header "Authorization" headers)))
           (assert (null (header "x-api-key" headers))))
      (setf (symbol-function 'provider-post-event-stream) original))))
(format t "Gateway provider checks passed.~%")
