# Testing the Windows setup

How to set up the ASUS ROG laptop from this branch, and what to check. Everything is
safe to rerun.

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
- `Setup-Windows.ps1` parses in PowerShell 7. Its kanata download picker was unit-tested.
- `roles/zsh/tests/*.sh` pass on Linux (after the two fixes below).
- macOS: the playbook still contains every task it had before. Linux-only tasks are
  skipped on the Mac.

Not tested, so watch for problems here:

- Anything that needs Windows: winget, registry changes, scheduled tasks, kanata and
  GlazeWM actually running, `bin/windows-setup` opening its elevated window.
- Downloads the sandbox blocked: Homebrew packages, Nix, devbox, rustup, the Claude Code
  installer.
- Whether the OpenCode and tuicr Homebrew taps have Linux builds. If they don't, those
  tasks warn and the run carries on.
- GlazeWM key names `oem_minus`/`oem_plus` (Hyper + - / =) and the `lwin+tab` binding.
- The winget package IDs in `windows/packages.psd1`, especially `Nvidia.NVIDIAApp`
  and `DEVCOM.JetBrainsMonoNerdFont`. A failed ID is listed at the end with a download link.

## 1. Before you start

- Windows 11 updated, signed in with an **administrator** account.
- BIOS (F2 at boot): Secure Boot on, TPM on, and virtualization (SVM/VT-x and IOMMU)
  on. Fortnite tournaments need Secure Boot, TPM and IOMMU, and WSL needs virtualization.

## 2. Install WSL

In an **admin** PowerShell:

```powershell
wsl --install -d Ubuntu-24.04
```

Reboot if asked. Ubuntu then opens and asks for a Linux username and password: these
are your `sudo` credentials.

## 3. Clone and bootstrap (inside Ubuntu)

```sh
sudo apt update && sudo apt install -y git gh
gh auth login                       # the git role installs gh extensions
git clone https://github.com/HoganMcDonald/system_settings.git ~/system
cd ~/system
git checkout claude/eloquent-feynman-qrcpkh
bin/bootstrap
```

`bin/bootstrap` asks for:

1. The Ansible **vault password** (it opens an editor to create `~/.vault_pass.txt`).
2. Your **Linux sudo password** ("BECOME password").
3. At the end, a **UAC prompt** for the elevated Windows setup window. That window waits
   for Enter when it's done; read the summary first.

If the run stops partway, fix the problem and run `bin/bootstrap` again. To run one
part: `bin/bootstrap zsh`, `bin/bootstrap windows` (all Windows configs plus the
elevated setup), `bin/windows-setup` (only the elevated setup).

## 4. After the first run

1. Sign out and back in (mouse acceleration setting), then reboot once (hardware GPU
   scheduling).
2. From PowerShell: `wsl --shutdown`, then reopen WSL (applies `.wslconfig`).
3. Do the manual steps printed at the end of the setup window:
   - **G-Helper:** battery charge limit 80%; Turbo when plugged in, Silent on battery;
     GPU mode Ultimate for long sessions (needs a reboot), Optimized otherwise.
   - **Armoury Crate:** remove it with ASUS's "Armoury Crate Uninstall Tool". Keep the
     "ASUS System Control Interface" driver, which G-Helper needs.
   - **Do not disturb:** Settings > System > Notifications > Turn on do not disturb
     automatically > "When playing a game".
4. Install Fortnite, Rocket League and Minecraft, launch each once, then run
   `bin/windows-setup -OnlyGamePreferences` so Windows always runs them on the NVIDIA GPU.

## 5. Checklist

Keyboard (kanata):

- [ ] Tapping Caps Lock sends Escape (try it in Neovim).
- [ ] Holding Caps Lock + H/J/K/L moves focus between tiled windows.
- [ ] Caps + \ turns gaming mode on: Caps Lock is an instant Escape, the Win key does
      nothing, and Caps + H no longer moves focus.
- [ ] Right Ctrl + \ turns gaming mode off.
- [ ] Caps + F5 reloads kanata and GlazeWM.
- [ ] After a reboot, kanata runs without a console window (Task Scheduler >
      `\dotfiles\kanata`).
- [ ] If the keyboard ever gets stuck: hold Left Ctrl + Space + Escape to quit kanata.

Window manager (GlazeWM + Zebar):

- [ ] GlazeWM and the Zebar bar start at logon.
- [ ] Caps + 1–4 switches workspaces; Win + Tab jumps back to the previous one.
- [ ] Caps + M / R / G / W enter move / resize / join / workspace mode; Escape leaves.
- [ ] Caps + - / = resize; Caps + T flips split direction; Caps + Space floats a window;
      Caps + F toggles fullscreen; Caps + N opens WezTerm.
- [ ] Steam, Epic, Discord, G-Helper and the NVIDIA App float.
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
