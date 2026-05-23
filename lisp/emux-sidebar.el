;;; emux-sidebar.el --- Sidebar UI for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'subr-x)
(require 'emux-core)
(require 'emux-model)

(defconst emux-sidebar-buffer-name "*emux-sidebar*"
  "Name of the emacs-mux sidebar buffer.")

(defvar emux-sidebar-visible t
  "Whether the emux workspace sidebar should be shown.")

(defvar emux-sidebar-action-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'emux-sidebar-click-action)
    (define-key map [mouse-2] #'emux-sidebar-click-action)
    map)
  "Keymap for clickable action buttons in the emux sidebar.")

(defvar emux-sidebar-workspace-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'emux-sidebar-click-workspace)
    (define-key map [mouse-2] #'emux-sidebar-click-workspace)
    map)
  "Keymap for clickable workspace entries in the emux sidebar.")

(defvar emux-sidebar-workspace-delete-map
  (let ((map (make-sparse-keymap)))
    (define-key map [mouse-1] #'emux-sidebar-click-delete-workspace)
    (define-key map [mouse-2] #'emux-sidebar-click-delete-workspace)
    map)
  "Keymap for clickable workspace delete buttons in the emux sidebar.")

(defvar emux-sidebar-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "g") #'emux-sidebar-refresh)
    (define-key map (kbd "RET") #'emux-sidebar-visit)
    (define-key map (kbd "n") #'next-line)
    (define-key map (kbd "p") #'previous-line)
    map)
  "Keymap for `emux-sidebar-mode'.")

(define-derived-mode emux-sidebar-mode special-mode "emux-Sidebar"
  "Major mode for the emacs-mux workspace sidebar.")

(defun emux-sidebar-buffer ()
  "Return the emacs-mux sidebar buffer."
  (get-buffer-create emux-sidebar-buffer-name))

(defun emux-sidebar-window ()
  "Return the live window showing the emux sidebar, if any."
  (get-buffer-window emux-sidebar-buffer-name t))

(defun emux-sidebar-format-workspace (session workspace)
  "Return display line for WORKSPACE in SESSION."
  (let ((current (string= (oref session current-workspace-id) (oref workspace id)))
        (unread (oref workspace unread-count)))
    (format "%s %-18s  %-8s%s"
            (if current ">" " ")
            (truncate-string-to-width (oref workspace name) 18 nil ?\s t)
            (symbol-name (oref workspace status))
            (if (> unread 0) (format "  [%d]" unread) ""))))

(defun emux-sidebar--action-button (label command help)
  "Return clickable action button for LABEL invoking COMMAND with HELP."
  (propertize
   (format "[%s]" label)
   'mouse-face 'highlight
   'help-echo help
   'local-map emux-sidebar-action-map
   'emux-action-command command))

(defun emux-sidebar-insert-actions ()
  "Insert clickable sidebar action buttons."
  (let ((inhibit-read-only t))
    (insert (emux-sidebar--action-button
             "New Workspace"
             #'emux-new-workspace
             "mouse-1: create a new workspace"))
    (insert " ")
    (insert (emux-sidebar--action-button
             "New Surface"
             #'emux-new-surface
             "mouse-1: create a new surface in the current pane"))
    (insert "\n\n")))

(defun emux-sidebar--workspace-delete-button (workspace-id)
  "Return clickable delete button for WORKSPACE-ID."
  (propertize
   "x"
   'mouse-face 'highlight
   'help-echo "mouse-1: delete workspace"
   'local-map emux-sidebar-workspace-delete-map
   'emux-workspace-id workspace-id))

(defun emux-sidebar-insert-workspace-row (session workspace)
  "Insert one clickable WORKSPACE row for SESSION."
  (let ((inhibit-read-only t)
        (start (point))
        (workspace-id (oref workspace id)))
    (insert (emux-sidebar-format-workspace session workspace))
    (add-text-properties
     start (point)
     (list 'emux-workspace-id workspace-id
           'mouse-face 'highlight
           'help-echo "mouse-1: select workspace"
           'local-map emux-sidebar-workspace-map))
    (insert " ")
    (insert (emux-sidebar--workspace-delete-button workspace-id))
    (insert "\n")))

(defun emux-sidebar-render (&optional session)
  "Render sidebar for SESSION or `emux-current-session'."
  (let ((session (or session emux-current-session)))
    (with-current-buffer (emux-sidebar-buffer)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (emux-sidebar-mode)
        (insert "emacs-mux\n\n")
        (emux-sidebar-insert-actions)
        (if (not session)
            (insert "No active session.\n")
          (dolist (workspace (oref session workspaces))
            (emux-sidebar-insert-workspace-row session workspace))))))
  (emux-sidebar-buffer))

(defun emux-sidebar-show (&optional session)
  "Show the sidebar for SESSION."
  (setq emux-sidebar-visible t)
  (let ((buffer (emux-sidebar-render session)))
    (display-buffer-in-side-window
     buffer
     `((side . left)
       (slot . 0)
       (window-width . ,emux-sidebar-width)
       (window-parameters . ((no-delete-other-windows . t)
                             (no-other-window . t))))))
  (emux-sidebar-buffer))

(defun emux-sidebar-hide ()
  "Hide the emux sidebar window."
  (interactive)
  (setq emux-sidebar-visible nil)
  (when-let ((window (emux-sidebar-window)))
    (delete-window window)))

(defun emux-sidebar-toggle (&optional session)
  "Toggle visibility of the emux sidebar.

When showing it again, render SESSION or `emux-current-session'."
  (interactive)
  (if (emux-sidebar-window)
      (emux-sidebar-hide)
    (emux-sidebar-show session)))

(defun emux-sidebar-refresh ()
  "Refresh the emacs-mux sidebar."
  (interactive)
  (emux-sidebar-render emux-current-session))

(defun emux-sidebar-workspace-id-at-point ()
  "Return workspace ID at point."
  (get-text-property (line-beginning-position) 'emux-workspace-id))

(defun emux-sidebar-visit ()
  "Visit the workspace at point."
  (interactive)
  (when-let ((workspace-id (emux-sidebar-workspace-id-at-point)))
    (emux-select-workspace workspace-id)))

(defun emux-sidebar-click-workspace (event)
  "Select the workspace clicked in sidebar EVENT."
  (interactive "e")
  (mouse-set-point event)
  (emux-sidebar-visit))

(defun emux-sidebar-click-delete-workspace (event)
  "Delete the workspace clicked in sidebar EVENT."
  (interactive "e")
  (mouse-set-point event)
  (when-let ((workspace-id (emux-sidebar-workspace-id-at-point)))
    (emux-delete-workspace workspace-id)))

(defun emux-sidebar-action-command-at-point ()
  "Return sidebar action command at point, if any."
  (get-text-property (point) 'emux-action-command))

(defun emux-sidebar-click-action (event)
  "Run the sidebar action clicked in EVENT."
  (interactive "e")
  (mouse-set-point event)
  (when-let ((command (emux-sidebar-action-command-at-point)))
    (call-interactively command)))

(provide 'emux-sidebar)

;;; emux-sidebar.el ends here
