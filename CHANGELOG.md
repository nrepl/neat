# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- [#4](https://github.com/nrepl/neat/pull/4): `neat-symbol-bounds-function` decides what completion, eldoc, the doc lookup and `M-.` take as the name at point, and `neat-qualified-symbol-bounds` makes that `List.map` or `lists:reverse` in languages whose qualified names aren't one symbol to Emacs.
- The message log has a major mode of its own, `neat-show-message-log` and `neat-clear-message-log`, and is kept in check by `neat-message-log-max-message-length` and `neat-message-log-max-buffer-lines`.

### Changed

- [#2](https://github.com/nrepl/neat/pull/2): Handle the less common parts of the protocol properly:
  - Late and id-less output shows up above the REPL prompt, and so do the results of source-buffer evals.
  - Error statuses that come without an `err` (`namespace-not-found`, `unknown-session`, `unknown-op`) are reported, and an `unknown-session` reply offers to clone a new session.
  - The stdin prompt can send end of input with `C-c C-d`.
  - Completion, eldoc, `M-.`, the doc lookup and interrupt check `describe` first, and completion and eldoc back off on servers that answer one request at a time.
  - Quitting the REPL closes its session on the server.
  - Requests still pending when a connection drops get a `connection-closed` status instead of `interrupted`, and `neat-bencode-encode` signals on nil.
  - Malformed bencode from the server closes the connection instead of being skipped.
  - Completion, eldoc, `M-.` and the doc lookup send the namespace of the buffer or the REPL.
  - `ex` is only shown when nothing came on `err`, and the prompt doesn't follow a namespace the request named itself.
  - Packages built on neat get `neat-unhandled-message-functions`, `neat-op-supported-p`, `neat-eval-pending-p`, `neat-tooling-stalled-p`, `neat-response-error`, `neat-lookup-async`, `neat-close-session-sync` and `neat-bencode-dict-p`.

### Fixed

- [#3](https://github.com/nrepl/neat/pull/3): `neat-set-ns` clears the namespace on empty input, a prefix argument or nil; empty input used to keep the current value.
- [#6](https://github.com/nrepl/neat/pull/6): Output that looks like a password prompt no longer makes Emacs ask for a password and send it to the server as code.
- [#6](https://github.com/nrepl/neat/pull/6): `neat-eval-last-sexp` evaluates the sexp before point, where it used to pick the one after point or find none at all.
- [#6](https://github.com/nrepl/neat/pull/6): Carriage returns in the output survive decoding, so progress bars overwrite their line instead of printing a new one each time.
- [#6](https://github.com/nrepl/neat/pull/6): Closing an older connection to the same host and port no longer marks the REPL of the newer one as closed.
- [#6](https://github.com/nrepl/neat/pull/6): What a source-buffer eval prints shows up in the echo area when its connection has no REPL buffer.
- [#6](https://github.com/nrepl/neat/pull/6): An answer to a stdin prompt whose eval is already over is dropped instead of going to the next read.
- [#6](https://github.com/nrepl/neat/pull/6): `M-.` works for files whose path has spaces or other characters that are encoded in URLs.
- [#6](https://github.com/nrepl/neat/pull/6): Reconnecting in a REPL buffer that's still around keeps the input history of the previous session.
- [#6](https://github.com/nrepl/neat/pull/6): The mode line of a REPL whose connection is gone says `[closed]` instead of nothing or the address of another connection.
- [#6](https://github.com/nrepl/neat/pull/6): Eldoc no longer highlights a parameter of the function at point by the position of that function in the call around it, and it respects a buffer-local `neat-eldoc-arglist-formatter`.
- [#6](https://github.com/nrepl/neat/pull/6): Setting `neat-ns` to a string in `.dir-locals.el` doesn't ask for confirmation.

## [0.1.0] - 2026-05-20

### Added

- `neat-load-file` library op and `neat-load-buffer-file` interactive command (bound to `C-c C-l`). Uses the standard nREPL `load-file` op, which carries the buffer's path and filename so the server can attribute file and line numbers to errors. Distinct from `neat-eval-buffer`, which still ships the buffer as a plain `eval`.
- `neat-eval` now accepts optional `file`, `line`, and `column` arguments. The source-buffer eval commands (`neat-eval-last-sexp`, `neat-eval-defun`, `neat-eval-region`, `neat-eval-buffer`) compute these from the buffer and send them, so the server can point error messages at the actual source location instead of an anonymous string.
- xref backend in `neat-mode` and `neat-repl-mode` buffers. `M-.` (`xref-find-definitions`) asks the server's `lookup` op where the symbol at point is defined and jumps there; `M-,` pops back. Customize the request timeout via `neat-lookup-timeout`. Sources behind URLs we can't resolve locally (`jar:...`, `http:...`, ...) yield no result; jar extraction and remote-path translation are out of scope.
- `neat-list-connections` opens a `*neat-connections*` tabulated-list buffer with one row per live `neat-connection`: host:port, session prefix, status, default marker. RET sets the connection on the current line as the default; `d` disconnects it; `g` reloads. The buffer auto-refreshes when connections come and go (via `neat-disconnect-functions`).
- `neat-disconnect-connection` interactive command — pick a live connection via `completing-read` and disconnect it. For the library-level primitive, see `neat-disconnect`.
- `neat-show-doc-at-point` (bound to `C-c C-d C-d` in both `neat-mode` and `neat-repl-mode`) pops a `*neat-doc*` help buffer with the symbol's full docstring, arglists, and source location. Eldoc keeps doing its inline summary; this is the full read.
- Completion candidates carry the server-reported `type` (function, macro, var, ...) via `:annotation-function`, so the completion UI shows it next to each candidate.
- `stdin` op + `need-input` handling. When evaluated code blocks on a read (`(read-line)`, Python `input`, ...), the server responds with a `need-input` status; neat prompts in the minibuffer and ships the answer (plus a trailing newline) via the standard `stdin` op. `C-g` at the prompt interrupts the eval instead. Library function: `neat-stdin`.
- Mode-line shows the active connection. In `neat-mode` buffers the lighter becomes ` neat[host:port]`, or ` neat[closed]` after the connection dies; in `neat-repl-mode` the same indicator replaces the misleading comint `:run` tag (the REPL's pipe process is a placeholder, not the actual network connection).
- `neat-disconnect-functions` abnormal hook fires when a connection's process dies. The REPL uses it to insert a `;; connection closed` marker into the buffer and refuse further input, so a dead connection is visible rather than silently swallowing keystrokes.
- Malformed bencode from the server no longer kills the process filter. The drain catches `neat-bencode-error`, logs the offending bytes to the message log, clears the recv buffer, and reports the drop via `message`. The filter survives so subsequent valid messages still dispatch.
- `neat-repl-clear-buffer` (bound to `C-c M-o` in the REPL) wipes the REPL buffer and reinserts a fresh prompt without touching the input ring or the underlying connection.
- Buffer-local namespace for source-buffer evaluations: `neat-ns` (defvar-local) and `neat-set-ns` interactive command bound to `C-c M-n`. The namespace is sent as the `ns` field on `eval` ops, so the server runs the code in the right place. `neat-buffer-ns-function` is the swappable seam for languages where the namespace can be derived from the buffer (e.g., parsing a `(ns foo.bar)` form); the default just returns `neat-ns`.
- Initial project skeleton with Eldev and Buttercup.
- `neat-bencode` module: encode/decode for the bencode wire format used by nREPL.
- `neat-client` module: connection management, request dispatch, and the core nREPL ops (`describe`, `clone`, `eval`, `interrupt`, `close`).
- `neat-repl` module: comint-derived REPL buffer.
- `neat-mode` minor mode with bindings for source-buffer evaluation.
- Integration test suite that boots a real nREPL server via the Clojure CLI. Run with `NEAT_INTEGRATION=1 eldev test`.
- `neat-completions` and `neat-lookup` library ops (plus blocking `*-sync` variants).
- Completion-at-point and eldoc integration for `neat-mode` source buffers, driven by the standard `completions` and `lookup` nREPL ops.
- REPL buffer styling: distinct faces for `out`, `err`, and `value` streams.
- `.nrepl-port` discovery: `M-x neat` defaults the port to whatever the nearest port file contains, so in a project with a running server `M-x neat RET RET` is enough. Customize via `neat-port-file-name`; library entry points are `neat-discover-port` and `neat-discover-port-file`.
- Multi-connection support: `neat-connections` tracks every live `neat-connection`; `neat-set-default-connection` is an interactive picker that switches which one source buffers (running `neat-mode`) talk to. Connections drop out of the registry automatically on disconnect or server death, and the default demotes to the next-most-recent live connection if it goes away.
- Integration test suite now parameterised over nREPL implementations: `neat-it--server-impls` describes each, and any one whose executable is on PATH gets its own `describe` block. Ships with entries for Clojure, Babashka, and Basilisp (a Clojure-flavored Python).
- REPL: multi-line input. `RET` only submits when the form parses as balanced; otherwise it inserts a newline. Balance check uses `neat-repl-input-syntax-table` (Emacs Lisp by default; override for languages with very different bracketing rules).
- REPL: input history persistence. New `neat-repl-history-file` defaults to `~/.emacs.d/neat-repl-history`; history is loaded on REPL start and saved on buffer kill. Set to nil to disable.
- REPL: namespace-aware prompt. The prompt is now derived from `neat-repl-prompt-format` (default `"%s> "`) and updates in response to the server's `ns` field, so `user> ` becomes `myapp.core> ` after `(in-ns 'myapp.core)`. `neat-repl-default-ns` controls what appears before the server has reported one.
- REPL: completion-at-point and eldoc are now also active in the REPL buffer, not just in source buffers running `neat-mode`. Same backends, same caveats (server must implement `completions` / `lookup`).
- Eldoc highlights the current argument in the displayed arglist. When point sits inside a call like `(map f |coll)`, the param matching the cursor position is wrapped in `eldoc-highlight-function-argument`. Multi-arity arglists pick whichever arity fits the current arg count; variadic arities highlight the rest param once you're past the fixed slots. Two seams keep this language-agnostic: `neat-eldoc-arg-index-function` (defaults to a `forward-sexp`-based walk) and `neat-eldoc-arglist-formatter` (defaults to a Clojure-shape `[a b & rest]` parser). Destructuring forms containing maps fall back to the unhighlighted arglist.

### Changed

- `neat-active-connection` falls back to `neat-default-connection` when the buffer-local `neat-current-connection` override points at a dead connection. Previously, source buffers held onto stale overrides and had to be re-routed by hand after a reconnect.
- `neat-eval` and `neat-load-file` now take a property list of options after the required positional args, instead of stacking more and more positional `&optional`s. Migration: `(neat-eval conn code nil callback)` becomes `(neat-eval conn code :callback callback)`; `(neat-load-file conn contents file-path file-name)` becomes `(neat-load-file conn contents :file-path path :file-name name)`. Both ops accept `:session` and `:callback`; `eval` additionally accepts `:ns`, `:file`, `:line`, `:column`.
- Connection routing primitives (`neat-default-connection`, `neat-current-connection`, `neat-active-connection`) moved from `neat.el` to `neat-client.el`, where they belong as a library-level concern. The REPL buffer's `neat-repl-connection` defvar-local has been removed; the REPL now sets `neat-current-connection` directly, unifying the routing model across all buffer types.

### Removed

- `neat-repl-prompt` (defcustom). Replaced by `neat-repl-prompt-format` and `neat-repl-default-ns`. There were no released versions, so this is just churn within the unreleased changelog window.
