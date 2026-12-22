# dotty

`dotty` keeps a Mac in step with this repository. Changes travel one way,
from the repository to the host. `dotty` carries them, and it tells you when
something travelled the other way.

## Three places

```
  dev checkout                  GitHub                 this host
  ~/Git/indexzero/dotfiles      indexzero/dotfiles     ~/.local/share/dotfiles
  ────────────────────────      ──────────────────     ───────────────────────
  you edit and commit here ───► main ────────────────► the installed clone
                          merge      dotty pull         read-only, tracks main
                                                              ▲
                                                              │ symlinks
                                                            $HOME
```

The dev checkout is where work happens. It can sit on any branch and be
broken for an afternoon. The clone is what the machine runs. It only ever
holds `main`, so a half-finished edit never reaches your shell.

## What `$HOME` points at

```
~/.local/share/dotfiles                the clone
├── dotfiles/.zshrc           ◄── ~/.zshrc            each entry links whole
├── dotfiles/.config/…        ◄── ~/.config/…         linked file by file
├── scripts/                  ◄── ~/.scripts          on PATH; dotty lives here
├── fns/                      ◄── ~/.fns
└── settings/
    ├── mise/                 ◄── ~/Library/Application Support/mise
    ├── starship/             ◄── ~/Library/Application Support/starship
    └── ghostty/              ◄── ~/Library/Application Support/com.mitchellh.ghostty
```

`dotty link` makes the first four. Each `install/<tool>` makes its own
`settings/` link. A file that is already in the way moves to
`~/.backup/dotfiles-<timestamp>/` first. Nothing is overwritten.

## One change, start to finish

```
1. edit      dev checkout          vim dotfiles/.aliases
2. merge     dev checkout → main   a PR, or a dated release branch
3. notice    main → you            a notification, or one line in a new shell
4. pull      main → clone          dotty pull
5. live      clone → $HOME         nothing to do: the links already point there
6. converge  clone → host          run the commands that pull printed
7. confirm                         dotty status   →  ok
```

Step 5 is the point of the design. A link is not a copy, so there is no
"apply" step that can be forgotten or half-run. Steps 3 and 6 cover the two
things a link cannot do: tell you a change exists, and install what a changed
file describes.

## Finding out a pull is due

A merged fix helps nobody while it waits on GitHub. Three things watch for
it, from loudest to quietest.

```
  dotty agent install      launchd runs `dotty check --notify` every 4 hours
  dotty hint               ~/.zshrc prints one line when main is ahead
  dotty check              ask now
```

`dotty check` fetches, then names the clone's state and lists what is due:

```
behind, dirty
  3 new on main, latest: Release: 2026.11.01 → dotty pull
  1 local edit(s) in the clone → dotty ingest
  outdated: 13 mise, 58 brew → dotty doctor -v
```

| State | Meaning |
|:------|:--------|
| `current` | level with origin, no edits |
| `behind` | origin has commits to pull |
| `dirty` | the clone has edits that `main` lacks |
| `diverged` | the clone has commits that origin lacks |

The agent only tells. It never pulls, and it posts the same message at most
once a day. Fetches never prompt for credentials and give up on a stalled
connection. `dotty hint` reads the last fetch and returns in about 20 ms.
When that fetch is over six hours old it starts a new one in the background,
so a machine without the agent still hears about a release by its next shell.

## After a pull

Some files describe things that must be installed. A pull that changes one
prints the command that acts on it, and runs none of them.

```
  changed in the pull                 printed
  ────────────────────────────────    ──────────────────────────────────────────
  install/brew.d/Brewfile.<set>       brew bundle install --no-upgrade --file=…
  settings/mise/config.toml           mise install
  settings/<tool>/…                   zsh install/<tool>
  install/npm.d/…                     zsh install/npm
  install/cargo.d/crates.<set>        zsh install/cargo
```

A Brewfile set that the machine profile omits prints nothing. The outdated
counts print after every pull, changed paths or not, because a version
pinned to `latest` never shows up as a changed path.

## When something writes the wrong way

A symlink works in both directions. An installer that appends a line to
`~/.zshrc` is really editing the clone. So is `git config --global`.

```
  installer ──► ~/.zshrc ──► clone/dotfiles/.zshrc      the clone is now dirty
                                     │
                    dotty doctor     │  reports "edited: dotfiles/.zshrc"
                    dotty ingest     ▼  prints the edit as a patch
                    dotty ingest --apply ──► dev checkout, unstaged, for review
```

The clone refuses commits and has no push URL, so an edit there cannot leave
the machine by accident. `dotty ingest` is the only road back: the edit
becomes a normal change in the dev checkout and rejoins the loop at step 2.
After it merges, `dotty pull` returns the clone to clean.

`dotty ingest dotfiles/.zshrc` carries one file. `dotty ingest --pick` offers
a checklist. The result lands unstaged, so `git add -p` in the dev checkout
picks the hunks.

### Pull never hides an edit

`dotty pull` used to stash local edits and re-apply them. A stash that failed
to re-apply stayed in the stash, out of sight. Now there is no stash. Pull
looks at each edit and asks one question: does `main` already have this?

```
  the edit in the clone is…              dotty pull        dotty pull --keep
  ───────────────────────────────────    ──────────────    ─────────────────
  on main already (ingested, merged)     drops it, pulls   drops it, pulls
  not on main, file quiet upstream       stops             pulls around it
  not on main, file changed upstream     stops             stops
```

A pull that stops changes nothing and exits with status 3. It names the
files and the three ways forward: ingest them, keep them, or discard them.

### Writers go to the dev checkout

