(in-package #:autolith)

(defparameter *repository-probes*
  '(("parent-conflict"
     "set -eu; c=$(jj --ignore-working-copy log -r @- --no-graph -T conflict); case $c in true) echo '\"conflicted\"';; false) echo '\"clean\"';; *) exit 1;; esac"
     ("conflicted" "Inspect jj resolve --list -r @-.")
     ("clean" "Inspect other stack layers."))
    ("worker-editor"
     "set -eu; for p in $(pgrep -u \"$USER\" -x jj || :); do if [ \"$(readlink /proc/$p/cwd || :)\" = \"$PWD\" ] && pgrep -P \"$p\" -x 'vim|nvim|emacs|nano|editor' >/dev/null; then echo '\"editor\"'; exit; fi; done; echo '\"not-seen\"'"
     ("editor"
      "Confirm worker ownership and resolve the interactive editor wait.")
     ("not-seen"
      "No direct editor child detected here. Check job activity, nested processes and provider state."))
    ("pr-head"
     "set -eu; b=$(jj --ignore-working-copy log -r @- --no-graph -T 'local_bookmarks.map(|b| b.name()).join(\" \")'); case $b in ''|*' '*|-*) echo '\"unresolved\"'; exit;; esac; h=$(gh pr view \"$b\" -R ~A --json headRefOid --jq .headRefOid); test -n \"$h\"; if [ \"$h\" = \"$(jj --ignore-working-copy log -r @- --no-graph -T commit_id)\" ]; then echo '\"matched\"'; else echo '\"different\"'; fi"
     ("matched" "Inspect checks for this exact SHA.")
     ("different" "Compare remote history before pushing or signing off.")
     ("unresolved" "Select one local bookmark on @- before comparing."))
    ("ci-status"
     "set -eu; b=$(jj --ignore-working-copy log -r @- --no-graph -T 'local_bookmarks.map(|b| b.name()).join(\" \")'); case $b in ''|*' '*|-*) echo '\"unresolved\"'; exit;; esac; gh pr view \"$b\" -R ~A --json statusCheckRollup --jq '([.statusCheckRollup[] | .conclusion // .state] | if any(. == \"FAILURE\" or . == \"ERROR\") then \"failed\" elif length > 0 and all(. == \"SUCCESS\") then \"success\" else \"unresolved\" end) | @json'"
     ("failed" "Read the failed job and compare parent.")
     ("success" "Check required contexts and current SHA separately.")
     ("unresolved" "Inspect missing, skipped or pending contexts."))))

(defun repository-probe-payload (spec prefix github)
  "Return contract and diagnosis JSON objects for explicit workspace installation."
  (unless (and (stringp github)
               (cl-ppcre:scan "\\A[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+\\z" github))
    (error "Expected GitHub OWNER/REPO."))
  (destructuring-bind (topic template &rest cases) spec
    (let ((command (format nil template github)))
      (list
       (json-object "op" "contract-define" "tool" "shell.run" "id"
                    (concatenate 'string prefix topic "-probe") "when"
                    (json-object "command" command "description" "?sample")
                    "observes"
                    (vector
                     (json-object "predicate" (concatenate 'string prefix "probe") "arguments"
                                  (vector "?sample" topic "$result"))))
       (json-object "save_as" (concatenate 'string prefix topic) "parameters"
                    #("?sample") "bindings"
                    (json-object "sample"
                                 (format nil "~a-~d" topic (get-universal-time)))
                    "hypotheses"
                    (map 'vector
                         (lambda (h)
                           (json-object "id" (first h) "repair" (second h)
                                        "predicts"
                                        (vector
                                         (vector (concatenate 'string prefix "probe") "?sample" topic
                                                 (first h)))))
                         cases)
                    "probes"
                    (vector
                     (json-object "tool" "shell.run" "arguments"
                                  (json-object "command" command "description"
                                               "?sample"))))))))