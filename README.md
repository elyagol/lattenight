# Latte Night

A small glass coffee cup in the macOS menu bar that keeps your Mac working with the lid closed, for as long as you choose: only while an AI app you chose (Claude, ChatGPT or Codex) is actually working, or, if you prefer, for the whole timer.
Everything else sleeps normally, and sleep comes back on its own on low battery or a thermal warning.

Pull the cup down from the menu bar to pick how long. The further you pull, the fuller the cup:

![Pulling the coffee cup down to 2 hours](docs/pull.png)

Right-click the cup for the menu:

![The Latte Night menu](docs/menu.png)

## Requirements

- macOS 13 (Ventura) or later. The app is built with `LSMinimumSystemVersion 13.0` and uses `SMAppService` for "open at login", which needs macOS 13.
- Apple Silicon or Intel. The release is a universal binary.
- An administrator account. The installer asks for your password once.
- To build from source: Xcode Command Line Tools (`xcode-select --install`).

## Install

### Option A: download the release

1. Download `Latte-Night-v3.1.0.zip` from the [latest release](https://github.com/elyagol/lattenight/releases/latest) and unzip it.
2. Move `Latte Night.app` to `/Applications`.
3. The app is **unsigned** (ad-hoc signed, not notarized by Apple), so macOS will block it the first time. Pick one:
   - **Terminal, one line (simplest):**
     ```bash
     xattr -dr com.apple.quarantine "/Applications/Latte Night.app"
     ```
     Then open the app normally.
   - **macOS 13 and 14:** right-click the app, choose **Open**, then **Open** again.
   - **macOS 15 and later:** open the app once, close the warning, then go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

   If you used one of the last two options and the installer window is blocked later, run the Terminal line above. It clears the flag for the scripts inside the app too.
4. A warning icon appears in the menu bar. Right-click it and choose **Install (once, asks for your password)**. A Terminal window opens and asks for your Mac password once.

### Option B: build from source

No Gatekeeper warning, since you built it yourself.

```bash
git clone https://github.com/elyagol/lattenight.git
cd lattenight
./app/build.sh
open "Latte Night.app"
```

Developer checks, no root needed and nothing on your Mac changes: `"Latte Night.app/Contents/MacOS/LatteNight" --selftest /tmp/latte-selftest` (app logic) and `./app/test-watch.sh` (the watcher, against simulated flag files and a stub `pmset`). The self-test keeps its own settings and flag folder, so it never touches an installed copy's settings.

Then right-click the menu-bar icon and choose **Install**. You can move the built app to `/Applications` afterwards; the install and uninstall scripts are copied inside the app.

## Using it

**Pull.** Press the cup in the menu bar and drag down. It hangs from a string by its handle and fills as you pull. Each notch is a time: 15, 20, 25, 30, 45 minutes, 1, 2, 3, 4 hours, then ∞ (no limit), and the label beside the cup shows which one. Let go to choose it. Drag back up past the menu bar, or press Esc, to cancel. Swing it sideways and the coffee sloshes; at ∞ it overflows.

**Click.** A single click only shows how to pull (the cup nudges down by itself). It never switches anything on or off.

**Right-click** (or Control-click) opens the menu:

| Item | What it does |
|---|---|
| **While AI works** / **Whole timer** | What keeps the Mac awake. *While AI works* (the default): only while a chosen AI is working, and it sleeps when the AI stops. *Whole timer*: awake until the timer ends, whatever the AI does. Your choice is remembered |
| The line under the two cups | Off, awake until a time, or which AI is working or waiting right now |
| Claude / GPT (ChatGPT, Codex) | Which AI apps count as "working". These switches never change the time you picked. In Whole timer they are dimmed, because the AI does not matter there; they still work and keep their state for when you switch back |
| Timer | 15 min to 4 hr, ∞ and Off. Choosing one applies it right away |
| Install / Update | Shown only when the watcher is missing or too old for the timer, GPT, or Whole timer |
| Open automatically when the Mac starts | Open at login |
| Show time left in the menu bar | The time text beside the cup |
| Remove tool | Runs the uninstaller |
| Close widget | Quits the menu-bar app |

**The menu-bar cup:** empty = off, your Mac sleeps normally. Filled = on; the level burns down as the time runs out, with the time left beside it. Full and steaming = ∞, no time limit. Whole timer: a thin line under the time, or, with the time hidden, a heavier saucer line under the cup. Warning triangle = not installed yet.

**The time limit** is a window on the clock, starting when you let go. With *While AI works*, the Mac is held awake inside it only while the chosen AI is working. With *Whole timer*, it is held awake for the whole window. When the window ends, everything turns off. Whole timer with ∞ stays awake until you choose Off (the safety rules below still apply).

**Sounds.** A soft glass tick at each notch and a chime at ∞; a glass sound when you choose a time. A quiet pouring sound while you pull is off by default. To turn it on:

```bash
defaults write com.elyagol.lattenight pourSound -bool true
```

**Updating from an older version:** the timer and the GPT switch need the v3 watcher, and Whole timer needs the v3.1 watcher. If the menu shows an **Update** item, click it once; a Terminal window asks for your password one time. A fresh install already has it. Until you update, Whole timer behaves like While AI works. After updating from 3.0, the app starts in While AI works, exactly as before. Your previous choice is kept. Latte Night was called Claude Awake before v3: its settings carry over on the first launch. Quit the old app (Close widget), turn off its **Open automatically when the Mac starts**, and delete it, so only one cup sits in the menu bar.

## How it works

1. **The signal.** When Claude, ChatGPT or Codex is doing work, it holds a macOS sleep assertion (`NoIdleSleepAssertion`, `PreventUserIdleSystemSleep` or `PreventSystemSleep`). You can see these yourself with `pmset -g assertions`.
2. **The watcher.** A small shell script (`watch.sh`) runs as a root LaunchDaemon (`com.elyagol.claude-lid-awake`). Every 10 seconds it decides whether the Mac should stay awake.
3. **The two modes.** *While AI works*: the Mac stays awake only if an app you switched on holds one of those assertions. *Whole timer*: the menu-bar app writes one more flag file, `whole`, and while it is live the watcher keeps the Mac awake without looking at the assertions at all.
4. **The switch.** Normally a closed lid sends a Mac to sleep no matter what. While the condition holds, the watcher runs `pmset -a disablesleep 1`, which keeps the Mac awake with the lid closed. When it stops holding, it runs `pmset -a disablesleep 0` and the Mac sleeps normally again.
5. **The timer.** Each flag file holds an expiry (Unix seconds, or `inf` for no limit), the same for every flag. The watcher treats an expired flag as off, so the window ends even if the menu-bar app is not running. Off removes every flag.
6. **The menu-bar app** only writes small flag files in `~/Library/Application Support/ClaudeLidAwake/` (`claude`, `gpt`, `whole`). It never runs anything as root itself.

**Why it asks for your password once:** `pmset disablesleep` can only be changed by root. The installer puts the watcher in `/usr/local/libexec/` and registers it in `/Library/LaunchDaemons/`, and both need administrator rights. After that, switching on and off needs no password.

## Safety rules

In both modes, the watcher lets the Mac sleep again, even while an AI app is working or the Whole timer is running, when:

- the Mac is on battery and the charge is **below 20%**, or
- macOS reports **any thermal warning** (`pmset -g therm`).

When the watcher is stopped or uninstalled it always sets `disablesleep` back to `0`.

## Uninstall

Choose **Remove tool** in the menu, or run `uninstall.command`: double-click it in this repo, or find it inside the app (right-click `Latte Night.app` > Show Package Contents > Contents > Resources). It asks for your password once. It removes the LaunchDaemon and the watcher script, and restores normal sleep (`pmset -a disablesleep 0`). Then quit the app and delete `Latte Night.app`.

To remove the switch files too:

```bash
rm -rf ~/Library/Application\ Support/ClaudeLidAwake
```

## Disclaimer

Running with the lid closed means less airflow, and a Mac kept awake inside a bag or a closed sleeve can get hot. Use it on a desk or another open, hard surface. The tool lets the Mac sleep on a thermal warning, but it cannot see how the Mac is being carried. Use at your own risk; see [LICENSE](LICENSE).

Not affiliated with Anthropic or OpenAI. Claude, ChatGPT and Codex are trademarks of their owners.

## License

[MIT](LICENSE) © 2026 Elyagol Studio
