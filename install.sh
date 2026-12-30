#!/usr/bin/env bash

BASEDIR="$(dirname "$(realpath "$0")")"

function exists_and_not_symlink() {
  [[ (-e $1) && (! -L $1) ]]
}

function log() {
  printf "\n\033[0;30;46m$1\033[0m\n"
}

function do_config() {
  BACKUPS=~/.dotfiles-backups

  log "Creating symlinks in $HOME for files in dotrc/ and config/ ..."

  DOTRC=$BASEDIR/dotrc
  for file in "$DOTRC"/*; do
    [[ -f $file ]] || continue

    target=~/."$(basename "$file")"

    if exists_and_not_symlink "$target"; then
      mkdir -p $BACKUPS
      backup=$BACKUPS/"$(basename "$target")"
      echo "mv $target -> $backup"
      mv $target $backup
    fi

    echo "link $target -> $file"
    ln -sf "$file" "$target"
  done

  touch ~/.gitconfig-local

  CONFIG=$BASEDIR/config
  mkdir -p "$CONFIG"
  mkdir -p ~/.config
  for dir in "$CONFIG"/*; do
    target=~/.config/"$(basename "$dir")"
    echo "link $target -> $dir"
    ln -nsf "$dir" "$target"
  done

  # Cargo reads its user config from CARGO_HOME, not ~/.config, so it is linked
  # on its own rather than through config/.
  cargo_config="${CARGO_HOME:-$HOME/.cargo}/config.toml"
  mkdir -p "$(dirname "$cargo_config")"
  if exists_and_not_symlink "$cargo_config"; then
    mkdir -p $BACKUPS
    echo "mv $cargo_config -> $BACKUPS/cargo-config.toml"
    mv "$cargo_config" "$BACKUPS/cargo-config.toml"
  fi
  echo "link $cargo_config -> $BASEDIR/cargo/config.toml"
  ln -sf "$BASEDIR/cargo/config.toml" "$cargo_config"

  "$BASEDIR/bin/link-claude"
}

function do_ssh_key() {
  local key=~/.ssh/id_ed25519

  log "Setting up SSH key..."

  if [[ -f $key ]]; then
    echo "SSH key already exists at $key"
    return 0
  fi

  mkdir -p ~/.ssh
  chmod 700 ~/.ssh

  # No passphrase: this key is used unattended (git over SSH, exe.dev), and a
  # prompt would hang the first-boot bootstrap that has no terminal to ask on.
  ssh-keygen -t ed25519 -N "" -C "$(whoami)@$(hostname)" -f "$key"
}

function do_apt() {
  if ! exists apt-get; then
    return 0
  fi

  log "Updating apt targets..."

  sudo apt-get update

  # add-apt-repository ships in software-properties-common, which is itself one
  # of the targets, so the PPA can only be added once the targets are in.
  xargs -r -a "$BASEDIR/targets/apt.txt" -- sudo apt-get install -y

  # add-apt-repository refreshes the package lists itself (that's what makes the
  # newer git visible to the upgrade below), so re-adding a PPA that's already
  # configured buys a full refresh and nothing else.
  if ! grep -rqs "git-core/ppa" /etc/apt/sources.list /etc/apt/sources.list.d/; then
    sudo add-apt-repository ppa:git-core/ppa -y
  fi

  sudo apt-get upgrade -y
  sudo apt-get autoremove -y

  # The .debs the upgrade just downloaded are dead weight once installed. Here
  # rather than in bin/tidy, so that stays user-level and never needs a password.
  sudo apt-get clean
}

function do_locale() {
  if ! exists locale-gen; then
    return 0
  fi

  log "Updating locale..."

  if ! locale -a | grep -q "^en_US.utf8$\|^en_US.UTF-8$"; then
    sudo localedef -i en_US -f UTF-8 en_US.UTF-8
    sudo locale-gen "en_US.UTF-8"
  else
    echo "Locale en_US.UTF-8 already generated"
  fi
}

# Raises how many frames the kernel walks per perf sample. The default of 127
# truncates deeply recursive code (regex compilation goes well past it), and
# frames above the cut are lost from the profile.
#
# Lowers perf_event_paranoid from its default of 2 to 1, so an unprivileged perf
# can profile its own processes in kernel space as well as user space. Not every
# tool drops to user-only sampling when kernel access is refused, and those fail
# outright at 2. System-wide profiling still needs root. The cost is that any
# local user can sample kernel code paths for their own processes. kptr_restrict
# is left alone, so kernel addresses stay hidden and kernel frames show unnamed.
#
# Raising the stack depth fails with EBUSY while any perf event is open. That
# leaves the file in place for the next boot rather than aborting the install.
function do_perf_sysctl() {
  [[ -d /etc/sysctl.d ]] || return 0

  log "Configuring perf sysctls..."

  sudo tee /etc/sysctl.d/99-perf-event.conf > /dev/null << 'EOF'
kernel.perf_event_max_stack = 1024
kernel.perf_event_paranoid = 1
EOF
  sudo sysctl --load=/etc/sysctl.d/99-perf-event.conf
}

# Gives Docker's build cache a fixed budget. BuildKit garbage-collects it after
# each build, and bin/tidy leaves it to that rather than emptying it. Its
# defaults are fractions of the disk sized for a box that only builds images,
# letting the cache take most of it, where here it shares the disk with cargo
# target directories that nothing bounds.
#
# All three sizes or none: moby fills in its percentage defaults only when every
# one is unset, so setting just the cap zeroes the other two. The reserve is
# what GC never goes below, and it also sizes the cache-mount allowance (about
# 14% of it) that keeps a Dockerfile's cargo target mount warm. Min free
# is the disk headroom that starts collection before the cap is reached.
#
# The builder config is not one dockerd reloads, so a change restarts it,
# stopping running containers; those with a restart policy come back.
function do_docker_build_cache() {
  local config=/etc/docker/daemon.json

  exists docker && [[ -d /etc/docker ]] || return 0

  log "Budgeting docker build cache..."

  local want
  want=$(python3 - "$config" << 'EOF'
import json, pathlib, sys

path = pathlib.Path(sys.argv[1])
config = json.loads(path.read_text()) if path.exists() else {}
config.setdefault("builder", {})["gc"] = {
    "enabled": True,
    "defaultReservedSpace": "8GB",
    "defaultMaxUsedSpace": "16GB",
    "defaultMinFreeSpace": "10GB",
}
print(json.dumps(config, indent=2))
EOF
  ) || return 1

  if [[ -f $config ]] && [[ $(< "$config") == "$want" ]]; then
    echo "$config already budgets the build cache"
    return 0
  fi

  printf '%s\n' "$want" | sudo tee "$config" > /dev/null
  sudo systemctl restart docker
}

function do_brew() {
  if ! [[ $(uname) == "Darwin" ]]; then
    return 0
  fi

  if ! exists brew; then
    log "Installing brew..."

    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi

  log "Updating brew targets..."

  brew update

  brew install --display-times findutils  # BSD xargs doesn't have -a
  path_prefix "$(brew --prefix)/opt/findutils/libexec/gnubin"

  # Install only what is missing and leave upgrades to `brew upgrade` below. A
  # cask named on the command line counts as outdated even when it updates
  # itself, so letting `brew install` upgrade would replace iTerm2 (and try to
  # quit it from inside itself) despite HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS.
  HOMEBREW_NO_INSTALL_UPGRADE=1 xargs -r -a "$BASEDIR/targets/brew.txt" -- brew install --display-times

  # A cask upgrade moves the old app out of /Applications before installing the
  # new one, and rolls back only on StandardError, which Ruby's Interrupt is not.
  # A Ctrl-C mid-swap therefore leaves no app at all, so brew ignores SIGINT here
  # (an inherited ignore survives exec into Ruby) and the keypress is honoured
  # once it returns.
  local interrupted=0
  trap 'interrupted=1' INT
  (
    trap '' INT
    brew upgrade
  )
  trap - INT
  if ((interrupted)); then
    log "Interrupted during brew upgrade; stopping now that it has finished."
    exit 130
  fi

  # --prune=all drops the whole download cache rather than only aged entries.
  brew cleanup --prune=all

  "$(brew --prefix)"/opt/fzf/install --completion --key-bindings --no-update-rc
}

function do_mise() {
  if ! exists mise; then
    log "Installing mise..."
    curl https://mise.run | sh
  fi

  # `mise upgrade` updates the tools mise manages, never mise itself.
  log "Updating mise..."

  "$HOME/.local/bin/mise" self-update --yes

  log "Updating mise tools..."

  "$HOME/.local/bin/mise" install
  "$HOME/.local/bin/mise" upgrade

  # mise resolves `rust = "stable"` to a release and installs that toolchain
  # under its version number, while rustup's default is a separate toolchain
  # named `stable` that only `rustup update` advances: two copies of one
  # compiler, and the second drifts. Pointing the default at mise's resolution
  # leaves `stable` named by nothing, so bin/tidy removes it. From $HOME, so a
  # project pin in the working directory doesn't decide the default.
  if exists rustup; then
    rustup default "$("$HOME/.local/bin/mise" -C "$HOME" current rust)"
  fi
}

# Schedules bin/sync-branches hourly: a systemd timer on exe.dev, where the
# journal keeps every run and a diverged branch shows as a failed unit, and cron
# everywhere else, since a macOS laptop has no systemd and crontab is the one
# scheduler it shares with Linux. Exactly one of the two may hold the job, or two
# runs fetch and fast-forward the same clones at once, so the exe.dev side also
# removes the cron block an earlier install wrote.
function do_sync_branches() {
  log "Scheduling branch sync..."

  if "$BASEDIR/bin/is-exe-dev"; then
    sync_branches_from_systemd
  else
    sync_branches_from_cron
  fi
}

function sync_branches_from_systemd() {
  local units=~/.config/systemd/user

  use_user_bus

  mkdir -p "$units"

  # Nothing in sync-branches bounds a fetch, and a oneshot has no start timeout
  # of its own, so a hung fetch would hold the unit activating and the timer
  # would skip every hour after it. The bound stays under the hour for that
  # reason.
  cat > "$units/sync-branches.service" << EOF
[Unit]
Description=Fast-forward every local branch to its upstream

[Service]
Type=oneshot
ExecStart=$BASEDIR/bin/sync-branches
TimeoutStartSec=30min
EOF

  cat > "$units/sync-branches.timer" << EOF
[Unit]
Description=Keep local branches current hourly

[Timer]
OnCalendar=*-*-* *:17:00
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now sync-branches.timer

  exists crontab || return 0

  local current desired
  current="$(crontab -l 2>/dev/null || true)"
  desired="$(printf '%s\n' "$current" | without_cron_block sync-branches)"
  [[ $desired == "$current" ]] && return 0

  if [[ -n $desired ]]; then
    printf '%s\n' "$desired" | crontab -
  else
    crontab -r
  fi
}

# This owns a marked block in the user's crontab, the way `git maintenance start
# --scheduler=crontab` does, and replaces only that, so entries anyone else put
# there are left alone.
function sync_branches_from_cron() {
  exists crontab || return 0

  local begin="# BEGIN dotfiles sync-branches"
  local end="# END dotfiles sync-branches"
  local state=~/.local/state
  mkdir -p "$state"

  # Cron's PATH is /usr/bin:/bin, which on a Mac reaches Apple's git rather
  # than Homebrew's, so name the directory of the git this install resolved.
  local line="17 * * * * PATH=$(dirname "$(command -v git)"):/usr/bin:/bin \"$BASEDIR/bin/sync-branches\" > \"$state/sync-branches.log\" 2>&1"

  local current desired
  current="$(crontab -l 2>/dev/null || true)"
  desired="$(
    if [[ -n $current ]]; then
      printf '%s\n' "$current" | without_cron_block sync-branches
    fi
    printf '%s\n%s\n%s\n' "$begin" "$line" "$end"
  )"

  if [[ $desired == "$current" ]]; then
    echo "Already scheduled"
    return 0
  fi

  printf '%s\n' "$desired" | crontab -
}

# Filters stdin, a crontab, down to everything but the named dotfiles block.
function without_cron_block() {
  awk -v b="# BEGIN dotfiles $1" -v e="# END dotfiles $1" '$0 == b { skip = 1 } !skip { print } $0 == e { skip = 0 }'
}

# `systemctl --user` finds its manager through XDG_RUNTIME_DIR, which a login
# shell has and the first-boot bootstrap running install.sh over `ssh host
# <command>` does not. Without it every call fails with "Failed to connect to
# bus: No medium found", which reads as systemd being absent and is really the
# environment being thin.
function use_user_bus() {
  if [[ -z ${XDG_RUNTIME_DIR:-} ]]; then
    export XDG_RUNTIME_DIR="$(loginctl show-user "$(id -un)" --value -p RuntimePath)"
  fi
}

# Schedules bin/tidy daily. Gated on exe.dev rather than on a dev box, since a
# bot box fills its disk just the same, and nowhere else: a laptop's owner runs
# it through `update`.
function do_tidy() {
  local units=~/.config/systemd/user

  "$BASEDIR/bin/is-exe-dev" || return 0

  use_user_bus

  log "Scheduling tidy..."

  mkdir -p "$units"

  # Every step in tidy is skipped when its tool isn't on PATH, and a unit gets
  # only the system set, which would run the prunes that matter least and
  # quietly drop the ones that matter most. The mise shims need `mise` itself
  # beside them, and are safe only from a directory whose mise config is
  # trusted, so the working directory is pinned to %h rather than left implicit.
  cat > "$units/tidy.service" << EOF
[Unit]
Description=Reclaim disk from caches and stale builds the installed tools can get back

[Service]
Type=oneshot
WorkingDirectory=%h
Environment=PATH=$BASEDIR/bin:%h/.local/share/mise/shims:%h/.local/bin:%h/.cargo/bin:/usr/local/bin:/usr/bin:/bin
ExecStart=$BASEDIR/bin/tidy
Nice=19
IOSchedulingClass=idle
EOF

  # Persistent catches up a day the box was off for. No run now: install.sh is
  # usually reached through `update`, which runs tidy itself right after.
  cat > "$units/tidy.timer" << EOF
[Unit]
Description=Reclaim disk daily

[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=1h

[Install]
WantedBy=timers.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now tidy.timer
}

# Caps the slice bin/claude-shell runs every Claude Code command in, so a runaway
# is killed there instead of thrashing the box until it is unreachable. Gated by
# the same test claude-shell uses to choose systemd-run, so the slice exists
# wherever commands are put in it.
#
# The cap only has to leave room for what lives outside the slice: the Claude
# Code processes, zellij, your own shells, and the system. A percentage rather
# than RAM minus a fixed reserve, because systemd resolves it against the RAM
# present each time it loads the unit, so a resized VM needs nothing rerun.
function do_claude_work_slice() {
  local units=~/.config/systemd/user
  local memory_max=75%

  [[ -d /run/systemd/system ]] || return 0

  use_user_bus

  log "Capping the memory of Claude Code's commands..."

  mkdir -p "$units"

  cat > "$units/claude-work.slice" << EOF
[Unit]
Description=Commands Claude Code runs, capped below the RAM installed

[Slice]
MemoryMax=$memory_max
EOF

  systemctl --user daemon-reload
}

# Removes the systemd-tmpfiles rule earlier installs wrote to age out Claude
# Code's scratch under /tmp. tidy does that job, by session. The rule aged each
# file by its ctime as well as its mtime, and the scratchpads are mostly files
# hardlinked from the uv cache, whose ctime moves whenever a link to the inode
# is added or removed anywhere, so it never fired. Aging by mtime alone would
# fire on a venv a live session built an hour ago, since its files carry the
# cache copy's mtime.
function do_retire_scratchpad_rule() {
  local rule=/etc/tmpfiles.d/claude-scratchpads.conf
  [[ -e $rule ]] || return 0

  log "Removing the Claude scratchpad tmpfiles rule..."
  sudo rm -f "$rule"
}

# Schedules bin/cloister-codex, which does the work of serving this machine's
# sessions and is where the dev-box guard lives. This only sets up the timer that
# fires it once a day, then runs it once so the box is serving now rather than
# whenever the timer first comes round.
function do_cloister() {
  local units=~/.config/systemd/user

  # cloister-codex guards itself on the same test, which is what makes it safe to
  # run by hand anywhere. This one is earlier because a laptop has neither
  # systemctl nor loginctl for the rest of this function to call.
  "$BASEDIR/bin/is-dev-box" || return 0

  use_user_bus

  log "Scheduling the cloistered codex..."

  mkdir -p "$units"

  # Written rather than symlinked out of config/: the unit has to name the clone
  # this ran from, and only install.sh knows where that is.
  cat > "$units/cloister-codex.service" << EOF
[Unit]
Description=Update claude-scriptorium and converge the cloistered codex

[Service]
Type=oneshot
ExecStart=$BASEDIR/bin/cloister-codex
EOF

  # Persistent catches up a run the box was shut down for, which is the ordinary
  # case for a devbox rather than the exception. The randomised delay is why the
  # window is a day rather than a fixed minute: every box would otherwise reach
  # for the same release at the same instant.
  cat > "$units/cloister-codex.timer" << EOF
[Unit]
Description=Keep the cloistered codex on the latest published claude-scriptorium

[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=1h

[Install]
WantedBy=timers.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now cloister-codex.timer

  "$BASEDIR/bin/cloister-codex"
}

# Schedules bin/converge-atlas, which does the work of serving the box's front
# door on 8000, the port the bare `https://<vm>.exe.xyz/` hostname is proxied to,
# and is where the dev-box guard lives. The atlas writes its own unit, so this
# owns only the timer that keeps it on the current release, plus one run so the
# box is serving now rather than whenever the timer first comes round.
function do_atlas() {
  local units=~/.config/systemd/user

  "$BASEDIR/bin/is-dev-box" || return 0

  use_user_bus

  log "Serving the atlas..."

  mkdir -p "$units"

  cat > "$units/converge-atlas.service" << EOF
[Unit]
Description=Update exe-dev-atlas and converge this VM's index

[Service]
Type=oneshot
ExecStart=$BASEDIR/bin/converge-atlas
EOF

  # Daily with a randomised delay, for the same reasons as the codex: a box that
  # was shut down through its window still catches up, and every box does not
  # reach for the same release at the same instant.
  cat > "$units/converge-atlas.timer" << EOF
[Unit]
Description=Keep the atlas on the latest published exe-dev-atlas

[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=1h

[Install]
WantedBy=timers.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now converge-atlas.timer

  "$BASEDIR/bin/converge-atlas"
}

# Owns the box's work session, so that it exists because the box is up rather
# than because somebody logged in. Without this the session is created lazily by
# the first interactive login, which means a reboot silently discards it until
# someone reconnects.
#
# `attach --create-background` is the only way in to a session without a
# controlling terminal: every other form of `attach` wants raw mode and panics
# without it. It leaves no client registered behind it, so converging this unit
# never shrinks the session the way an unreaped terminal client would. The
# server it starts stays in this unit's cgroup, though, so the usual "never
# restart an active oneshot" caution holds in full: `restart` ends every pane.
#
# It exits 1 with "Session already exists" rather than succeeding as a no-op,
# which for a unit whose job is to converge on "the session exists" is success.
# SuccessExitStatus is narrow enough to say so: a real failure panics and exits
# 101, so tolerating 1 does not swallow one.
#
# Note that it returns before the session registers, so nothing may order itself
# after this unit expecting the session to be there. The `za` function handles
# that race by running `attach --create` rather than a bare `attach`.
#
# %l is the short hostname, matching what sources/zellij.sh computes, so the
# unit names no box and survives a rename.
#
# zellij starts through a login shell, so the server has the environment an ssh
# login would have given it, ZELLIJ_SOCKET_DIR included. Every pane inherits the
# server's environment rather than the attaching client's, and a pane zellij
# resurrects runs its serialized command directly, with no shell of its own to
# repair anything. Pinning variables here one at a time instead leaves a second
# copy of shell startup that drifts from the first, and every variable it misses
# breaks only in resurrected panes.
function do_zellij_session() {
  local units=~/.config/systemd/user

  "$BASEDIR/bin/is-dev-box" || return 0

  use_user_bus

  log "Converging the work session..."

  mkdir -p "$units"

  # RemainAfterExit so the unit reads as active while the session it created is
  # up, rather than as a job that ran once and finished.
  cat > "$units/zellij-session.service" << 'EOF'
[Unit]
Description=Keep this box's zellij work session running

[Service]
Type=oneshot
RemainAfterExit=yes
SuccessExitStatus=1
ExecStart=/bin/bash -lc 'exec zellij attach --create-background %l'

[Install]
WantedBy=default.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now zellij-session.service

  restart_stale_zellij_session
}

# True when this script runs somewhere under process $1, as it does from a
# terminal in a zellij pane. Restarting that server would kill the install
# partway through along with the terminal it reports to.
function is_descendant_of() {
  local ancestor="$1"
  local pid=$$

  while ((pid > 1)); do
    ((pid == ancestor)) && return 0
    pid="$(awk '$1 == "PPid:" {print $2}' "/proc/$pid/status")"
  done
  return 1
}

# Moves the work session onto the zellij mise has installed when the server
# holding it still runs an older one, which otherwise lasts until a reboot. This
# ends every pane in the session, and zellij has no way to tell whether an agent
# in one is mid-turn, so the only thing guarding it is that the trigger is a
# person running install.sh.
function restart_stale_zellij_session() {
  local session pid running installed

  session="$(hostname -s)"
  pid="$(pgrep -u "$(id -u)" -f "^[^ ]*zellij --server $ZELLIJ_SOCKET_DIR/contract_version_[0-9]+/$session\$")"
  [[ -n "$pid" ]] || return 0

  # The old binary is usually gone by now, so compare paths rather than asking
  # it for a version.
  running="$(readlink "/proc/$pid/exe")"
  running="${running% (deleted)}"
  installed="$(realpath "$("$HOME/.local/bin/mise" which zellij)")"
  [[ "$running" != "$installed" ]] || return 0

  if is_descendant_of "$pid"; then
    log "Not restarting the zellij session from inside it; detach, then: zellij-restart-session"
    return 0
  fi

  log "Restarting the zellij work session on the upgraded zellij..."
  "$BASEDIR/bin/zellij-restart-session"
}

# Serves the work session over HTTPS at `https://<vm>.exe.xyz:3000/<session>`.
# The port comes from `web_server_port` in config/zellij/config.kdl rather than a
# flag here, so the CLI and this unit agree on where the server is.
#
# The server binds loopback and speaks plain HTTP: exe.dev terminates TLS at the
# proxy, so a certificate on the VM would be a second thing to obtain and rotate
# for no gain. The web client derives its own `wss://` URL from window.location,
# so it needs no telling that it is behind a terminator.
#
# Two independent gates sit in front of this, and both are load-bearing. The
# exe.dev proxy is private by default, so an unauthenticated request is bounced
# to an exe.dev login. Zellij then wants its own token, minted per box with
# `zellij web --create-token` and shown exactly once. Do not `share set-public`
# this port: that would drop the first gate and leave an interactive shell behind
# nothing but the token.
#
# zellij starts through a login shell for the reason do_zellij_session gives: a
# session the web server creates inherits its environment, panes included.
#
# The web server is ordered after the work session because a browser tab left
# open across a reboot reconnects the moment the server is up, and a request for
# a session that does not exist yet creates it. The web server's copy then takes
# the socket path, stranding the one the unit started, and it is missing what
# only a CLI client gives a server: the `env` block in config/zellij/config.kdl,
# which `zellij web` does not apply. Hence TERM and FORCE_HYPERLINK again below,
# for the sessions the web server creates on purpose.
function do_zellij_web() {
  local units=~/.config/systemd/user

  "$BASEDIR/bin/is-dev-box" || return 0

  use_user_bus

  log "Serving the work session over HTTPS..."

  mkdir -p "$units"

  # A daemon this repo starts directly, rather than a released tool that installs
  # its own unit, so there is no timer here: the unit is the whole of it.
  # Restarting it is safe at any time: sessions live in their own processes and
  # outlive this one, which only brokers connections to them.
  cat > "$units/zellij-web.service" << 'EOF'
[Unit]
Description=Serve zellij sessions over the exe.dev HTTPS proxy
After=zellij-session.service

[Service]
Environment=TERM=xterm-256color
Environment=FORCE_HYPERLINK=1
ExecStart=/bin/bash -lc 'exec zellij web'
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable zellij-web.service

  # Unconditionally, rather than `enable --now`: the file above may have changed
  # under a running server, and there is no work in flight to preserve.
  systemctl --user restart zellij-web.service
}

# Serves VS Code in the browser at `https://<vm>.exe.xyz:3001/`, alongside the
# Remote-SSH path rather than instead of it. The two differ in where the
# workbench runs, and that decides where its settings come from: Remote-SSH runs
# it on the laptop and picks up the settings already there, while this runs it
# here and keeps them in the browser's own storage, which is why it needs
# Settings Sync signed in per browser and the desktop path does not.
function do_vscode_web() {
  local units=~/.config/systemd/user

  "$BASEDIR/bin/is-dev-box" || return 0

  use_user_bus

  log "Serving VS Code over HTTPS..."

  mkdir -p "$units"

  # No connection token, matching the codex and the atlas: the server binds
  # loopback and the exe.dev proxy is private, so the only way to it is through
  # an exe.dev login or a tunnel by someone who already has a shell. A token
  # would also have to ride in the query string, which would break the plain
  # `:3001/` link the atlas offers.
  #
  # This one does hand out a terminal, so unlike those two it is a shell. Never
  # `share set-public` this port. Only one port per VM can be public and the
  # atlas holds it, so that would take deliberately dislodging the atlas first.
  cat > "$units/vscode-web.service" << 'EOF'
[Unit]
Description=Serve VS Code in the browser over the exe.dev HTTPS proxy

[Service]
ExecStart=%h/.local/share/mise/shims/code serve-web --host 127.0.0.1 --port 3001 --without-connection-token --accept-server-license-terms --disable-telemetry
Environment=PATH=%h/.local/share/mise/shims:%h/.local/bin:/usr/local/bin:/usr/bin:/bin
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable vscode-web.service

  # Unconditionally, for the same reason as the others. Editor state lives in the
  # browser and on disk rather than in this process, so a restart costs a reload.
  systemctl --user restart vscode-web.service
}

# Serves `manage-worktrees serve` at `https://<vm>.exe.xyz:3002/`: a page that
# opens a worktree in a new tab of the work session with Claude running in it,
# so new work can start from a phone and continue there over Remote Control,
# and that clones a repository to open one in.
#
# It starts agents with a shell, so it rests on the same gate as VS Code: the
# private exe.dev proxy. Never `share set-public` this port.
#
# The login shell is for ZELLIJ_SOCKET_DIR and the PATH the tab's command needs,
# as for the zellij units; ZELLIJ_SESSION_NAME is the work session's name, which
# do_zellij_session also takes from %l. `--no-cache` because a `uv run` holds a
# shared lock on the uv cache for as long as it lives, which would block every
# `uv cache prune` on the box; the cost is resolving the script's dependencies
# afresh on each start.
function do_worktrees_web() {
  local units=~/.config/systemd/user

  "$BASEDIR/bin/is-dev-box" || return 0

  use_user_bus

  log "Serving the worktree form over HTTPS..."

  mkdir -p "$units"

  cat > "$units/worktrees-web.service" << EOF
[Unit]
Description=Serve a form that opens worktrees in the work session over the exe.dev HTTPS proxy
After=zellij-session.service

[Service]
Environment=ZELLIJ_SESSION_NAME=%l
ExecStart=/bin/bash -lc 'exec uv run --no-cache --quiet --script $BASEDIR/bin/manage-worktrees serve --port 3002'
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable worktrees-web.service

  # Unconditionally, for the same reason as the others. A tab it opened lives in
  # the zellij server rather than in this process, so a restart loses nothing.
  systemctl --user restart worktrees-web.service
}

do_config

. "$HOME/.commonrc-pre"

do_ssh_key
do_apt
do_locale
do_perf_sysctl
do_docker_build_cache
do_brew
do_mise
do_sync_branches
do_tidy
do_claude_work_slice
do_retire_scratchpad_rule
do_cloister
do_atlas
do_zellij_session
do_zellij_web
do_vscode_web
do_worktrees_web
