# CLAUDE.md

This is a macOS system setup repository containing an Ansible playbook for automated development environment configuration. The setup includes window management (AeroSpace), terminal emulators (Kitty/Ghostty), and text editor (Neovim) configurations.

It also provisions a Windows gaming laptop: the dev roles run in WSL2 (Ubuntu), and `windows_*` roles write the Windows desktop configs from inside WSL.

## Platforms
- `dotfiles.yml` has three plays: platform detection (`group_by` → `platform_macos` / `platform_wsl` / `platform_linux`), shared dev roles (all hosts), macOS desktop roles (`platform_macos`), Windows desktop roles (`platform_wsl`)
- Platform flags `is_macos`, `is_linux`, `is_wsl` are defined in `group_vars/local`; use them in `when:` instead of raw facts. With Ansible 2.19+ pass them as JSON when simulating (`-e '{"is_macos": true}'`)
- Shared roles must keep working on both: guard macOS-only tasks (casks, `launchctl`, `defaults`) with `when: is_macos` and add Linux equivalents with `when: is_linux`. Wholly macOS-only roles go in the macOS play
- On Linux, Homebrew lives in `/home/linuxbrew/.linuxbrew` (git clone install, no sudo prompts) and Nix is single-user (`/nix` owned by the user) for devbox; `linux_base` (apt prerequisites) is a meta dependency of `homebrew` and `devbox`
- Role folder names are case-sensitive on Linux (`javascript`, not `JavaScript`)
- Scripts must work with both BSD and GNU tools (`stat -c %s || stat -f %z`, not the reverse)

## Quick Commands

