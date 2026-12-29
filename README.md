# Commit Graph for Omarchy

Your GitHub contributions in the [Omarchy](https://omarchy.org/) bar: the last
two weeks as a strip of squares with today's count beside it, and the full year
on click.

![The strip in the bar, and the card with the full year](docs/preview.png)

It uses your theme's accent color and changes with it.

| Click  | What it does                                                |
|--------|-------------------------------------------------------------|
| Left   | Opens the full year, with totals, breakdown, streaks, and per-day repos |
| Middle | Refreshes now (or use the refresh button inside the card)   |
| Right  | Opens your GitHub profile (or click any day in the card)    |

## Install

It reads your contributions through the [GitHub CLI](https://cli.github.com/),
so that has to be installed and signed in:

```bash
sudo pacman -S github-cli
gh auth login
```

Then add the plugin:

```bash
omarchy plugin add https://github.com/MarTCM/omarchy-commit-graph-plugin --enable
```

It goes beside the clock. Drag it to move it, or use `omarchy bar move`.

## Settings

| Setting          | Default | What it does                               |
|------------------|---------|--------------------------------------------|
| `days`           | `14`    | Days shown in the bar, 3 to 30             |
| `showCount`      | `true`  | Shows today's count beside the squares     |
| `refreshMinutes` | `30`    | Minutes between refreshes, 5 to 1440       |

```bash
omarchy bar set martcm.commit-graph days 21 --json
omarchy bar set martcm.commit-graph showCount false --json
```

To refresh from a script, such as a git hook:

```bash
omarchy-shell martcm.commit-graph refresh
```

## Good to know

- **What counts:** the same as on your GitHub profile, so pull requests, issues,
  reviews and private activity count along with commits. The shades are GitHub's
  too, and the card breaks the year's total down by type.
- **Streak reminder:** if you have an active streak of two or more days and
  haven't contributed yet today, today's square gets a subtle accent outline and
  the tooltip reminds you.
- **What it sends:** one request to GitHub's API at each refresh, made by `gh`
  with your own sign-in, plus on-demand requests (up to three at a time) for
  active days you view in the card, cached in memory until the next refresh.
  The plugin never sees your token and contacts nothing else. Remove it from
  the bar and the requests stop.
- **What it saves:** the last graph, in `~/.cache/martcm.commit-graph/`, in a
  folder only you can open. Per-day repository details stay in memory and are
  never written to disk. When GitHub can't be reached, the strip shows the saved
  graph dimmed, and its tooltip says what's wrong.

## Development

```bash
node --test tests/
python3 tests/card/run.py
omarchy plugin validate .
omarchy agent look plugin .
```

To try a change on your bar, copy it over the installed plugin and restart the
shell. The shell keeps QML it has already loaded, so a reload isn't enough:

```bash
cp -r manifest.json *.qml Model.js i18n ~/.config/omarchy/plugins/martcm.commit-graph/
omarchy restart shell
```

To translate it, copy `i18n/en.json` to your language's code, such as
`i18n/fr.json`, and translate the values.

## License

MIT
