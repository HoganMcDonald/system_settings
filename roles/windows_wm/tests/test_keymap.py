"""Keeps macOS and Windows window-manager shortcuts in step.

Checks that
  * roles/aerospace/files/aerospace.toml binds exactly the Hyper keys in
    group_vars/all/keymap.yml, to the expected AeroSpace commands;
  * the rendered GlazeWM config binds the same keys to the matching commands;
  * the rendered kanata config is valid (when a kanata binary is available:
    on PATH or in $KANATA).

Run: python3 roles/windows_wm/tests/test_keymap.py
"""

import os
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path

import jinja2
import yaml

REPO = Path(__file__).resolve().parents[3]
KEYMAP = yaml.safe_load((REPO / "group_vars/all/keymap.yml").read_text())["keymap"]
MAC_HYPER = "cmd-shift-ctrl-alt-"


def render(template: Path, defaults: Path, **extra) -> str:
    env = jinja2.Environment(undefined=jinja2.StrictUndefined, keep_trailing_newline=True)
    variables = {"keymap": KEYMAP, "ansible_managed": "Ansible managed"}
    variables.update(yaml.safe_load(defaults.read_text()) or {})
    variables.update(extra)
    return env.from_string(template.read_text()).render(**variables)


def expected_actions():
    """(keymap key, AeroSpace command, GlazeWM commands) for every Hyper binding."""
    k = KEYMAP
    actions = [
        (k["focus"][d], f"focus {d}", [f"focus --direction {d}"]) for d in ("left", "down", "up", "right")
    ]
    actions += [
        (k["modes"][m], f"mode {m}", [f"wm-enable-binding-mode --name {m}"])
        for m in ("move", "resize", "join", "workspace")
    ]
    actions += [
        (k["resize"]["shrink"], "resize smart -50", ["resize --width -3%"]),
        (k["resize"]["grow"], "resize smart +50", ["resize --width +3%"]),
        (k["layout"]["tiles"], "layout tiles horizontal vertical", ["toggle-tiling-direction"]),
        (k["layout"]["accordion"], "layout accordion horizontal vertical", None),  # no GlazeWM equivalent
        (k["layout"]["float_toggle"], "layout floating tiling", ["toggle-floating --centered"]),
        (k["terminal"], "exec-and-forget open -n -a Ghostty", None),  # checked separately
        (k["fullscreen"], "fullscreen", ["toggle-fullscreen"]),
    ]
    actions += [(ws, f"workspace {ws}", [f"focus --workspace {ws}"]) for ws in k["workspaces"]]
    return actions


class AerospaceMatchesKeymap(unittest.TestCase):
    def setUp(self):
        config = tomllib.loads((REPO / "roles/aerospace/files/aerospace.toml").read_text())
        self.main = config["mode"]["main"]["binding"]

    def first_command(self, binding):
        value = self.main[binding]
        return value[0] if isinstance(value, list) else value

    def test_every_keymap_entry_is_bound(self):
        for key, command, _ in expected_actions():
            with self.subTest(key=key):
                self.assertIn(MAC_HYPER + key, self.main)
                self.assertEqual(self.first_command(MAC_HYPER + key), command)

    def test_no_unlisted_hyper_bindings(self):
        listed = {MAC_HYPER + key for key, _, _ in expected_actions()}
        unlisted = {b for b in self.main if b.startswith(MAC_HYPER)} - listed
        self.assertFalse(unlisted, f"add these to group_vars/all/keymap.yml: {sorted(unlisted)}")


