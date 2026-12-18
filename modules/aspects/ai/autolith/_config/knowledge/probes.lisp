(in-package #:autolith)

(defparameter *platform-probes*
  '(("worker-editor"
     "set -eu; for p in $(pgrep -u \"$USER\" -x jj || :); do if [ \"$(readlink /proc/$p/cwd || :)\" = \"$PWD\" ] && pgrep -P \"$p\" -x 'vim|nvim|emacs|nano|editor' >/dev/null; then echo '\"editor\"'; exit; fi; done; echo '\"not-seen\"'"
     ("editor"
      "Confirm worker ownership and resolve the interactive editor wait.")
     ("not-seen"
      "No direct editor child detected here. Check job activity, nested processes and provider state."))
    ("pr-head"
     "set -eu; b=$(jj --ignore-working-copy log -r @- --no-graph -T 'local_bookmarks.map(|b| b.name()).join(\" \")'); case $b in ''|*' '*|-*) echo '\"unresolved\"'; exit;; esac; h=$(gh pr view \"$b\" -R heretask/platform --json headRefOid --jq .headRefOid); test -n \"$h\"; if [ \"$h\" = \"$(jj --ignore-working-copy log -r @- --no-graph -T commit_id)\" ]; then echo '\"matched\"'; else echo '\"different\"'; fi"
     ("matched" "Inspect checks for this exact SHA.")
     ("different" "Compare remote history before pushing or signing off.")
     ("unresolved" "Select one local bookmark on @- before comparing."))
    ("ci-status"
     "set -eu; b=$(jj --ignore-working-copy log -r @- --no-graph -T 'local_bookmarks.map(|b| b.name()).join(\" \")'); case $b in ''|*' '*|-*) echo '\"unresolved\"'; exit;; esac; gh pr view \"$b\" -R heretask/platform --json statusCheckRollup --jq '([.statusCheckRollup[] | .conclusion // .state] | if any(. == \"FAILURE\" or . == \"ERROR\") then \"failed\" elif length > 0 and all(. == \"SUCCESS\") then \"success\" else \"unresolved\" end) | @json'"
     ("failed" "Read the failed job and compare parent.")
     ("success" "Check required contexts and current SHA separately.")
     ("unresolved" "Inspect missing, skipped or pending contexts."))))

(defun platform-probe-payload (spec)
  "Return contract and diagnosis JSON objects for explicit workspace installation."
  (destructuring-bind
      (topic command &rest cases)
      spec
    (list
     (json-object "op" "contract-define" "tool" "shell.run" "id"
                  (concatenate 'string "ht." topic "-probe") "when"
                  (json-object "command" command "description" "?sample")
                  "observes"
                  (vector
                   (json-object "predicate" "ht.probe" "arguments"
                                (vector "?sample" topic "$result"))))
     (json-object "save_as" (concatenate 'string "ht." topic) "parameters"
                  #("?sample") "bindings"
                  (json-object "sample"
                               (format nil "~a-~d" topic (get-universal-time)))
                  "hypotheses"
                  (map 'vector
                       (lambda (h)
                         (json-object "id" (first h) "repair" (second h)
                                      "predicts"
                                      (vector
                                       (vector "ht.probe" "?sample" topic
                                               (first h)))))
                       cases)
                  "probes"
                  (vector
                   (json-object "tool" "shell.run" "arguments"
                                (json-object "command" command "description"
                                             "?sample")))))))