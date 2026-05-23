;;; emux-agent.el --- Agent adapters for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'emux-core)
(require 'emux-model)

(cl-defstruct emux-agent-adapter
  kind
  command
  resume-command-fn
  detect-fn
  capture-fn
  hook-template-fn)

(defvar emux-agent-adapters nil
  "Registered agent adapters.")

(defun emux-register-agent-adapter (adapter)
  "Register ADAPTER as an available agent integration."
  (setq emux-agent-adapters
        (cons adapter
              (seq-remove
               (lambda (item)
                 (eq (emux-agent-adapter-kind item)
                     (emux-agent-adapter-kind adapter)))
               emux-agent-adapters)))
  adapter)

(defun emux-agent-adapter (kind)
  "Return adapter for KIND."
  (seq-find (lambda (adapter)
              (eq (emux-agent-adapter-kind adapter) kind))
            emux-agent-adapters))

(defun emux-agent-known-p (kind)
  "Return non-nil when KIND has a registered adapter."
  (and (emux-agent-adapter kind) t))

(defun emux-agent-detect (&optional command-line)
  "Detect a supported agent from COMMAND-LINE."
  (seq-some
   (lambda (adapter)
     (when-let ((detect-fn (emux-agent-adapter-detect-fn adapter)))
       (when (funcall detect-fn command-line)
         (emux-agent-adapter-kind adapter))))
   emux-agent-adapters))

(defun emux-agent-resume-command (kind session-id)
  "Build a resume command for agent KIND and SESSION-ID."
  (let ((adapter (emux-agent-adapter kind)))
    (unless adapter
      (error "No emux adapter for %S" kind))
    (funcall (emux-agent-adapter-resume-command-fn adapter) session-id)))

(defun emux-agent-capture-session (kind text)
  "Extract a session identifier for KIND from TEXT."
  (let ((adapter (emux-agent-adapter kind)))
    (when (and adapter (emux-agent-adapter-capture-fn adapter))
      (funcall (emux-agent-adapter-capture-fn adapter) text))))

(defun emux-agent-install-hooks (kind)
  "Return hook-installation template for KIND."
  (let ((adapter (emux-agent-adapter kind)))
    (unless adapter
      (error "No emux adapter for %S" kind))
    (when-let ((hook-template-fn (emux-agent-adapter-hook-template-fn adapter)))
      (funcall hook-template-fn))))

(defun emux-agent-bind-surface (session workspace surface kind native-session-id)
  "Bind SURFACE in WORKSPACE in SESSION to KIND and NATIVE-SESSION-ID."
  (let ((resume-command (emux-agent-resume-command kind native-session-id)))
    (oset surface agent-kind kind)
    (oset surface agent-session-id native-session-id)
    (emux-session-record-agent-session
     session
     (emux-make-agent-session
      :agent-kind kind
      :workspace-id (oref workspace id)
      :surface-id (oref surface id)
      :native-session-id native-session-id
      :cwd (oref surface cwd)
      :resume-command resume-command))))

(defun emux-agent-resume-plan (session)
  "Return restore actions for resumable surfaces in SESSION."
  (let (actions)
    (dolist (workspace (oref session workspaces))
      (dolist (surface (oref workspace surfaces))
        (when (and emux-auto-resume-agents
                   (emux-surface-agent-resumable-p surface))
          (push (list :workspace-id (oref workspace id)
                      :surface-id (oref surface id)
                      :agent-kind (oref surface agent-kind)
                      :resume-command
                      (emux-agent-resume-command
                       (oref surface agent-kind)
                       (oref surface agent-session-id)))
                actions))))
    (nreverse actions)))

(defun emux-agent-restore-summary (session)
  "Return a human-readable summary of resumable agents in SESSION."
  (mapcar (lambda (action)
            (format "%s:%s -> %s"
                    (plist-get action :workspace-id)
                    (plist-get action :surface-id)
                    (plist-get action :resume-command)))
          (emux-agent-resume-plan session)))

(defun emux--uuid-in-text (text)
  "Extract the first UUID-like token from TEXT."
  (when (string-match
         "\\b[0-9a-fA-F]\\{8\\}-[0-9a-fA-F]\\{4\\}-[0-9a-fA-F]\\{4\\}-[0-9a-fA-F]\\{4\\}-[0-9a-fA-F]\\{12\\}\\b"
         text)
    (match-string 0 text)))

(defun emux--command-contains-p (needle command-line)
  "Return non-nil when NEEDLE appears in COMMAND-LINE."
  (and command-line (string-match-p (regexp-quote needle) command-line)))

(defun emux-agent-register-default-adapters ()
  "Install built-in adapters for priority agents."
  (interactive)
  (emux-register-agent-adapter
   (make-emux-agent-adapter
    :kind 'claude-code
    :command "claude"
    :resume-command-fn (lambda (session-id)
                         (format "claude --resume %s" (shell-quote-argument session-id)))
    :detect-fn (lambda (command-line)
                 (or (emux--command-contains-p "claude " command-line)
                     (string= command-line "claude")))
    :capture-fn #'emux--uuid-in-text
    :hook-template-fn
    (lambda ()
      "Capture Claude Code session IDs from wrapper output or hook payloads.")))
  (emux-register-agent-adapter
   (make-emux-agent-adapter
    :kind 'codex
    :command "codex"
    :resume-command-fn (lambda (session-id)
                         (format "codex resume %s" (shell-quote-argument session-id)))
    :detect-fn (lambda (command-line)
                 (or (emux--command-contains-p "codex " command-line)
                     (string= command-line "codex")))
    :capture-fn #'emux--uuid-in-text
    :hook-template-fn
    (lambda ()
      "Capture Codex session IDs from CLI output or integration hooks.")))
  (emux-register-agent-adapter
   (make-emux-agent-adapter
    :kind 'kiro-cli
    :command "kiro-cli"
    :resume-command-fn (lambda (session-id)
                         (format "kiro-cli chat --resume-id %s"
                                 (shell-quote-argument session-id)))
    :detect-fn (lambda (command-line)
                 (or (emux--command-contains-p "kiro-cli " command-line)
                     (string= command-line "kiro-cli")))
    :capture-fn #'emux--uuid-in-text
    :hook-template-fn
    (lambda ()
      (mapconcat
       #'identity
       '("# Kiro session capture"
         "# Prefer explicit ID capture via `/session-id` or wrapper output."
         "# Fallback resume path: `kiro-cli chat --resume` in the original cwd.")
       "\n")))))

(emux-agent-register-default-adapters)

(provide 'emux-agent)

;;; emux-agent.el ends here
