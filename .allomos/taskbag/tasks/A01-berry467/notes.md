Tatakikun reads English words, Chinese pinyin and Japanese romaji from the same keystrokes and shows the candidates together.

Tatakikun 是一个 macOS 输入法，可以同时给出英文、中文和平假名、片假名与日文汉字候选。

## New in v0.6.19

- **The 单字 toggle works with the candidate list folded.** The single-character button now also sits in the folded candidate bar (the Mac bar and both phone keyboards), so you can turn 单字 on or off before expanding anything: with it on, the list stays filtered to single characters, and the chip shows its state compactly on Android and iOS.

## Fixed in v0.6.19

- **The 单字 button stays reachable when the filtered list shrinks to one row** (carried from v0.6.18): tapping it again turns the mode off and the full list comes back.

The Mac installer and the Android keyboard build are unchanged otherwise. See [v0.6.18](https://github.com/allomos/tatakikun/releases/tag/v0.6.18) for the previous release.

## Install

**Mac (Apple silicon and Intel)**. Download `Tatakikun-0.6.19.pkg` and open it. The package contains an ad-hoc-signed app. If macOS blocks the first open, use System Settings → Privacy & Security → **Open Anyway**. On the **Customize** page, select your language packs.

**Android (test build)**. Download `Tatakikun-0.6.19-android.apk` for an arm64 phone with Android 9 or later. Installing over a previously signed Tatakikun release keeps what it has learned. On the first install, open Tatakikun, enable it as a keyboard, and select it as your input method.

Mac installer SHA-256 (also in `Tatakikun-0.6.19.pkg.sha256`)
`6a364c1295b1064cb7e222055b099b8bdfcf5e09bb275b296139de570795ebd5`

Android APK SHA-256 (also in `Tatakikun-0.6.19-android.apk.sha256`)
`5c91e0d83558436008b8cc1d69794982809db8d5b3b0088e26f776a5e63e3bd3`

Tatakikun is MIT licensed. See each language pack's LICENSE.txt for its data licenses.