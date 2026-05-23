# emacs-mux Design

## Purpose

`emacs-mux` is an Emacs-native terminal multiplexer inspired by `cmux`, but implemented as an Emacs package instead of a standalone terminal application. The core goal is to make Emacs a first-class control plane for running and supervising multiple coding-agent terminals side by side.

The terminal rendering layer will be provided by [`ghostel`](https://github.com/dakra/ghostel), which gives Emacs access to Ghostty's VT engine through a native module while leaving process management, buffer state, keymaps, and higher-level UI in Elisp.

## Implementation Status

This document now describes both the intended architecture and the current implemented state as of May 22, 2026.

Implemented today:

- EIEIO-backed session/workspace/pane/surface model
- JSON persistence for session metadata and agent session metadata
- Ghostel-backed terminal surfaces, with `term` fallback
- automatic initial surface creation for new workspaces and initial startup
- configurable default shell resolution via Emacs environment and user option
- pane split tree rendering with ordinary Emacs windows
- clickable per-pane surface tabs with per-tab close buttons
- clickable per-pane split buttons in the header line
- collapsible workspace sidebar with clickable workspace selection
- commands to kill the current surface, kill a chosen surface, or quit all of `emux`
- session-restore planning and agent resume command generation for Claude Code, Codex, and Kiro CLI

Still planned or partial:

- unread notifications and attention bubbling as a polished UX
- socket/CLI automation (`emuxctl`)
- richer Ghostel lifecycle integration from semantic prompt hooks
- browser panels
- deeper remote-specific helpers

## Source Inputs

This design is based on the current public `cmux` docs and `ghostel` README as of May 21, 2026:

- `cmux` Getting Started: vertical tab sidebar, one initial workspace, Ghostty-powered terminal, CLI automation, session restore boundary.
- `cmux` Concepts: `Window -> Workspace -> Pane -> Surface -> Panel` hierarchy.
- `cmux` API: CLI + Unix socket control, workspace/split/input/notification commands, environment variables.
- `cmux` Notifications: unread state, jump-to-unread behavior, agent notification patterns.
- `cmux` Session Restore: restore layout and metadata, not arbitrary live process state; resume supported agents via native session IDs.
- `ghostel` README: Ghostty/libghostty-based rendering, dynamic native module, shell integration, TRAMP-aware remote directory tracking, downloadable or source-built module.

## Product Positioning

`cmux` is a native macOS terminal application built on Ghostty. `emacs-mux` should not try to clone the macOS app shell. It should reproduce the workflow primitives that matter:

- multiple agent terminals
- fast switching between them
- visible per-workspace status
- split layouts
- programmable control
- notifications and unread state
- session persistence
- agent session resume, especially for Claude Code, Codex, and Kiro CLI

The Emacs version should lean into Emacs strengths:

- buffers and windows instead of custom AppKit panes
- tab-bar or side-buffer UI instead of native vertical tabs
- Elisp-extensible automation instead of a separate CLI-first automation layer
- TRAMP integration for remote workflows
- existing Emacs notification, persistence, and process abstractions

## Non-Goals

These are explicitly out of scope for the first implementation:

- pixel-level parity with the `cmux` macOS UI
- embedding a full web browser in MVP
- checkpointing arbitrary live process state
- implementing a Ghostty fork or replacing `ghostel`
- reproducing every `cmux` command before the core model is stable

## Design Principles

1. Keep the terminal engine thin and delegated.
   `ghostel` owns terminal emulation. `emacs-mux` owns orchestration.

2. Treat the workspace model as durable state.
   Layout, titles, cwd, status, unread markers, and agent metadata should be serializable.

3. Make buffer identity explicit.
   Every managed terminal should have a stable object identity separate from the Emacs buffer name.

4. Prefer ordinary Emacs window semantics over heavy custom drawing.
   If Emacs can do it with windows, side windows, tab-bar, tab-line, and buffers, use that first.

5. Build the control plane early.
   A programmable API matters as much as the UI.

6. Separate app-owned state from process-owned state.
   This follows the same boundary `cmux` documents for session restore.

## Core User Experience

On startup, the user runs `M-x emux` and lands in a dedicated Emacs work area containing:

- a left sidebar listing workspaces
- a main area showing one workspace's split layout
- each split containing one or more surfaces
- each surface backed by a `ghostel` buffer
- unread or attention markers shown both in the sidebar and in split-local tabs

The implemented behavior is slightly more concrete:

- the initial workspace is created from the current `default-directory`
- the initial pane starts a real shell surface immediately instead of showing an empty placeholder
- the shell command comes from `emux-default-shell-command` when set, otherwise from Emacs shell variables and `SHELL`
- the sidebar can be collapsed and restored
- pane headers contain clickable controls for toggling the sidebar, splitting right, splitting below, selecting surfaces, and killing surfaces

The default interaction loop should be:

1. Create a workspace for a project.
2. Launch one or more agent or shell surfaces inside it.
3. Split the workspace horizontally or vertically.
4. Switch between surfaces quickly.
5. Receive notifications or attention state from background agents.
6. Restore layout and metadata on restart.
7. Re-enter the same Claude Code, Codex, or Kiro CLI conversation from the reconstructed surface whenever the agent exposes a safe native resume path.

## Critical Product Requirement: Session Continuity

The most important `cmux` idea to preserve is not only layout restore, but context restore. For `emacs-mux`, session continuity should be treated as a first-class product requirement, especially for:

- Claude Code
- Codex
- Kiro CLI

This requirement has two distinct parts:

1. `emacs-mux` must restore the shell topology it owns.
   That includes workspace order, pane splits, active surfaces, cwd, titles, unread state, and enough metadata to know what each surface was for.

2. `emacs-mux` must reattach the agent context it does not own.
   That means capturing the agent's native session identifier and relaunching the agent with its supported resume command inside the recreated surface.

This distinction is important because it sets a clean boundary:

- `emacs-mux` restores container state
- the agent restores conversation state

That is the core design pattern borrowed from `cmux`, and it should be central rather than optional.

## Terminology Mapping

`cmux` terminology should be preserved in the internal model even if some UI labels differ.

| cmux term | emacs-mux model | Emacs substrate |
| --- | --- | --- |
| Window | mux session container | frame or frame-local session |
| Workspace | top-level project/session entry | workspace object + sidebar entry |
| Pane | split region | Emacs window |
| Surface | tab within a pane | surface object + buffer selection state |
| Panel | content type | terminal in MVP; browser later |

Two naming rules keep the design coherent:

- The API should use `workspace`, `pane`, and `surface`.
- The UI may call workspaces "tabs" where helpful, but the code should not.

## Architecture Overview

The package should be split into six layers.

### 1. Domain Model Layer

Responsible for in-memory state and persistence-ready objects.

Suggested primary entities:

- `emux-session`
- `emux-workspace`
- `emux-pane`
- `emux-surface`
- `emux-notification`
- `emux-agent-session`

Implementation approach:

- EIEIO classes for identity-bearing entities
- immutable IDs via UUIDs
- parent-child links plus lookup tables
- explicit serialization functions to and from plists or alists

### 2. Terminal Adapter Layer

Responsible for creating and managing terminal surfaces through `ghostel`.

Responsibilities:

- create a `ghostel` buffer for a surface
- launch the initial command and cwd
- inject environment variables
- read shell integration signals when available
- track process exit, cwd changes, and prompt/attention events

Implemented backend behavior:

- prefer `ghostel` when it can be loaded from the user's Emacs installation
- fall back to PTY-backed `term` if Ghostel is unavailable
- avoid `comint` as the default interactive fallback because TUIs need a real terminal
- send restore or startup commands into the shell after the terminal buffer exists

This layer should hide `ghostel` specifics behind a narrow interface such as:

- `emux-terminal-create`
- `emux-terminal-send-text`
- `emux-terminal-send-key`
- `emux-terminal-set-cwd`
- `emux-terminal-live-p`
- `emux-terminal-buffer`

### 3. Layout Layer

Responsible for mapping workspace pane trees to Emacs windows.

Responsibilities:

- maintain a pane tree per workspace
- render that tree into an Emacs window configuration
- keep pane identity stable across re-render
- support splits, closes, focus movement, and surface cycling

Recommended representation:

- binary split tree nodes with `direction` and `children`
- leaf nodes map to panes
- panes contain an ordered surface list plus active surface ID

### 4. UI Layer

Responsible for sidebar, headers, status, commands, and navigation.

Recommended components:

- sidebar buffer for workspace list
- header-line or mode-line segment for active workspace and surface state
- tab-line within pane buffers for multiple surfaces in one pane
- transient or prefix keymap for workspace actions

### 5. Automation Layer

Responsible for external and internal control APIs.

Responsibilities:

- Elisp API for package users
- optional Unix socket server for external processes
- command translation between socket JSON and Elisp operations
- notification ingress from shell hooks and agents

### 6. Persistence and Resume Layer

Responsible for saving app-owned state and agent resume metadata.

Responsibilities:

- persist workspace tree, pane tree, surface metadata, cwd, commands, titles
- best-effort terminal scrollback snapshots when feasible
- separate agent session mapping store
- restore layout before attempting process or agent resume

## Detailed Data Model

### Session

A session is the top-level container.

Fields:

- `id`
- `version`
- `created-at`
- `updated-at`
- `frames` or `frame-policy`
- `workspace-order`
- `current-workspace-id`
- `config`

### Workspace

Represents a sidebar entry and its contained layout.

Fields:

- `id`
- `name`
- `root-directory`
- `pane-tree`
- `active-pane-id`
- `status`
- `metadata`
- `ssh-context` optional
- `unread-count`
- `last-activity-at`

Current implementation note:

- `status` is currently synchronized from live process state on a timer and represented at least as `idle` or `running`
- `last-activity-at` is updated from surface activity and surface creation/removal

`status` should be package-owned, not inferred from buffer names. Examples:

- `idle`
- `running`
- `waiting`
- `error`
- `done`
- `disconnected`

### Pane

Represents a split region.

Fields:

- `id`
- `surface-ids`
- `active-surface-id`
- `window-state-hint`

### Surface

Represents one terminal or future browser tab.

Fields:

- `id`
- `kind` (`terminal` in MVP)
- `title`
- `buffer-name`
- `cwd`
- `command`
- `env`
- `process-state`
- `backend`
- `agent-kind` optional
- `agent-session-id` optional
- `port-hints`
- `last-output-at`

### Notification

Represents attention state independent of terminal output.

Fields:

- `id`
- `workspace-id`
- `surface-id`
- `title`
- `subtitle`
- `body`
- `created-at`
- `read-at`
- `source`

### Agent Session

Stores native resume information for supported tools.

Fields:

- `agent-kind`
- `workspace-id`
- `surface-id`
- `native-session-id`
- `cwd`
- `resume-command`
- `captured-at`

## UI Design

## Sidebar

The sidebar is the Emacs equivalent of `cmux` vertical tabs.

It should show one line per workspace with:

- workspace name
- project directory basename
- status glyph or face
- unread marker
- optional branch name
- optional exposed port summary

The sidebar should support:

- next/previous workspace
- direct numeric jump
- create, rename, duplicate, and close workspace
- sort or pin in later phases
- collapse and restore
- clickable selection via mouse
- a top-level `New Surface` button

Recommended implementation:

- dedicated major mode `emux-sidebar-mode`
- read-only buffer in a left side window
- `tabulated-list-mode` if sorting/filtering matters
- otherwise a custom derived mode with text properties for lower overhead

Implemented state:

- the sidebar is a custom `special-mode` buffer with text properties rather than `tabulated-list-mode`
- workspace rows are clickable
- the sidebar can be toggled off and back on
- split buttons were intentionally moved out of the sidebar into each pane header so the action is local to the pane being viewed

## Main Layout

Each workspace should render as a normal Emacs split tree.

Rules:

- pane splits map to `split-window-right` and `split-window-below`
- switching workspaces replaces only the main layout area, not the sidebar
- active pane focus follows standard Emacs window focus
- pane-local surface switching uses `tab-line` or a custom header-line

Implemented state:

- pane rendering uses a recursive split-tree renderer
- empty panes are supported but are now exceptional because new workspaces start with an initial surface by default
- pane-local controls currently live in the header line rather than `tab-line`

## Surface Presentation

For MVP, every surface is a `ghostel` buffer.

Recommended naming:

- `*emux:project:agent*`
- `*emux:repo:shell*`

The user should never have to rely on raw buffer names for navigation; all commands should work from IDs and current context.

Implemented state:

- each surface buffer has a stable `*emux:workspace:title*`-style name
- each buffer carries `emux-surface-id` and `emux-workspace-id` buffer-local metadata
- surfaces expose clickable header-line tabs
- each tab has a clickable `x` control to kill that surface directly

## Commands and Keybindings

The command surface should mirror `cmux` concepts, but in Emacs form.

Core commands:

- `emux`
- `emux-new-workspace`
- `emux-select-workspace`
- `emux-split-right`
- `emux-split-below`
- `emux-new-surface`
- `emux-kill-surface`
- `emux-kill-current-surface`
- `emux-next-surface`
- `emux-previous-surface`
- `emux-send-text`
- `emux-toggle-sidebar`
- `emux-doctor`
- `emux-quit`
- `emux-restore-session`

Recommended UX:

- one prefix map, for example `C-c m`
- transient menu for discoverability
- optional integration with `which-key`

Implemented UX:

- mouse interaction now matters: workspace rows, pane header controls, surface tabs, and close buttons are clickable
- `emux-doctor` reports backend/runtime details to help debug Ghostel vs fallback behavior

## Terminal Integration via ghostel

`ghostel` is the critical dependency because it provides the terminal substrate closest to `cmux`'s Ghostty foundation.

Why `ghostel` is the right layer:

- it uses Ghostty's VT engine
- it is already designed as an Emacs terminal buffer
- Elisp remains in control of process and UI integration
- it includes shell integration for bash, zsh, and fish
- it supports TRAMP-aware remote directory tracking

Integration strategy:

1. Treat `ghostel` as a backend, not as the UI.
2. Create one `ghostel` buffer per surface.
3. Wrap all surface lifecycle operations in `emux-terminal-*` functions.
4. Detect shell integration signals to track cwd and prompt boundaries.
5. Attach process sentinels and output hooks to derive status and activity.

Implemented Ghostel specifics:

- `emux` now loads Ghostel explicitly from common `straight` install paths under `user-emacs-directory`
- the active Ghostel path uses `ghostel` to create a shell terminal and `ghostel-send-string` to inject commands
- cwd sync currently relies on reading each surface buffer's `default-directory`, which Ghostel updates from OSC 7 shell integration
- richer semantic hook integration through Ghostel command-start/finish hooks remains future work

Potential extension points:

- custom header-line with workspace/surface state
- agent-specific minor mode overlays
- shell command injection for bootstrapping agent sessions

## Control API

`cmux` exposes both CLI and Unix socket control. `emacs-mux` should adopt the same idea, but with Elisp as the native control plane and socket access as an integration feature.

### Native Elisp API

Every stateful operation should exist as a stable Elisp function. This is the primary API.

Examples:

- `(emux-workspace-list)`
- `(emux-workspace-create &key name cwd)`
- `(emux-surface-create &key workspace-id pane-id command cwd)`
- `(emux-surface-send-text surface-id text)`
- `(emux-notification-create &key workspace-id surface-id title subtitle body)`

### External Socket API

Add an optional Unix domain socket server in phase 2.

Goals:

- allow shell hooks and agents outside Emacs to target the running session
- keep the message shape close to the `cmux` JSON-RPC style
- support `workspace.list`, `workspace.create`, `surface.split`, `surface.send_text`, `notification.create`, and `system.identify` first

Suggested request shape:

```json
{"id":"req-1","method":"workspace.list","params":{}}
```

Suggested response shape:

```json
{"id":"req-1","ok":true,"result":{"workspaces":[...]}}
```

This is deliberately close to `cmux` so agent-side adapters can stay simple.

### CLI Wrapper

After the socket API exists, ship a thin `emuxctl` script or `bin/emuxctl` wrapper that sends JSON requests to the socket. That gives shell users a `cmux`-style automation story without requiring them to write Elisp.

## Environment Model

Each managed terminal should receive environment variables analogous to `cmux`:

- `EMUX_WORKSPACE_ID`
- `EMUX_PANE_ID`
- `EMUX_SURFACE_ID`
- `EMUX_SESSION_ID`
- `INSIDE_EMACS` already exists and should remain intact

These IDs let shell scripts, agents, and hooks target the originating surface or workspace.

Current implementation note:

- this naming scheme is still the intended contract, but the first shipped runtime slice has prioritized working terminal creation, restore metadata, and UI controls over environment injection polish

## Notifications and Attention Model

This is one of the highest-value features because it lets users supervise multiple agents without constant manual polling.

### Notification Sources

Notifications may arrive from:

- explicit Elisp calls
- external socket requests
- shell-side OSC sequences or helper scripts
- agent hook scripts
- process lifecycle events

### Notification Behavior

The system should track four states similar to `cmux`:

- received
- unread
- viewed
- cleared

The package should:

- mark the workspace unread when a background surface emits a notification
- highlight the workspace in the sidebar
- expose a jump-to-most-recent-unread command
- optionally mirror to desktop notifications via `notifications-notify`

### Agent Hook Compatibility

Phase 2 should provide helper scripts or templates for:

- Codex
- Claude Code
- OpenCode
- Copilot CLI

The simplest path is a hook that calls `emuxctl notify ...` or writes a JSON request to the socket.

## Session Persistence

The persistence model should follow the boundary `cmux` documents.

Persist:

- workspace order
- active workspace
- pane tree
- active surfaces
- cwd
- command metadata
- user titles
- unread state
- agent session metadata
- optional bounded scrollback snapshot

Do not attempt in MVP:

- exact restoration of arbitrary process internals
- terminal app memory state
- in-flight TUI restoration for unsupported tools

### Storage Format

Use a versioned JSON or printed Lisp object file under user state directory.

Recommended location:

- `~/.emacs.d/emux/session-state.json`
- or `user-emacs-directory` plus package subdirectory

Recommended split:

- `session-state.json` for layout and metadata
- `agent-sessions.json` for native resume mappings

## Agent Resume Model

This should intentionally mirror `cmux` session-restore semantics, but the feature priority in `emacs-mux` should be even clearer: agent resume is part of the core product value, not a nice-to-have.

Supported agents can resume if `emacs-mux` captured a native session ID. Unsupported terminals reopen normally.

### Priority targets

Initial design priority should be:

1. Claude Code
2. Codex
3. Kiro CLI

As of May 21, 2026, the current published `cmux` session-restore docs explicitly list Claude Code and Codex in the supported-agent matrix, but I do not see Kiro CLI listed there. That is a useful distinction for implementation planning:

- Claude Code and Codex are direct parity targets with `cmux`
- Kiro CLI is an explicit `emacs-mux` extension target

### Resume workflow

This workflow should be designed into phase 1 persistence boundaries even if some agent-specific adapters land later:

1. Hook script captures the agent's native session ID.
2. `emacs-mux` stores it by workspace and surface.
3. On restore, `emacs-mux` rebuilds the workspace and pane layout first.
4. If auto-resume is enabled, it launches the agent's native resume command inside the recreated surface.

### Initial resume mappings

Confirmed or documented current commands:

- Codex: `codex resume <id>`
- Claude Code: `claude --resume <id>`
- Kiro CLI: `kiro-cli chat --resume-id <id>`

Probable next targets:

- OpenCode: `opencode --session <id>`

This keeps the system honest: `emacs-mux` restores what it owns and asks agents to restore what they own.

### Required adapter interface

The implementation should not hardcode resume behavior directly into generic surface restore. Instead, each supported agent should implement a small adapter contract:

- agent detection
- current session ID capture
- resume command generation
- status extraction
- notification hook templates

Suggested abstraction:

- `emux-agent-detect`
- `emux-agent-capture-session`
- `emux-agent-resume-command`
- `emux-agent-install-hooks`

### Kiro-specific design notes

Kiro CLI is particularly attractive for this model because its current docs explicitly describe resumable sessions and a stable session ID flow. As of May 21, 2026, the published Kiro docs describe:

- automatic session save on every conversation turn
- per-directory session storage under `~/.kiro/`
- explicit resume commands
- a command to print the current session ID

That means `emacs-mux` should support two Kiro capture strategies:

1. Active capture:
   install a small hook or wrapper that records the current Kiro session ID as soon as the session starts or changes.

2. Passive recovery:
   if an explicit saved ID is missing, attempt a per-directory resume fallback using `kiro-cli chat --resume` in the original working directory.

The preferred path is always explicit ID capture, because it is deterministic and maps cleanly onto a specific surface.

## Remote Workflows

`cmux` has a dedicated SSH model. `emacs-mux` should initially take a more Emacs-native approach.

### MVP Remote Strategy

Use:

- `ghostel` in local shells running `ssh`
- TRAMP-aware cwd tracking where available
- workspace metadata marking a surface or workspace as remote

### Phase 2 Remote Strategy

Add explicit remote workspace helpers:

- create workspace from TRAMP target
- launch surface commands on a remote default directory
- route notifications from remote shells back through the same local socket

Unlike `cmux`, `emacs-mux` does not need a custom relay daemon first because Emacs and TRAMP already provide substantial remote primitives. A daemon may still become necessary later for richer browser or reconnect behavior.

## Browser Story

`cmux` includes browser panels, but browser embedding should not block the terminal multiplexer core.

Recommendation:

- keep `panel` as an internal abstraction from day one
- support only `terminal` panels in MVP
- define a `browser` panel interface but leave it unimplemented initially

Potential later backends:

- `xwidget-webkit` where available
- EWW for lightweight text-centric workflows
- external browser integration with workspace association

## Status Extraction

One of `cmux`'s best UX traits is that the sidebar shows meaningful state instead of only names.

`emacs-mux` should derive and cache:

- current cwd
- Git branch
- foreground command or agent label
- detected local ports from output or helper commands
- notification summary
- process liveness

Status extraction should be incremental and rate-limited. Never block redisplay on shelling out for status.

Recommended strategy:

- use directory-local cache per workspace
- refresh Git branch on cwd change or every N seconds when active
- parse agent hook messages for `running`, `waiting`, `done`, `error`
- optionally allow per-agent adapters

## Package Structure

Suggested file layout:

```text
lisp/
  emux-core.el
  emux-model.el
  emux-terminal.el
  emux-layout.el
  emux-sidebar.el
  emux-surface.el
  emux-notify.el
  emux-persist.el
  emux-agent.el
  emux-socket.el
  emux-commands.el
  emux-keymap.el
bin/
  emuxctl
docs/
  emacs-mux-design.md
```

Suggested responsibilities:

- `emux-model.el`: EIEIO objects, IDs, serialization
- `emux-terminal.el`: `ghostel` integration
- `emux-layout.el`: pane tree and window rendering
- `emux-sidebar.el`: sidebar UI and navigation
- `emux-notify.el`: notifications, unread state, desktop mirroring
- `emux-persist.el`: save/restore state
- `emux-agent.el`: agent hooks and resume support
- `emux-socket.el`: Unix socket server and JSON-RPC
- `emux-commands.el`: interactive commands

## MVP Scope

The first implementation should be intentionally narrow.

### MVP Features

- one session in one frame
- sidebar with workspace list
- create/select/close workspaces
- split panes right and below
- one or more `ghostel` surfaces per pane
- create/send/focus/close surface commands
- unread notifications and jump-to-unread
- save and restore workspace layout and metadata
- persistence format that already stores per-surface agent resume metadata
- stable Elisp API

### Implemented MVP Slice

The codebase currently delivers this narrower but real slice:

- one active session in one frame
- workspace sidebar with clickable selection and collapse/restore
- automatic initial shell surface on startup and workspace creation
- configurable default shell command
- split panes right and below
- multiple surfaces per pane
- clickable header-line surface tabs
- clickable tab close buttons
- per-pane split buttons in the header line
- kill-current-surface, kill-selected-surface, and quit-emux commands
- Ghostel terminal backend with `term` fallback
- save/restore metadata plus agent resume command planning

### Explicitly Deferred

- external socket API
- browser panels
- remote relay daemon
- advanced status extraction
- multi-frame synchronization
- polished notification UX
- semantic command lifecycle integration beyond current timer-based sync

## Phase Plan

### Phase 1: Core Multiplexer

Deliver:

- data model
- `ghostel` surface lifecycle
- sidebar
- workspace and pane management
- persistence of layout and metadata
- persistence model and adapter points for agent session resume

Success criterion:

The user can supervise several local agent shells in one Emacs session with fast switching, reliable restore of layout, and a persistence model that is already shaped around later Claude Code, Codex, and Kiro CLI resume support.

### Phase 2: Automation and Resume

Deliver:

- Unix socket server
- `emuxctl`
- notification ingress
- agent hook helpers
- native agent resume support for Claude Code, Codex, and Kiro CLI first

Success criterion:

External tools can target the running Emacs session, and Claude Code, Codex, and Kiro CLI can resume into reconstructed layouts after restart.

### Phase 3: Rich Workspace Intelligence

Deliver:

- richer sidebar metadata
- remote workspace helpers
- port detection
- branch and task state adapters
- browser panel experiments

Success criterion:

The workspace list becomes an operational dashboard, not just a launcher.

## Risks and Mitigations

### Risk: Emacs window state drift

Emacs users can rearrange windows outside package commands.

Mitigation:

- treat package-managed frames or work areas as authoritative
- listen for window changes and reconcile cautiously
- provide a re-render command to rebuild the workspace layout from model state

### Risk: ghostel API volatility

`ghostel` is young and may change internals.

Mitigation:

- isolate all `ghostel` calls in `emux-terminal.el`
- avoid depending on undocumented internals
- pin and test against known `ghostel` versions

### Risk: process and buffer identity mismatch

Buffers may be renamed or killed unexpectedly.

Mitigation:

- use stable IDs in the model
- maintain buffer-local backlinks to surface IDs
- validate buffer liveness before every operation

### Risk: notification spam

Agent hooks may fire frequently.

Mitigation:

- deduplicate repeated notifications
- support per-source cooldowns
- distinguish status updates from attention-worthy alerts

### Risk: restore complexity

Restoring too much state too early becomes brittle.

Mitigation:

- restore only layout and metadata in MVP
- keep scrollback restore best effort
- add agent resume only after the persistence format stabilizes

## Testing Strategy

### Unit Tests

Test:

- object creation and serialization
- pane-tree mutations
- workspace selection logic
- unread notification state transitions
- persistence round-trips

### Integration Tests

Test:

- creating a workspace produces the expected sidebar and window state
- splitting panes preserves model consistency
- surface creation launches `ghostel` and binds the surface ID correctly
- session restore rebuilds the model and UI coherently

### Manual Scenarios

Test:

1. Start three agent shells across two workspaces.
2. Create vertical and horizontal splits.
3. Trigger notifications from a background surface.
4. Save, restart Emacs, and restore the session.
5. Verify that layout, titles, cwd metadata, and unread state return.

## Recommended First Implementation Order

1. `emux-model.el`
2. `emux-terminal.el` with minimal `ghostel` surface creation
3. `emux-layout.el`
4. `emux-sidebar.el`
5. `emux-commands.el`
6. `emux-persist.el`
7. notification subsystem
8. socket API and `emuxctl`
9. agent resume support

This order keeps the hardest external integrations behind a stable internal model.

## Open Design Questions

These should be resolved before coding too far into UI details:

1. Should a session be frame-local, tab-local, or global across Emacs?
2. Should the sidebar be a custom mode or `tabulated-list-mode`?
3. Should pane-local surfaces use `tab-line` or a custom header-line switcher?
4. Should persistence include bounded scrollback in MVP or defer it?
5. Should the package depend only on `ghostel`, or optionally support `vterm` as a fallback backend behind the same adapter interface?

## Recommendation

Build `emacs-mux` as an orchestration package on top of `ghostel`, not as a terminal emulator project. The decisive architectural move is to preserve `cmux`'s hierarchy and operational model while translating it into Emacs-native concepts: frames, windows, buffers, Elisp APIs, and TRAMP-aware workflows.

If the implementation stays disciplined about that separation, the project can deliver the part of `cmux` that matters most: an operational workspace for multiple agent terminals with strong navigation, visibility, automation, and restore semantics, without fighting Emacs' own window and process model.

## References

- cmux Getting Started: https://cmux.com/docs/getting-started
- cmux Concepts: https://cmux.com/docs/concepts
- cmux API Reference: https://cmux.com/docs/api
- cmux Notifications: https://cmux.com/docs/notifications
- cmux Session Restore: https://cmux.com/docs/session-restore
- Ghostel README: https://github.com/dakra/ghostel
- Kiro CLI Session Management: https://kiro.dev/docs/cli/chat/session-management/
