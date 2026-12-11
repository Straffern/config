;;;; Load into the patched Autolith system. No network or credentials required.
(in-package #:autolith)

(let ((*context-contributors* nil)
      (*context-request-contributions* nil))
  (labels ((fixture (model enabled)
             (let* ((name (if enabled "test-cache-opt-in" "test-cache-default"))
                    (configuration (configuration-copy (configuration-create)
                                      :provider-validation-p nil :model-provider name :model model)))
               (register-openai-compatible-provider
                :name name :models (list model) :endpoint "http://127.0.0.1:1/v1/chat/completions"
                :claude-durable-cache-p enabled)
               (values (funcall (provider-registration-factory (provider-registration-find name))
                                configuration)
                       (conversation-create configuration))))
           (project (provider conversation)
             (provider-request-object provider conversation #() :goal-context "VOLATILE"))
           (markers (request)
             (loop for message across (json-get request "messages") for index from 0
                   for content = (json-get message "content")
                   when (or (json-get message "cache_control")
                            (and (vectorp content) (not (stringp content))
                                 (some (lambda (part) (json-get part "cache_control")) content)))
                     collect index)))
    (dolist (model '("claude-opus-5-5" "claude-sonnet-5-5" "claude-haiku-5-5"))
      (multiple-value-bind (provider conversation) (fixture model t)
        (conversation-append-user-message conversation "DURABLE-1")
        (let ((request (project provider conversation)))
          (assert (equal '(0 1) (markers request)))
          (assert (equal "explicit" (json-get (json-get request "prompt_cache_options") "mode"))))
        (conversation-append-provider-item
         conversation (json-object "type" "function_call" "call_id" "test-call"
                                   "name" "inspect" "arguments" "{}"))
        (conversation-append-provider-item
         conversation (json-object "type" "function_call_output" "call_id" "test-call"
                                   "output" "DURABLE-2"))
        (let* ((request (project provider conversation))
               (messages (json-get request "messages")))
          (assert (equal '(0 3) (markers request)))
          (assert (equal "tool" (json-get (aref messages 3) "role")))
          (assert (equal "VOLATILE" (json-get (aref messages 4) "content"))))
        (assert (getf (provider-reconfiguration-initargs provider) :claude-durable-cache-p))))
    (dolist (model '("gpt-6.2-sol" "gemini-4-neon" "agy/claude-opus-5-5" "claude-custom-alias"))
      (assert (string= (json-encode (multiple-value-call #'project (fixture model nil)))
                       (json-encode (multiple-value-call #'project (fixture model t))))))
    (let ((request (multiple-value-call #'project (fixture "claude-opus-5-5" nil))))
      (assert (null (markers request)))
      (assert (null (json-get request "prompt_cache_options"))))))
(format t "Claude durable cache request checks passed.~%")