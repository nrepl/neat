;;; neat.el --- A small, language-agnostic nREPL client  -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Bozhidar Batsov

;; Author: Bozhidar Batsov <bozhidar@batsov.dev>
;; URL: https://github.com/nrepl/neat
;; Version: 0.1.0
;; Package-Requires: ((emacs "28.2"))
;; Keywords: languages, tools
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This file is not part of GNU Emacs.

;;; Commentary:

;; neat is a small nREPL client for Emacs, modelled on monroe but aiming
;; to be language-agnostic.  This file is the entry point: it ties the
;; client and REPL modules together, defines `neat-mode' for source
;; buffers, and exposes the `neat' command to connect to a server.

;;; Code:

(require 'cl-lib)
(require 'url-util)
(require 'xref)
(require 'neat-bencode)
(require 'neat-client)
(require 'neat-repl)

(defgroup neat nil
  "A language-agnostic nREPL client for Emacs."
  :group 'tools
  :prefix "neat-"
  :link '(url-link :tag "GitHub" "https://github.com/nrepl/neat"))


;;;; Active connection

(defun neat--connection-label (conn)
  "Return a short, human-readable label for CONN."
  (let ((sess (neat-connection-session conn)))
    (format "%s:%d%s"
            (neat-connection-host conn)
            (neat-connection-port conn)
            (if sess
                (format " [%s]" (substring sess 0 (min 8 (length sess))))
              ""))))

;;;###autoload
(defun neat-set-default-connection (conn)
  "Set CONN as the active `neat-default-connection'.

Interactively, pick from `neat-connections' via `completing-read'.
Source buffers with `neat-mode' enabled (and no buffer-local
`neat-current-connection') will route their requests to the new
default."
  (interactive
   (progn
     (unless neat-connections
       (user-error "Neat: no live connections; M-x neat to start one"))
     (let* ((labels (mapcar (lambda (c) (cons (neat--connection-label c) c))
                            neat-connections))
            (choice (completing-read "Default connection: "
                                     (mapcar #'car labels)
                                     nil t)))
       (list (cdr (assoc choice labels))))))
  (setq neat-default-connection conn)
  (message "Neat: default connection is now %s"
           (neat--connection-label conn)))

;;;###autoload
(defun neat-disconnect-connection (conn)
  "Pick a live connection via `completing-read' and disconnect it.
CONN is the chosen `neat-connection'.  For the library-level primitive,
see `neat-disconnect'."
  (interactive
   (progn
     (unless neat-connections
       (user-error "Neat: no live connections"))
     (let* ((labels (mapcar (lambda (c) (cons (neat--connection-label c) c))
                            neat-connections))
            (choice (completing-read "Disconnect: "
                                     (mapcar #'car labels)
                                     nil t)))
       (list (cdr (assoc choice labels))))))
  (let ((label (neat--connection-label conn)))
    (neat-disconnect conn)
    (message "Neat: disconnected %s" label)))


;;;; Connection list buffer

(defvar neat-connections-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "RET") #'neat-connections-set-default)
    (define-key map (kbd "d")   #'neat-connections-disconnect)
    (define-key map (kbd "g")   #'neat-connections-refresh)
    map)
  "Keymap for `neat-connections-mode'.")

(define-derived-mode neat-connections-mode tabulated-list-mode "neat-conns"
  "Major mode for the `*neat-connections*' buffer.
Lists every live `neat-connection'.  Keys: \\<neat-connections-mode-map>
\\[neat-connections-set-default] sets the connection on the current
line as `neat-default-connection', \\[neat-connections-disconnect]
disconnects it, \\[neat-connections-refresh] reloads from
`neat-connections'."
  (setq tabulated-list-format
        [("D"         2  nil)
         ("Host:Port" 24 t)
         ("Session"   16 nil)
         ("Status"    8  nil)])
  (setq tabulated-list-padding 1)
  (tabulated-list-init-header))

(defun neat--connections-entry (conn)
  "Build a `tabulated-list' entry for CONN."
  (let* ((host (neat-connection-host conn))
         (port (neat-connection-port conn))
         (session (neat-connection-session conn))
         (live (neat-connection-live-p conn))
         (default (eq conn neat-default-connection)))
    (list conn
          (vector (if default "*" "")
                  (format "%s:%d" host port)
                  (if session
                      (concat (substring session 0
                                         (min 8 (length session))) "...")
                    "--")
                  (if live "live" "closed")))))

(defun neat-connections-refresh ()
  "Reload `*neat-connections*' entries from `neat-connections'."
  (interactive)
  (setq tabulated-list-entries
        (mapcar #'neat--connections-entry neat-connections))
  (tabulated-list-print t))

(defun neat-connections-set-default ()
  "Set the connection on the current line as `neat-default-connection'."
  (interactive)
  (let ((conn (tabulated-list-get-id)))
    (unless conn (user-error "Neat: no connection on this line"))
    (setq neat-default-connection conn)
    (neat-connections-refresh)
    (message "Neat: default is now %s" (neat--connection-label conn))))

(defun neat-connections-disconnect ()
  "Disconnect the connection on the current line."
  (interactive)
  (let ((conn (tabulated-list-get-id)))
    (unless conn (user-error "Neat: no connection on this line"))
    (let ((label (neat--connection-label conn)))
      (neat-disconnect conn)
      (message "Neat: disconnected %s" label))))

(defun neat--connections-buffer-refresh (&rest _)
  "Refresh `*neat-connections*' if it exists.  Cheap no-op otherwise."
  (when-let* ((buf (get-buffer "*neat-connections*"))
              ((buffer-live-p buf)))
    (with-current-buffer buf
      (when (derived-mode-p 'neat-connections-mode)
        (neat-connections-refresh)))))

;; Not autoloaded: the function only exists once this file is loaded,
;; and the buffer it refreshes can't exist before that either.
(add-hook 'neat-disconnect-functions #'neat--connections-buffer-refresh)

;;;###autoload
(defun neat-list-connections ()
  "Pop up `*neat-connections*', a live list of `neat-connections'.
The buffer refreshes itself on disconnect via
`neat-disconnect-functions'; press \\<neat-connections-mode-map>\
\\[neat-connections-refresh] to force a manual reload."
  (interactive)
  (let ((buf (get-buffer-create "*neat-connections*")))
    (with-current-buffer buf
      (neat-connections-mode)
      (neat-connections-refresh))
    (pop-to-buffer buf)))


;;;; Port-file discovery

(defcustom neat-port-file-name ".nrepl-port"
  "Name of the file an nREPL server drops in the project root.
Walked up the directory tree from the current buffer to auto-fill the
port in `neat'.  Override only if your tooling writes a different name."
  :type 'string
  :group 'neat)

(defun neat-discover-port-file (&optional dir)
  "Return the path to the nearest `neat-port-file-name', or nil.
Searches upward from DIR (default: the current buffer's directory)."
  (when-let* ((start (or dir buffer-file-name default-directory))
              (containing (locate-dominating-file start neat-port-file-name)))
    (expand-file-name neat-port-file-name containing)))

(defun neat-discover-port (&optional dir)
  "Return the port number from the nearest port file, or nil.
The file is whatever `neat-port-file-name' names; search starts from
DIR (default: the current buffer's directory).  Unreadable, empty, or
non-numeric files are treated as \"not discovered\" and return nil."
  (when-let* ((path (neat-discover-port-file dir)))
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents path)
          (let ((s (string-trim (buffer-string))))
            (and (string-match-p "\\`[0-9]+\\'" s)
                 (string-to-number s))))
      (file-error nil))))


;;;; Connecting

;;;###autoload
(defun neat (host port)
  "Connect to an nREPL server at HOST and PORT, and open a REPL buffer.

When called interactively, the port defaults to whatever is in the
nearest `.nrepl-port' file (see `neat-discover-port'), so in a project
that has a running server `M-x neat RET RET' is enough.

The new connection becomes `neat-default-connection', so source buffers
with `neat-mode' enabled will use it automatically."
  (interactive
   (let ((discovered (neat-discover-port)))
     (list (read-string (format-prompt "Host" neat-repl-default-host)
                        nil nil neat-repl-default-host)
           (read-number "Port: " (or discovered neat-repl-default-port)))))
  (let* ((conn (neat-connect host port))
         (buffer (neat-repl-create-buffer conn)))
    (setq neat-default-connection conn)
    (neat-describe conn)
    (neat-clone-session
     conn
     (lambda (resp)
       (let ((status (neat-bencode-get resp "status")))
         (when (and (member "done" status)
                    (not (member "connection-closed" status))
                    (buffer-live-p buffer))
           (with-current-buffer buffer
             (neat-repl--insert-prompt))))))
    (pop-to-buffer buffer)
    conn))


;;;; Source-buffer evaluation

(defvar-local neat-ns nil
  "Namespace to send with `eval' ops from this buffer, or nil.
The default `neat-buffer-ns-function' just returns this.  Set it
explicitly via `neat-set-ns', in a major-mode hook, or via
`.dir-locals.el' for project-wide defaults.")
;; Autoloaded, as directory-local variables are checked when a file is
;; opened, which may be before neat is loaded.
;;;###autoload
(put 'neat-ns 'safe-local-variable #'stringp)

(defun neat-buffer-ns-default ()
  "Default `neat-buffer-ns-function': return the buffer-local `neat-ns'."
  neat-ns)

(defvar neat-buffer-ns-function #'neat-buffer-ns-default
  "Function (no args) returning the ns for the current buffer, or nil.
The default returns `neat-ns'.  Replace with a parser that reads the
buffer for languages where the namespace is declared in source (for
example, a `(ns foo.bar)' form in Clojure).  Whatever is returned
becomes the `ns' field on the `eval', `completions' and `lookup' ops.")

(defun neat-set-ns (ns)
  "Set `neat-ns' to NS; nil, empty input or a prefix argument clears it."
  (interactive
   (list (unless current-prefix-arg
           (read-from-minibuffer "Namespace (empty to clear): "
                                 nil nil nil nil neat-ns))))
  (setq neat-ns (if (or (null ns) (string-empty-p ns)) nil ns))
  (message "Neat: ns is %s" (or neat-ns "(unset)")))

(defun neat--tooling-ns (conn)
  "Return the ns to send with `completions' and `lookup' on CONN, or nil.
That's whatever `neat-buffer-ns-function' says, falling back to the
namespace CONN's REPL last reported.  Some servers won't answer
either op without an ns, while others may not take one they haven't
loaded yet, so a request whose ns gets turned down is sent again
without it."
  (or (funcall neat-buffer-ns-function)
      (neat-connection-ns conn)))

(defun neat--require-connection ()
  "Return the active connection, or signal a user-error."
  (or (neat-active-connection)
      (user-error "Neat: no active connection; M-x neat to start one")))

(defun neat--eval-callback (conn &optional ns)
  "Return a callback that renders one request's responses from CONN.
Each response is rendered in CONN's REPL buffer if it has one;
otherwise a brief result is messaged.  NS is the namespace the
request named, if any (see `neat-repl--request')."
  (let ((request (neat-repl--request-create :ns ns)))
    (lambda (resp)
      (let ((repl (neat-repl-buffer-for conn)))
        (if (buffer-live-p repl)
            (with-current-buffer repl
              (neat-repl--render-response resp request))
          (let ((value (neat-bencode-get resp "value"))
                (out (neat-bencode-get resp "out"))
                (err (neat-bencode-get resp "err"))
                (status (neat-bencode-get resp "status"))
                (due (neat-repl--request-update request resp)))
            (cond (err (message "neat: %s" (string-trim err)))
                  (value (message "=> %s" value))
                  ((and out (not (string-blank-p out)))
                   (message "%s" (string-trim-right out)))
                  ((car due) (message "neat: %s" (string-trim (car due))))
                  ((cdr due) (message "neat: %s" (cdr due)))
                  ((member "connection-closed" status)
                   (message "neat: connection closed")))
            (neat-repl--answer-status conn resp)))))))

(defun neat--eval-string (code &optional pos)
  "Evaluate CODE on the active connection.
POS, if given, is a buffer position used to compute file/line/column
metadata for the `eval' op so the server can attribute errors to the
right source location.  Line and column are 1-indexed; line numbers
ignore narrowing, and the column is a character offset (tabs count
as one column), matching the convention used by Lisp readers.  The
namespace is whatever `neat-buffer-ns-function' returns."
  (let* ((conn (neat--require-connection))
         (file buffer-file-name)
         (line (and pos (line-number-at-pos pos t)))
         (column (and pos
                      (save-excursion
                        (save-restriction
                          (widen)
                          (goto-char pos)
                          (1+ (- pos (line-beginning-position)))))))
         (ns (funcall neat-buffer-ns-function)))
    (neat-eval conn code
               :file file :line line :column column :ns ns
               :callback (neat--eval-callback conn ns))))

(defun neat--last-sexp-bounds ()
  "Return the bounds of the sexp before point, or nil if there's none."
  (let ((origin (point)))
    (save-excursion
      (ignore-errors
        (backward-sexp)
        (let ((beg (point)))
          ;; With nothing but blanks and comments before point
          ;; `backward-sexp' still moves, to the start of the buffer.
          (forward-comment (buffer-size))
          (when (< (point) origin)
            (goto-char beg)
            (forward-sexp)
            (cons beg (point))))))))

(defun neat-eval-last-sexp ()
  "Evaluate the sexp before point.
With point inside a symbol that's the whole symbol."
  (interactive)
  (let ((bounds (neat--last-sexp-bounds)))
    (unless bounds
      (user-error "Neat: no sexp before point"))
    (neat--eval-string
     (buffer-substring-no-properties (car bounds) (cdr bounds))
     (car bounds))))

(defun neat-eval-defun ()
  "Evaluate the top-level form containing point."
  (interactive)
  (save-excursion
    (let* ((end (progn (end-of-defun) (point)))
           (start (progn (beginning-of-defun) (point))))
      (neat--eval-string (buffer-substring-no-properties start end) start))))

(defun neat-eval-region (beg end)
  "Evaluate the region between BEG and END."
  (interactive "r")
  (neat--eval-string (buffer-substring-no-properties beg end) beg))

(defun neat-eval-buffer ()
  "Evaluate the current buffer.
Widens before reading, so a narrowed buffer still evaluates as a whole."
  (interactive)
  (neat--eval-string
   (save-restriction
     (widen)
     (buffer-substring-no-properties (point-min) (point-max)))
   1))

(defun neat-load-buffer-file ()
  "Load the file the current buffer is visiting via the `load-file' op.
Unlike `neat-eval-buffer', this carries the buffer's path and filename
to the server, so error messages can point at the right file and line.
Sends the buffer's current contents (no save required) and ignores any
narrowing.  The path is whatever the client sees as the variable
`buffer-file-name'; if you're talking to a remote server, that path is
not necessarily resolvable on the server side."
  (interactive)
  (unless buffer-file-name
    (user-error "Neat: buffer is not visiting a file"))
  (let ((conn (neat--require-connection))
        (contents (save-restriction
                    (widen)
                    (buffer-substring-no-properties (point-min) (point-max)))))
    (neat-load-file
     conn contents
     :file-path buffer-file-name
     :file-name (file-name-nondirectory buffer-file-name)
     :callback (neat--eval-callback conn))))

(defun neat-switch-to-repl ()
  "Pop to the REPL buffer for the active connection."
  (interactive)
  (let* ((conn (neat--require-connection))
         (buf (neat-repl-buffer-for conn)))
    (if (buffer-live-p buf)
        (pop-to-buffer buf)
      (user-error "Neat: no REPL buffer for this connection"))))

(defun neat-interrupt-eval ()
  "Interrupt the in-flight eval on the active connection."
  (interactive)
  (neat-repl--interrupt (neat--require-connection)))


;;;; Completion-at-point and eldoc

;; These rely on the standard `completions' and `lookup' nREPL ops.
;; When the server's `describe' reply doesn't list the op we need,
;; CAPF, eldoc and xref quietly step aside for other backends.  A
;; server whose `describe' lists no ops at all gets the benefit of the
;; doubt: the request goes out, comes back `unknown-op' if the op isn't
;; there, the sync helpers return nil, and we end up in the same place.
;;
;; Completion and eldoc also hold off while `neat-tooling-stalled-p'
;; says requests would only queue up behind a running eval, and eldoc
;; keeps to one lookup in flight per connection.  Otherwise every
;; completion attempt would sit out its full timeout, and eldoc
;; lookups would pile up and all answer long after point moved on.

(defcustom neat-completion-timeout 1.0
  "Seconds to wait for a `completions' response before giving up."
  :type 'number
  :group 'neat)

(defcustom neat-lookup-timeout 1.0
  "Seconds to wait for a `lookup' response before giving up.
Used by `neat-show-doc-at-point' and the xref find-definition backend."
  :type 'number
  :group 'neat)

(defun neat--info-doc (info)
  "Return the docstring in the `lookup' INFO dict, or nil.
Any CRLF line endings become plain newlines."
  (when-let* ((doc (neat-bencode-get info "doc")))
    (string-replace "\r\n" "\n" doc)))

(defun neat--render-doc (info)
  "Render the `lookup' INFO dict into a `*neat-doc*' help buffer.
Builds the buffer manually rather than going through `with-help-window'
because the latter messages \"Type q to dismiss\" after locking the
buffer read-only -- and on older Emacs that message can race through
eldev's message-redirection back into the still-bound `standard-output',
which is the just-locked buffer."
  (let* ((name (or (neat-bencode-get info "name") ""))
         (ns (neat-bencode-get info "ns"))
         (arglists (neat-bencode-get info "arglists-str"))
         (doc (neat--info-doc info))
         (file (neat-bencode-get info "file"))
         (line (neat-bencode-get info "line"))
         (qualified (if (and ns (not (string-empty-p ns)))
                        (concat ns "/" name)
                      name))
         (buf (get-buffer-create (format "*neat-doc: %s*" qualified))))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert qualified "\n")
        (when arglists
          (insert "\n" arglists "\n"))
        (when (and doc (not (string-empty-p doc)))
          (insert "\n" doc)
          (unless (string-suffix-p "\n" doc)
            (insert "\n")))
        (when file
          (insert "\n"
                  (format "Defined at %s%s\n"
                          file (if line (format ":%d" line) "")))))
      (goto-char (point-min))
      (help-mode))
    (display-buffer buf)))

(defvar neat-symbol-bounds-function #'neat-symbol-bounds
  "Function returning the bounds of the name at point, or nil.
Called with no arguments, it returns a cons (START . END).  Completion,
eldoc, `neat-show-doc-at-point' and \\[xref-find-definitions] send the
server the text between the two.  The default takes the symbol at
point, which is the whole name in the Lisps.  Where the major mode's
syntax table makes the separator of a qualified name punctuation
\(`List.map' in OCaml, `lists:reverse' in Erlang), set this to
`neat-qualified-symbol-bounds', buffer-locally in a mode hook, or
globally to cover the REPL too.")

(defvar neat-qualified-symbol-separators ".:"
  "Characters `neat-qualified-symbol-bounds' takes as part of a name.")

(defun neat-symbol-bounds ()
  "Return the bounds of the symbol at point, or nil."
  (bounds-of-thing-at-point 'symbol))

(defun neat-qualified-symbol-bounds ()
  "Return the bounds of the name at point with what qualifies it, or nil.
Like `neat-symbol-bounds', but the name starts at the first of the
symbols that `neat-qualified-symbol-separators' join up to point: on
`map' in `List.map' that's all of `List.map', and on `List' only
`List'."
  (save-excursion
    (let ((end (progn (skip-syntax-forward "w_") (point))))
      (while (progn
               (skip-syntax-backward "w_")
               (and (not (bobp))
                    (string-search (string (char-before))
                                   neat-qualified-symbol-separators)
                    ;; a separator with a name before it, not `(.foo'
                    (> (point) (1+ (point-min)))
                    (memq (char-syntax (char-before (1- (point)))) '(?w ?_))))
        (forward-char -1))
      (unless (= (point) end)
        (cons (point) end)))))

(defun neat--symbol-at-point ()
  "Return the name at point as a string, or nil.
See `neat-symbol-bounds-function'."
  (when-let* ((bounds (funcall neat-symbol-bounds-function)))
    (buffer-substring-no-properties (car bounds) (cdr bounds))))

(defun neat-show-doc-at-point ()
  "Pop a `*neat-doc*' help buffer with the docstring for the symbol at point.
Uses the `lookup' op.  Signals a `user-error' if the server doesn't
support `lookup', there's no symbol at point, or the server doesn't
know about the symbol."
  (interactive)
  (let* ((conn (neat--require-connection))
         (_ (unless (neat-op-supported-p conn "lookup")
              (user-error "Neat: the server doesn't support lookup")))
         (sym (or (neat--symbol-at-point)
                  (user-error "Neat: no symbol at point")))
         (info (neat-lookup-sync conn sym (neat--tooling-ns conn)
                                 neat-lookup-timeout)))
    (unless info
      (user-error "Neat: no doc for `%s'" sym))
    (neat--render-doc info)))

(defun neat--candidate-with-type (cand)
  "Turn a `completions' response entry CAND into an annotated string.
Stashes the server-reported `type' (function, macro, var, ...) as a
text property so `neat--completion-annotation' can surface it."
  (when-let* ((s (neat-bencode-get cand "candidate")))
    (let ((type (neat-bencode-get cand "type")))
      (if type (propertize s 'neat-completion-type type) s))))

(defun neat--completion-annotation (cand)
  "Return CAND's annotation -- the `type' stashed by the CAPF backend."
  (when-let* ((type (get-text-property 0 'neat-completion-type cand)))
    (concat " " type)))

(defun neat-completion-at-point ()
  "`completion-at-point-functions' entry for `neat-mode'.
Asks the server for completions of the symbol at point via the
`completions' op and returns them as a static candidate list.
Each candidate carries its server-reported `type' on a text property,
surfaced via `:annotation-function' in the completion UI."
  (let ((bounds (funcall neat-symbol-bounds-function)))
    (when bounds
      (let* ((conn (neat-active-connection))
             (start (car bounds))
             (end (cdr bounds))
             (prefix (buffer-substring-no-properties start end)))
        (when (and conn (neat-connection-live-p conn)
                   (neat-op-supported-p conn "completions")
                   (>= (length prefix) 1)
                   (not (neat-tooling-stalled-p conn)))
          (let ((cands (delq nil
                             (mapcar #'neat--candidate-with-type
                                     (neat-completions-sync
                                      conn prefix (neat--tooling-ns conn)
                                      neat-completion-timeout)))))
            (when cands
              (list start end cands
                    :exclusive 'no
                    :annotation-function #'neat--completion-annotation))))))))

(defun neat--eldoc-thing-at-point ()
  "Return the symbol eldoc should look up around point, or nil.
Prefers the symbol at point; if there isn't one (point is in
whitespace inside a form, e.g. `(str |)') falls back to the head of
the enclosing list, so eldoc shows the arglist for the call being
constructed.  Walks outward as far as needed, which gives sensible
results in nested calls: from `(str (sub |))' you get `sub'."
  (or (neat--symbol-at-point)
      (save-excursion
        (ignore-errors
          (backward-up-list)
          (down-list)
          ;; To the end of the head, as a qualified name is only the
          ;; whole name from its last part.
          (skip-syntax-forward "w_.")
          (skip-syntax-backward ".")
          (neat--symbol-at-point)))))

(defun neat--current-arg-index ()
  "Return the 0-indexed arg position at point in the enclosing call.
nil if there's no enclosing call (top-level point).  Drives the
arg-highlight in `neat-eldoc-format-lispy-arglist'.  Uses
`forward-sexp', so it follows the buffer's syntax table and works
for any Lisp-flavored major mode."
  (save-excursion
    (let ((origin (point)))
      (when (ignore-errors (backward-up-list) t)
        (forward-char 1)
        (when (ignore-errors (forward-sexp 1) t)   ; past the head
          (let ((idx 0))
            (while (let ((before (point)))
                     (and (ignore-errors (forward-sexp 1) t)
                          (> (point) before)
                          (<= (point) origin)))
              (cl-incf idx))
            idx))))))

(defun neat--lispy-parse-arglist (arglist-str)
  "Parse a Clojure/Lisp-shape ARGLIST-STR into a list of arities.
Each arity is a list of param tokens (strings); `&' is kept as its
own token.  Returns nil if parsing fails (e.g. destructuring forms
containing maps), in which case the caller should fall back to the
raw string."
  (ignore-errors
    (let* ((s (replace-regexp-in-string "\\[" "(" arglist-str))
           (s (replace-regexp-in-string "\\]" ")" s))
           (form (car (read-from-string s))))
      (cond
       ;; `[]' -> nil; treat as a single empty arity.
       ((null form) '(()))
       ;; `([] [x] ...)' -> every element is a list (nil counts).
       ((cl-every #'listp form)
        (mapcar (lambda (a) (mapcar #'symbol-name a)) form))
       ;; `[f coll]' -> flat list of symbols.
       ((consp form)
        (list (mapcar #'symbol-name form)))))))

(defun neat--pick-arity (arities arg-index)
  "Return the arity in ARITIES that best matches ARG-INDEX, or nil."
  (cl-find-if
   (lambda (arity)
     (let ((amp (cl-position "&" arity :test #'equal)))
       (if amp
           (>= arg-index amp)
         (< arg-index (length arity)))))
   arities))

(defun neat--render-arity (arity highlight-pos)
  "Render ARITY as `[a b c]', wrapping the param at HIGHLIGHT-POS in a face.
HIGHLIGHT-POS of -1 disables highlighting."
  (let ((i 0))
    (concat "["
            (mapconcat
             (lambda (p)
               (prog1
                   (if (= i highlight-pos)
                       (propertize p 'face
                                   'eldoc-highlight-function-argument)
                     p)
                 (cl-incf i)))
             arity " ")
            "]")))

(defun neat--lispy-highlight-arglist (arglist-str arg-index)
  "Return ARGLIST-STR with the param at ARG-INDEX highlighted.
Falls back to the original string when parsing fails or no arity
fits ARG-INDEX (e.g. user has typed more args than any arity takes)."
  (or (when (and arglist-str arg-index)
        (let ((arities (neat--lispy-parse-arglist arglist-str)))
          (when arities
            (let ((chosen (neat--pick-arity arities arg-index)))
              (when chosen
                (let* ((amp (cl-position "&" chosen :test #'equal))
                       (hi (cond
                            ((and amp (>= arg-index amp)) (1+ amp))
                            (t (min arg-index (1- (length chosen))))))
                       (parts (mapcar
                               (lambda (a)
                                 (neat--render-arity
                                  a (if (eq a chosen) hi -1)))
                               arities)))
                  (if (= (length arities) 1)
                      (car parts)
                    (concat "(" (mapconcat #'identity parts " ") ")"))))))))
      arglist-str))

(defun neat-eldoc-format-lispy-arglist (info arg-index)
  "Default `neat-eldoc-arglist-formatter'.
Formats INFO's `arglists-str' and `doc' for eldoc display, with the
param at ARG-INDEX highlighted when given."
  (let* ((arglist (neat-bencode-get info "arglists-str"))
         (styled (neat--lispy-highlight-arglist arglist arg-index))
         (doc (neat--info-doc info))
         (first-doc-line (and doc (car (split-string doc "\n")))))
    (cond
     ((and styled first-doc-line) (format "%s: %s" styled first-doc-line))
     (styled styled)
     (first-doc-line first-doc-line))))

(defvar neat-eldoc-arg-index-function #'neat--current-arg-index
  "Function returning the 0-indexed arg position at point, or nil.
Called with no arguments.  Default works for any Lisp-flavored
major mode via `forward-sexp'; replace for languages where argument
boundaries aren't sexps (e.g. Python commas).")

(defvar neat-eldoc-arglist-formatter #'neat-eldoc-format-lispy-arglist
  "Function (INFO ARG-INDEX) -> string, or nil for no display.
Produces the eldoc display string from a `lookup' INFO dict.  The
default understands Clojure/Lisp-shape arglists `[a b & rest]';
override for servers that report arglists in a different syntax.")

(defvar neat--eldoc-in-flight (make-hash-table :test 'eq :weakness 'key)
  "Connections with an eldoc lookup still waiting for its answer.
Only one goes out at a time per connection, so lookups can't pile up
behind a server that's busy with something else.")

(defun neat-eldoc-function (callback &rest _ignored)
  "Eldoc backend driven by the `lookup' op.

Conforms to `eldoc-documentation-functions': fires the supplied
CALLBACK with the docstring once the server responds, or with nil
when there's none, so the UI never blocks waiting on a lookup.  When
the user has moved point by the time the response arrives, eldoc may
briefly show stale output, an acceptable trade-off for not blocking
the editor."
  (let ((conn (neat-active-connection))
        (sym (neat--eldoc-thing-at-point))
        ;; With point on a name that's what we look up, and a position
        ;; in the call around it says nothing about its own arguments.
        (arg-index (unless (neat--symbol-at-point)
                     (funcall neat-eldoc-arg-index-function)))
        (formatter neat-eldoc-arglist-formatter))
    (when (and conn sym (neat-connection-live-p conn)
               (neat-op-supported-p conn "lookup")
               (not (gethash conn neat--eldoc-in-flight))
               (not (neat-tooling-stalled-p conn)))
      (let ((ns (neat--tooling-ns conn))
            (sent nil))
        (puthash conn t neat--eldoc-in-flight)
        (unwind-protect
            (progn
              (neat-lookup-async
               conn sym ns neat-lookup-timeout
               (lambda (info)
                 (remhash conn neat--eldoc-in-flight)
                 (let ((str (and info (funcall formatter info arg-index))))
                   ;; A nil tells eldoc there's nothing to wait for, so
                   ;; other backends' docs can go up.
                   (if str
                       (funcall callback str :thing sym)
                     (funcall callback nil)))))
              (setq sent t))
          ;; If the lookup never went out, no answer will come to
          ;; clear the flag.
          (unless sent
            (remhash conn neat--eldoc-in-flight))))
      ;; Tell eldoc we'll call the callback asynchronously.
      t)))


;;;; Find-definition via xref

;; The `lookup' op returns `file', `line', and `column' for the
;; looked-up symbol when the server knows them.  We expose that to
;; Emacs as an `xref' backend so `xref-find-definitions' (M-.) and
;; `xref-pop-marker-stack' (M-,) work without any neat-specific
;; commands.  Servers that don't implement `lookup', or that return
;; URLs we can't resolve locally (jar:..., http:..., ...) silently
;; produce no results.

(defun neat--lookup-file-path (raw)
  "Turn a `lookup' RAW file field into a usable local path, or nil.

Strips a leading `file:' or `file://' URL prefix and decodes what
follows, as in a URL a space is `%20'.  Anything else with a
`scheme:' prefix (typically `jar:' for Clojure core, `http:' for
remote sources) is treated as unresolvable and returns nil; we don't
try to extract files from jars or fetch remote sources here.  URL
schemes match case-insensitively (per RFC 3986)."
  (let ((case-fold-search t))
    (cond
     ((null raw) nil)
     ((string-match "\\`file:\\(?://\\)?" raw)
      (decode-coding-string (url-unhex-string (substring raw (match-end 0)))
                            'utf-8))
     ((string-match-p "\\`[a-z]+:" raw) nil)
     (t raw))))

(defun neat--xref-location-from-info (info)
  "Return an `xref-file-location' from a `lookup' INFO dict, or nil.
nREPL reports columns 1-indexed; `xref-file-location' wants them
0-indexed.  Missing or zero columns degrade to 0 (start of line)."
  (when-let* ((file (neat--lookup-file-path
                     (neat-bencode-get info "file")))
              ((file-exists-p file)))
    (let ((col (neat-bencode-get info "column")))
      (xref-make-file-location
       file
       (or (neat-bencode-get info "line") 1)
       (if (and col (> col 0)) (1- col) 0)))))

(defun neat--xref-backend ()
  "`xref-backend-functions' entry for `neat-mode'.
Returns the `neat' backend symbol when a live connection whose server
supports `lookup' is available in the current buffer, otherwise nil so
the next backend gets a turn."
  (when-let* ((conn (neat-active-connection)))
    (and (neat-connection-live-p conn)
         (neat-op-supported-p conn "lookup")
         'neat)))

(cl-defmethod xref-backend-identifier-at-point ((_backend (eql neat)))
  "Return the symbol around point as the xref identifier."
  (neat--symbol-at-point))

(cl-defmethod xref-backend-definitions ((_backend (eql neat)) identifier)
  "Resolve IDENTIFIER to its definition via the `lookup' op."
  (when-let* ((conn (neat-active-connection))
              (info (neat-lookup-sync conn identifier
                                      (neat--tooling-ns conn)
                                      neat-lookup-timeout))
              (location (neat--xref-location-from-info info)))
    (list (xref-make identifier location))))


;;;; Mode-line indicator

(defun neat--mode-line-info ()
  "Short connection summary for the mode line, or nil.
Returns `[host:port]' for a live connection, `[closed]' for a dead
one, or nil when no connection is reachable from the current buffer.
A REPL buffer only ever shows the state of its own connection, not
that of the default one source buffers fall back to.
The caller is responsible for any surrounding whitespace."
  (let ((conn (if (derived-mode-p 'neat-repl-mode)
                  neat-current-connection
                (neat-active-connection))))
    (cond
     (neat-repl--connection-dead "[closed]")
     ((not conn) nil)
     ((neat-connection-live-p conn)
      (format "[%s:%d]" (neat-connection-host conn)
              (neat-connection-port conn)))
     (t "[closed]"))))


;;;; Minor mode

(defvar neat-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-e") #'neat-eval-last-sexp)
    (define-key map (kbd "C-c C-c") #'neat-eval-defun)
    (define-key map (kbd "C-c C-r") #'neat-eval-region)
    (define-key map (kbd "C-c C-b") #'neat-eval-buffer)
    (define-key map (kbd "C-c C-l") #'neat-load-buffer-file)
    (define-key map (kbd "C-c C-z") #'neat-switch-to-repl)
    (define-key map (kbd "C-c C-k") #'neat-interrupt-eval)
    (define-key map (kbd "C-c M-n") #'neat-set-ns)
    (define-key map (kbd "C-c C-d C-d") #'neat-show-doc-at-point)
    map)
  "Keymap for `neat-mode'.")

;;;###autoload
(define-minor-mode neat-mode
  "Minor mode that adds nREPL evaluation bindings to a source buffer.

Bindings:
\\{neat-mode-map}"
  :lighter (:eval (let ((info (neat--mode-line-info)))
                    (if info (concat " neat" info) " neat")))
  :keymap neat-mode-map
  :group 'neat
  (cond
   (neat-mode
    (add-hook 'completion-at-point-functions
              #'neat-completion-at-point nil t)
    (add-hook 'eldoc-documentation-functions
              #'neat-eldoc-function nil t)
    (add-hook 'xref-backend-functions
              #'neat--xref-backend nil t))
   (t
    (remove-hook 'completion-at-point-functions
                 #'neat-completion-at-point t)
    (remove-hook 'eldoc-documentation-functions
                 #'neat-eldoc-function t)
    (remove-hook 'xref-backend-functions
                 #'neat--xref-backend t))))

(provide 'neat)
;;; neat.el ends here
