;;; emux-tests.el --- Tests for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(add-to-list 'load-path
             (expand-file-name "../lisp"
                               (file-name-directory (or load-file-name buffer-file-name))))

(require 'emux)

(ert-deftest emux-agent-resume-commands-match-priority-targets ()
  (should (equal (emux-agent-resume-command 'claude-code "abc")
                 "claude --resume abc"))
  (should (equal (emux-agent-resume-command 'codex "abc")
                 "codex resume abc"))
  (should (equal (emux-agent-resume-command 'kiro-cli "abc")
                 "kiro-cli chat --resume-id abc")))

(ert-deftest emux-default-shell-prefers-configured-command ()
  (let ((emux-default-shell-command "/bin/zsh"))
    (should (equal (emux-default-shell) "/bin/zsh"))))

(ert-deftest emux-default-shell-falls-back-to-emacs-shells ()
  (let ((emux-default-shell-command nil)
        (explicit-shell-file-name nil)
        (shell-file-name "/bin/bash"))
    (should (equal (emux-default-shell) "/bin/bash"))))

(ert-deftest emux-session-round-trips-agent-resume-metadata ()
  (let* ((session (emux-make-session))
         (workspace (emux-make-workspace :name "proj" :root-directory "/tmp/proj"))
         (pane (car (oref workspace panes)))
         (surface (emux-make-surface :title "Codex"
                                     :cwd "/tmp/proj"
                                     :command "codex"
                                     :process-state 'running
                                     :agent-kind 'codex)))
    (emux-session-add-workspace session workspace)
    (emux-workspace-add-surface workspace pane surface)
    (emux-agent-bind-surface session workspace surface 'codex "1234-5678")
    (let* ((payload (emux-session-serialize session))
           (restored (emux-session-deserialize payload))
           (restored-workspace (car (oref restored workspaces)))
           (restored-surface (car (oref restored-workspace surfaces))))
      (should (eq (oref restored-surface agent-kind) 'codex))
      (should (equal (oref restored-surface agent-session-id) "1234-5678")))))

(ert-deftest emux-restore-plan-includes-resumable-agents ()
  (let* ((session (emux-make-session))
         (workspace (emux-make-workspace :name "proj"))
         (pane (car (oref workspace panes)))
         (surface (emux-make-surface :title "Kiro"
                                     :cwd "/tmp/proj"
                                     :command "kiro-cli"
                                     :agent-kind 'kiro-cli
                                     :agent-session-id "f2946a26-3735-4b08-8d05-c928010302d5")))
    (emux-session-add-workspace session workspace)
    (emux-workspace-add-surface workspace pane surface)
    (let* ((plan (emux-restore-plan session))
           (actions (plist-get plan :agent-resume-plan))
           (action (car actions)))
      (should (= (length actions) 1))
      (should (eq (plist-get action :agent-kind) 'kiro-cli))
      (should (equal (plist-get action :resume-command)
                     "kiro-cli chat --resume-id f2946a26-3735-4b08-8d05-c928010302d5")))))

(ert-deftest emux-workspace-split-pane-updates-pane-tree ()
  (let* ((workspace (emux-make-workspace :name "proj"))
         (original-pane (car (oref workspace panes)))
         (new-pane (emux-workspace-split-pane workspace (oref original-pane id) 'right))
         (tree (oref workspace pane-tree)))
    (should (= (length (oref workspace panes)) 2))
    (should (equal tree
                   (list :split 'right
                         (list :leaf (oref original-pane id))
                         (list :leaf (oref new-pane id)))))
    (should (equal (oref workspace active-pane-id) (oref new-pane id)))))

(ert-deftest emux-pane-surface-cycling-wraps-correctly ()
  (let* ((pane (emux-make-pane
                :surface-ids '("a" "b" "c")
                :active-surface-id "b")))
    (should (equal (emux-pane-next-surface-id pane) "c"))
    (should (equal (emux-pane-previous-surface-id pane) "a"))
    (oset pane active-surface-id "c")
    (should (equal (emux-pane-next-surface-id pane) "a"))
    (oset pane active-surface-id "a")
    (should (equal (emux-pane-previous-surface-id pane) "c"))))

(ert-deftest emux-next-surface-errors-with-one-surface ()
  (let* ((session (emux-make-session))
         (workspace (emux-make-workspace :name "proj"))
         (pane (car (oref workspace panes)))
         (surface (emux-make-surface :title "bash")))
    (emux-session-add-workspace session workspace)
    (emux-workspace-add-surface workspace pane surface)
    (setq emux-current-session session)
    (should-error (emux-next-surface) :type 'user-error)))

(ert-deftest emux-select-surface-in-pane-updates-active-surface ()
  (let* ((session (emux-make-session))
         (workspace (emux-make-workspace :name "proj"))
         (pane (car (oref workspace panes)))
         (surface-a (emux-make-surface :title "a"))
         (surface-b (emux-make-surface :title "b")))
    (emux-session-add-workspace session workspace)
    (emux-workspace-add-surface workspace pane surface-a)
    (emux-workspace-add-surface workspace pane surface-b)
    (setq emux-current-session session)
    (cl-letf (((symbol-function 'emux-refresh-ui) #'ignore))
      (emux-select-surface-in-pane (oref workspace id) (oref pane id) (oref surface-a id))
      (should (equal (oref pane active-surface-id) (oref surface-a id)))
      (emux-select-surface-in-pane (oref workspace id) (oref pane id) (oref surface-b id))
      (should (equal (oref pane active-surface-id) (oref surface-b id))))))

(ert-deftest emux-new-workspace-creates-initial-surface ()
  (let ((emux-default-shell-command "/bin/bash"))
    (setq emux-current-session nil)
    (cl-letf (((symbol-function 'emux-refresh-ui) #'ignore)
              ((symbol-function 'emux--materialize-surface)
               (lambda (&rest _) t)))
      (let* ((workspace (emux-new-workspace "proj" "/tmp/proj"))
             (pane (car (oref workspace panes)))
             (surface (car (oref workspace surfaces))))
        (should (= (length (oref workspace surfaces)) 1))
        (should (equal (oref pane active-surface-id) (oref surface id)))
        (should (equal (oref surface command) "/bin/bash"))))))

(ert-deftest emux-session-remove-workspace-updates-current-selection ()
  (let* ((session (emux-make-session))
         (ws-a (emux-make-workspace :name "a"))
         (ws-b (emux-make-workspace :name "b")))
    (emux-session-add-workspace session ws-a)
    (emux-session-add-workspace session ws-b)
    (oset session current-workspace-id (oref ws-a id))
    (emux-session-remove-workspace session (oref ws-a id))
    (should (= (length (oref session workspaces)) 1))
    (should (equal (oref session current-workspace-id) (oref ws-b id)))))

(ert-deftest emux-workspace-remove-surface-updates-active-surface ()
  (let* ((workspace (emux-make-workspace :name "proj"))
         (pane (car (oref workspace panes)))
         (surface-a (emux-make-surface :title "a"))
         (surface-b (emux-make-surface :title "b")))
    (emux-workspace-add-surface workspace pane surface-a)
    (emux-workspace-add-surface workspace pane surface-b)
    (should (= (length (oref workspace surfaces)) 2))
    (emux-workspace-remove-surface workspace (oref pane id) (oref surface-b id))
    (should (= (length (oref workspace surfaces)) 1))
    (should (equal (oref pane active-surface-id) (oref surface-a id)))))

(ert-deftest emux-sidebar-renders-action-buttons ()
  (with-temp-buffer
    (emux-sidebar-mode)
    (emux-sidebar-insert-actions)
    (goto-char (point-min))
    (search-forward "New Workspace")
    (should (eq (get-text-property (point) 'emux-action-command)
                #'emux-new-workspace))
    (goto-char (point-min))
    (search-forward "New Surface")
    (should (eq (get-text-property (point) 'emux-action-command)
                #'emux-new-surface))))

(ert-deftest emux-sidebar-workspace-row-has-delete-button ()
  (let* ((session (emux-make-session))
         (workspace (emux-make-workspace :name "proj")))
    (with-temp-buffer
      (emux-sidebar-mode)
      (emux-sidebar-insert-workspace-row session workspace)
      (goto-char (point-min))
      (search-forward "x")
      (should (equal (get-text-property (1- (point)) 'emux-workspace-id)
                     (oref workspace id))))))

(ert-deftest emux-pane-controls-render-split-actions ()
  (let* ((workspace (emux-make-workspace :name "proj"))
         (pane (car (oref workspace panes)))
         (controls (emux-terminal--pane-controls workspace pane)))
    (should (equal (get-text-property 1 'emux-pane-action (car controls))
                   'toggle-sidebar))
    (should (equal (get-text-property 1 'emux-pane-action (nth 2 controls))
                   'split-right))
    (should (equal (get-text-property 1 'emux-pane-action (nth 4 controls))
                   'split-below))))

(ert-deftest emux-sidebar-toggle-flips-visibility-flag ()
  (let ((emux-sidebar-visible nil))
    (cl-letf (((symbol-function 'emux-sidebar-window) (lambda () nil))
              ((symbol-function 'emux-sidebar-show) (lambda (&optional _) (setq emux-sidebar-visible t)))
              ((symbol-function 'emux-sidebar-hide) (lambda () (setq emux-sidebar-visible nil))))
      (emux-sidebar-toggle nil)
      (should emux-sidebar-visible)
      (cl-letf (((symbol-function 'emux-sidebar-window) (lambda () t)))
        (emux-sidebar-toggle nil)
        (should (null emux-sidebar-visible))))))

(ert-deftest emux-kill-current-surface-removes-active-surface ()
  (let* ((session (emux-make-session))
         (workspace (emux-make-workspace :name "proj"))
         (pane (car (oref workspace panes)))
         (surface-a (emux-make-surface :title "a"))
         (surface-b (emux-make-surface :title "b")))
    (emux-session-add-workspace session workspace)
    (emux-workspace-add-surface workspace pane surface-a)
    (emux-workspace-add-surface workspace pane surface-b)
    (setq emux-current-session session)
    (cl-letf (((symbol-function 'emux-refresh-ui) #'ignore)
              ((symbol-function 'message) #'ignore))
      (emux-select-surface-in-pane (oref workspace id) (oref pane id) (oref surface-b id))
      (emux-kill-current-surface t)
      (should (= (length (oref workspace surfaces)) 1))
      (should (equal (oref pane active-surface-id) (oref surface-a id))))))

(ert-deftest emux-quit-clears-current-session ()
  (let ((session (emux-make-session)))
    (setq emux-current-session session)
    (cl-letf (((symbol-function 'emux-terminal-stop-sync) #'ignore)
              ((symbol-function 'delete-other-windows) #'ignore)
              ((symbol-function 'message) #'ignore))
      (emux-quit t)
      (should (null emux-current-session)))))

(ert-deftest emux-agent-capture-session-uses-uuid-scrape ()
  (should
   (equal
    (emux-agent-capture-session
     'codex
     "some output\nsession=123e4567-e89b-12d3-a456-426614174000\nmore output")
    "123e4567-e89b-12d3-a456-426614174000")))

(ert-deftest emux-terminal-auto-backend-prefers-real-terminal ()
  (let ((emux-terminal-backend 'auto))
    (should (memq (emux-terminal-resolved-backend) '(ghostel term comint)))
    (unless (emux-terminal-ghostel-available-p)
      (should (eq (emux-terminal-resolved-backend) 'term)))))

(ert-deftest emux-terminal-ghostel-load-paths-use-user-emacs-directory ()
  (let ((user-emacs-directory "/tmp/emux-test-emacs.d/"))
    (should
     (equal (emux-terminal--ghostel-load-paths)
            '("/tmp/emux-test-emacs.d/straight/build/ghostel"
              "/tmp/emux-test-emacs.d/straight/repos/ghostel/lisp")))))

(provide 'emux-tests)

;;; emux-tests.el ends here