`brewwr` and `npmwr` edit a Brewfile or a globals file and commit the change.
They run from `~/.scripts`, which is inside the clone. Each one therefore
writes to `$DOTFILES_HOME` and refuses to run when the only repository it can
find is the clone.

## Commands

```
dotty install          clone, then link                     a new machine
dotty clone            clone main, add the guard hooks
dotty link             point $HOME at the clone
dotty pull [--keep]    fast-forward the clone, then relink  after a merge
dotty status [--fetch] the clone, its links, and what is in flight
dotty doctor [lens]    where does the host differ, and what fixes it?
dotty ingest [--apply] [--pick] [path...]
                       carry local edits back to the dev checkout
dotty check [--notify] fetch, then say what is due
dotty agent <install|uninstall|status>
                       the launchd agent that runs check --notify
dotty hint             one line at shell startup when main is ahead
```

`dotty status` also shows both ends of the loop, so nothing waits unseen:

```
clone   /Users/you/.local/share/dotfiles
branch  main @ 730618d
pull    2 commit(s) on origin/main to pull (fetched 3 hours ago): dotty pull
dev     /Users/you/Git/indexzero/dotfiles on fix/prompt: 4 commit(s) not on main, 1 uncommitted file(s)
ok
```

The `pull` line reads the last fetch, so `status` works offline.
`dotty status --fetch` asks GitHub first.

`-n` shows what `install`, `clone`, `link`, or `pull` would do. `dotfiles` and
`hostdiff` are the old names. Each still runs, prints its new name, and
hands over to `dotty`.

## `dotty doctor`

`status` asks about the clone. `doctor` asks about the whole host, one lens
at a time. A lens compares one kind of thing on the host with what the
repository records.

```
dotty doctor
├── clone      on main, level with origin, no local edits, no stash
├── files      every dotfiles/ entry is linked, or matches line for line
├── symlinks   every settings/ link points into the clone
├── brew       every Brewfile set the profile includes is installed
├── mise       every tool in settings/mise/config.toml is installed
├── cargo      every crate in install/cargo.d/crates.* is installed
└── nix        workstation/ is deployed, and its programs win on PATH
```

It prints only problems, and each problem comes with its fix:

```
── clone
  ✗  no installed clone at /Users/you/.local/share/dotfiles
     $  dotty install
```

`dotty doctor -v` lists the matches too. `dotty doctor brew` runs one lens.

### Three ways to drift

The package lenses (brew, mise, cargo) compare two lists: what the
repository records and what the host has. Two lists can disagree in three
ways, and each way has one symbol and one fix.

```
                 recorded   installed
  ✗ missing         yes        no        install it       fails the report
  ~ outdated        yes        old       upgrade it       advisory
  + unrecorded      no         yes       record it        advisory
```

Missing is a fault: the repository promises a tool the host lacks. The exit
status is nonzero. Outdated and unrecorded are advisories. Each lens folds
them into one count line, and `-v` unfolds it. The nix lens adds a third
advisory, shadowed, described below.

```
── mise
  ~  13 outdated
     $  mise upgrade
── cargo
  ✗  remarkable-mcp
     $  zsh install/cargo
  +  3 unrecorded
     $  add <crate> to install/cargo.d/crates.<set>   # or: cargo uninstall <crate>
```

### Why outdated needs its own check

`settings/mise/config.toml` says `rust = "latest"`. mise reads `latest` as
"the newest version already on this host", so the pin is satisfied forever
and the file never changes. Git has nothing to show, and nothing is missing.

```
  config.toml     rust = "latest"      unchanged since the day it was written
  host            rust 1.96.0          four releases behind
  mise ls --missing                    (nothing)
  mise outdated                        rust 1.96.0 → 1.100.0
```

Only a question to the registry reveals the gap. The mise and brew lenses ask
it. The same holds for crates: `install/cargo` skips what is installed, so
`install/cargo --upgrade` is the way to move them.

### What nix owns

`workstation/home.nix` owns a slice of the tools, and brew can hold a copy of
the same ones. The nix lens reads the profile that home-manager built, so it
evaluates nothing. It asks three questions in order.

```
  nix is installed?            ✗  nothing in workstation/ has reached this host
  workstation/ is deployed?    ✗  nix is here, the profile is not
  each package wins on PATH?   ~  shadowed: another copy is found first
```

A shadowed package is an advisory. It is the normal state of a host partway
from brew to nix, and it is how two copies of one tool go unnoticed. The lens
counts packages and not programs, because coreutils alone is a hundred
programs. `dotty doctor -v nix` names each package and the copy that wins.

## A host that never moved in

An older machine can predate the clone. Its links point straight into the
dev checkout, or its dotfiles are plain copies.

```
~/.local/share/dotfiles                 ✗ does not exist
~/.zshrc                                a copy, drifting from the repository
~/.scripts                          ──► dev checkout/scripts
~/Library/Application Support/mise  ──► dev checkout/settings/mise
```

That host runs whatever branch the checkout is on, and `dotty pull` has
nothing to pull into. `dotty doctor` says so on its first line, and
`dotty install` fixes it: it creates the clone, backs up the copies, and
repoints the links. Run `dotty -n install` first to read the plan.

## Knobs

| Variable | Default | Meaning |
|:---------|:--------|:--------|
| `DOTFILES_DIR` | `~/.local/share/dotfiles` | the installed clone |
| `DOTFILES_HOME` | `~/Git/indexzero/dotfiles` | the dev checkout |
| `DOTFILES_REMOTE` | this repository on GitHub | where `clone` clones from |
| `DOTFILES_BRANCH` | `main` | the branch the clone tracks |
| `DOTTY_CHECK_INTERVAL` | `14400` | seconds between agent checks, read by `agent install` |