class GlazeWMMatchesKeymap(unittest.TestCase):
    def setUp(self):
        role = REPO / "roles/windows_wm"
        self.defaults = yaml.safe_load((role / "defaults/main.yml").read_text())
        self.config = yaml.safe_load(render(role / "templates/glazewm.yaml.j2", role / "defaults/main.yml"))
        self.bindings = {}
        for entry in self.config["keybindings"]:
            for binding in entry["bindings"]:
                self.assertNotIn(binding, self.bindings, f"{binding} is bound twice")
                self.bindings[binding] = entry["commands"]

    def hyper(self, key):
        return f"{self.defaults['glazewm_hyper']}+{self.defaults['glazewm_key_names'].get(key, key)}"

    def test_every_keymap_entry_is_bound(self):
        for key, _, commands in expected_actions():
            if commands is None:
                continue
            with self.subTest(key=key):
                self.assertEqual(self.bindings.get(self.hyper(key)), commands)

    def test_terminal_opens_wezterm(self):
        commands = self.bindings[self.hyper(KEYMAP["terminal"])]
        self.assertEqual(len(commands), 1)
        self.assertTrue(commands[0].startswith("shell-exec ") and "wezterm" in commands[0].lower())

    def test_modes_exist_and_escape(self):
        modes = {m["name"]: m for m in self.config["binding_modes"]}
        self.assertEqual(set(modes), set(KEYMAP["modes"]) | {"game"})
        for name in KEYMAP["modes"]:
            mode = modes[name]
            exits = [e for e in mode["keybindings"] if "escape" in e["bindings"]]
            self.assertEqual(exits[0]["commands"], [f"wm-disable-binding-mode --name {name}"])

    def test_gaming_mode_follows_kanata(self):
        role = REPO / "roles/windows_keyboard"
        kanata = render(role / "templates/kanata.kbd.j2", role / "defaults/main.yml")
        self.assertRegex(kanata, r"game-on .*\bf22\b.*layer-switch game")
        self.assertRegex(kanata, r"game-off .*\bf21\b.*layer-switch base")
        self.assertEqual(self.bindings["ctrl+alt+shift+f22"], ["wm-enable-binding-mode --name game"])
        game = next(m for m in self.config["binding_modes"] if m["name"] == "game")
        off = {b: e["commands"] for e in game["keybindings"] for b in e["bindings"]}
        for binding in ("ctrl+alt+shift+f21", self.hyper("f5")):
            self.assertIn("wm-disable-binding-mode --name game", off[binding])

    def test_workspaces(self):
        self.assertEqual([w["name"] for w in self.config["workspaces"]], KEYMAP["workspaces"])

    def test_games_are_ignored(self):
        ignore = next(r for r in self.config["window_rules"] if r["commands"] == ["ignore"])
        processes = {m["window_process"]["equals"] for m in ignore["match"] if "window_process" in m}
        for game in ("FortniteClient-Win64-Shipping", "RocketLeague", "javaw"):
            self.assertIn(game, processes)

    def test_launchers_tile(self):
        floating = next(r for r in self.config["window_rules"] if r["commands"] == ["set-floating --centered"])
        whole_apps = {m["window_process"]["equals"] for m in floating["match"] if "window_title" not in m}
        self.assertEqual(whole_apps, {"GHelper", "ghelper"})


class KanataConfig(unittest.TestCase):
    def test_g_helper_keys_are_free(self):
        defaults = yaml.safe_load((REPO / "roles/windows_keyboard/defaults/main.yml").read_text())
        used = {key for key, _, _ in expected_actions()}
        # "o" is G-Helper's own overlay shortcut (Ctrl+Alt+Shift+O).
        for key in (defaults["kanata_performance_key"], "o"):
            self.assertNotIn(key, used)

    def test_config_is_valid(self):
        kanata = os.environ.get("KANATA") or shutil.which("kanata")
        if not kanata:
            self.skipTest("kanata not installed (set $KANATA to a kanata binary)")
        role = REPO / "roles/windows_keyboard"
        text = render(role / "templates/kanata.kbd.j2", role / "defaults/main.yml")
        with tempfile.NamedTemporaryFile("w", suffix=".kbd", delete=False) as f:
            f.write(text)
        try:
            result = subprocess.run([kanata, "--check", "-c", f.name], capture_output=True, text=True)
        finally:
            os.unlink(f.name)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    sys.exit(unittest.main())
