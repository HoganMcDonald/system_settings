# Windows support plan

Goal: make this repo provision a Windows ASUS ROG gaming laptop as well as the Mac.
The dev environment (shell, editor, git, agents) is the same on both machines; the
keyboard shortcuts feel the same; the Windows desktop is set up for gaming.

## Status: implemented (untested on Windows)

See [`windows-testing.md`](windows-testing.md) for how to run it and what to check.
The implementation differs from the plan below in these places:

- **No `bootstrap.ps1` / winget DSC.** You run `wsl --install` yourself, then `bin/bootstrap` inside
  Ubuntu. At the end it opens `windows/scripts/Setup-Windows.ps1` elevated (via
  `bin/windows-setup`). A plain PowerShell script with a winget list (`windows/packages.psd1`)
  is easier to debug than DSC and reports each failure with a manual download link.
- **Gaming mode is a kanata layer only.** Hyper+\ on, Ctrl+\ off (either Ctrl). Games are never managed by
  GlazeWM (window rules), and with Hyper gone no WM shortcut can fire, so GlazeWM is not
  paused and no toggle script is needed. That means the standard kanata build works (no
  `cmd`-enabled build). Do Not Disturb comes from Windows' own "when playing a game" setting.
- **Hyper on Windows is Ctrl+Alt+Shift,** held by kanata while Caps Lock is held, instead of a
  separate layer.
- **AeroSpace's config is still hand-written.** The shared `group_vars/all/keymap.yml` generates
  GlazeWM's bindings, and `roles/windows_wm/tests/test_keymap.py` fails if AeroSpace drifts from it.
  This leaves the Mac's live-reloading symlinked config untouched.
- **Workspace back-and-forth is Win+Tab** on Windows (Win sits where Option does on the Mac), so
  Alt+Tab stays the app switcher, like Cmd+Tab.
- **Homebrew on Linux** (cloned into `/home/linuxbrew/.linuxbrew`) keeps most roles unchanged
  instead of adding an apt/brew abstraction. Casks stay Mac-only.
- **G-Helper settings are a manual step**, printed at the end of setup. Its config format isn't
  documented well enough to generate it safely.
- Bugs found along the way:
  - the playbook named the role `JavaScript` (the folder is `javascript`), which only worked on
    macOS's case-insensitive disk
  - `opencode-db-prune` used BSD-only `stat -f`, which misbehaves on Linux

Decisions so far:

| Topic | Decision |
|---|---|
| Dev environment | WSL2 (Ubuntu) only. No native Windows dev tools |
| Config engine | Ansible, run inside WSL. It writes Windows-side configs through `/mnt/c` and calls `winget.exe` / `powershell.exe` |
| Admin-level Windows setup | `winget configure` (DSC YAML), started by `bin/bootstrap.ps1` |
| Keyboard remapping | kanata (hook-based build, no kernel driver) |
| Window manager | GlazeWM, with Zebar as the status bar |
| Terminal | WezTerm. Ghostty has no official Windows build (only unofficial community ports), so revisit when one ships |
| Laptop control | G-Helper instead of Armoury Crate |
| Games | Steam, Epic (Fortnite, Rocket League), Minecraft, Discord, NVIDIA drivers |

## Architecture

```
bin/bootstrap.ps1  (run once, elevated, on a fresh Windows install)
 ├─ winget configure windows/configuration.dsc.yaml   apps, drivers, registry, power, WSL feature
 ├─ wsl --install -d Ubuntu; clone repo to ~/system inside WSL
 └─ wsl -- ~/system/bin/bootstrap                     same Ansible entry point as on the Mac
       ├─ shared dev roles: zsh, git, neovim, tmux, agents, devbox, languages, ...
       └─ windows_* roles: render GlazeWM / Zebar / kanata / WezTerm configs into C:\Users\<you>
```

Rerunning `bin/bootstrap` inside WSL updates everything except the admin-only items. Rerunning
`bin/bootstrap.ps1` reapplies those (DSC is idempotent).

## Phase 1: Make the playbook work on more than one OS (no change on the Mac)

1. **Inventory**: split `hosts` into `[macos]` and `[wsl]`. Add `group_vars/macos.yml` and
   `group_vars/wsl.yml` for platform facts: package manager, clipboard command, `open` command,
   Windows home (`/mnt/c/Users/<user>`).
2. **Playbook**: keep `dotfiles.yml` as the entry point, split into three plays:
   - shared dev roles, all hosts
   - Mac desktop roles (`aerospace`, `sketchybar`, `karabiner`, `macos`, `kitty`, `ghostty`,
     `apps`, `browsers`, `lima`), `macos` only
   - `windows_*` roles, `wsl` only
