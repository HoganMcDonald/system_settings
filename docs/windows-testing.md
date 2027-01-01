# Testing the Windows setup

How to set up the ASUS ROG laptop from this branch, and what to check. Everything is
safe to rerun.

The laptop is a **2021 ROG Strix SCAR 15, G533QS-DS94**: Ryzen 9 5900HX with Radeon
integrated graphics, RTX 3080 Laptop GPU, 16 GB RAM. It has **no MUX switch**, so the
built-in screen always goes through the integrated GPU (NVIDIA Optimus). This is why
`-OnlyGamePreferences` matters: it pins games to the NVIDIA GPU.

## What was and wasn't tested before this branch

Tested in an Ubuntu 24.04 container (no Windows available):

- `bin/bootstrap` on Linux installs Ansible with pipx and runs the playbook.
- `linux_base`, and the Linux half of `homebrew` (clone and link), up to the first
  download from Homebrew's servers, which the sandbox blocks.
- The zsh role's Linux steps: zsh becomes the login shell, and the `pbcopy`, `pbpaste`
  and `open` shims are linked.
- All Windows roles, run against a fake Windows profile. A second run reports no changes.
- `kanata --check` accepts the generated `kanata.kbd` (kanata 1.11).
- The generated GlazeWM config is valid YAML, and the WezTerm config is valid Lua.
- `roles/windows_wm/tests/test_keymap.py`: AeroSpace, the shared keymap and GlazeWM agree.
- `Setup-Windows.ps1` and `install.ps1` parse in PowerShell 7. The kanata download
  picker was unit-tested. The installer's helpers were tested with a stand-in
  `wsl.exe`: branch choice, default username, passing secrets in (UTF-8, Windows CRs
  stripped, mode 600), skipping finished steps, cloning and updating the repo.
- `bin/bootstrap` takes the sudo password from a file and runs with no terminal input.
- `roles/zsh/tests/*.sh` pass on Linux (after the two fixes below).
- macOS: the playbook still contains every task it had before. Linux-only tasks are
  skipped on the Mac.

Not tested, so watch for problems here:

- Anything that needs Windows: winget, registry changes, scheduled tasks, kanata and
  GlazeWM actually running, `bin/windows-setup` opening its elevated window.
- The installer on real Windows: elevation, the WSL reboot and resume, installing Ubuntu
  without its first-run wizard, and Windows PowerShell 5.1 passing commands to `wsl.exe`.
  If Ubuntu still shows its "create a user" wizard the first time you open it, enter
  the same username; nothing else depends on it.
- Downloads the sandbox blocked: Homebrew packages, Nix, devbox, rustup, the Claude Code
  installer.
