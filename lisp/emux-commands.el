;;; emux-commands.el --- Interactive entry points for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'pp)
(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'emux-model)
(require 'emux-agent)
(require 'emux-terminal)
(require 'emux-layout)
(require 'emux-sidebar)
(require 'emux-persist)

(defun emux-current-workspace ()
  "Return the current workspace from `emux-current-session'."
  (and emux-current-session
       (emux-session-current-workspace emux-current-session)))

(defun emux-current-pane-id ()
  "Return the currently selected emux pane ID."
  (or (window-parameter (selected-window) 'emux-pane-id)
      (when-let ((workspace (emux-current-workspace)))
        (oref workspace active-pane-id))))

(defun emux-current-pane ()
  "Return the current pane object."
  (when-let ((workspace (emux-current-workspace))
             (pane-id (emux-current-pane-id)))
    (emux-workspace-find-pane workspace pane-id)))

(defun emux-current-surface ()
  "Return the active surface in the current pane."
  (when-let ((workspace (emux-current-workspace))
             (pane (emux-current-pane)))
    (emux-pane-primary-surface workspace pane)))

(defun emux--require-multiple-surfaces (pane)
  "Signal a user-facing error unless PANE has at least two surfaces."
  (unless pane
    (error "No current pane"))
  (unless (> (length (oref pane surface-ids)) 1)
    (user-error
     "Current pane has only one surface; create another with `M-x emux-new-surface' first"))
  pane)

(defun emux--surface-start-command (session workspace surface)
  "Return launch command for SURFACE in WORKSPACE within SESSION."
  (or (when-let ((agent-session
                  (emux-session-find-agent-session
                   session (oref workspace id) (oref surface id))))
        (and emux-auto-resume-agents
             (oref agent-session resume-command)))
      (when (emux-surface-agent-resumable-p surface)
        (emux-agent-resume-command
         (oref surface agent-kind)
         (oref surface agent-session-id)))
      (oref surface command)))

(defun emux--read-surface-command (prompt)
  "Read a surface command with PROMPT, defaulting to `emux-default-shell'."
  (read-string prompt nil nil (emux-default-shell)))

(defun emux--initial-surface-command (command promptp)
  "Return initial surface command from explicit COMMAND or PROMPTP.

When COMMAND is non-nil, use it.  When PROMPTP is non-nil, prompt the
user with the inferred shell as default.  Otherwise use
`emux-default-shell'."
  (or command
      (when promptp
        (emux--read-surface-command "Initial surface command: "))
      (emux-default-shell)))

(defun emux--materialize-surface (session workspace pane surface)
  "Ensure SURFACE exists visually and launch its command if needed."
  (let ((already-live (emux-terminal-live-p surface))
        (buffer (emux-terminal-ensure workspace pane surface)))
    (unless already-live
      (when-let ((command (emux--surface-start-command session workspace surface)))
        (emux-terminal-send-text surface command)))
    buffer))

(defun emux--materialize-workspace (session workspace)
  "Create buffers and processes for all surfaces in WORKSPACE."
  (dolist (pane (oref workspace panes))
    (dolist (surface-id (oref pane surface-ids))
      (when-let ((surface (emux-workspace-find-surface workspace surface-id)))
        (emux--materialize-surface session workspace pane surface)))))

(defun emux-refresh-ui ()
  "Refresh sidebar and main workspace UI."
  (interactive)
  (when emux-current-session
    (emux-terminal-sync-session emux-current-session))
  (if emux-sidebar-visible
      (emux-sidebar-show emux-current-session)
    (emux-sidebar-hide))
  (when-let ((workspace (emux-current-workspace)))
    (emux-layout-render-workspace workspace))
  (when emux-sidebar-visible
    (emux-sidebar-refresh)))

(defun emux ()
  "Start or render the current emacs-mux session."
  (interactive)
  (unless emux-current-session
    (emux-new-session))
  (unless (oref emux-current-session workspaces)
    (emux-new-workspace
     (file-name-nondirectory (directory-file-name default-directory))
     default-directory
     nil
     current-prefix-arg))
  (emux-terminal-start-sync)
  (emux-refresh-ui)
  emux-current-session)

(defun emux-toggle-sidebar ()
  "Toggle the workspace sidebar."
  (interactive)
  (emux-sidebar-toggle emux-current-session)
  (emux-refresh-ui))

(defun emux-new-session ()
  "Create a new in-memory emacs-mux session."
  (interactive)
  (setq emux-current-session (emux-make-session :config nil))
  (emux-terminal-start-sync)
  emux-current-session)

(defun emux-new-workspace (name root-directory &optional initial-command promptp)
  "Create and add a workspace called NAME rooted at ROOT-DIRECTORY.

INITIAL-COMMAND, when non-nil, is used for the first surface created in
the workspace.  When PROMPTP is non-nil, prompt for the initial command
instead of using the default shell."
  (interactive
   (list
    (read-string "Workspace name: ")
    (read-directory-name "Project root: ")
    nil
    current-prefix-arg))
  (unless emux-current-session
    (emux-new-session))
  (let* ((workspace (emux-make-workspace :name name :root-directory root-directory))
         (pane (car (oref workspace panes)))
         (command (emux--initial-surface-command initial-command promptp))
         (surface (emux-make-surface :title command
                                     :cwd root-directory
                                     :command command
                                     :process-state 'stopped
                                     :agent-kind (emux-agent-detect command))))
    (emux-session-add-workspace emux-current-session workspace)
    (oset emux-current-session current-workspace-id (oref workspace id))
    (emux-workspace-add-surface workspace pane surface)
    (emux--materialize-surface emux-current-session workspace pane surface)
    (emux-refresh-ui)
    workspace))

(defun emux-delete-workspace (workspace-id &optional force)
  "Delete WORKSPACE-ID from the current emux session.

With FORCE, skip confirmation for live processes."
  (interactive
   (list
    (let* ((session emux-current-session)
           (choices (mapcar (lambda (workspace)
                              (cons (oref workspace name) (oref workspace id)))
                            (and session (oref session workspaces)))))
      (cdr (assoc (completing-read "Delete workspace: " choices nil t)
                  choices)))
    current-prefix-arg))
  (unless emux-current-session
    (error "No active emux session"))
  (let ((workspace (emux-session-find-workspace emux-current-session workspace-id)))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (let ((live-surfaces
           (seq-filter #'emux-terminal-live-p (oref workspace surfaces))))
      (when (and live-surfaces
                 (not force)
                 (not (yes-or-no-p
                       (format "Delete workspace %s and kill %d live surface(s)? "
                               (oref workspace name)
                               (length live-surfaces)))))
        (user-error "Aborted")))
    (dolist (surface (oref workspace surfaces))
      (when-let ((buffer (emux-terminal-buffer surface)))
        (let ((process (get-buffer-process buffer)))
          (when (and process (process-live-p process))
            (delete-process process)))
        (when (buffer-live-p buffer)
          (kill-buffer buffer))))
    (dolist (surface (oref workspace surfaces))
      (emux-session-remove-agent-session
       emux-current-session
       workspace-id
       (oref surface id)))
    (emux-session-remove-workspace emux-current-session workspace-id)
    (if (oref emux-current-session workspaces)
        (emux-refresh-ui)
      (progn
        (setq emux-current-session nil)
        (emux-sidebar-refresh)
        (delete-other-windows)))
    (message "Deleted workspace %s" (oref workspace name))))

(defun emux-add-agent-surface (workspace-id command cwd)
  "Create a resumable agent surface in WORKSPACE-ID for COMMAND in CWD."
  (interactive "sWorkspace ID: \nsCommand: \nDWorking directory: ")
  (unless emux-current-session
    (error "No active emux session"))
  (let* ((workspace (emux-session-find-workspace emux-current-session workspace-id))
         (pane (and workspace
                    (emux-workspace-find-pane workspace (oref workspace active-pane-id))))
         (agent-kind (emux-agent-detect command))
         (surface (emux-make-surface :title command
                                     :cwd cwd
                                     :command command
                                     :process-state 'stopped
                                     :agent-kind agent-kind)))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (unless pane
      (error "Workspace %s has no active pane" workspace-id))
    (emux-workspace-add-surface workspace pane surface)
    (emux--materialize-surface emux-current-session workspace pane surface)
    (emux-refresh-ui)
    surface))

(defun emux-new-surface (&optional command cwd)
  "Create a surface in the current workspace and pane.

With prefix argument, prompt for COMMAND.  Otherwise use
`emux-default-shell' unless COMMAND is passed explicitly."
  (interactive
   (list
    (when current-prefix-arg
      (emux--read-surface-command "Surface command: "))
    (read-directory-name "Working directory: " default-directory nil nil)))
  (unless emux-current-session
    (error "No active emux session"))
  (let ((workspace (emux-current-workspace)))
    (unless workspace
      (error "No current workspace"))
    (emux-add-agent-surface
     (oref workspace id)
     (or command (emux-default-shell))
     cwd)))

(defun emux-bind-agent-session (workspace-id surface-id native-session-id)
  "Bind NATIVE-SESSION-ID to SURFACE-ID in WORKSPACE-ID."
  (interactive "sWorkspace ID: \nsSurface ID: \nsNative session ID: ")
  (unless emux-current-session
    (error "No active emux session"))
  (let* ((workspace (emux-session-find-workspace emux-current-session workspace-id))
         (surface (and workspace (emux-workspace-find-surface workspace surface-id))))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (unless surface
      (error "Unknown surface %s" surface-id))
    (unless (oref surface agent-kind)
      (error "Surface %s does not map to a supported agent" surface-id))
    (emux-agent-bind-surface
     emux-current-session workspace surface (oref surface agent-kind) native-session-id)
    (emux-save-session emux-current-session)))

(defun emux-select-workspace (workspace-id)
  "Switch to WORKSPACE-ID and render it."
  (interactive
   (list
    (let* ((session emux-current-session)
           (choices (mapcar (lambda (workspace)
                              (cons (oref workspace name) (oref workspace id)))
                            (and session (oref session workspaces)))))
      (cdr (assoc (completing-read "Workspace: " choices nil t)
                  choices)))))
  (unless emux-current-session
    (error "No active emux session"))
  (let ((workspace (emux-session-find-workspace emux-current-session workspace-id)))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (oset emux-current-session current-workspace-id workspace-id)
    (emux--materialize-workspace emux-current-session workspace)
    (emux-refresh-ui)
    workspace))

(defun emux-split-right ()
  "Split the current workspace pane to the right."
  (interactive)
  (let ((workspace (emux-current-workspace))
        (pane-id (emux-current-pane-id)))
    (unless workspace
      (error "No current workspace"))
    (emux-workspace-split-pane workspace pane-id 'right)
    (emux-refresh-ui)))

(defun emux-split-below ()
  "Split the current workspace pane below."
  (interactive)
  (let ((workspace (emux-current-workspace))
        (pane-id (emux-current-pane-id)))
    (unless workspace
      (error "No current workspace"))
    (emux-workspace-split-pane workspace pane-id 'below)
    (emux-refresh-ui)))

(defun emux-split-pane-in-workspace (workspace-id pane-id direction)
  "Split PANE-ID in WORKSPACE-ID with DIRECTION and refresh the UI."
  (interactive)
  (unless emux-current-session
    (error "No active emux session"))
  (let ((workspace (emux-session-find-workspace emux-current-session workspace-id)))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (emux-workspace-split-pane workspace pane-id direction)
    (oset emux-current-session current-workspace-id workspace-id)
    (emux-refresh-ui)))

(defun emux-send-text (text)
  "Send TEXT to the active surface in the current pane."
  (interactive "sSend text: ")
  (let ((surface (emux-current-surface)))
    (unless surface
      (error "No active surface in the current pane"))
    (emux-terminal-send-text surface text)))

(defun emux-select-surface (surface-id)
  "Select SURFACE-ID in the current pane."
  (interactive
   (list
    (let* ((workspace (emux-current-workspace))
           (pane (emux-current-pane))
           (choices
            (mapcar
             (lambda (id)
               (let ((surface (emux-workspace-find-surface workspace id)))
                 (cons (or (oref surface title) id) id)))
             (and pane (oref pane surface-ids)))))
      (cdr (assoc (completing-read "Surface: " choices nil t) choices)))))
  (let ((workspace (emux-current-workspace))
        (pane (emux-current-pane)))
    (unless workspace
      (error "No current workspace"))
    (unless pane
      (error "No current pane"))
    (emux-workspace-select-surface workspace (oref pane id) surface-id)
    (emux-refresh-ui)))

(defun emux-select-surface-in-pane (workspace-id pane-id surface-id)
  "Select SURFACE-ID in PANE-ID within WORKSPACE-ID."
  (interactive)
  (unless emux-current-session
    (error "No active emux session"))
  (let ((workspace (emux-session-find-workspace emux-current-session workspace-id)))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (emux-workspace-select-surface workspace pane-id surface-id)
    (oset emux-current-session current-workspace-id workspace-id)
    (emux-refresh-ui)))

(defun emux-kill-surface-in-pane (workspace-id pane-id surface-id &optional force)
  "Kill SURFACE-ID in PANE-ID within WORKSPACE-ID.

With FORCE, skip confirmation for live processes."
  (interactive)
  (unless emux-current-session
    (error "No active emux session"))
  (let* ((workspace (emux-session-find-workspace emux-current-session workspace-id))
         (pane (and workspace (emux-workspace-find-pane workspace pane-id)))
         (surface (and workspace (emux-workspace-find-surface workspace surface-id))))
    (unless workspace
      (error "Unknown workspace %s" workspace-id))
    (unless pane
      (error "Unknown pane %s" pane-id))
    (unless surface
      (error "Unknown surface %s" surface-id))
    (when (and (emux-terminal-live-p surface)
               (not force)
               (not (yes-or-no-p
                     (format "Kill surface %s? "
                             (or (oref surface title) (oref surface id))))))
      (user-error "Aborted"))
    (when-let ((buffer (emux-terminal-buffer surface)))
      (let ((process (get-buffer-process buffer)))
        (when (and process (process-live-p process))
          (delete-process process)))
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))
    (emux-workspace-remove-surface workspace pane-id surface-id)
    (emux-session-remove-agent-session emux-current-session workspace-id surface-id)
    (when (equal (oref emux-current-session current-workspace-id) workspace-id)
      (oset emux-current-session current-workspace-id workspace-id))
    (emux-refresh-ui)
    (message "Killed surface %s" (or (oref surface title) (oref surface id)))))

(defun emux-kill-surface (surface-id &optional force)
  "Kill SURFACE-ID in the current pane.

With FORCE, skip confirmation for live processes."
  (interactive
   (let* ((workspace (emux-current-workspace))
          (pane (emux-current-pane))
          (choices
           (mapcar
            (lambda (id)
              (let ((surface (emux-workspace-find-surface workspace id)))
                (cons (or (oref surface title) id) id)))
            (and pane (oref pane surface-ids)))))
     (list (cdr (assoc (completing-read "Kill surface: " choices nil t) choices))
           current-prefix-arg)))
  (let ((workspace (emux-current-workspace))
        (pane (emux-current-pane)))
    (unless workspace
      (error "No current workspace"))
    (unless pane
      (error "No current pane"))
    (emux-kill-surface-in-pane
     (oref workspace id)
     (oref pane id)
     surface-id
     force)))

(defun emux-next-surface ()
  "Cycle to the next surface in the current pane."
  (interactive)
  (let ((workspace (emux-current-workspace))
        (pane (emux-current-pane)))
    (emux--require-multiple-surfaces pane)
    (when-let ((surface-id (emux-pane-next-surface-id pane)))
      (emux-workspace-select-surface workspace (oref pane id) surface-id)
      (emux-refresh-ui))))

(defun emux-previous-surface ()
  "Cycle to the previous surface in the current pane."
  (interactive)
  (let ((workspace (emux-current-workspace))
        (pane (emux-current-pane)))
    (emux--require-multiple-surfaces pane)
    (when-let ((surface-id (emux-pane-previous-surface-id pane)))
      (emux-workspace-select-surface workspace (oref pane id) surface-id)
      (emux-refresh-ui))))

(defun emux-kill-current-surface (&optional force)
  "Kill the active surface in the current pane.

With FORCE, skip confirmation for live processes."
  (interactive "P")
  (let* ((workspace (emux-current-workspace))
         (pane (emux-current-pane))
         (surface (emux-current-surface)))
    (unless workspace
      (error "No current workspace"))
    (unless pane
      (error "No current pane"))
    (unless surface
      (error "No current surface"))
    (emux-kill-surface-in-pane
     (oref workspace id)
     (oref pane id)
     (oref surface id)
     force)))

(defun emux-capture-session-id-from-buffer ()
  "Try to capture an agent session ID from the current surface buffer."
  (interactive)
  (let* ((workspace (emux-current-workspace))
         (surface (emux-current-surface)))
    (unless workspace
      (error "No current workspace"))
    (unless surface
      (error "No current surface"))
    (unless (oref surface agent-kind)
      (error "Current surface is not recognized as a supported agent"))
    (let ((buffer (emux-terminal-buffer surface)))
      (unless buffer
        (error "Current surface has no live buffer"))
      (with-current-buffer buffer
        (let* ((start (max (point-min) (- (point-max) 8000)))
               (text (buffer-substring-no-properties start (point-max)))
               (session-id (emux-agent-capture-session (oref surface agent-kind) text)))
          (unless session-id
            (error "Could not find a session ID in the recent buffer output"))
          (emux-bind-agent-session
           (oref workspace id)
           (oref surface id)
           session-id)
          (message "Captured %s session ID for %s"
                   (symbol-name (oref surface agent-kind))
                   (or (oref surface title) (oref surface id))))))))

(defun emux-doctor ()
  "Display backend and runtime diagnostics for the current emux session."
  (interactive)
  (with-current-buffer (get-buffer-create "*emux-doctor*")
    (let ((inhibit-read-only t))
      (erase-buffer)
      (special-mode)
      (insert (format "emux version: %s\n" emux-version))
      (insert (format "configured backend: %S\n" emux-terminal-backend))
      (insert (format "resolved backend: %S\n" (emux-terminal-resolved-backend)))
      (insert (format "ghostel available: %s\n" (if (emux-terminal-ghostel-available-p) "yes" "no")))
      (insert (format "term available: %s\n" (if (fboundp 'make-term) "yes" "no")))
      (insert (format "comint available: %s\n\n" (if (fboundp 'make-comint-in-buffer) "yes" "no")))
      (if (not emux-current-session)
          (insert "No active emux session.\n")
        (dolist (workspace (oref emux-current-session workspaces))
          (insert (format "Workspace: %s (%s)\n"
                          (oref workspace name)
                          (oref workspace id)))
          (dolist (surface (oref workspace surfaces))
            (insert
             (format "  Surface: %s\n    %S\n"
                     (or (oref surface title) (oref surface id))
                     (emux-terminal-surface-report surface))))
          (insert "\n"))))
    (goto-char (point-min))
    (display-buffer (current-buffer))))

(defun emux-quit (&optional force)
  "Stop emux, kill managed buffers, and clear the current session.

With prefix FORCE, skip the live-process confirmation."
  (interactive "P")
  (unless emux-current-session
    (user-error "No active emux session"))
  (let* ((live-surfaces
          (cl-loop for workspace in (oref emux-current-session workspaces)
                   append
                   (cl-loop for surface in (oref workspace surfaces)
                            when (emux-terminal-live-p surface)
                            collect surface))))
    (when (and live-surfaces
               (not force)
               (not (yes-or-no-p
                     (format "Kill %d live emux surface(s) and quit emux? "
                             (length live-surfaces)))))
      (user-error "Aborted"))
    (emux-terminal-stop-sync)
    (dolist (workspace (oref emux-current-session workspaces))
      (dolist (surface (oref workspace surfaces))
        (when-let ((buffer (emux-terminal-buffer surface)))
          (let ((process (get-buffer-process buffer)))
            (when (and process (process-live-p process))
              (delete-process process)))
          (when (buffer-live-p buffer)
            (kill-buffer buffer)))))
    (dolist (name '("*emux-sidebar*" "*emux-doctor*" "*emux-restore-plan*" "*emux-main*"))
      (when-let ((buffer (get-buffer name)))
        (kill-buffer buffer)))
    (setq emux-current-session nil)
    (delete-other-windows)
    (message "emux stopped")))

(defun emux-restore-session ()
  "Load persisted state, recreate the UI, and resume agents."
  (interactive)
  (let ((session (or (emux-load-session) emux-current-session)))
    (unless session
      (error "No persisted emux session found"))
    (emux-terminal-start-sync)
    (dolist (workspace (oref session workspaces))
      (emux--materialize-workspace session workspace))
    (setq emux-current-session session)
    (emux-refresh-ui)
    (with-current-buffer (get-buffer-create "*emux-restore-plan*")
      (let ((inhibit-read-only t))
        (erase-buffer)
        (pp (emux-restore-plan session) (current-buffer))
        (goto-char (point-min))
        (display-buffer (current-buffer))))
    session))

(provide 'emux-commands)

;;; emux-commands.el ends here
