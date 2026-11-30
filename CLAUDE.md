# spacedock: working notes

Omarchy dock plugin (Quickshell / QML), loaded live from
`~/.config/omarchy/plugins/priard.spacedock`: every file change reloads it.

- Everything in the repo is in English: names, comments, docs, changelog,
  commits, PRs. Talk to the user in Polish.
- No AI attribution anywhere. One topic per commit, body explaining why.
- Update CHANGELOG.md with every user-visible change; bump `manifest.json`
  version on release.
- Tests: `node --test tests/`. Logic lives in `Model.js` (pure, tested); QML
  only wires it to Hyprland and draws.
- Plugin QML is not hot-reloaded reliably: `omarchy restart shell`, then
  `journalctl --user --since "-10 s" | grep spacedock`.
- Never synthesise keyboard input. Moving the pointer is fine; clicks and
  drags are tested by the user.
- Never edit `/usr/share/omarchy`.
- Config: `~/.config/omarchy/spacedock.json`.