3. **Remove the hard Homebrew dependency**: about 20 roles list `homebrew` in `meta/main.yml`.
   Add a `packages` role that picks Homebrew (Mac) or apt (Linux), and move tools into devbox
   wherever possible because it behaves the same on both. Roles that need a brew-only formula get
   a Linux fallback (apt or GitHub release) or move to the Mac-only play.
4. **Mac-only commands**: add `clip` / `paste` scripts that use `pbcopy`, `win32yank.exe` or
   `wl-copy`, and an `open` wrapper (`open` / `explorer.exe` / `xdg-open`). Use them in
   `roles/tmux/files/tmux/keymaps.conf`, `git-copy-branch`, `bin/hack`, `bin/review`, `bin/unhack`.
5. **`bin/bootstrap`**: on Linux, skip Homebrew, install Ansible via pipx, and skip
   `--ask-become-pass` unless a role needs sudo. Replace `terminal-notifier` with a
   PowerShell toast (or skip it) under WSL.
6. **Check**: `--check --diff` on the Mac should report no changes. Add a GitHub Actions job that
   runs the `wsl` play's shared roles in an Ubuntu container.

## Phase 2: Consistent keyboard shortcuts

### One shared keymap

Add `group_vars/all/keymap.yml` that defines each action once:

```yaml
keymap:
  focus:      { left: h, down: j, up: k, right: l }
  workspaces: ["1", "2", "3", "4"]
  modes:      { move: m, resize: r, join: g, workspace: w }
  layout:     { tiles: t, accordion: a, float_toggle: space }
  fullscreen: f
  terminal:   n
  resize:     { shrink: minus, grow: equal }
  gaming_toggle: backslash
```

`roles/aerospace/files/aerospace.toml` becomes `templates/aerospace.toml.j2` and
`roles/windows_wm/templates/glazewm.yaml.j2` uses the same data. Change a binding once and both
machines update.

### Caps Lock / Hyper on Windows

- On the Mac, Karabiner stays as it is: Caps tapped is Escape, Caps held is
  Hyper (cmd+shift+ctrl+alt).
- On Windows, kanata sends **Escape** when Caps is tapped. When Caps is held, the keys send
  **Ctrl+Alt+Shift+key** (no Win key), and GlazeWM binds those combos.
  The reason: Win+Ctrl+Alt+Shift is Windows' built-in Office key (Hyper+L opens LinkedIn,
  Hyper+W opens Word), so a true four-modifier Hyper would collide. The DSC config also disables
  the `ms-officeapp` handler in the registry as a backup.
- Use kanata's **hook-based build**, not the Interception-driver build. Fortnite and Rocket League
  ship Epic's kernel anti-cheat, and third-party kernel input drivers are what anti-cheat flags.
  Start kanata at login with a Scheduled Task, and enable its TCP port so scripts can switch layers.
- `alt-tab` back-and-forth maps to GlazeWM's recent-workspace focus. It is only active while
  not in gaming mode (see below), so it never fights a game's Alt+Tab.

Your fingers press the same keys on both machines: Caps+H focuses left, Caps+1 switches to
workspace 1, Caps+N opens a terminal (WezTerm on Windows, Ghostty on the Mac).

### Window manager and bar

- **GlazeWM**: the same workspaces 1–4, the same binding modes (move / resize / join / workspace)
  and the same layout commands. Window rules always float or ignore Steam, the Epic launcher,
  Discord, the Minecraft launcher, G-Helper, the NVIDIA App and all game executables
  (`FortniteClient-Win64-Shipping.exe`, `RocketLeague.exe`, `javaw.exe`,
  `Minecraft.Windows.exe`).
- **Zebar**: shows workspaces and the current binding mode, like `sketchybar/bar/components/workspaces.lua` and
  `mode_indicator.lua`.

### Terminal

WezTerm, configured in Lua by a `windows_terminal` role:
- JetBrains Mono Nerd Font 12 with the same font features and the cyberdream theme, to match
  `roles/ghostty/files`.
- Opens straight into the WSL Ubuntu domain.
- Same `shift+enter` behaviour as Ghostty, and the same unbound Ctrl/Alt+hjkl keys so
  tmux/Neovim get them.

Revisit Ghostty if an official Windows build ships.

## Phase 3: Gaming on Windows

### Apps (`windows/configuration.dsc.yaml`)

- Games: Steam, Epic Games Launcher (Fortnite, Rocket League), Minecraft Launcher (Java). Add the
  Xbox app later if you want Bedrock.
- Chat and capture: Discord. NVIDIA App (driver, Reflex/overlay, ShadowPlay recording)
- Laptop: G-Helper. Remove Armoury Crate and MyASUS, but keep the ASUS System Control Interface
  driver, which G-Helper needs. Running both causes conflicts.
