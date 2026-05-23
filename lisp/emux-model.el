;;; emux-model.el --- Domain model for emacs-mux -*- lexical-binding: t; -*-

;;; Code:

(require 'eieio)
(require 'seq)
(require 'subr-x)
(require 'emux-core)

(defclass emux-surface ()
  ((id :initarg :id :initform nil :type (or null string))
   (kind :initarg :kind :initform 'terminal :type symbol)
   (title :initarg :title :initform nil :type (or null string))
   (buffer-name :initarg :buffer-name :initform nil :type (or null string))
   (cwd :initarg :cwd :initform nil :type (or null string))
   (command :initarg :command :initform nil :type (or null string))
   (env :initarg :env :initform nil :type list)
   (process-state :initarg :process-state :initform 'stopped :type symbol)
   (backend :initarg :backend :initform nil :type (or null symbol))
   (agent-kind :initarg :agent-kind :initform nil :type (or null symbol))
   (agent-session-id :initarg :agent-session-id :initform nil :type (or null string))
   (port-hints :initarg :port-hints :initform nil :type list)
   (last-output-at :initarg :last-output-at :initform nil :type (or null string)))
  "A terminal or browser surface.")

(defclass emux-pane ()
  ((id :initarg :id :initform nil :type (or null string))
   (surface-ids :initarg :surface-ids :initform nil :type list)
   (active-surface-id :initarg :active-surface-id :initform nil :type (or null string))
   (window-state-hint :initarg :window-state-hint :initform nil :type list))
  "A split region within a workspace.")

(defclass emux-workspace ()
  ((id :initarg :id :initform nil :type (or null string))
   (name :initarg :name :initform "Workspace" :type string)
   (root-directory :initarg :root-directory :initform nil :type (or null string))
   (pane-tree :initarg :pane-tree :initform nil :type list)
   (active-pane-id :initarg :active-pane-id :initform nil :type (or null string))
   (status :initarg :status :initform 'idle :type symbol)
   (metadata :initarg :metadata :initform nil :type list)
   (ssh-context :initarg :ssh-context :initform nil :type list)
   (unread-count :initarg :unread-count :initform 0 :type integer)
   (last-activity-at :initarg :last-activity-at :initform nil :type (or null string))
   (panes :initarg :panes :initform nil :type list)
   (surfaces :initarg :surfaces :initform nil :type list))
  "A top-level workspace.")

(defclass emux-notification ()
  ((id :initarg :id :initform nil :type (or null string))
   (workspace-id :initarg :workspace-id :initform nil :type (or null string))
   (surface-id :initarg :surface-id :initform nil :type (or null string))
   (title :initarg :title :initform "" :type string)
   (subtitle :initarg :subtitle :initform nil :type (or null string))
   (body :initarg :body :initform "" :type string)
   (created-at :initarg :created-at :initform nil :type (or null string))
   (read-at :initarg :read-at :initform nil :type (or null string))
   (source :initarg :source :initform 'internal :type symbol))
  "A notification emitted by a surface or agent.")

(defclass emux-agent-session ()
  ((agent-kind :initarg :agent-kind :initform nil :type (or null symbol))
   (workspace-id :initarg :workspace-id :initform nil :type (or null string))
   (surface-id :initarg :surface-id :initform nil :type (or null string))
   (native-session-id :initarg :native-session-id :initform nil :type (or null string))
   (cwd :initarg :cwd :initform nil :type (or null string))
   (resume-command :initarg :resume-command :initform nil :type (or null string))
   (captured-at :initarg :captured-at :initform nil :type (or null string)))
  "Native resume metadata for a supported agent.")

(defclass emux-session ()
  ((id :initarg :id :initform nil :type (or null string))
   (version :initarg :version :initform 1 :type integer)
   (created-at :initarg :created-at :initform nil :type (or null string))
   (updated-at :initarg :updated-at :initform nil :type (or null string))
   (frame-policy :initarg :frame-policy :initform 'single :type symbol)
   (workspace-order :initarg :workspace-order :initform nil :type list)
   (current-workspace-id :initarg :current-workspace-id :initform nil :type (or null string))
   (config :initarg :config :initform nil :type list)
   (workspaces :initarg :workspaces :initform nil :type list)
   (notifications :initarg :notifications :initform nil :type list)
   (agent-sessions :initarg :agent-sessions :initform nil :type list))
  "Top-level emacs-mux session state.")

(defun emux-make-session (&rest initargs)
  "Create an `emux-session' object from INITARGS."
  (apply #'emux-session
         :id (or (plist-get initargs :id) (emux--uuid))
         :created-at (or (plist-get initargs :created-at) (emux--timestamp))
         :updated-at (or (plist-get initargs :updated-at) (emux--timestamp))
         initargs))

(defun emux-make-workspace (&rest initargs)
  "Create an `emux-workspace' object from INITARGS."
  (let* ((pane (or (plist-get initargs :initial-pane)
                   (emux-make-pane)))
         (pane-tree (or (plist-get initargs :pane-tree)
                        `(:leaf ,(oref pane id)))))
    (apply #'emux-workspace
           :id (or (plist-get initargs :id) (emux--uuid))
           :active-pane-id (or (plist-get initargs :active-pane-id) (oref pane id))
           :pane-tree pane-tree
           :panes (or (plist-get initargs :panes) (list pane))
           initargs)))

(defun emux-make-pane (&rest initargs)
  "Create an `emux-pane' object from INITARGS."
  (apply #'emux-pane
         :id (or (plist-get initargs :id) (emux--uuid))
         initargs))

(defun emux-make-surface (&rest initargs)
  "Create an `emux-surface' object from INITARGS."
  (apply #'emux-surface
         :id (or (plist-get initargs :id) (emux--uuid))
         initargs))

(defun emux-make-notification (&rest initargs)
  "Create an `emux-notification' object from INITARGS."
  (apply #'emux-notification
         :id (or (plist-get initargs :id) (emux--uuid))
         :created-at (or (plist-get initargs :created-at) (emux--timestamp))
         initargs))

(defun emux-make-agent-session (&rest initargs)
  "Create an `emux-agent-session' object from INITARGS."
  (apply #'emux-agent-session
         :captured-at (or (plist-get initargs :captured-at) (emux--timestamp))
         initargs))

(defun emux-session-add-workspace (session workspace)
  "Add WORKSPACE to SESSION."
  (oset session workspaces (append (oref session workspaces) (list workspace)))
  (oset session workspace-order
        (append (oref session workspace-order) (list (oref workspace id))))
  (unless (oref session current-workspace-id)
    (oset session current-workspace-id (oref workspace id)))
  (oset session updated-at (emux--timestamp))
  workspace)

(defun emux-session-remove-workspace (session workspace-id)
  "Remove WORKSPACE-ID from SESSION and return the removed workspace."
  (let ((workspace (emux-session-find-workspace session workspace-id)))
    (when workspace
      (oset session workspaces
            (seq-remove (lambda (item)
                          (string= (oref item id) workspace-id))
                        (oref session workspaces)))
      (oset session workspace-order
            (delete workspace-id (copy-sequence (oref session workspace-order))))
      (when (equal (oref session current-workspace-id) workspace-id)
        (oset session current-workspace-id
              (car (oref session workspace-order))))
      (oset session updated-at (emux--timestamp)))
    workspace))

(defun emux-workspace-add-pane (workspace pane)
  "Add PANE to WORKSPACE."
  (oset workspace panes (append (oref workspace panes) (list pane)))
  (unless (oref workspace active-pane-id)
    (oset workspace active-pane-id (oref pane id)))
  (oset workspace last-activity-at (emux--timestamp))
  pane)

(defun emux-workspace-add-surface (workspace pane surface)
  "Add SURFACE to PANE within WORKSPACE."
  (unless (member pane (oref workspace panes))
    (emux-workspace-add-pane workspace pane))
  (oset workspace surfaces (append (oref workspace surfaces) (list surface)))
  (oset pane surface-ids (append (oref pane surface-ids) (list (oref surface id))))
  (oset pane active-surface-id (oref surface id))
  (oset workspace last-activity-at (emux--timestamp))
  surface)

(defun emux-session-add-notification (session notification)
  "Append NOTIFICATION to SESSION."
  (oset session notifications
        (append (oref session notifications) (list notification)))
  (oset session updated-at (emux--timestamp))
  notification)

(defun emux-session-record-agent-session (session agent-session)
  "Store or replace AGENT-SESSION in SESSION."
  (let* ((existing (oref session agent-sessions))
         (filtered
          (seq-remove
           (lambda (item)
             (and (eq (oref item agent-kind) (oref agent-session agent-kind))
                  (string= (oref item workspace-id) (oref agent-session workspace-id))
                  (string= (oref item surface-id) (oref agent-session surface-id))))
           existing)))
    (oset session agent-sessions (append filtered (list agent-session)))
    (oset session updated-at (emux--timestamp)))
  agent-session)

(defun emux-session-remove-agent-session (session workspace-id surface-id)
  "Remove agent session metadata in SESSION for WORKSPACE-ID and SURFACE-ID."
  (oset session agent-sessions
        (seq-remove
         (lambda (item)
           (and (string= (oref item workspace-id) workspace-id)
                (string= (oref item surface-id) surface-id)))
         (oref session agent-sessions)))
  (oset session updated-at (emux--timestamp))
  session)

(defun emux-session-find-workspace (session workspace-id)
  "Find workspace by WORKSPACE-ID in SESSION."
  (seq-find (lambda (workspace)
              (string= (oref workspace id) workspace-id))
            (oref session workspaces)))

(defun emux-workspace-find-pane (workspace pane-id)
  "Find pane by PANE-ID in WORKSPACE."
  (seq-find (lambda (pane)
              (string= (oref pane id) pane-id))
            (oref workspace panes)))

(defun emux-workspace-find-surface (workspace surface-id)
  "Find surface by SURFACE-ID in WORKSPACE."
  (seq-find (lambda (surface)
              (string= (oref surface id) surface-id))
            (oref workspace surfaces)))

(defun emux-session-find-agent-session (session workspace-id surface-id)
  "Find an agent session in SESSION by WORKSPACE-ID and SURFACE-ID."
  (seq-find (lambda (item)
              (and (string= (oref item workspace-id) workspace-id)
                   (string= (oref item surface-id) surface-id)))
            (oref session agent-sessions)))

(defun emux-session-current-workspace (session)
  "Return the current workspace in SESSION."
  (when-let ((workspace-id (oref session current-workspace-id)))
    (emux-session-find-workspace session workspace-id)))

(defun emux-surface-agent-resumable-p (surface)
  "Return non-nil when SURFACE has agent resume metadata."
  (and (oref surface agent-kind)
       (oref surface agent-session-id)))

(defun emux-pane-primary-surface (workspace pane)
  "Return the active or first surface in PANE within WORKSPACE."
  (or (and (oref pane active-surface-id)
           (emux-workspace-find-surface workspace (oref pane active-surface-id)))
      (when-let ((surface-id (car (oref pane surface-ids))))
        (emux-workspace-find-surface workspace surface-id))))

(defun emux-pane-tree-leaf-p (node)
  "Return non-nil when NODE is a pane-tree leaf."
  (and (consp node) (eq (car node) :leaf)))

(defun emux-pane-tree-split-p (node)
  "Return non-nil when NODE is a pane-tree split."
  (and (consp node) (eq (car node) :split)))

(defun emux-pane-tree-leaf-id (node)
  "Return pane ID for leaf NODE."
  (cadr node))

(defun emux-pane-tree-split-direction (node)
  "Return split direction for NODE."
  (cadr node))

(defun emux-pane-tree-left (node)
  "Return left subtree for split NODE."
  (nth 2 node))

(defun emux-pane-tree-right (node)
  "Return right subtree for split NODE."
  (nth 3 node))

(defun emux-workspace-pane-tree-replace (node pane-id replacement)
  "Replace leaf for PANE-ID in NODE with REPLACEMENT."
  (cond
   ((null node) nil)
   ((emux-pane-tree-leaf-p node)
    (if (string= (emux-pane-tree-leaf-id node) pane-id)
        replacement
      node))
   ((emux-pane-tree-split-p node)
    (list :split
          (emux-pane-tree-split-direction node)
          (emux-workspace-pane-tree-replace
           (emux-pane-tree-left node) pane-id replacement)
          (emux-workspace-pane-tree-replace
           (emux-pane-tree-right node) pane-id replacement)))
   (t node)))

(defun emux-workspace-split-pane (workspace pane-id direction)
  "Split PANE-ID in WORKSPACE with DIRECTION and return the new pane.

DIRECTION should be either `right' or `below'."
  (unless (memq direction '(right below))
    (error "Unsupported split direction %S" direction))
  (let ((target-pane (emux-workspace-find-pane workspace pane-id)))
    (unless target-pane
      (error "Unknown pane %s" pane-id))
    (let ((new-pane (emux-make-pane)))
      (emux-workspace-add-pane workspace new-pane)
      (oset workspace pane-tree
            (emux-workspace-pane-tree-replace
             (oref workspace pane-tree)
             pane-id
             (list :split direction
                   (list :leaf pane-id)
                   (list :leaf (oref new-pane id)))))
      (oset workspace active-pane-id (oref new-pane id))
      new-pane)))

(defun emux-workspace-select-surface (workspace pane-id surface-id)
  "Select SURFACE-ID in PANE-ID within WORKSPACE."
  (let ((pane (emux-workspace-find-pane workspace pane-id)))
    (unless pane
      (error "Unknown pane %s" pane-id))
    (unless (member surface-id (oref pane surface-ids))
      (error "Surface %s is not in pane %s" surface-id pane-id))
    (oset pane active-surface-id surface-id)
    (oset workspace active-pane-id pane-id)
    surface-id))

(defun emux-workspace-remove-surface (workspace pane-id surface-id)
  "Remove SURFACE-ID from PANE-ID within WORKSPACE.

Returns the removed surface object, or nil if it was not present."
  (let* ((pane (emux-workspace-find-pane workspace pane-id))
         (surface (emux-workspace-find-surface workspace surface-id)))
    (unless pane
      (error "Unknown pane %s" pane-id))
    (when surface
      (oset pane surface-ids (delete surface-id (copy-sequence (oref pane surface-ids))))
      (oset workspace surfaces
            (seq-remove (lambda (item)
                          (string= (oref item id) surface-id))
                        (oref workspace surfaces)))
      (when (equal (oref pane active-surface-id) surface-id)
        (oset pane active-surface-id
              (or (car (oref pane surface-ids)) nil)))
      (when (and (equal (oref workspace active-pane-id) pane-id)
                 (null (oref pane active-surface-id)))
        (oset workspace active-pane-id pane-id))
      (oset workspace last-activity-at (emux--timestamp)))
    surface))

(defun emux-pane-next-surface-id (pane)
  "Return the next surface ID in PANE, cycling if needed."
  (let* ((surface-ids (oref pane surface-ids))
         (current (oref pane active-surface-id))
         (tail (member current surface-ids)))
    (cond
     ((null surface-ids) nil)
     ((and tail (cadr tail)) (cadr tail))
     (t (car surface-ids)))))

(defun emux-pane-previous-surface-id (pane)
  "Return the previous surface ID in PANE, cycling if needed."
  (let* ((surface-ids (oref pane surface-ids))
         (current (oref pane active-surface-id))
         (rev (reverse surface-ids))
         (tail (member current rev)))
    (cond
     ((null surface-ids) nil)
     ((and tail (cadr tail)) (cadr tail))
     (t (car rev)))))

(defun emux-surface-to-alist (surface)
  "Serialize SURFACE to an alist."
  (emux--plist-to-alist
   (list :id (oref surface id)
         :kind (symbol-name (oref surface kind))
         :title (oref surface title)
         :buffer-name (oref surface buffer-name)
         :cwd (oref surface cwd)
         :command (oref surface command)
         :env (oref surface env)
         :process-state (symbol-name (oref surface process-state))
         :backend (when (oref surface backend)
                    (symbol-name (oref surface backend)))
         :agent-kind (when (oref surface agent-kind)
                       (symbol-name (oref surface agent-kind)))
         :agent-session-id (oref surface agent-session-id)
         :port-hints (oref surface port-hints)
         :last-output-at (oref surface last-output-at))))

(defun emux-pane-to-alist (pane)
  "Serialize PANE to an alist."
  (emux--plist-to-alist
   (list :id (oref pane id)
         :surface-ids (oref pane surface-ids)
         :active-surface-id (oref pane active-surface-id)
         :window-state-hint (oref pane window-state-hint))))

(defun emux-workspace-to-alist (workspace)
  "Serialize WORKSPACE to an alist."
  (emux--plist-to-alist
   (list :id (oref workspace id)
         :name (oref workspace name)
         :root-directory (oref workspace root-directory)
         :pane-tree (oref workspace pane-tree)
         :active-pane-id (oref workspace active-pane-id)
         :status (symbol-name (oref workspace status))
         :metadata (oref workspace metadata)
         :ssh-context (oref workspace ssh-context)
         :unread-count (oref workspace unread-count)
         :last-activity-at (oref workspace last-activity-at)
         :panes (mapcar #'emux-pane-to-alist (oref workspace panes))
         :surfaces (mapcar #'emux-surface-to-alist (oref workspace surfaces)))))

(defun emux-notification-to-alist (notification)
  "Serialize NOTIFICATION to an alist."
  (emux--plist-to-alist
   (list :id (oref notification id)
         :workspace-id (oref notification workspace-id)
         :surface-id (oref notification surface-id)
         :title (oref notification title)
         :subtitle (oref notification subtitle)
         :body (oref notification body)
         :created-at (oref notification created-at)
         :read-at (oref notification read-at)
         :source (symbol-name (oref notification source)))))

(defun emux-agent-session-to-alist (agent-session)
  "Serialize AGENT-SESSION to an alist."
  (emux--plist-to-alist
   (list :agent-kind (symbol-name (oref agent-session agent-kind))
         :workspace-id (oref agent-session workspace-id)
         :surface-id (oref agent-session surface-id)
         :native-session-id (oref agent-session native-session-id)
         :cwd (oref agent-session cwd)
         :resume-command (oref agent-session resume-command)
         :captured-at (oref agent-session captured-at))))

(defun emux-session-to-alist (session)
  "Serialize SESSION to an alist."
  (emux--plist-to-alist
   (list :id (oref session id)
         :version (oref session version)
         :created-at (oref session created-at)
         :updated-at (oref session updated-at)
         :frame-policy (symbol-name (oref session frame-policy))
         :workspace-order (oref session workspace-order)
         :current-workspace-id (oref session current-workspace-id)
         :config (oref session config)
         :workspaces (mapcar #'emux-workspace-to-alist (oref session workspaces))
         :notifications (mapcar #'emux-notification-to-alist (oref session notifications))
         :agent-sessions (mapcar #'emux-agent-session-to-alist (oref session agent-sessions)))))

(defun emux-surface-from-alist (alist)
  "Build an `emux-surface' from ALIST."
  (emux-make-surface
   :id (emux--alist-get "id" alist)
   :kind (intern (or (emux--alist-get "kind" alist) "terminal"))
   :title (emux--alist-get "title" alist)
   :buffer-name (emux--alist-get "buffer-name" alist)
   :cwd (emux--alist-get "cwd" alist)
   :command (emux--alist-get "command" alist)
   :env (emux--alist-get "env" alist)
   :process-state (intern (or (emux--alist-get "process-state" alist) "stopped"))
   :backend (let ((value (emux--alist-get "backend" alist)))
              (and value (intern value)))
   :agent-kind (let ((value (emux--alist-get "agent-kind" alist)))
                 (and value (intern value)))
   :agent-session-id (emux--alist-get "agent-session-id" alist)
   :port-hints (emux--alist-get "port-hints" alist)
   :last-output-at (emux--alist-get "last-output-at" alist)))

(defun emux-pane-from-alist (alist)
  "Build an `emux-pane' from ALIST."
  (emux-make-pane
   :id (emux--alist-get "id" alist)
   :surface-ids (emux--alist-get "surface-ids" alist)
   :active-surface-id (emux--alist-get "active-surface-id" alist)
   :window-state-hint (emux--alist-get "window-state-hint" alist)))

(defun emux-workspace-from-alist (alist)
  "Build an `emux-workspace' from ALIST."
  (emux-make-workspace
   :id (emux--alist-get "id" alist)
   :name (or (emux--alist-get "name" alist) "Workspace")
   :root-directory (emux--alist-get "root-directory" alist)
   :pane-tree (emux--alist-get "pane-tree" alist)
   :active-pane-id (emux--alist-get "active-pane-id" alist)
   :status (intern (or (emux--alist-get "status" alist) "idle"))
   :metadata (emux--alist-get "metadata" alist)
   :ssh-context (emux--alist-get "ssh-context" alist)
   :unread-count (or (emux--alist-get "unread-count" alist) 0)
   :last-activity-at (emux--alist-get "last-activity-at" alist)
   :panes (mapcar #'emux-pane-from-alist (emux--alist-get "panes" alist))
   :surfaces (mapcar #'emux-surface-from-alist (emux--alist-get "surfaces" alist))))

(defun emux-notification-from-alist (alist)
  "Build an `emux-notification' from ALIST."
  (emux-make-notification
   :id (emux--alist-get "id" alist)
   :workspace-id (emux--alist-get "workspace-id" alist)
   :surface-id (emux--alist-get "surface-id" alist)
   :title (or (emux--alist-get "title" alist) "")
   :subtitle (emux--alist-get "subtitle" alist)
   :body (or (emux--alist-get "body" alist) "")
   :created-at (or (emux--alist-get "created-at" alist) (emux--timestamp))
   :read-at (emux--alist-get "read-at" alist)
   :source (intern (or (emux--alist-get "source" alist) "internal"))))

(defun emux-agent-session-from-alist (alist)
  "Build an `emux-agent-session' from ALIST."
  (emux-make-agent-session
   :agent-kind (intern (or (emux--alist-get "agent-kind" alist) "unknown"))
   :workspace-id (emux--alist-get "workspace-id" alist)
   :surface-id (emux--alist-get "surface-id" alist)
   :native-session-id (emux--alist-get "native-session-id" alist)
   :cwd (emux--alist-get "cwd" alist)
   :resume-command (emux--alist-get "resume-command" alist)
   :captured-at (or (emux--alist-get "captured-at" alist) (emux--timestamp))))

(defun emux-session-from-alist (alist)
  "Build an `emux-session' from ALIST."
  (emux-make-session
   :id (emux--alist-get "id" alist)
   :version (or (emux--alist-get "version" alist) 1)
   :created-at (or (emux--alist-get "created-at" alist) (emux--timestamp))
   :updated-at (or (emux--alist-get "updated-at" alist) (emux--timestamp))
   :frame-policy (intern (or (emux--alist-get "frame-policy" alist) "single"))
   :workspace-order (emux--alist-get "workspace-order" alist)
   :current-workspace-id (emux--alist-get "current-workspace-id" alist)
   :config (emux--alist-get "config" alist)
   :workspaces (mapcar #'emux-workspace-from-alist (emux--alist-get "workspaces" alist))
   :notifications (mapcar #'emux-notification-from-alist (emux--alist-get "notifications" alist))
   :agent-sessions (mapcar #'emux-agent-session-from-alist (emux--alist-get "agent-sessions" alist))))

(provide 'emux-model)

;;; emux-model.el ends here
