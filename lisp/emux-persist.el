;;; emux-persist.el --- Persistence for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'json)
(require 'emux-core)
(require 'emux-model)
(require 'emux-agent)

(defcustom emux-session-state-file
  (expand-file-name "session-state.json" emux-state-directory)
  "Path for persisted emacs-mux session state."
  :type 'file)

(defcustom emux-agent-sessions-file
  (expand-file-name "agent-sessions.json" emux-state-directory)
  "Path for persisted emacs-mux agent session metadata."
  :type 'file)

(defvar emux-current-session nil
  "Current in-memory `emux-session' instance.")

(defun emux-session-serialize (session)
  "Return SESSION as a JSON-ready alist."
  (emux-session-to-alist session))

(defun emux-session-deserialize (data)
  "Return `emux-session' built from DATA."
  (emux-session-from-alist data))

(defun emux-agent-sessions-serialize (session)
  "Return agent sessions from SESSION as JSON-ready objects."
  (mapcar #'emux-agent-session-to-alist (oref session agent-sessions)))

(defun emux--write-json-file (file payload)
  "Write PAYLOAD to FILE as pretty JSON."
  (emux--ensure-state-directory)
  (with-temp-file file
    (insert (json-encode payload))
    (insert "\n")))

(defun emux--read-json-file (file)
  "Read and decode FILE as JSON alist data."
  (when (file-exists-p file)
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-min))
      (json-parse-buffer :object-type 'alist :array-type 'list :null-object nil))))

(defun emux-save-session (&optional session)
  "Persist SESSION or `emux-current-session'."
  (interactive)
  (let ((session (or session emux-current-session)))
    (unless session
      (error "No emux session to save"))
    (oset session updated-at (emux--timestamp))
    (emux--write-json-file emux-session-state-file (emux-session-serialize session))
    (emux--write-json-file emux-agent-sessions-file (emux-agent-sessions-serialize session))
    session))

(defun emux-load-session ()
  "Load persisted session state from disk."
  (interactive)
  (let ((session-data (emux--read-json-file emux-session-state-file))
        (agent-data (emux--read-json-file emux-agent-sessions-file)))
    (when session-data
      (let ((session (emux-session-deserialize session-data)))
        (when agent-data
          (oset session agent-sessions
                (mapcar #'emux-agent-session-from-alist agent-data)))
        (setq emux-current-session session)))))

(defun emux-restore-plan (&optional session)
  "Return structured restore plan for SESSION or `emux-current-session'."
  (let ((session (or session emux-current-session)))
    (unless session
      (error "No emux session available"))
    (list
     :session-id (oref session id)
     :workspace-order (oref session workspace-order)
     :workspaces
     (mapcar
      (lambda (workspace)
        (list :workspace-id (oref workspace id)
              :name (oref workspace name)
              :status (oref workspace status)
              :root-directory (oref workspace root-directory)
              :active-pane-id (oref workspace active-pane-id)
              :pane-tree (oref workspace pane-tree)
              :surface-count (length (oref workspace surfaces))
              :resumable-surfaces
              (seq-filter
               #'identity
               (mapcar
                (lambda (surface)
                  (when (emux-surface-agent-resumable-p surface)
                    (list :surface-id (oref surface id)
                          :agent-kind (oref surface agent-kind)
                          :resume-command
                          (emux-agent-resume-command
                           (oref surface agent-kind)
                           (oref surface agent-session-id)))))
                (oref workspace surfaces)))))
      (oref session workspaces))
     :agent-resume-plan (emux-agent-resume-plan session))))

(provide 'emux-persist)

;;; emux-persist.el ends here
