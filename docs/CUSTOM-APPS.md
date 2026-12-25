# Your own app on a Watch GT 3, with an iPhone

[Türkçe](CUSTOM-APPS.tr.md)

The short version of the road we took, from nothing to an app of our own running on a GT 3 paired with an iPhone. No Android phone, no AppGallery release.
The full reference is the original [developer guide](DEVELOPMENT.md); this page is the order to do things in, plus what cost us time.

**How it works:** you write a small HarmonyOS *lite* app in JavaScript, sign it with a free debug profile from Huawei that names **your** watch, bundle it into the
HuaSideload iPhone app, and that app sends it to the watch over Bluetooth. A signed `.bin` runs only on the watches in its profile, so everybody builds their own.

## 1. Prepare the Mac

You need Xcode, a free Apple ID, a free Huawei developer account, the OpenHarmony SDK (API 9), Node.js **16** and Java 17
([where to get them](DEVELOPMENT.md#1-requirements)).

```bash
brew install xcodegen openjdk@17
export PATH="$(brew --prefix openjdk@17)/bin:$PATH"
export NODE16="$HOME/path/to/node16/bin/node"      # a newer Node stops with an error in createHash
```

## 2. Put HuaSideload on the iPhone and pair

1. Copy `Config/local.env.example` to `Config/local.env`; enter your Apple team ID and a bundle ID of your own.
2. `./generate.sh`, open `HuaSideload.xcodeproj`, run it on the iPhone. With a free Apple ID this lasts 7 days, then run it again.
3. Pair on the **Watch** tab. If the watch is set up with Huawei Health, leave **Send setup after pairing** off.
4. **Watch** tab → **Show identity** → **Copy UDID**.

## 3. Register the watch and the app with Huawei

Once: a key, a certificate and the watch. Per app: an app entry with its package name, and a **debug profile**.
Follow [developer guide, 2.1](DEVELOPMENT.md#21-huawei-developer-account-and-signing-once). Save the profile as `signing/profiles/<package name>.p7b`.

- One profile covers one package name. A second app needs a second profile.
- Our certificate and profiles were valid for one year.
- Nothing in `signing/` is committed. Keep the key and its password out of chats and screenshots.

## 4. Write the app

```bash
cp -R watch-apps/sample watch-apps/my-app
python3 tools/make-app-icon.py watch-apps/my-app 2A6FDB
```

Set `bundleName` in `watch-apps/my-app/entry/src/main/config.json` to the package name from step 3, and `app_name` in `resources/base/element/string.json` to `My App`.
Leave the splash page `pages/index` alone. A counter that also greets the phone, in `pages/main`:

`main.hml`
```html
<div class="container">
    <text class="title">{{count}}</text>
    <text class="reply">{{reply}}</text>
    <div class="button" onclick="add"><text class="label">+1</text></div>
    <div class="button" onclick="ask"><text class="label">Say hello</text></div>
</div>
```

`main.js`
```js
import bridge from '../../common/bridge.js';

export default {
    data: { count: 0, reply: '' },
    onInit() {
        var that = this;
        bridge.listen(function (message) { if (message.t === 'hello') { that.reply = message.s || ''; } });
        bridge.start();
    },
    onDestroy() { bridge.listen(null); },
    add() { this.count = this.count + 1; },
    ask() { bridge.send({ t: 'hello' }, function () {}); }
};
```

Working examples: [`watch-apps/sample`](../watch-apps/sample) (smallest), [`watch-apps/home`](../watch-apps/home) (lists, colour wheel, crown, cache) and
[`watch-apps/mac-link`](../watch-apps/mac-link) (messages, approval pages).

## 5. Build and install

```bash
tools/build-watch-app.sh watch-apps/my-app
python3 tools/check-watch-bin.py "WatchApps/My App.bin"
```

Then `./generate.sh` and run the iPhone app again; the app is listed under **Install → Watch apps**. Or copy the `.bin` to the iPhone and use **Install from Files (.bin)…**.
For every update raise `version.code` in `config.json`.

## 6. Let the phone do the heavy work

In this setup the watch app reaches the internet only through the iPhone. Write a `WatchFeature` ([2.4](DEVELOPMENT.md#24-talking-to-the-phone)): the watch sends a short
JSON message, the iPhone asks a server, reads the Keychain or listens to speech, and sends a short answer back. Keep keys and tokens on the phone.

## What cost us time

| What we saw | What it was |
|---|---|
| 103 right after 10 % | package name, profile or watch UDID do not match |
| 103 at about 60 % | the watch could not convert the script: a regular expression literal, or too much code for its roughly 48 KB heap. The build script now finds both |
| Black screen | the script was minified with `--compress`, or an unknown module was imported |
| Only the title shows | `if="{{x}}"` got a string; it needs a real `true` or `false` |
| An empty list | `list-item` had no fixed `height` (the likely cause; it was gone after we set one) |
| "No connection" | HuaSideload was swiped away on the iPhone; open it once |
| The old version still opens | the install ended with 103, or `version.code` was not raised |

Crown: a hidden `slider` or a `list` with `this.$refs.name.rotation({ focus: true })` receives it. See `watch-apps/home`.