- GlazeWM key names `oem_minus`/`oem_plus` (Hyper + - / =) and the `lwin+tab` binding.
- The winget package IDs in `windows/packages.psd1` (all installed on the laptop; the
  NVIDIA App comes from the Microsoft Store source because it isn't in winget). A failed ID
  is listed at the end with a download link.

## 1. Before you start

- Windows 11 updated, signed in with an **administrator** account.
- BIOS (F2 at boot): Secure Boot on, AMD fTPM on, SVM Mode and IOMMU on. Fortnite
  tournaments need Secure Boot, TPM and IOMMU, and WSL needs SVM.

## 2. Run the installer

Open PowerShell (it doesn't need to be an admin window; the installer elevates itself)
and paste:

```powershell
$env:DOTFILES_BRANCH='claude/eloquent-feynman-qrcpkh'; irm https://raw.githubusercontent.com/HoganMcDonald/system_settings/refs/heads/claude/eloquent-feynman-qrcpkh/windows/install.ps1 | iex
```

Once this branch is merged, the one-liner is just:

```powershell
irm https://raw.githubusercontent.com/HoganMcDonald/system_settings/main/windows/install.ps1 | iex
```

What happens (`windows/install.ps1`):

1. A UAC prompt, then an administrator window continues.
2. WSL is installed. If Windows needs a restart, it asks; after you sign back in the
   installer reopens by itself (a one-off logon task) and carries on.
3. Ubuntu 24.04 is installed without its first-run wizard. The installer asks for a
   **Linux username** (defaults to your Windows name) and **password**, which you'll
   use for `sudo`.
4. **GitHub login:** `gh` prints a one-time code and opens the browser to enter it.
5. The **Ansible vault password** (stored in `~/.vault_pass.txt` in Ubuntu).
6. From here it runs unattended: clones the repo to `~/system`, checks out the branch,
   and runs `bin/bootstrap` with your sudo password passed through a temporary file
   (deleted afterwards).
7. At the end of `bin/bootstrap`, a second administrator window runs the Windows setup
   (apps, kanata, GlazeWM, gaming tweaks) and waits for Enter so you can read its summary.

If something fails, the window says which step stopped. Fix it and paste the
one-liner again: finished steps are skipped (existing user, vault password, gh login,
repo, and every Ansible task).

Doing it by hand instead: run `wsl --install -d Ubuntu-24.04`, create your user, then
inside Ubuntu run `sudo apt install -y git gh && gh auth login`, clone the repo to
`~/system`, check out the branch, and run `bin/bootstrap` (it prompts for the sudo and
vault passwords).

To rerun parts later from Ubuntu: `bin/bootstrap` (everything), `bin/bootstrap zsh`
(one role), `bin/bootstrap windows` (all Windows configs plus the elevated setup),
`bin/windows-setup` (only the elevated setup).

## 3. After the first run

1. Sign out and back in (mouse acceleration setting), then reboot once (hardware GPU
   scheduling).
2. From PowerShell: `wsl --shutdown`, then reopen WSL (applies `.wslconfig`).
3. Do the manual steps printed at the end of the setup window:
   - **G-Helper:** battery charge limit 80%; Turbo when plugged in, Silent on battery;
     GPU mode Standard when plugged in, Optimized otherwise. The G533QS has no MUX
     switch, so G-Helper won't offer Ultimate.
   - **Armoury Crate:** remove it with ASUS's "Armoury Crate Uninstall Tool". Keep the
     "ASUS System Control Interface" driver, which G-Helper needs.
   - **Do not disturb:** Settings > System > Notifications > Turn on do not disturb
     automatically > "When playing a game".
4. Install Fortnite, Rocket League and Minecraft, launch each once, then run
   `bin/windows-setup -OnlyGamePreferences` so Windows always runs them on the NVIDIA GPU.

## 4. Checklist

Keyboard (kanata):

- [ ] Tapping Caps Lock sends Escape (try it in Neovim).
- [ ] Holding Caps Lock + H/J/K/L moves focus between tiled windows.
- [ ] Caps + \ turns gaming mode on: Caps Lock is an instant Escape, the Win key does
      nothing, and Caps + H no longer moves focus.
- [ ] Caps + \ again turns gaming mode off, also when tapping \ with Caps held down.
- [ ] With G-Helper running, gaming mode on switches it to Turbo, and off to Balanced.
- [ ] The status bar shows GAMING while gaming mode is on.
- [ ] Caps + F5 reloads kanata and GlazeWM.
- [ ] With G-Helper running, Caps + P toggles its window and Caps + O its stats overlay.
- [ ] After a reboot, kanata runs without a console window (Task Scheduler >
      `\dotfiles\kanata`).
- [ ] If the keyboard ever gets stuck: hold Left Ctrl + Space + Escape to quit kanata.

Window manager (GlazeWM + Zebar):

- [ ] GlazeWM and the Zebar bar start at logon.
- [ ] Caps + 1–4 switches workspaces; Win + Tab jumps back to the previous one.
- [ ] Caps + M / R / G / W enter move / resize / join / workspace mode; Escape leaves.
- [ ] Caps + - / = resize; Caps + T flips split direction; Caps + Space floats a window;
      Caps + F toggles fullscreen; Caps + N opens WezTerm.
- [ ] Steam, Epic, Discord and the NVIDIA App tile; G-Helper and Steam's Friends window float.

Desktop:

- [ ] The wallpaper is Friedrich's *Two Men Contemplating the Moon*, filling the screen.
      A second `bin/bootstrap windows_desktop` reports no change.

Graphics (no MUX switch on the G533QS):

- [ ] In a game, the NVIDIA App overlay (Alt+Z) or Task Manager's GPU column shows
      the RTX 3080, not the Radeon integrated GPU.
- [ ] Optional, for an external monitor: find out which video port is wired to the
      NVIDIA GPU. NVIDIA Control Panel > Display > *View system topology* shows which
      displays the RTX 3080 drives. A monitor on that port skips Optimus, which
      gives lower input lag.
- [ ] Fortnite, Rocket League and Minecraft are left alone (no border, not tiled).
- [ ] Hyper combos don't open Office or LinkedIn.

Terminal and dev environment:

- [ ] WezTerm opens straight into Ubuntu with zsh, the starship prompt, the JetBrains Mono
      Nerd Font and cyberdream colours.
- [ ] Shift+Enter inserts a newline in Claude Code / OpenCode.
- [ ] `echo hi | pbcopy` then Ctrl+V in a Windows app pastes `hi`; `pbpaste` prints the
      Windows clipboard; yank in tmux copy mode reaches Windows.
- [ ] `open .` opens Explorer; `open https://example.com` opens the browser.
- [ ] `nnvim`, `tmux`, `lazygit`, `gh`, `claude`, `opencode` start.

Gaming:

- [ ] The setup window reports Secure Boot on, TPM present/ready and DMA protection
      (IOMMU) available.
- [ ] Fortnite and Rocket League launch with Easy Anti-Cheat and don't complain about
      kanata.
- [ ] Settings > Display > Graphics lists the games as "High performance".

## Troubleshooting

- **kanata not running:** run `%LOCALAPPDATA%\dotfiles\bin\kanata.exe --cfg
  %LOCALAPPDATA%\dotfiles\kanata\kanata.kbd` in a terminal to see the error.
- **GlazeWM config error:** GlazeWM shows the error on start. The config is
  `%USERPROFILE%\.glzr\glazewm\config.yaml`; fix the template in
  `roles/windows_wm/templates/` and run `bin/bootstrap windows_wm`.
- **A winget package failed:** the setup summary lists it with a download link. Install
  it by hand, or fix its ID in `windows/packages.psd1` and rerun `bin/windows-setup`.
- **Windows-side files are copies, not symlinks** (Windows can't follow WSL symlinks):
  after changing anything under `windows/` or a `windows_*` role, run
  `bin/bootstrap windows`.
