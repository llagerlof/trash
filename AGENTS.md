# AGENTS.md

Technical notes for automated agents working on this repository.

## Overview
- `trash` is a Bash script that moves files, directories, and symlinks into a destination without overwriting existing entries.
- Name collisions are resolved by appending numeric suffixes (`-2`, `-3`, ...). For files and symlinks, the suffix is inserted before the extension when present; single-dot hidden names like `.bashrc` become `.bashrc-2`.

## Command Behavior
- Usage: `./trash <source>...`
- Usage: `./trash <source>... -d destination_directory`
- `-h`/`--help` prints usage and exits.
- `--restore` lists recorded runs (newest first, one entry per invocation) in `fzf` and restores the selected ones. Selector can be overridden with the `TRASH_FZF` env var (used by tests); without `fzf` a Bash `select` menu is used.
  - Per entry, asks restore target: original location (default) or current directory.
  - On conflicts asks abort (default) or overwrite; overwrite moves the existing item to the trash as a new recorded run (never deletes).
  - Legacy items (in `~/.trash` with no record) are offered via a first `[Legacy items without history (N)]` option and restored to the current directory.
  - Prompts read stdin; the selection loop uses fd 3 so prompts are not consumed.
- `--version` prints the current version and exits.
- Literal source names that look like options must be passed with a path prefix such as `./-h`, `./--help`, or `./-d`.
- A custom destination can only be set with `-d`; without it every argument is a source (a trailing existing directory is trashed, not used as destination). The positional destination was removed in 2.0.0.
- If no destination is provided, the script uses `~/.trash` and creates it if missing.
- If a destination is provided, it must already exist.
- Multiple sources are supported in a single invocation.

## Restore History
- Only runs whose destination resolves to `~/.trash` are recorded.
- One file per run in `~/.trash/.restore-index/` named `<YYYYmmddTHHMMSSns>-XXXXXX` (lexical order = chronological).
- Format: line 1 `# <YYYY-mm-dd HH:MM:SS>`, then `<absolute original path>\t<item name inside ~/.trash>\t<uid:gid:mode of item>\t<uid:gid:mode of each parent, nearest first, `/` excluded>`. Metadata is collected before the move; symlinked parents are recorded as `-`. Lines with only the first two fields (older versions) are still accepted.
- On restore, `apply_meta` sets owner (`chown -h`) then mode (`chmod`, 5-digit octal so directory setuid/setgid bits are cleared when not recorded; skipped for symlinks) on the restored item and on parent directories recreated by `ensure_parents` (deepest first). Existing parents are never touched; with the current-directory target only the item's metadata is applied. Failures (e.g. chown as non-root) print a warning but the item still counts as restored.
- Same-filesystem moves are assumed; cross-filesystem ownership loss is out of scope.
- Paths containing tab/newline are moved but not recorded (warning).
- Records whose items are all gone are pruned on `--restore`; restored lines are removed and empty records deleted.
- `.restore-index` is never listed as a legacy item and cannot be trashed.

## Safety/Edge Cases
- Refuses to move a directory into itself or one of its subdirectories.
- Handles symlinks explicitly and moves them as symlinks (including broken symlinks).
- Uses `mv --` to avoid issues with leading-dash filenames.
- Exits non-zero on errors (missing source, invalid destination, failed moves, or mixed-success runs with at least one failure).

## Tests
- Tests live in `tests/test_trash.sh` and are shell-based (no external framework).
- Run tests with `bash tests/test_trash.sh`.
- Current coverage includes:
  - File suffixing with multi-extension filenames.
  - Repeated file suffix escalation (`-3`, `-4`, ...).
  - Dotfile collision suffixing such as `.bashrc-2`.
  - Directory name conflicts.
  - Symlink handling (valid and broken), including symlink name collisions.
  - Multi-source invocations.
  - Missing source failure.
  - Self-move guard.
  - Trailing directory argument is trashed (no positional destination).
  - Metadata: item mode restored, special bits (sticky kept, stray setgid cleared), recreated parents' modes, existing parents untouched, symlinks, old-format records, failed items keep metadata, owner restore (root only, otherwise skipped).
  - Numbered fallback menu (no fzf) restores the selection (needs `script` for a pty, otherwise skipped).
  - Restore: recording only for default trash, original/cwd targets, multi-source runs as one entry, grouped labels, missing parent recreation, conflict abort/overwrite, stale record pruning, legacy items option.

## Compatibility
- Designed for Bash; uses `${!#}` and array-like expansions.
- Should run on POSIX-like systems with Bash installed.

## Versioning

- Folow the Semantic Versioning (SEMVER 2.0.0) rules (https://semver.org) when applying a fix or a new feature. Update the version in the script if necessary.
