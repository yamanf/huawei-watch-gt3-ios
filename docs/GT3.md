# Watch GT 3 additions

Everything this fork adds to [HuaSideload](https://github.com/burak4arslan/huawei-watch-sideload-ios), how to set it up, and what
we learned about the HUAWEI WATCH GT 3 on the way. Developed and tried on **one** watch: a GT 3 (466×466) paired with an iPhone 13.
Other models may behave differently.

Unofficial and experimental. Not affiliated with Huawei, Anthropic, Apple or the Home Assistant project.
The texts on the watch and in the new iPhone sections are **Turkish**.

- [How the parts fit together](#how-the-parts-fit-together)
- [1. Mac link: Claude Code on the wrist](#1-mac-link-claude-code-on-the-wrist)
- [2. Home: Home Assistant on the wrist](#2-home-home-assistant-on-the-wrist)
- [3. Voice assistant and Siri](#3-voice-assistant-and-siri)
- [4. Weather, sunrise and sunset](#4-weather-sunrise-and-sunset)
- [5. Watch faces made with code](#5-watch-faces-made-with-code)
- [6. Lessons for watch app developers](#6-lessons-for-watch-app-developers)
- [7. Testing from a Mac](#7-testing-from-a-mac)
- [Known limits](#known-limits)

## How the parts fit together

```
 Watch GT 3                  iPhone (HuaSideload)              your network
┌──────────────┐  Bluetooth ┌─────────────────────┐  TLS-PSK  ┌──────────────────────────┐
│ mac-link app │◄──────────►│ ClaudeFeature        │◄─────────►│ claude-link on the Mac    │→ Claude Code CLI
│ home app     │◄──────────►│ HomeFeature          │◄─────────►│ Home Assistant (REST/WS)  │
│ weather app  │◄───────────│ WeatherFeature       │           └──────────────────────────┘
│ watch faces  │            │ speech → text        │
└──────────────┘            └─────────────────────┘
```

The watch has no internet access of its own here. Every request goes through the iPhone app, which has to stay alive in the background.

| Folder / file | What it is |
|---|---|
| `watch-apps/mac-link`, `watch-apps/home` | the two watch apps (HarmonyOS lite JS) |
| `HuaSideload/ClaudeFeature.swift`, `WatchDictation.swift`, `SpokenText.swift`, `AssistantIntent.swift` | phone side of the Mac link, dictation through the watch, Siri |
| `HuaSideload/HomeFeature.swift`, `HomeAssistantClient.swift`, `HomeCatalog.swift` | phone side of Home |
| `HuaSideload/WeatherFeature.swift`, `WatchWeather.swift` | weather packets for the watch |
| `claude-link/` | the helper that runs on the Mac |
| `tools/watchface.py`, `make-classic-face.py`, `make-lcd-face.py` | watch face maker |
| `tools/check-watch-bundle.js` | checks a compiled watch app before it goes to the watch |

For an app of your own start with the [step-by-step guide](CUSTOM-APPS.md) ([Türkçe](CUSTOM-APPS.tr.md)).

First set up the upstream project: the iPhone app ([README](../README.md#3-install-the-iphone-app-and-pair-the-watch)) and watch app
signing ([developer guide, 2.1](DEVELOPMENT.md#21-huawei-developer-account-and-signing-once)). Each watch app needs its **own package name and
debug profile** from AppGallery Connect.

## 1. Mac link: Claude Code on the wrist

Shows your Claude Code chats on the watch (waiting, running, done), a short summary of one, and lets you:

- **approve or refuse one step** Claude Code is asking about;
- tell a chat to continue, run its tests, stop, or say something to it by voice;
- ask the voice assistant (section 3).

### Security model

Read this before you use it: the helper can start Claude Code on your Mac.

- **Transport:** TLS 1.2 with a pre-shared key. The helper announces itself on the local network with Bonjour; it does not limit itself to one network interface, so do not forward its port. Without the key the handshake fails.
- **Approvals are signed.** The iPhone keeps a P-256 signing key. The Mac only stores the public half, so having the pre-shared key alone is
  not enough to approve anything. The signature covers the exact text the watch showed. The first phone that pairs stays; to change it, delete `phone.pub`.
- **One yes, one step.** An approval never becomes a standing permission.
- **An allow list, not a block list** (`claude-link/approval.swift`). Only plain, readable steps are offered on the watch. Deleting, publishing,
  `git push`, anything that looks like a credential, and every unknown command stay on the Mac.
- **No answer changes nothing:** the normal prompt on the Mac remains.
- **Spoken text is shown first** and is sent only after you press Send. Siri has no such step.
- **Spoken commands run in a fork of the chat** with the default permission mode and nobody there to approve, so risky steps are refused and reported.
- No audio is stored. Apple's speech recognition turns speech into text, on the iPhone where the language supports it, otherwise on Apple's servers.
- **What Claude gets to see:** the assistant sends your question, the names and states of your Home Assistant devices, the weather and the last few exchanges to Claude through Claude Code.

This is a hobby project and has had no outside security review.

### Setup

1. **Package name:** replace `com.example.huasideload.maclink` in `watch-apps/mac-link/entry/src/main/config.json` and in `HuaSideload/ClaudeFeature.swift`.
2. **Key** (64 hex characters, the same for both sides; `signing/` is ignored by git). Never publish it, nor an iPhone build that contains it:
   ```bash
   mkdir -p ~/Library/Application\ Support/ClaudeSaat && chmod 700 ~/Library/Application\ Support/ClaudeSaat
   (umask 077; openssl rand -hex 32 > signing/claude-link.key; cp signing/claude-link.key ~/Library/Application\ Support/ClaudeSaat/link.key)
   ```
3. **Helper:** it expects the Claude Code CLI at `~/.local/bin/claude` (change it at the top of `main.swift`).
   ```bash
   swiftc -O claude-link/*.swift -o ~/Library/Application\ Support/ClaudeSaat/claude-saat
   mkdir -p ~/.claude/hooks && cp claude-link/saat_durum.py ~/.claude/hooks/
   sed "s#/Users/YOU#$HOME#g" claude-link/com.example.claude-saat.plist > ~/Library/LaunchAgents/com.example.claude-saat.plist
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.example.claude-saat.plist
   ```
4. **Hooks:** merge these into `~/.claude/settings.json`. Keep the hooks you already have.
   ```json
   {
     "hooks": {
       "UserPromptSubmit": [{"hooks": [{"type": "command", "command": "python3 -I ~/.claude/hooks/saat_durum.py", "timeout": 10}]}],
       "Notification": [{"hooks": [{"type": "command", "command": "python3 -I ~/.claude/hooks/saat_durum.py", "timeout": 10}]}],
       "Stop": [{"hooks": [{"type": "command", "command": "python3 -I ~/.claude/hooks/saat_durum.py", "timeout": 10}]}],
       "PermissionRequest": [{"hooks": [{"type": "command", "command": "\"$HOME/Library/Application Support/ClaudeSaat/claude-saat\" --hook", "timeout": 600}]}]
     }
   }
   ```
5. **Build and install** the watch app, then the iPhone app, so that the key and the `.bin` are bundled:
   ```bash
   tools/build-watch-app.sh watch-apps/mac-link && ./generate.sh
   ```
6. On the **Features** tab tap **Test the Mac connection**.

To remove it: `launchctl bootout gui/$(id -u)/com.example.claude-saat`, then delete the plist, the hooks and the `ClaudeSaat` folder.

## 2. Home: Home Assistant on the wrist

Lights with a colour wheel, covers, heating, media players, remotes, scenes, scripts, timers and settings, read from your own
Home Assistant. Colours are shown as colours, percentages follow the crown, and the last screens are cached so that the app opens at once.

**Locks and alarms are left out on purpose:** the watch cannot tell who is wearing it.

1. Replace `com.example.huasideload.home` in `watch-apps/home/entry/src/main/config.json` and in `HuaSideload/HomeFeature.swift`, then build it like above.
2. In Home Assistant: your profile → Security → **Long-lived access tokens** → create one.
3. In the iPhone app's **Features** tab enter the address (default `http://homeassistant.local:8123`) and paste the token. It is stored in the iPhone's
   Keychain and never sent to the watch. Plain `http` is allowed for the local network only; use `https` if others share your network.

**Tied to the author's home:** `HomeCatalog.swift` has a panel for an RF hub (`remote.rf_hub`), a projector and one RF lamp. They stay hidden unless you have an
entity with that id. The lamp's radio address is blanked out (`radio()`); adapt or delete these parts.

## 3. Voice assistant and Siri

Ask on the watch ("turn the living room light off", "will it rain tomorrow?", "remind me in ten minutes"). The watch's microphone is reached through a
call, the iPhone writes the text down, and Claude Code on the Mac turns it into **one of the actions the Home app itself offers**.
The model never calls Home Assistant directly: it returns an id and an action, and the iPhone checks both against its own list.
After a web search no home action is run, so a web page cannot switch anything in your home.

The same assistant works with Siri through an App Intent (*"Asistana sor"*), only at home and while the Mac is on.

## 4. Weather, sunrise and sunset

`WatchWeather.swift` builds the packets, `WeatherFeature.swift` fills them from Home Assistant (the first `weather.*` entity, `zone.home`, `sun.sun`).

What we found on the GT 3, which refused every forecast with `0x1C139` at first:

- The forecast (service `0x0F`, command `0x08`) was accepted only with **exactly 24 hours and 8 days**. Other counts were refused, whatever fields were in them.
- A source with fewer days is no problem: fill the rest up as "unknown".
- Success is `0x186A0`.
- We send the position first (service `0x18`, command `0x07`, two little-endian doubles). It is accepted; whether it is required is not known.

## 5. Watch faces made with code

| <img src="gt3/face-altin.png" width="200" alt="Altin Klasik"> | <img src="gt3/face-yesil.png" width="200" alt="Yesil Klasik"> | <img src="gt3/face-lcd.png" width="200" alt="Retro LCD"> |
|:---:|:---:|:---:|
| Altın Klasik | Yeşil Klasik | Retro LCD |

These are the previews the tool renders, not photos of the watch. The font and wording of the sleep time are a guess in them. Faces need no developer account and no signature. The finished ones are in `WatchFaces/`.

```bash
pip3 install pillow
python3 tools/make-classic-face.py build/preview      # gold and green
python3 tools/make-lcd-face.py build/preview/lcd
```

Both write the `.hwt` into `WatchFaces/` and previews into the folder you name. `tools/watchface.py` holds the format: pictures, layers, widgets, always-on part.

A text layer is layer kind 0, protobuf field 3: box (1), colour (2), font (3), alignment (4), value (5), always-on mode (7). It has to sit in a widget. We learned
it from the notes of [huawei-band-watchface](https://github.com/WZY032013/huawei-band-watchface). Fonts 146, 163 and 127 all show on the GT 3.

Value codes, with how sure we are:

| Code | Shows | Status |
|---|---|---|
| 0, 2, 4, 9, 53, 59–62 | steps, heart rate, temperature, battery, weather, digits of the time | used in the faces here |
| 135–138 | digits of the time of the next sunrise or sunset | **work on the GT 3**, once it has a forecast (section 4) |
| 119 | picture for sunrise or sunset | the GT 3 fills it; which number means which is still open, so the faces use one neutral picture |
| 142 | last night's sleep | **works on the GT 3 as a text layer only** (the watch writes it in its own font). With pictures of digits the place stays empty |
| 542 | sweeping seconds of newer engines | **does not work on the GT 3**: the hand stands still |

## 6. Lessons for watch app developers

In addition to [section 3 of the developer guide](DEVELOPMENT.md#3-things-to-know-when-writing-watch-apps):

- **103 between 60 % and 70 %** means the watch could not turn your JavaScript into bytecode. The SDK's own `jerry-snapshot` refuses the same things, so
  `build-watch-app.sh` now asks it first. Two real causes: a regular expression literal, and a script too big to convert.
- **The heap is about 48 KB.** Comments, long names and even webpack's module paths count. The build now minifies them away.
- Never pass `--compress` to terser: it changes the value the script evaluates to, and the page stays black. `tools/check-watch-bundle.js` tests for that.
- After a 103 the watch's list still shows the older build, which looks like success.
- **Show the cached screen first**, then refresh. A Bluetooth round trip on every page made the app feel broken.
- Build long lists in steps; otherwise the first frame waits for the last row.

## 7. Testing from a Mac

A debug build started from the Mac reads these environment variables (`xcrun devicectl device process launch --console --environment-variables '{"…": "…"}'`):

| Variable | Does |
|---|---|
| `HUASIDELOAD_FACE` | installs bundled faces, `"Name;Other name"` |
| `HUASIDELOAD_APP` | installs a bundled watch app by file name |
| `HUASIDELOAD_ACTIVATE` | makes an installed face the active one, `"<number>_<version>"` |
| `HUASIDELOAD_FACELIST` | `list` prints the faces; `"<number>;<number>"` **deletes** exactly these, never the active or a built-in one |
| `HUASIDELOAD_FORECAST` | tries different forms of the forecast and logs the answers |

A `.hwt` or `.bin` copied into the app's `tmp` folder is taken before the bundled one, so a try needs no new iPhone build.

```bash
swift test
```

## Known limits

- With a free Apple ID the iPhone app has to be installed again every 7 days.
- Swiping the app away in the app switcher cuts the watch off until you open it.
- The Mac link and the assistant work only while the Mac is awake and on the same network.
- Watch apps are signed for one developer's watches, so no ready-made `.bin` files are offered here.
- Watch texts are Turkish; there is no language switch in the two watch apps yet.

## Licence

AGPL-3.0, like the original, because the protocol is ported from Gadgetbridge.
