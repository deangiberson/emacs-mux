;;; emux-layout.el --- Layout rendering for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'emux-model)
(require 'emux-terminal)

(defconst emux-main-buffer-name "*emux-main*"
  "Fallback buffer name for empty emacs-mux panes.")

(defun emux-layout-placeholder-buffer (workspace pane)
  "Return placeholder buffer for empty PANE in WORKSPACE."
  (with-current-buffer (get-buffer-create emux-main-buffer-name)
    (setq-local header-line-format
                (append
                 (list
                  " "
                  (propertize
                   (format "%s " (oref workspace name))
                   'face 'mode-line-buffer-id)
                  (format "pane:%s  empty  "
                          (substring (oref pane id) 0 8)))
                 (emux-terminal--pane-controls workspace pane)))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (special-mode)
      (insert (format "Workspace: %s\n\n" (oref workspace name)))
      (insert "This pane currently has no surface.\n")
      (insert "Use `M-x emux-new-surface` to create one.\n"))
    (current-buffer)))

(defun emux-layout-pane-buffer (workspace pane)
  "Return current buffer for PANE in WORKSPACE."
  (if-let ((surface (emux-pane-primary-surface workspace pane)))
      (emux-terminal-ensure workspace pane surface)
    (emux-layout-placeholder-buffer workspace pane)))

(defun emux-layout-apply-leaf (window workspace pane-id)
  "Populate WINDOW with PANE-ID from WORKSPACE."
  (let* ((pane (emux-workspace-find-pane workspace pane-id))
         (buffer (and pane (emux-layout-pane-buffer workspace pane))))
    (unless pane
      (error "Unknown pane %s in workspace %s" pane-id (oref workspace id)))
    (set-window-buffer window buffer)
    (set-window-parameter window 'emux-pane-id pane-id)
    window))

(defun emux-layout-render-node (window workspace node)
  "Render NODE for WORKSPACE into WINDOW."
  (cond
   ((emux-pane-tree-leaf-p node)
    (emux-layout-apply-leaf window workspace (emux-pane-tree-leaf-id node)))
   ((emux-pane-tree-split-p node)
    (let* ((direction (emux-pane-tree-split-direction node))
           (left (emux-pane-tree-left node))
           (right (emux-pane-tree-right node))
           (new-window
            (split-window
             window nil
             (if (eq direction 'right) 'right 'below))))
      (emux-layout-render-node window workspace left)
      (emux-layout-render-node new-window workspace right)))
   (t
    (error "Malformed pane tree: %S" node))))

(defun emux-layout-render-workspace (workspace)
  "Render WORKSPACE in the current frame."
  (let ((sidebar-window (get-buffer-window "*emux-sidebar*"))
        (main-window (selected-window)))
    (when (and sidebar-window (eq sidebar-window main-window))
      (setq main-window (next-window sidebar-window)))
    (select-window main-window)
    (delete-other-windows main-window)
    (emux-layout-render-node main-window workspace (oref workspace pane-tree))
    (select-window
     (or (seq-find
          (lambda (window)
            (equal (window-parameter window 'emux-pane-id)
                   (oref workspace active-pane-id)))
          (window-list))
         main-window))))

(provide 'emux-layout)

;;; emux-layout.el ends here
