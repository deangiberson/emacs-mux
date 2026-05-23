;;; emux-core.el --- Core utilities for emacs-mux -*- lexical-binding: t; -*-

;; Author: Codex
;; Keywords: terminals, tools, processes
;; Package-Requires: ((emacs "28.1"))

;;; Commentary:

;; Shared definitions and helpers for emacs-mux.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defgroup emux nil
  "Emacs-native terminal multiplexer."
  :group 'tools
  :prefix "emux-")

(defface emux-tab-active-face
  '((t :inherit mode-line :weight bold))
  "Face used for the active surface tab."
  :group 'emux)

(defface emux-tab-inactive-face
  '((t :inherit mode-line-inactive))
  "Face used for inactive surface tabs."
  :group 'emux)

(defconst emux-version "0.1.0"
  "Current emacs-mux package version.")

(defcustom emux-state-directory
  (expand-file-name "emux/" user-emacs-directory)
  "Directory used to persist emacs-mux state."
  :type 'directory)

(defcustom emux-auto-resume-agents t
  "Whether restored sessions should resume supported agents automatically."
  :type 'boolean)

(defcustom emux-sidebar-width 28
  "Width of the emacs-mux sidebar in columns."
  :type 'integer)

(defcustom emux-sync-interval 1.0
  "Idle polling interval, in seconds, for syncing live terminal state."
  :type 'number)

(defcustom emux-terminal-backend 'auto
  "Terminal backend for emacs-mux.

When set to `auto', use `ghostel' when available and fall back to
`term' otherwise."
  :type '(choice (const :tag "Auto" auto)
                 (const :tag "Ghostel" ghostel)
                 (const :tag "Term" term)
                 (const :tag "Comint" comint)))

(defcustom emux-default-shell-command nil
  "Default command used for new emux surfaces and initial workspace panes.

When nil, emux resolves the shell from `explicit-shell-file-name',
`shell-file-name', the `SHELL' environment variable, and finally
`/bin/sh', in that order."
  :type '(choice (const :tag "Infer from Emacs and environment" nil)
                 (string :tag "Shell command")))

(defcustom emux-priority-agents '(claude-code codex kiro-cli)
  "Agents that should receive first-class restore support."
  :type '(repeat symbol))

(defun emux--ensure-state-directory ()
  "Ensure `emux-state-directory' exists."
  (make-directory emux-state-directory t))

(defun emux--state-file (name)
  "Return absolute path for state file NAME."
  (emux--ensure-state-directory)
  (expand-file-name name emux-state-directory))

(defun emux--plist-to-alist (plist)
  "Convert PLIST to an alist."
  (let (alist)
    (while plist
      (let* ((key (pop plist))
             (value (pop plist))
             (name (if (keywordp key)
                       (substring (symbol-name key) 1)
                     (format "%s" key))))
        (push (cons name value) alist)))
    (nreverse alist)))

(defun emux--alist-get (key alist)
  "Return value for string KEY in ALIST."
  (cdr (assoc key alist)))

(defun emux--uuid ()
  "Generate a stable random UUID string."
  (let* ((raw (md5 (format "%s%s%s%s"
                           (float-time)
                           (emacs-pid)
                           (random)
                           (user-uid))))
         (a (substring raw 0 8))
         (b (substring raw 8 12))
         (c (concat "4" (substring raw 13 16)))
         (d (concat (format "%x" (+ 8 (random 4))) (substring raw 17 20)))
         (e (substring raw 20 32)))
    (mapconcat #'identity (list a b c d e) "-")))

(defun emux--timestamp ()
  "Return the current time as an ISO 8601 string."
  (format-time-string "%Y-%m-%dT%H:%M:%S%z"))

(defun emux-default-shell ()
  "Return the default shell command for emux."
  (or emux-default-shell-command
      explicit-shell-file-name
      shell-file-name
      (getenv "SHELL")
      "/bin/sh"))

(provide 'emux-core)

;;; emux-core.el ends here
