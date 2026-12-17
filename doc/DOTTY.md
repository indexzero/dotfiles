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
3. pull      main → clone          dotty pull
4. live      clone → $HOME         nothing to do: the links already point there
5. confirm                         dotty status   →  ok
```

Step 4 is the point of the design. A link is not a copy, so there is no
"apply" step that can be forgotten or half-run.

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

## Commands

```
dotty install          clone, then link                     a new machine
dotty clone            clone main, add the guard hooks
dotty link             point $HOME at the clone
dotty pull             fast-forward the clone, then relink  after a merge
dotty status           is the clone clean and every link sound?
dotty doctor [lens]    where does the host differ, and what fixes it?
dotty ingest [--apply] carry local edits back to the dev checkout
```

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
└── cargo      every crate in install/cargo.d/crates.* is installed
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
them into one count line, and `-v` unfolds it.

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
