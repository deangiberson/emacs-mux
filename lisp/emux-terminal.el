;;; emux-terminal.el --- Terminal adapter for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'comint)
(require 'cl-lib)
(require 'term)
(require 'seq)
(require 'subr-x)
(require 'emux-core)
(require 'emux-model)

(defvar-local emux-surface-id nil
  "Current emacs-mux surface ID for this buffer.")

(defvar-local emux-workspace-id nil
  "Current emacs-mux workspace ID for this buffer.")

(defvar emux-terminal-sync-timer nil
  "Idle timer used to sync live terminal state into the model.")

(defvar emux-terminal-tab-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'emux-terminal-click-tab)
    (define-key map [header-line mouse-2] #'emux-terminal-click-tab)
    map)
  "Keymap used for clickable emux header-line tabs.")

(defvar emux-terminal-tab-close-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'emux-terminal-click-close-tab)
    (define-key map [header-line mouse-2] #'emux-terminal-click-close-tab)
    map)
  "Keymap used for clickable emux header-line close buttons.")

(defvar emux-terminal-pane-action-map
  (let ((map (make-sparse-keymap)))
    (define-key map [header-line mouse-1] #'emux-terminal-click-pane-action)
    (define-key map [header-line mouse-2] #'emux-terminal-click-pane-action)
    map)
  "Keymap used for clickable per-pane header-line actions.")

(defun emux-terminal--ghostel-load-paths ()
  "Return likely Ghostel load paths under `user-emacs-directory'."
  (list
   (expand-file-name "straight/build/ghostel" user-emacs-directory)
   (expand-file-name "straight/repos/ghostel/lisp" user-emacs-directory)))

(defun emux-terminal-ghostel-available-p ()
  "Return non-nil when Ghostel can be loaded."
  (or (featurep 'ghostel)
      (fboundp 'ghostel)
      (locate-library "ghostel")
      (catch 'found
        (dolist (dir (emux-terminal--ghostel-load-paths))
          (when (file-exists-p (expand-file-name "ghostel.el" dir))
            (throw 'found t))))))

(defun emux-terminal--ensure-ghostel ()
  "Load Ghostel if it is available."
  (unless (featurep 'ghostel)
    (unless (locate-library "ghostel")
      (dolist (dir (emux-terminal--ghostel-load-paths))
        (when (file-directory-p dir)
          (add-to-list 'load-path dir))))
    (require 'ghostel))
  (featurep 'ghostel))

(defun emux-terminal-resolved-backend ()
  "Return the terminal backend that should be used."
  (pcase emux-terminal-backend
    ('auto (if (emux-terminal-ghostel-available-p) 'ghostel 'term))
    (_ emux-terminal-backend)))

(defun emux-terminal-buffer-name (workspace surface)
  "Return a display buffer name for SURFACE in WORKSPACE."
  (format "*emux:%s:%s*"
          (replace-regexp-in-string "[[:space:]]+" "-" (downcase (oref workspace name)))
          (or (oref surface title)
              (and (oref surface agent-kind) (symbol-name (oref surface agent-kind)))
              (substring (oref surface id) 0 8))))

(defun emux-terminal--shell ()
  "Return the shell executable for comint fallback."
  (or explicit-shell-file-name
      (getenv "SHELL")
      shell-file-name
      "/bin/sh"))

(defun emux-terminal-backend-usable-p (backend)
  "Return non-nil when BACKEND looks usable in this Emacs."
  (pcase backend
    ('ghostel (emux-terminal-ghostel-available-p))
    ('term (fboundp 'make-term))
    ('comint (fboundp 'make-comint-in-buffer))
    (_ nil)))

(defun emux-terminal--process-sentinel (surface)
  "Return a process sentinel that updates SURFACE state."
  (lambda (_process event)
    (oset surface process-state
          (if (string-match-p "\\(finished\\|exited\\|killed\\|terminated\\)" event)
              'stopped
            'running))
    (oset surface last-output-at (emux--timestamp))))

(defun emux-terminal--surface-title (surface)
  "Return human-readable title for SURFACE."
  (or (oref surface title)
      (and (oref surface agent-kind) (symbol-name (oref surface agent-kind)))
      "surface"))

(defun emux-terminal--tab-segment (workspace pane surface-id)
  "Return clickable header-line segment for SURFACE-ID in PANE within WORKSPACE."
  (let* ((surface (emux-workspace-find-surface workspace surface-id))
         (active (equal surface-id (oref pane active-surface-id)))
         (label (if surface
                    (emux-terminal--surface-title surface)
                  "<?>"))
         (map (let ((map (make-sparse-keymap)))
                (set-keymap-parent map emux-terminal-tab-map)
                map))
         (select-segment
          (propertize
           (format " %s " label)
           'face (if active 'emux-tab-active-face 'emux-tab-inactive-face)
           'mouse-face 'mode-line-highlight
           'help-echo "mouse-1: select surface"
           'local-map map
           'emux-workspace-id (oref workspace id)
           'emux-pane-id (oref pane id)
           'emux-surface-id surface-id))
         (close-segment
          (propertize
           "x"
           'face 'shadow
           'mouse-face 'mode-line-highlight
           'help-echo "mouse-1: kill surface"
           'local-map emux-terminal-tab-close-map
           'emux-workspace-id (oref workspace id)
           'emux-pane-id (oref pane id)
           'emux-surface-id surface-id)))
    (list select-segment close-segment)))

(defun emux-terminal--pane-action-button (workspace pane label action help)
  "Return clickable header-line button for ACTION in PANE within WORKSPACE."
  (propertize
   (format "[%s]" label)
   'face 'mode-line-inactive
   'mouse-face 'mode-line-highlight
   'help-echo help
   'local-map emux-terminal-pane-action-map
   'emux-workspace-id (oref workspace id)
   'emux-pane-id (oref pane id)
   'emux-pane-action action))

(defun emux-terminal--pane-controls (workspace pane)
  "Return clickable per-pane control segments."
  (list
   (emux-terminal--pane-action-button
    workspace pane
    (if emux-sidebar-visible "Hide Workspaces" "Show Workspaces")
    'toggle-sidebar
    "mouse-1: toggle the workspace sidebar")
   " "
   (emux-terminal--pane-action-button
    workspace pane
    "Split Right"
    'split-right
    "mouse-1: split this pane to the right")
   " "
   (emux-terminal--pane-action-button
    workspace pane
    "Split Below"
    'split-below
    "mouse-1: split this pane below")
   "  "))

(defun emux-terminal--pane-surface-tabs (workspace pane)
  "Return clickable header-line tab list for PANE in WORKSPACE."
  (let (segments)
    (dolist (surface-id (oref pane surface-ids))
      (setq segments
            (append segments
                    (emux-terminal--tab-segment workspace pane surface-id)
                    (list " "))))
    segments))

(defun emux-terminal--header-line (workspace pane surface)
  "Return header-line spec for SURFACE in PANE in WORKSPACE."
  (append
   (list
    " "
    (propertize
     (format "%s " (emux-terminal--surface-title surface))
     'face 'mode-line-buffer-id)
    (format "[%s]  " (symbol-name (oref surface process-state)))
    (format "cwd:%s  " (or (oref surface cwd) (oref workspace root-directory) default-directory)))
   (emux-terminal--pane-controls workspace pane)
   (emux-terminal--pane-surface-tabs workspace pane)))

(defun emux-terminal--set-buffer-locals (buffer workspace surface)
  "Attach emux metadata to BUFFER for WORKSPACE and SURFACE."
  (with-current-buffer buffer
    (setq-local emux-surface-id (oref surface id))
    (setq-local emux-workspace-id (oref workspace id))
    (setq-local default-directory
                (file-name-as-directory
                 (or (oref surface cwd)
                     (oref workspace root-directory)
                     default-directory)))))

(defun emux-terminal--ghostel-buffer (workspace surface)
  "Create a Ghostel terminal buffer for SURFACE in WORKSPACE.

If Ghostel invocation fails, fall back to the term backend."
  (let ((buffer-name (emux-terminal-buffer-name workspace surface)))
    (condition-case _
        (progn
          (emux-terminal--ensure-ghostel)
          (let* ((ghostel-buffer-name buffer-name)
                 (default-directory
                   (file-name-as-directory
                    (or (oref surface cwd)
                        (oref workspace root-directory)
                        default-directory)))
                 (buffer (ghostel t)))
            (rename-buffer buffer-name t)
            (emux-terminal--set-buffer-locals buffer workspace surface)
            buffer))
      (error
       (emux-terminal--term-buffer workspace surface)))))

(defun emux-terminal--term-buffer (workspace surface)
  "Create a term terminal buffer for SURFACE in WORKSPACE."
  (let* ((buffer-name (emux-terminal-buffer-name workspace surface))
         (term-name (string-trim buffer-name "\\*" "\\*"))
         (default-directory
           (file-name-as-directory
            (or (oref surface cwd)
                (oref workspace root-directory)
                default-directory)))
         (shell (emux-terminal--shell))
         (buffer (make-term term-name shell)))
    (with-current-buffer buffer
      (term-mode)
      (term-char-mode)
      (setq-local term-scroll-show-maximum-output t)
      (setq-local term-scroll-to-bottom-on-output t))
    (emux-terminal--set-buffer-locals buffer workspace surface)
    (when-let ((process (get-buffer-process buffer)))
      (set-process-sentinel process (emux-terminal--process-sentinel surface)))
    buffer))

(defun emux-terminal--comint-buffer (workspace surface)
  "Create a comint terminal buffer for SURFACE in WORKSPACE."
  (let* ((buffer-name (emux-terminal-buffer-name workspace surface))
         (default-directory
           (file-name-as-directory
            (or (oref surface cwd)
                (oref workspace root-directory)
                default-directory)))
         (shell (emux-terminal--shell))
         (buffer (apply #'make-comint-in-buffer
                        buffer-name
                        buffer-name
                        shell
                        nil
                        nil)))
    (with-current-buffer buffer
      (setq-local scroll-conservatively 101)
      (setq-local comint-prompt-read-only t))
    (emux-terminal--set-buffer-locals buffer workspace surface)
    (when-let ((process (get-buffer-process buffer)))
      (set-process-sentinel process (emux-terminal--process-sentinel surface)))
    buffer))

(defun emux-terminal-create (workspace pane surface)
  "Create a live terminal buffer for SURFACE in PANE within WORKSPACE."
  (let* ((backend (emux-terminal-resolved-backend))
         (buffer (pcase backend
                   ('ghostel (emux-terminal--ghostel-buffer workspace surface))
                   ('term (emux-terminal--term-buffer workspace surface))
                   (_ (emux-terminal--comint-buffer workspace surface)))))
    (oset surface buffer-name (buffer-name buffer))
    (oset surface process-state 'running)
    (with-current-buffer buffer
      (oset surface backend
            (cond
             ((derived-mode-p 'term-mode) 'term)
             ((eq backend 'ghostel) 'ghostel)
             (t backend)))
      (setq-local header-line-format
                  (emux-terminal--header-line workspace pane surface)))
    buffer))

(defun emux-terminal-refresh-pane-headers (workspace pane)
  "Refresh header lines for all surfaces in PANE within WORKSPACE."
  (dolist (surface-id (oref pane surface-ids))
    (when-let* ((surface (emux-workspace-find-surface workspace surface-id))
                (buffer (emux-terminal-buffer surface)))
      (with-current-buffer buffer
        (setq-local header-line-format
                    (emux-terminal--header-line workspace pane surface))))))

(defun emux-terminal-buffer (surface)
  "Return live buffer for SURFACE if it exists."
  (when-let ((buffer-name (oref surface buffer-name)))
    (get-buffer buffer-name)))

(defun emux-terminal-live-p (surface)
  "Return non-nil when SURFACE has a live process buffer."
  (when-let ((buffer (emux-terminal-buffer surface)))
    (let ((process (get-buffer-process buffer)))
      (and process (process-live-p process)))))

(defun emux-terminal-send-text (surface text)
  "Send TEXT to SURFACE followed by a newline."
  (let ((buffer (emux-terminal-buffer surface)))
    (unless buffer
      (error "No live terminal buffer for surface %s" (oref surface id)))
    (with-current-buffer buffer
      (let ((process (get-buffer-process buffer)))
        (unless process
          (error "No live process for surface %s" (oref surface id)))
        (pcase (or (oref surface backend) (emux-terminal-resolved-backend))
          ('ghostel
           (ghostel-send-string (concat text "\n")))
          ('term
           (term-send-raw-string (concat text "\n")))
          (_
            (comint-send-string process text)
           (comint-send-string process "\n")))
        (oset surface last-output-at (emux--timestamp))
        text))))

(defun emux-terminal-ensure (workspace pane surface)
  "Return a live buffer for SURFACE, creating one when needed."
  (or (and (emux-terminal-live-p surface)
           (emux-terminal-buffer surface))
      (emux-terminal-create workspace pane surface)))

(defun emux-terminal-sync-surface (workspace pane surface)
  "Update model state for SURFACE in PANE within WORKSPACE from its buffer."
  (when-let ((buffer (emux-terminal-buffer surface)))
    (let ((process (get-buffer-process buffer)))
      (oset surface process-state
            (if (and process (process-live-p process)) 'running 'stopped))
      (with-current-buffer buffer
        (when default-directory
          (oset surface cwd default-directory))
        (when (and (eq (oref surface backend) 'ghostel)
                   (boundp 'ghostel--process)
                   ghostel--process
                   (process-live-p ghostel--process))
          (oset surface process-state 'running))))
    (emux-terminal-refresh-pane-headers workspace pane)
    surface))

(defun emux-terminal-click-tab (event)
  "Select the emux surface tab clicked in header-line EVENT."
  (interactive "e")
  (pcase-let* ((`(,_ ,posn) event)
               (object (posn-object posn))
               (string (and (consp object) (car object)))
               (index (and (consp object) (cdr object)))
               (workspace-id (and string index (get-text-property index 'emux-workspace-id string)))
               (pane-id (and string index (get-text-property index 'emux-pane-id string)))
               (surface-id (and string index (get-text-property index 'emux-surface-id string))))
    (when (and workspace-id pane-id surface-id)
      (emux-select-surface-in-pane workspace-id pane-id surface-id))))

(defun emux-terminal-click-close-tab (event)
  "Kill the emux surface tab clicked in header-line EVENT."
  (interactive "e")
  (pcase-let* ((`(,_ ,posn) event)
               (object (posn-object posn))
               (string (and (consp object) (car object)))
               (index (and (consp object) (cdr object)))
               (workspace-id (and string index (get-text-property index 'emux-workspace-id string)))
               (pane-id (and string index (get-text-property index 'emux-pane-id string)))
               (surface-id (and string index (get-text-property index 'emux-surface-id string))))
    (when (and workspace-id pane-id surface-id)
      (emux-kill-surface-in-pane workspace-id pane-id surface-id))))

(defun emux-terminal-click-pane-action (event)
  "Run the per-pane header-line action clicked in EVENT."
  (interactive "e")
  (pcase-let* ((`(,_ ,posn) event)
               (object (posn-object posn))
               (string (and (consp object) (car object)))
               (index (and (consp object) (cdr object)))
               (workspace-id (and string index (get-text-property index 'emux-workspace-id string)))
               (pane-id (and string index (get-text-property index 'emux-pane-id string)))
               (action (and string index (get-text-property index 'emux-pane-action string))))
    (when (and workspace-id pane-id action)
      (pcase action
        ('toggle-sidebar (emux-toggle-sidebar))
        ('split-right (emux-split-pane-in-workspace workspace-id pane-id 'right))
        ('split-below (emux-split-pane-in-workspace workspace-id pane-id 'below))))))

(defun emux-terminal-sync-workspace (workspace)
  "Update all live surfaces in WORKSPACE from their buffers."
  (let ((running nil)
        (recent-activity nil))
    (dolist (pane (oref workspace panes))
      (dolist (surface-id (oref pane surface-ids))
        (when-let ((surface (emux-workspace-find-surface workspace surface-id)))
          (emux-terminal-sync-surface workspace pane surface)
          (setq recent-activity (or recent-activity (oref surface last-output-at)))
          (when (eq (oref surface process-state) 'running)
            (setq running t)))))
    (oset workspace status (if running 'running 'idle))
    (when recent-activity
      (oset workspace last-activity-at recent-activity))
    workspace))

(defun emux-terminal-sync-session (session)
  "Update all live workspace/surface state for SESSION."
  (dolist (workspace (oref session workspaces))
    (emux-terminal-sync-workspace workspace))
  session)

(defun emux-terminal-start-sync ()
  "Start background sync timer for emacs-mux terminals."
  (interactive)
  (unless (timerp emux-terminal-sync-timer)
    (setq emux-terminal-sync-timer
          (run-with-timer emux-sync-interval emux-sync-interval
                          #'emux-terminal-sync-tick))))

(defun emux-terminal-stop-sync ()
  "Stop background sync timer for emacs-mux terminals."
  (interactive)
  (when (timerp emux-terminal-sync-timer)
    (cancel-timer emux-terminal-sync-timer)
    (setq emux-terminal-sync-timer nil)))

(defun emux-terminal-sync-tick ()
  "Background sync callback for `emux-terminal-sync-timer'."
  (when (bound-and-true-p emux-current-session)
    (emux-terminal-sync-session emux-current-session)))

(defun emux-terminal-surface-report (surface)
  "Return diagnostic plist for SURFACE."
  (let* ((buffer (emux-terminal-buffer surface))
         (process (and buffer (get-buffer-process buffer))))
    (list :surface-id (oref surface id)
          :buffer-name (oref surface buffer-name)
          :backend (oref surface backend)
          :process-live-p (and process (process-live-p process))
          :major-mode (and buffer (buffer-local-value 'major-mode buffer))
          :term (and buffer
                     (buffer-local-value 'term-term-name buffer))
          :default-directory (and buffer
                                  (buffer-local-value 'default-directory buffer))
          :process-command (and process (process-command process)))))

(provide 'emux-terminal)

;;; emux-terminal.el ends here
