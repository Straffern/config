(in-package #:autolith)

(labels ((registration (name) (provider-registration-find name))
         (factory (name configuration)
           (funcall (provider-registration-factory (registration name)) configuration))
         (headers-value (name headers)
           (rest (assoc name headers :test #'string-equal))))
  (dolist (name '("claude-opus-5" "claude-sonnet-4-6" "claude-haiku-4-5"
                  "claude-fable-5" "claude-mythos-1"))
    (assert (cliproxy-claude-model-p name)))
  (dolist (name '("agy/claude-opus-5" "claude-custom-alias" "gpt-6" "gemini-4"))
    (assert (not (cliproxy-claude-model-p name))))
  (let* ((configuration
           (configuration-copy (configuration-create)
                               :provider-validation-p nil
                               :model-provider "cliproxy-claude"
                               :model "claude-sonnet-4-6"))
         (openai (registration "cliproxy"))
         (claude (registration "cliproxy-claude"))
         (provider (factory "cliproxy-claude" configuration))
         (conversation (conversation-create configuration)))
    (assert (eq :chat-completions (provider-registration-protocol openai)))
    (assert (eq :anthropic-messages (provider-registration-protocol claude)))
    (assert (string= *cliproxy-openai-endpoint* (provider-registration-endpoint openai)))
    (assert (string= *cliproxy-anthropic-endpoint* (provider-registration-endpoint claude)))
    ;; Declared models make direct Claude routes available before the first discovery refresh.
    (let ((models (mapcar #'provider-model-name (provider-registration-models claude))))
      (dolist (name '("claude-opus-5-5" "claude-sonnet-5-5"
                      "claude-haiku-5-5" "claude-fable-5-2"))
        (assert (member name models :test #'string=)))
      (assert (not (find "agy/" models :test #'uiop:string-prefix-p))))
    (assert (typep provider 'cliproxy-anthropic-provider))
    (assert (string= "cliproxy"
                     (api-key-credential-source-provider-name
                      (credential-manager-primary-source
                       (provider-credential-manager provider)))))
    (let ((replacement
            (apply #'make-instance (class-of provider)
                   :configuration configuration
                   (provider-reconfiguration-initargs provider))))
      (assert (typep replacement 'cliproxy-anthropic-provider))
      (assert (eq (provider-credential-manager provider)
                  (provider-credential-manager replacement))))
    (let ((original (symbol-function 'openai-compatible--fetch-models))
          (entries (mapcar (lambda (id) (json-object "id" id))
                           '("claude-opus-5" "gpt-6" "claude-custom-alias" "gemini-4"))))
      (unwind-protect
           (progn
             (setf (symbol-function 'openai-compatible--fetch-models)
                   (lambda (configuration &rest arguments &key entry-predicate &allow-other-keys)
                     (declare (ignore configuration arguments))
                     (mapcar (lambda (entry) (json-get entry "id"))
                             (remove-if-not entry-predicate entries))))
             (assert (equal '("gpt-6" "claude-custom-alias" "gemini-4")
                            (cliproxy-discover-models configuration nil)))
             (assert (equal '("claude-opus-5")
                            (cliproxy-discover-models configuration t))))
        (setf (symbol-function 'openai-compatible--fetch-models) original)))
    ;; The Anthropic transport uses CLIProxy's bearer contract, never upstream x-api-key.
    (let ((original (symbol-function 'provider-post-event-stream)) captured-url captured-headers)
      (unwind-protect
           (progn
             (setf (symbol-function 'provider-post-event-stream)
                   (lambda (url body &key headers &allow-other-keys)
                     (declare (ignore body))
                     (setf captured-url url captured-headers headers)
                     (values nil 200 nil)))
             (provider-open-response-stream
              provider (json-object)
              :credentials (make-instance 'oauth-credentials
                                          :access-token "test-token"
                                          :account-id "api-key/cliproxy"))
             (assert (string= *cliproxy-anthropic-endpoint* captured-url))
             (assert (string= "Bearer test-token"
                              (headers-value "Authorization" captured-headers)))
             (assert (string= *anthropic-api-version*
                              (headers-value "anthropic-version" captured-headers)))
             (assert (string= "application/json"
                              (headers-value "Content-Type" captured-headers)))
             (assert (string= "text/event-stream"
                              (headers-value "Accept" captured-headers)))
             (assert (null (headers-value "x-api-key" captured-headers))))
        (setf (symbol-function 'provider-post-event-stream) original)))
    (conversation-append-user-message conversation "DURABLE-1")
    (multiple-value-bind (request delivery)
        (provider-request-object provider conversation #() :goal-context "VOLATILE")
      (declare (ignore delivery))
      (let ((first-markers (provider-request-cache-breakpoints provider request)))
        (assert (plusp (length first-markers)))
        (conversation-append-provider-item
         conversation (json-object "type" "function_call" "call_id" "test-call"
                                   "name" "inspect" "arguments" "{}"))
        (conversation-append-provider-item
         conversation (json-object "type" "function_call_output" "call_id" "test-call"
                                   "output" "DURABLE-2"))
        (multiple-value-bind (grown-request grown-delivery)
            (provider-request-object provider conversation #() :goal-context "VOLATILE")
          (declare (ignore grown-delivery))
          (let ((messages (json-get grown-request "messages"))
                (grown-markers (provider-request-cache-breakpoints provider grown-request)))
            (assert (plusp (length grown-markers)))
            (assert (not (equal grown-markers first-markers)))
            (assert (find "tool_result" messages
                          :test (lambda (type message)
                                  (let ((content (json-get message "content")))
                                    (and (vectorp content)
                                         (find type content :test #'string=
                                               :key (lambda (block) (json-get block "type"))))))))
            (assert (search "VOLATILE"
                            (json-encode (aref messages (1- (length messages))))))
            ))))))
(format t "CLIProxy extension checks passed.~%")