- Monitoring: HWiNFO. Add MSI Afterburner/RTSS only if you want an FPS overlay beyond NVIDIA's.
- Desktop: GlazeWM, Zebar, kanata, WezTerm, PowerToys, 7-Zip, JetBrains Mono Nerd Font.
- Check each winget package ID when writing the file. Anything not on winget is downloaded by
  `bootstrap.ps1`.

### System settings (DSC registry and power settings)

- Game Mode on. Hardware-accelerated GPU scheduling on.
- "Enhance pointer precision" off (raw mouse input for Fortnite and Rocket League).
- Xbox Game Bar capture off (NVIDIA App handles recording).
- Office-key handler disabled (see Phase 2).
- Fewer startup apps, ads and suggestions. Debloating stays conservative: nothing that touches
  Windows Update, Defender or the security features below.
- **Keep Secure Boot, TPM and IOMMU (VT-d / AMD-Vi) on.** Fortnite requires them for all
  tournaments from February 2026, and Epic's anti-cheat checks them. Memory Integrity (VBS) also
  stays on by default.
- Defender exclusion for the WSL virtual disk folder (faster dev I/O), and none for game folders.
- Per-app GPU preference set to "High performance" for `javaw.exe` and the game executables, so
  Minecraft never lands on the integrated GPU in Optimus mode.

### ASUS ROG (G-Helper)

- Battery charge limit 80% (the laptop will be plugged in most of the time).
- On AC power: Turbo performance mode. On battery: Silent or Balanced, plus Eco GPU mode for
  battery life.
- GPU mode: the laptop (2021 ROG Strix SCAR 15, G533QS-DS94) has **no MUX switch** and no
  Advanced Optimus, so there is no Ultimate mode. Use Standard when plugged in and Optimized
  on battery. The built-in screen always goes through the Radeon integrated GPU (Optimus),
  so per-game GPU preferences are what keep games on the RTX 3080. For the lowest input lag,
  play on an external monitor plugged into the port wired to the NVIDIA GPU.
- G-Helper's settings live in its own config JSON. Have `windows_gaming` render that file so the
  setup can be rebuilt from the repo.

### Gaming mode toggle (Caps+\\ or a tray shortcut)

A small PowerShell script (`roles/windows_gaming`), triggered by the shortcut:

| Turn on | Turn off |
|---|---|
| Pause GlazeWM tiling (`wm-toggle-pause`) | Resume GlazeWM tiling |
| Switch kanata to the `game` layer via TCP: Caps is a plain key with no tap-hold delay, Win key off | Switch back to the `base` layer |
| Windows Do Not Disturb on | Do Not Disturb off |
| Optional: `wsl --shutdown` to free RAM | Nothing (WSL starts again on demand) |

Later: a small watcher can switch modes automatically when a game process starts or exits,
using the same TCP commands.

### WSL resource limits

`.wslconfig` (rendered into `C:\Users\<you>`):
- memory cap (around half of RAM)
- `autoMemoryReclaim=gradual`
- `vmIdleTimeout`, so an idle WSL gives memory back while gaming

## Phase 4: New files

```
bin/bootstrap.ps1                   entry point on a fresh install (elevated)
windows/configuration.dsc.yaml      winget DSC: apps, registry, power, WSL feature
group_vars/all/keymap.yml           shared shortcut definitions
group_vars/wsl.yml                  WSL/Windows paths and commands
roles/packages/                     Homebrew / apt switch
roles/windows_keyboard/             kanata .kbd template, login Scheduled Task, Office-key fix
roles/windows_wm/                   GlazeWM + Zebar config templates
roles/windows_terminal/             WezTerm config
roles/windows_gaming/               gaming-mode script, G-Helper config, .wslconfig, GPU preferences
```

The vault and `~/.vault_pass.txt` work unchanged inside WSL. README and CLAUDE.md get a Windows
section.

## Order of work

1. Phase 1, checked on the Mac (no changes) and in CI.
2. On the laptop: run `bootstrap.ps1` with DSC apps only, then the shared roles in WSL.
3. kanata + GlazeWM + Zebar from the shared keymap; WezTerm.
4. Gaming settings, G-Helper config, gaming-mode toggle.
5. Optional later: kanata on the Mac too (one `.kbd` for both, replacing Karabiner); automatic
   gaming mode; Ghostty when an official Windows build exists.

## Open items

- ~~Exact ROG model, to confirm it has a MUX switch.~~ G533QS-DS94 (2021 SCAR 15, Ryzen 9
  5900HX, RTX 3080 Laptop, 16 GB RAM): no MUX switch. With 16 GB, WSL's default cap (half
  the RAM) stays in place, because `autoMemoryReclaim` returns unused memory to games.
- Whether Fortnite or Rocket League is played with a controller. If so, add a Steam Input /
  controller section; kanata only affects the keyboard.
- Check every winget package ID before writing the DSC file.
