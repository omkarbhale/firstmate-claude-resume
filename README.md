# firstmate-claude-resume

Bring [firstmate](https://github.com/kunchenguid/firstmate)'s Claude workers and second mates back in their own sessions after a reboot or multiplexer restart.

When the machine reboots or Herdr restarts, every firstmate agent dies and its pane comes back as a bare shell.
Firstmate's own recovery then starts second mates again as fresh sessions, so their conversations are lost.
`fcr` brings each one back as the same Claude session (`claude --resume <id>`), with its full chat history, in its own folder and pane, with its original launch settings.

It does not fork or change firstmate.
It adds one Claude `SessionStart` hook that records each session id, plus a command you run after a restart.

## How it works

- **Recorder.** `fcr-session-hook` runs on every Claude session start, resume, clear and compact.
  For a firstmate worker or second mate, which firstmate launches with `FM_TASK_INBOX=<home>/state/<task-id>.inbox`, it writes `<home>/state/<task-id>.claude-session` next to the task's own record.
  For the primary firstmate session, started in a firstmate home root, it writes `<home>/state/.primary-claude-session`.
  The record holds the exact session id from Claude itself, so there is no guessing from transcript folders or timestamps.
  The recorded cwd is the home root: a session that reports a subfolder of its firstmate home (say, a project clone it is reading) is recorded at that home's root, because Claude only loads a home's `.claude/` hooks, commands and skills from there.
  A cwd outside every home, such as a task's own worktree, is recorded as it is.
  The folder is the one the session started in, not the one Claude reports on a later event: after a session moves (a task worker into a `crates/<crate>/src` subfolder of its worktree, a second mate into the main home), a `resume` event reports the later folder, while Claude keeps the real transcript under the start folder's `projects/` directory.
  So when the transcript can be read, the recorded cwd is the `cwd` of its first entry that carries one, and the home-root rule above applies to that start folder, so a task worker started in its worktree is never turned into a home root.
  When the `transcript_path` Claude reports does not exist, the recorder uses `<session-id>.jsonl` found under `<config dir>/projects/` (`$CLAUDE_CONFIG_DIR`, else `~/.claude`) and records that path.
  Without a readable transcript, such as a fresh startup, the reported cwd and path are recorded as given.
  It also holds the cwd, the Herdr session, workspace, tab and pane, the exact launch argv read from `/proc`, the session's whole launch environment minus credential-like names (see [The launch environment](#the-launch-environment)), and the last 10 session ids the record named before.
  A session that Claude's daemon hosts in the background (`claude daemon`, whose tree is `claude bg-pty-host ... -- <claude binary> ...`) is recorded as the session itself: the nearest `claude` ancestor, which may be the versioned binary `.../claude/versions/<x.y.z>`, and never the `bg-pty-host` wrapper.
  Its recorded argv names plain `claude`, so the record survives a Claude update.
  Such a session has no `HERDR_*` variables, so its record has no pane; `fcr resume` then reports it `skip` with the command to run by hand.
  It is silent, makes no network calls and always exits 0, so it can never break or slow a session.
  It ignores `claude -p` runs and Claude processes started from inside another Claude session (`CLAUDECODE=1`), so a helper never overwrites its task's record.
- **Resume.** `fcr resume` walks a firstmate home and every second mate home it records.
  For each Claude task it reports one of three outcomes: `alive` (a live interactive `claude`, including a daemon-hosted background session, already runs that session or task, so nothing is doubled), `resumed`, or `skip` with the reason.
  Each session restarts in the folder it started in, read from its transcript the same way (so a record written with a later folder, or with a transcript path that does not exist, still resumes correctly; the transcript is looked up under `<config dir>/projects/` when the recorded path is missing), with its recorded argv and environment.
  Without a readable transcript it restarts in the recorded folder, and a folder that is a subfolder of a walked home restarts at that home's root; a start folder outside every walked home, such as a task worktree, is used as it is.
  A session whose transcript cannot be found at all is reported `skip` with `transcript is gone`.
  The original prompt and any old `--resume`, `--session-id`, `--continue` or `--fork-session` are dropped, and `--resume <id>` is added.
  A session that was working when it stopped, or was idle but waiting on a background job of its own, also gets a short restart note as its first message; a plainly idle one comes back without it and waits (see [The restart note](#the-restart-note)).
  The recorded pane is reused when it still exists and holds only a shell.
  Otherwise fcr creates a new tab in the recorded workspace, or a new workspace if that is gone too, and rewrites only `window`, `herdr_workspace_id`, `herdr_tab_id` and `herdr_pane_id` in the task's meta, so firstmate supervises the new pane.
  Second mates are resumed before their own tasks, and the primary last.

## Requirements

- Linux (the recorder reads `/proc`), `bash` 4+, `jq`.
- [Claude Code](https://code.claude.com) as firstmate's harness, and [Herdr](https://herdr.dev) as its multiplexer.

## Install

```sh
git clone https://github.com/omkarbhale/firstmate-claude-resume
cd firstmate-claude-resume
./install.sh
```

This copies `fcr` and `fcr-session-hook` into `~/.local/bin` and adds one `SessionStart` entry to `~/.claude/settings.json`, next to any hooks already there.
It backs the settings file up first (`settings.json.fcr-backup-<time>`), refuses a malformed one without changing anything, and never touches a project's `.claude/settings.json`.
Running it again changes nothing.

- `--bin-dir <dir>` installs somewhere else.
- `--config-dir <dir>` (repeatable) names the Claude config folder; it defaults to `$CLAUDE_CONFIG_DIR`, then `~/.claude`.
  Use it once per config folder your firstmate fleet launches Claude with, such as a worker account pin's folder.

Only sessions started after the install are recorded.
To cover a fleet that is already running, restart its sessions (or wait for its next clear or compact).

### Updating

An installed fcr keeps itself current, so you do not re-run `install.sh` on every machine.
Each Claude session start runs the hook, which starts `fcr update --auto` in the background (detached, so the hook never waits).
At most every 6 hours (`FCR_UPDATE_INTERVAL` seconds) that fetches `bin/fcr` and `bin/fcr-session-hook` from `main` of this public repository, with no credentials, and replaces the installed copies in the directory fcr runs from when they differ.
Both files are downloaded and checked first, then each is replaced by temp file plus rename, so a session running fcr mid-update never sees a half-written file.
`settings.json` is never touched.
Any failure (offline, GitHub unreachable, a bad download) leaves the installed copy as it was and is retried at the next check.
Outcomes are logged to `${XDG_STATE_HOME:-~/.local/state}/firstmate-claude-resume/update.log`; the last check time is `update-last-check` beside it.

- `fcr update` runs the same update right now, ignoring the rate limit and the opt-out.
- To turn automatic updates off on a machine: `mkdir -p ~/.config/fcr && touch ~/.config/fcr/no-auto-update` (delete the file to turn them back on).
- A copy run from a git checkout (`install.sh` next to `bin/`) is never replaced; update that one with `git pull && ./install.sh`.
- A machine whose installed fcr predates this feature needs one `./install.sh` run to get it; after that it updates itself.

## After a reboot or a Herdr restart

1. Start or attach Herdr, so the session your fleet ran in is up again.
2. Before you reopen the primary firstmate, run:

   ```sh
   fcr resume --dry-run   # see the plan; changes nothing
   fcr resume
   ```

   `--home <dir>` points at a home other than `~/firstmate`, and `--only <task-id>` (or `--only primary`) limits the run to one task.
   `--no-prompt` brings sessions back without the restart note, so none of them starts moving; combine it with `--only` to restore a paused task without waking it.
   `fcr resume` waits up to 30 seconds for Herdr to answer, prints one line per task, and exits nonzero if any resumable task failed.
   Running it twice is safe: anything already running is reported `alive` and left alone.

The primary is included only when `<home>/bin/fm-lock.sh status` reports no live owner, and it is resumed last, after everything it supervises is running again.

### The launch environment

A session comes back with the environment it was launched with, so the recorder keeps every variable of the `claude` process except two kinds of name:

- **Credentials.** A name that matches the denylist is never written, so a secret never reaches a record; the record lists only the *names* it withheld (`env_withheld`).
  The denylist matches the variable name, case-insensitively, against any of: `TOKEN`, `SECRET`, `PASSWORD`, `PASSWD`, `PASSPHRASE`, `API_KEY` / `APIKEY`, `ACCESS_KEY`, `PRIVATE_KEY`, `SIGNING_KEY`, `CREDENTIAL`, `BEARER`, `COOKIE`, `AUTH` or `AUTHORIZATION` as a whole word (so `SSH_AUTH_SOCK`, not `GIT_AUTHOR_NAME`), a name ending in `_KEY`, `_PAT` or `_PW`, `DSN`, `CONNECTION_STRING`, and `DATABASE_URL`, `REDIS_URL` and the like.
  Only the name is looked at, never the value, so a secret inside a variable with an innocent name is not caught: add that name (below).
- **Pane and process names**, which belong to the pane the session comes back in, not to its launch: `HERDR_*`, `PWD`, `OLDPWD`, `SHLVL`, `_`, `SHELLOPTS`, `BASHOPTS`, `CLAUDECODE`, and Claude's own per-process `CLAUDE_CODE_SESSION_ID`, `CLAUDE_CODE_MESSAGING_*`, `CLAUDE_CODE_CHILD_SESSION`, `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_CODE_EXECPATH` and `CLAUDE_CODE_SSE_PORT`.

On resume the launcher unsets every variable the pane shell inherited, except those pane names and the withheld credential names, then exports the recorded ones.
So the session gets exactly what it had, nothing the pane shell happened to have that it did not, and a credential comes from the pane shell's own environment (your profile) if the pane has it, since fcr never stored it.
A variable that holds something tied to the old boot, such as a socket path, is restored as recorded; add its name to the denylist to take the pane's value instead.

To add names, list extended regular expressions, one per line, in `${XDG_CONFIG_HOME:-~/.config}/fcr/env-deny` (blank lines and `#` comments are ignored; `FCR_ENV_DENY_FILE` names another file):

```sh
mkdir -p ~/.config/fcr
cat >> ~/.config/fcr/env-deny <<'EOF'
# matched against the variable name, case-insensitively
^CORP_
INTERNAL_(ID|HASH)$
EOF
```

They apply to sessions recorded after the change, and add to the built-in list; a malformed line falls back to the built-in list alone.
To change the built-in list itself, edit `FCR_ENV_DENY` in `fcr-session-hook`.
A record from before this change holds only the older allowlisted variables (`FM_*`, `GIT_CONFIG_*`, `COMPACT_ADVISER_DISABLE`, `LAVISH_AXI_HOST`, `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_*`, `DISABLE_AUTOUPDATER`), and resume treats it as before until the session is recorded again.

### The restart note

The restart note tells the agent that the restart killed its background jobs, monitors, Workflows, subagents and child processes, that it should check and resume them (a Workflow with `resumeFromRunId`), and carry on with its task.
That sets the session moving, so by default it goes only to a session that was mid-turn when it stopped, or that was idle but waiting on a background job of its own (the restart killed the job, so the session would otherwise wait for a notification that never comes).
`fcr` reads that from the last entry of the main conversation in the session's transcript (subagent and meta entries are ignored, and a line cut off by the crash is skipped):

| Last entry | State | Note |
| --- | --- | --- |
| An assistant message that did not end its turn (a pending tool call, or cut off mid-stream), or an API error | working | sent |
| A tool result, or a prompt not yet answered | working | sent |
| An assistant message that ended its turn (`end_turn` or `stop_sequence`), or the output of a slash command like `/model`, with a background job still running | idle, waiting | sent |
| The same, with no background job running | idle | not sent |
| `[Request interrupted by user]` | idle | not sent |
| No conversation yet | idle | not sent |
| No transcript recorded, or it cannot be read | unknown | not sent |

A background job counts as running when the transcript records its start after the session's last startup or resume (a restart killed whatever ran before it) and records no end for it since:

- a Bash command run in the background, or moved there by its timeout;
- a Monitor (its intermediate `Monitor event` notifications do not end it);
- a subagent launched asynchronously.

A job has ended once a notification with a final status (`completed`, `failed`, `killed` or `stopped`) or a `TaskStop` result names it.
A session the user interrupted is not treated as waiting, because the person stopped it on purpose.
Workflows are not detected: a session waiting only on a Workflow is treated as plainly idle (use `--prompt` for it).

When the state is unknown the session comes back without the note: a session set moving cannot be stopped after the fact, while a quiet one can be prompted at any time.
Each `resumed` (or `would resume`) line ends with the choice and why, such as `no restart note (was idle)` or `restart note (was idle, waiting on 2 background jobs)`.

- `--no-prompt` sends the note to no session.
- `--prompt` sends it to every resumed session, idle or unknown too.
  Use it for a session fcr could not tell was waiting, such as one idle on a Workflow.

### Closing the blank panes left over

Herdr restores its saved layout as blank panes: shells with nothing running in them.
`fcr resume` reuses the ones that belong to recorded tasks; the rest stay unless you ask:

```sh
fcr resume --dry-run --close-blank   # list the blank panes it would close
fcr resume --close-blank
```

After the resume, `--close-blank` looks at every pane in each Herdr session the walked homes record and closes a pane only when all of these hold:

- its foreground is only a shell, and Herdr reports no agent in it;
- no task meta in the home or its second mate homes names it, and neither does the session record of a task just resumed or the primary's record;
- it is not the pane `fcr` itself runs in (`$HERDR_PANE_ID`).

Every pane is checked again right before its close, and kept on any doubt, such as Herdr not answering.
It prints one line per pane, `closed` or `kept` with the reason.
Panes are closed one at a time with `herdr pane close`; a workspace or tab is never closed directly, but a tab whose last pane closes goes with it, as it does in Herdr.
A failed close is reported as `failed` and does not change the exit status of the resume.

### Why before the primary

Run `fcr resume` first.
If you reopen the primary firstmate as a new session first, its startup recovery relaunches every dead second mate as a fresh session straight away, so those second mates lose their conversation.
fcr then sees them running and leaves them alone, as it must.
Workers are not relaunched by firstmate's startup, so fcr still resumes them with their history.
The primary itself is also a new session in that case.

The earlier ids are not lost: each record keeps the last 10 in `previous_sessions`.
To get one of those conversations back by hand:

```sh
jq '.previous_sessions' ~/firstmate/state/<task-id>.claude-session
cd <its cwd> && claude --resume <session-id>
```

## Uninstall

```sh
./uninstall.sh
```

This removes the fcr `SessionStart` entry (backing the settings file up first, and leaving every other hook alone) and the installed `fcr` and `fcr-session-hook`.
It takes the same `--bin-dir` and `--config-dir` options as install.
Recorded session files stay in place, so a reinstall can still resume them.
`--purge` also deletes them, under `~/firstmate` and its second mate homes, or under each `--home <dir>`.
Running it again is safe.

## Limits

- Claude Code only; other harnesses are skipped (reported as `skip`).
- Herdr only; tasks on another backend are skipped.
- Linux only, because the recorder reads the launch argv and environment from `/proc`.
- It does not start anything at boot; you run `fcr resume`.
- It updates itself from `main` (see Updating), so it trusts that branch; opt out with the `no-auto-update` file.
- It is not a firstmate fork and changes no firstmate file; it only writes the session records next to firstmate's task records and, when a pane had to be re-created, the four placement keys in that task's meta.
- It is a stand-in for [kunchenguid/firstmate#7844](https://github.com/kunchenguid/firstmate/issues/7844); retire it if firstmate ships session resume itself.

## Development

```sh
./tests/run.sh   # hermetic: temp HOME, stub claude and herdr, fixture homes
./lint.sh        # shellcheck
```

The tests never touch a real `~/.claude`, firstmate home or Herdr server.
