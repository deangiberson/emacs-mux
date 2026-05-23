# emacs-mux Architecture Diagram

## High-Level Architecture

```mermaid
flowchart LR
    User[User inside Emacs]
    Commands[Interactive Commands\nemux-commands.el]
    UI[UI Layer\nsidebar, windows, clickable headers]
    Model[Domain Model\nsession, workspace, pane, surface]
    Agent[Agent Adapter Layer\nClaude, Codex, Kiro]
    Persist[Persistence Layer\nsession-state.json\nagent-sessions.json]
    Terminal[Terminal Adapter Layer\nemux-terminal.el]
    Sync[Runtime Sync\nidle timer plus buffer state]
    Ghostel[ghostel]
    Fallback[term fallback]
    Ghostty[Ghostty VT Engine]
    External[External Tools and Hooks\nagent hooks, emuxctl, socket clients]

    User --> Commands
    Commands --> UI
    Commands --> Model
    UI <--> Model
    Commands --> Agent
    Agent <--> Model
    Model <--> Persist
    Commands --> Terminal
    Terminal <--> Model
    Sync <--> Terminal
    Sync <--> Model
    Terminal --> Ghostel
    Terminal --> Fallback
    Ghostel --> Ghostty
    External --> Agent
    External --> Commands
```

## Current Runtime Notes

The implemented runtime now has a few important characteristics that were only planned in the original draft:

- startup creates a workspace plus an initial shell surface automatically
- default shell resolution comes from `emux-default-shell-command`, `explicit-shell-file-name`, `shell-file-name`, `SHELL`, then `/bin/sh`
- the UI is explicitly mouse-aware: workspace rows, per-pane split buttons, per-surface tabs, and per-tab close buttons are clickable
- the workspace sidebar has persistent collapse/restore state
- runtime status is synchronized back into the model via a timer that reads live buffer/process state
- Ghostel is loaded from the user's Emacs installation when available; otherwise `term` is used as the interactive fallback

## Runtime Object Model

```mermaid
flowchart TD
    Session[emux-session]
    Workspace1[workspace A]
    Workspace2[workspace B]
    Pane1[pane 1]
    Pane2[pane 2]
    Pane3[pane 3]
    Surface1[surface A1\nCodex]
    Surface2[surface A2\nClaude Code]
    Surface3[surface B1\nKiro CLI]
    Buffer1[ghostel buffer]
    Buffer2[ghostel buffer]
    Buffer3[ghostel buffer]
    Agent1[agent session metadata]
    Agent2[agent session metadata]
    Agent3[agent session metadata]

    Session --> Workspace1
    Session --> Workspace2
    Workspace1 --> Pane1
    Workspace1 --> Pane2
    Workspace2 --> Pane3
    Pane1 --> Surface1
    Pane2 --> Surface2
    Pane3 --> Surface3
    Surface1 --> Buffer1
    Surface2 --> Buffer2
    Surface3 --> Buffer3
    Surface1 -. resume id .-> Agent1
    Surface2 -. resume id .-> Agent2
    Surface3 -. resume id .-> Agent3
```

In the current implementation, each surface also carries:

- `backend` such as `ghostel` or `term`
- `buffer-name`
- `cwd`
- `process-state`

Each buffer carries backlinks to:

- `emux-surface-id`
- `emux-workspace-id`

## Restore Flow

```mermaid
sequenceDiagram
    participant E as Emacs Startup
    participant P as emux-persist
    participant M as emux-model
    participant A as emux-agent
    participant T as terminal layer
    participant G as ghostel
    participant C as CLI agent

    E->>P: load session-state.json
    E->>P: load agent-sessions.json
    P->>M: rebuild session/workspace/pane/surface objects
    M-->>E: in-memory restore plan
    E->>T: recreate workspace layout
    T->>G: recreate terminal buffers
    E->>A: ask for agent resume command per surface
    A-->>E: claude/codex/kiro resume command
    E->>T: send resume command into recreated surface
    T->>C: launch agent resume
    C-->>G: restored conversation output
```

Current implementation note:

- restore planning and resume-command generation are implemented
- live restore execution recreates buffers and injects commands into the recreated shell surfaces
- deeper agent hook capture and semantic prompt lifecycle integration are still incomplete

## UI Control Flow

```mermaid
flowchart LR
    Sidebar[Sidebar\nworkspace rows\nNew Surface button]
    Header[Pane header\nHide or Show Workspaces\nSplit Right\nSplit Below\nsurface tabs\nclose x]
    Commands[Command layer]
    Model[Model layer]
    Layout[Layout render]
    Terminal[Terminal layer]

    Sidebar --> Commands
    Header --> Commands
    Commands --> Model
    Commands --> Layout
    Commands --> Terminal
    Layout --> Header
```

This is the main user-facing interaction pattern in the current repo state.

## Ownership Boundary

```mermaid
flowchart LR
    subgraph Emux["emacs-mux owns"]
        Layout[workspace and pane layout]
        SurfaceMeta[surface metadata\ncwd, title, command, unread state]
        ResumeMeta[captured native session IDs]
    end

    subgraph Agent["CLI agent owns"]
        Conversation[conversation transcript and context]
        NativeState[native resumable session state]
    end

    ResumeMeta --> NativeState
    Layout --> SurfaceMeta
```

## Key Point

The central architectural rule is:

- `emacs-mux` restores the container
- Claude Code, Codex, and Kiro restore the conversation

That split is what preserves the most valuable `cmux` behavior without pretending Emacs owns terminal-process internals it does not control.