### Setup & Bootstrap
- `bin/bootstrap` - Run full system setup (macOS, or inside WSL on Windows)
- `bin/bootstrap neovim` - Install/update specific component
- `irm https://raw.githubusercontent.com/HoganMcDonald/system_settings/main/windows/install.ps1 | iex` - fresh Windows machine: `windows/install.ps1` elevates itself, installs WSL (resumes after reboot via a one-off logon task), Ubuntu 24.04 and the Linux user, asks for the vault password and `gh` login, clones to `~/system` and runs `bin/bootstrap` unattended (`DOTFILES_BECOME_PASSWORD_FILE`). Other branch: set `$env:DOTFILES_BRANCH` and use `refs/heads/<branch>` in the URL. Commands it passes to `wsl.exe` must not contain double quotes (PowerShell 5.1 doesn't escape them), and it has no `param()`/top-level `exit` because it also runs via `iex`
- `bin/bootstrap windows` - (WSL) rewrite all Windows-side configs, then run the elevated Windows setup
- `bin/windows-setup [-OnlyGamePreferences|-SkipPackages|-UpdateKanata]` - (WSL) rerun only the elevated `Setup-Windows.ps1`

### Common Tasks
- `ansible-playbook -i hosts dotfiles.yml --ask-become-pass --tags TAG` - Run specific role
- `stylua .` - Format Lua code (used for SketchyBar configs)

## Project Structure

### Configuration Roles
- **aerospace** - Window manager configuration
- **sketchybar** - Status bar with Lua components
- **neovim** - Text editor with LSP, plugins, and custom configs
- **kitty/ghostty** - Terminal emulators
- **tmux** - Terminal multiplexer with tmuxinator layouts
- **zellij** - Modern terminal workspace manager with Rust-based configuration
- **zsh** - Shell configuration with aliases and includes

### Development Tools
- **cli** - Command line tools installation
- **git** - Git configuration and custom scripts
- **asdf** - Version manager setup
- **ruby/javascript** - Language-specific configurations

### System Configuration
- **macos** - System preferences automation
- **karabiner** - Keyboard customization
- **homebrew** - Package management

## Key Files
- `dotfiles.yml` - Main Ansible playbook
- `bin/bootstrap` - Setup script
- `roles/*/tasks/main.yml` - Role installation tasks
- `vault/` - Encrypted configuration variables

## Testing & Validation
- Check individual roles: `bin/bootstrap ROLE_NAME`
- Verify SketchyBar: `sketchybar --reload`
- Test Neovim config: `nvim --version` and check plugin loading
- Keymap parity (AeroSpace ↔ keymap.yml ↔ GlazeWM, plus `kanata --check` when `$KANATA` or `kanata` is available): `python3 roles/windows_wm/tests/test_keymap.py`
- Windows test checklist: `docs/windows-testing.md`

## Role-Specific Notes

### aerospace
- `files/aerospace.toml` is hand-written, but its Hyper (`cmd-shift-ctrl-alt-*`) bindings must match `group_vars/all/keymap.yml`, which also generates GlazeWM's bindings on Windows; `roles/windows_wm/tests/test_keymap.py` enforces this. Add new Hyper bindings to both

### hammerspoon
- `files/` is symlinked to `~/.hammerspoon`; config auto-reloads on `.lua` changes
- `scratchpad.lua`: hyper+s toggles a floating webview note backed by `~/notes/scratch.md` (debounced save, Esc hides). AeroSpace floats it via an `org.hammerspoon.Hammerspoon` rule
- First run needs Accessibility permission granted by hand

### agents
- Claude Code, Codex, and OpenCode configs; OpenCode files live in `roles/agents/files/opencode/` and shared skills in `roles/agents/files/skills/`
- Default agent is `🦐 Scampi` (`opencode/agent/scampi.md`, Opus; the frontmatter `name` sets the agent ID, so `default_agent` and `agent:` in commands must use `"🦐 Scampi"`): a shrimp-persona orchestrator that delegates context gathering, always stops for plan approval in a text-only message (Approve / Revise / Send to detritus / Cancel; not the `question` tool, because OpenCode drops text written alongside a tool call), then implements. Trivial one-step requests skip planning
- Subagents (`opencode/agent/`): `planner` (GPT-6.1 Sol `high`, read-only, launches `explore`/`linear`/`notion` in parallel), `linear` (Haiku), `notion` (Sonnet, includes Notion Calendar), `browser` (Sonnet, Playwright), `scalr` and `workos` (Haiku; WorkOS allows `whoami`/`list_operations`/`query`, asks on `mutate`, denies `setup_account`), `datadog` (Haiku; read tools and `execute_code` allowed, notebook/dashboard writes and `dd*` setup tools ask, `_dd_*` denied), plus an `explore` model override (Haiku) in `opencode.json`. Lookup agents are read-only (writes `ask`), step-capped, and reply in ~30 lines
- Token savings: `opencode.json` denies `linear_*`, `notion_*`, `playwright_*`, `scalr_*`, `workos_*`, and `datadog_*` globally; each subagent re-allows only its own server, so the default agent never carries those tool schemas. `review` keeps its own read-only Linear/Notion allow list. New skills or commands that need these tools must run them through the matching subagent (or a primary agent that re-allows them)
- This repo is public: employer-specific details (account URLs, resource IDs, internal repos, stack names, deploy processes) live in the untracked `~/.config/agents/HEX.md` (loaded via `instructions`), and agents here stay generic and defer to its sections. The Scalr MCP URL is read with `{file:~/.config/agents/scalr-mcp-url}`
- Terminal settings live in `opencode/cli.json` (symlinked; tabs are off because tmux manages sessions). The V1 `tui.json` is retired and the playbook removes its old symlink
- Subagent nesting (planner launching subagents) needs both the planner's `task` permission and `experimental.subagent_depth: 2` in `opencode.json` (default 1; OpenCode V2 ignores the top-level `subagent_depth` that V1 1.19.5 required)
- Snapshots are off (`"snapshots": false` in `opencode.json`): OpenCode V1 stored full before/after patches in `summary.diffs` on every step, which grew `opencode.db` to ~77 GB when agents switched branches in large repos, and the V2 snapshot store has no retention. Side effect: `/undo` and revert no longer restore files. `experimental.todo: true` restores the todo tool, which V2 turns off by default
- The `day-plan` skill was removed; the synced `morning` skill comes from the Claude account sync (not in git), so it is denied for opencode via `permission.skill` and must be disabled in claude.ai to remove it everywhere
- `review` agent (`opencode/agent/review.md`): read-only PR reviewer on `openai/gpt-6.1-sol` with the `medium` variant; `/review` and `/feedback` commands
- OpenCode V2 (Homebrew `anomalyco/tap/opencode-v2`; the role removes the conflicting V1 formula). Plugins in `opencode/plugin/` are V2 `{ id, setup(ctx) }` objects with a type-only `@opencode/plugin` import (the host provides the SDK as a virtual module), so `bun test` can import them; tools use JSON Schema built with `lib/json-schema.ts`, and the bash tool is named `shell`. V2 has no LSP support, so `lsp` is gone from the config
- `plugin/review-loop.ts` exposes `pr_context`, `feedback_*`, and `review_*` tools, triggers feedback capture on `hoganmcdonald`'s PRs, and appends the `💡 feedback captured` footer. The capture footer is instruction-only: V2 has no route to edit a message, so receipts count as shown once the turn that was told about them goes idle. The hidden `feedback-backfill` agent (`agent/feedback-backfill.md`, V2-format frontmatter) is the backfill prompt
- Shared logic in `opencode/lib/` (`feedback-store.ts`, `pr-context.ts`, `review-loop-core.ts`), also exposed as the `feedback` and `pr-context` CLIs
- Feedback memory lives in `~/.feedback` (never in git): one Markdown lesson per file, partitioned into `entries/<owner>/<repo>/` and `entries/_global/`, plus a generated index; searches cover one repo plus `_global`
- Stacked PRs: the shared `stacked-prs` skill (`files/skills/stacked-prs/`) tells agents to create and maintain `gh stack` stacks without being asked (register new branches, `gh stack rebase --upstack` after changing a branch with descendants, `gh stack push` only when the stack has PRs); `opencode/AGENTS.md`, `scampi.md`, `planner.md`, and `/publish` point at it
- `plugin/stack-guard.ts` (logic in `lib/stack-guard-core.ts`) appends `[stack]` notices to shell tool output after git commands: history changes on a branch with descendants, `git push` of a stacked branch, or a new unstacked branch. It reads the `gh-stack` tracking file directly (not `gh stack view`), follows `git switch` within one command line to find the parent, and stays quiet for subagents, non-GitHub repos, and when the extension is missing. Nudge only; it never runs gh stack itself
- Timed follow-ups ("check CI in 30m") use V2's built-in automations (`automation_create` with an `at` trigger aimed at the session); the old `schedule` plugin was retired
- `opencode-mem` (third-party, pinned to the V2-only `opencode-mem@3` in `plugins`) gives Scampi local persistent memory: auto-captures idle sessions through Haiku, injects up to 3 memories plus a user profile, and exposes a `memory` tool (denied for `explore`/`general`; lookup subagents deny `*`). 3.x removed `recall: "recent"`, so every prompt is embedded; `embeddingIdleTimeoutMs: 0` keeps the embedding model loaded because model reloads used to stall a turn ~30s. Config is `opencode/opencode-mem.jsonc` (symlinked to `~/.config/opencode/`); data lives in `~/.opencode-mem/` (never in git) and a web UI runs on `127.0.0.1:4747`
- Tests: `bun test roles/agents/tests`
- `detritus` MCP server (local, from the nnvim `vim.pack` checkout of `HoganMcDonald/detritus.nvim` at `~/.local/share/nnvim/site/pack/core/opt/detritus.nvim/bin/detritus-mcp.lua` via `nvim --headless --clean -l`) is registered for OpenCode in `opencode/opencode.json` and for Claude Code by a `claude mcp add --scope user` task in `tasks/main.yml` (`~/.claude.json` is outside the symlinked `~/.claude`); the Claude task needs the plugin on disk, which is why `agents` runs after `neovim` in `dotfiles.yml`

### apps
- Installs general GUI applications via Homebrew casks
- Current apps: Linear, Figma, Brain.fm
- Add new apps to `roles/apps/defaults/main.yml`

### asdf
- 

### browsers
- 

### cli
- 

### config
- 

### ghostty
- 

### git
- Stacked branches use GitHub stacked PRs via the `github/gh-stack` gh extension (Git Town was removed). Stack metadata lives in `$(git rev-parse --git-common-dir)/gh-stack` (JSON, shared by all worktrees); stacks are linear, and a branch's parent is the entry below it in `gh stack view --json`
- gitconfig aliases `append`/`up`/`down`/`top`/`bottom`/`br`/`stack`/`propose`/`restack`/`sync`/`merged` wrap `gh stack` (`merged` = `gh stack sync --prune`)
- `git cleanup` (`git-delete-branches.link`) runs `gh stack sync --prune` for every local stack from a worktree that owns one of its branches, then deletes merged branches outside any stack
- Set `GH_STACK_NO_UPDATE_NOTIFIER=1` in scripts; non-interactive `gh stack sync` exits 0 on divergence, so check its output

### homebrew
- 

### javascript
- 

### karabiner
- 

### kitty
- 

### macos
- 

### mcp-hub
- 

### mycli
- 

### neovim
- Neovim installed via devbox global; `nnvim` launcher uses `NVIM_APPNAME=nnvim` with config from `roles/neovim/files-nnvim/`
- `detritus.nvim` (`HoganMcDonald/detritus.nvim` from GitHub) is loaded lazily via `pack.github` in `files-nnvim/lua/editor/detritus.lua`: a persistent plan panel in the right edgy bar (`<leader>pp` toggle, `pb` branch, `pc` clear, `pr` refresh) fed by its MCP server; opening it closes the CodeCompanion and neotest panels and vice versa
- The role installs everything headlessly: `Lazy! restore` for `nvim`, and `lib/install.lua` for `nnvim` (plugins, Mason packages, parsers; fails if any are missing). It runs after the language roles because some servers build with cargo/npm. Parser and Mason lists are in `lib/parsers.lua` and `lib/mason_tools.lua` (`lib/`, because every file in `coding/` is loaded as a plugin spec)
- Requires the `tree-sitter` CLI (installed via devbox global) for nvim-treesitter main branch parser builds

### pgcli
- 

### ruby
- 

### sketchybar
- **Architecture**: Modular Lua-based configuration built on top of SbarLua
- **Core Library (`lib/`)**: Custom object-oriented wrapper providing fluent API for sketchybar configuration
  - `Bar` - Global bar configuration (height, position, styling, blur, margins)
  - `Item` - Individual bar items with icon/label/background properties and event handling
  - `Bracket` - Groups items together with shared background styling
  - `Event` - Custom event system for inter-component communication
  - `Animation` - Animation framework with easing functions (linear, bounce, overshoot, etc.)
- **Component System (`bar/components/`)**: Modular components using the library
  - `battery.lua` - Battery status with charging indicator, updates every 120s
  - `clock.lua` - Time display component
  - `wifi.lua` - WiFi status indicator
  - `workspaces.lua` - AeroSpace workspace integration
  - `mode_indicator.lua` - AeroSpace mode display
- **Plugin Architecture**: Shell scripts in `plugins/` handle data fetching and system integration
- **Configuration Flow**: `init.lua` → `bar/init.lua` → individual components → shell plugins
- **Key Features**: Fluent method chaining, automatic SbarLua integration, modular design for easy component addition/removal

### tmux
- The role installs the tpm plugins through a private tmux server; `plugins.conf` sets `TMUX_PLUGIN_MANAGER_PATH` before the background installer, which quits without it

### zellij
- Modern terminal workspace manager written in Rust
- Configuration in KDL format with vim-like keybindings using Ctrl+g prefix
- Features: multiple panes, tabs, sessions, scrollback buffer, and plugin system
- Default keybindings: Ctrl+g+n (new tab), Ctrl+g+d/v (split panes), Ctrl+g+hjkl (navigation)

### windows_* (run from WSL; `platform_wsl` play)
- `dotfiles status`/`apply` track changes in `windows/` under `windows_base`. `bin/bootstrap` runs the elevated setup for the `all`, `windows` and `windows_base` tags and records `windows_base` in the lockfile only if it succeeds
- `windows_base` (dependency of the others): finds the Windows profile via `powershell.exe` + `wslpath` (cached as the `windows_paths` fact; pass it with `-e` to test on plain Linux), copies `windows/` (scripts, `packages.psd1`) to `%LOCALAPPDATA%\dotfiles`, installs `win32yank.exe` for the clipboard shims
- Windows apps can't follow WSL symlinks, so everything on the Windows side is a copy/template; rerun `bin/bootstrap windows` after edits
- `windows_keyboard`: kanata config (`kanata.kbd.j2`). Caps tap = Esc, hold = Ctrl+Alt+Shift (Hyper; Windows reserves Win+Ctrl+Alt+Shift for the Office key). `game` layer: Caps+\\ toggles it (the `game-caps` layer catches the way out); Caps is an instant Esc, Win key off; on/off also switch G-Helper to Turbo/Balanced through its hotkeys and toggle GlazeWM's `game` binding mode (F22/F21), which the bar shows as GAMING. Hyper+F5 live-reloads kanata (and GlazeWM). Hyper+P toggles the G-Helper window (kanata sends its Ctrl+Shift+F12; relaunching the exe would restart it instead) and Hyper+O is G-Helper's own overlay shortcut, so keep both out of `keymap.yml`. Use the plain hook-based kanata build, never the Interception driver build (anti-cheat)
- `windows_wm`: GlazeWM `config.yaml` from `group_vars/all/keymap.yml`; game processes and `UnrealWindow` are `ignore`d; everything else tiles except G-Helper and Steam's secondary windows; Zebar uses its default widget
- `windows_terminal`: WezTerm (`~/.wezterm.lua`) mirroring the Ghostty config, default domain `WSL:<distro>`
- `windows_gaming`: `.wslconfig` (autoMemoryReclaim, sparse VHD)
- `windows_desktop`: copies the shared `wallpaper` (see Notes) to `%LOCALAPPDATA%\dotfiles\wallpapers` and applies it unelevated via `windows/scripts/Set-Wallpaper.ps1` (prints `changed`/`unchanged`; `-Force` when the image file changed). Override with `windows_wallpaper_src` / `windows_wallpaper_style`. Only add wallpapers that are public domain or CC0 (the repo is public)
- `windows/scripts/Setup-Windows.ps1` (elevated, via `bin/windows-setup`): winget apps from `windows/packages.psd1`, kanata download from GitHub releases, `\dotfiles\` logon tasks (kanata elevated via `conhost --headless`, GlazeWM), registry tweaks, Defender exclusion for the WSL disk, per-game GPU preference (Epic, Steam, Minecraft), Secure Boot/TPM/IOMMU report. Keep it ASCII-only (Windows PowerShell 5.1 reads BOM-less files as ANSI)

### zsh
- `files/bin-linux/` holds `pbcopy`/`pbpaste`/`open` shims (win32yank / clip.exe / wslview); the role links them into `~/.local/bin` on Linux only so they never shadow the macOS commands
- `bin/hack` creates the branch and worktree first, then registers it with `gh stack init`/`add` so the current checkout never moves; it refuses to run from the middle of a stack. `bin/unhack` hands branch cleanup to `git cleanup`
- `bin/review` manages PR review worktrees and tmux sessions; `review start <ref>...|--next N` launches detached agent reviews with run state in `<git-common-dir>/review-runs/`; `review clear --stop` (or the `review_cleanup` tool) tears them all down
- `bin/opencode-db-prune [--dry-run] [--swap] [DB]` rebuilds a bloated OpenCode V1 `opencode.db` into `opencode.db.slim` with the exact source schema, minus `message.updated.1`/`message.part.updated.1` events (events of workspace- or owner-held aggregates are kept) and minus `summary.diffs` in `message.data`; it never edits the original, refuses to run while OpenCode is open, and `--swap` keeps the original as `opencode.db.bak`
- Tests: `roles/zsh/tests/test_review.sh`, `roles/zsh/tests/test_opencode_db_prune.sh` (synthetic DB from `tests/fixtures/opencode-v1-schema.sql`)

## Notes
- Wallpaper: one image for both machines, `wallpapers/two-men-contemplating-the-moon.jpg` (Friedrich, the Met, public domain), set by the `wallpaper` var in `group_vars/all/wallpaper.yml`; the macOS role applies it with osascript, `windows_desktop` on Windows. The repo is public, so only add public-domain or CC0 images
- Requires vault password file at `~/.vault_pass.txt`
- Uses `terminal-notifier` for completion notifications
- SketchyBar uses Lua configuration with modular components
