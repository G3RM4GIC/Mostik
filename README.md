# Mostik – live translation, offline first

Mostik (Russian for "little bridge") listens, writes along, translates and speaks, by default German ↔ Russian. After the language packs are installed it works without internet. SwiftUI, iOS 18 or later, iPhone and iPad, no third-party code.

**Status:** the source is complete, but it was written without access to Xcode, so it has never been compiled. Expect to fix a few compiler messages on the first build, and test on a real iPhone before you submit.

---

## 1. Build it

You need:

- a Mac with **Xcode 26.4 or later** (Xcode 27 recommended; it needs a Mac with Apple silicon)
- an Apple Account in Xcode (a paid Apple Developer membership for the App Store)
- a **real iPhone or iPad**. Apple's Translation framework does not run in the Simulator, so there you only see the interface.

Steps:

1. Open `Config/Project.xcconfig` and change `APP_BUNDLE_ID` to an identifier of your own. Enter your `DEVELOPMENT_TEAM`, or pick the team in Xcode under *Signing & Capabilities* for the targets **Mostik** and **MostikWidgets**.
2. Open `Mostik.xcodeproj`, select the scheme **Mostik** and your iPhone, press **Run**.
3. In the app: choose the languages, allow microphone and speech recognition, download the packs.

If Xcode cannot register the App Group, remove the *App Groups* capability from both targets. Everything keeps working; only the widgets then show the default languages.

**No Mac at hand?** Upload the folder to a GitHub repository. The included workflow (`.github/workflows/build.yml`) builds the app and runs the tests on GitHub's Macs and lists every compiler message in its summary. For installing on an iPhone and for the App Store the app has to be signed, which needs Xcode or a service such as Xcode Cloud.

Tests: **Product > Test** (⌘U). They cover the text rules, glossary, pause detection, speaker labels, settings and phrasebook.

## 2. Which recogniser and translator runs where

| | iOS 18 | iOS 26 and later |
|---|---|---|
| Speech recognition | `SFSpeechRecognizer`, on the device if the dictation language is installed | `SpeechAnalyzer`: the conversation model where Apple offers it (German), otherwise the dictation model (Russian). The app downloads both itself |
| Translation | Apple Translation through an invisible view | Apple Translation directly; from iOS 26.4 also with protected words and the high-quality strategy |
| Fallback | built-in phrasebook with 98 fixed sentences | the same |

## 3. Where to find things

```
Config/      bundle ID, team, version, Info.plists, entitlements
App/
  Models/      languages, settings, database
  Services/    Audio, Speech, Text, Translation, Voice, History, Sharing, System
  ViewModels/  LiveSession (the heart of the app), CameraTranslator
  Views/       Live, Camera, Phrases, History, Settings, Onboarding
  Intents/     Siri and Shortcuts
  Resources/   texts (en, de, ru), phrasebook, icon
Shared/      code for app and widgets, privacy manifest
Widgets/     Home Screen, Lock Screen, Control Center, Live Activity
Watch/, WatchWidgets/   optional Apple Watch app and complication
Tests/       unit tests
AppStore/    store texts, review notes, privacy policy template
```

A sentence travels like this: `SpeechPipeline` (microphone, filter, pauses) → one or two `SpeechEngine`s → `LanguageArbiter` (which language was it?) → `TextCleaner` (fillers, punctuation) → `TranslationService` (corrections, glossary, names, Sie/du) → `HistoryStore` and the views.

## 4. Add a language

Usually nothing to do: languages that Apple adds to iOS appear by themselves (`LanguageCatalog`). Optional extras:

- a certain accent for listening and speaking: one line in `Language.known` (`App/Models/Language.swift`)
- filler words: `TextCleaner.fillerPatterns`
- phrases: add the language code to every entry in `App/Resources/StarterPhrases.json`
- formal and informal address: a rule set like `GermanFormality` in `FormalityAdjuster.swift`
- Shortcuts app: a case in `ShortcutLanguage`
- interface language: add it in Xcode under *Project > Info > Localizations* and translate the string catalogs

## 5. API keys (optional)

The app needs none. For better quality online, DeepL can be switched on:

- **Your own use or testing:** enter a DeepL key in the app under *Settings > Translation > Cloud translation*. It is stored in the keychain.
- **For all users:** never put a key into the app, because anybody can extract it. Run a small server that adds the key and forwards the request, and set `CLOUD_PROXY_URL` in `Config/Project.xcconfig`.
- **Another provider:** change `makeRequest` and `Answer` in `CloudTranslator.swift`.

## 6. Use your own offline model

`TranslationService.translate` falls back to `Phrasebook` when no Apple pack is installed. A Core ML model can be plugged in at the same place: write a type with the same `translate(_:from:to:)` method and call it before the phrasebook. No model is included, because it would make the download much larger and models come with their own licences.

## 7. Apple Watch (optional)

While the app listens, its status already appears in the Smart Stack of the watch through the Live Activity. For a real complication there is a small watch app in the project. It is switched off, because Xcode would otherwise demand the watchOS download.

1. Install watchOS in *Xcode > Settings > Components*.
2. Target **Mostik** > *Build Phases* > *Target Dependencies*: add **MostikWatch**.
3. In the same place add a *Copy Files* phase: destination *Products Directory*, subpath `$(CONTENTS_FOLDER_PATH)/Watch`, file `MostikWatch.app`.
4. Set the team for **MostikWatch** and **MostikWatchWidgets**.

## 8. Submit to the App Store

1. Check that the name is free, and change `APP_DISPLAY_NAME` if necessary. The URL scheme `mostik` and the icon may stay.
2. Fill in the placeholders in `AppStore/PrivacyPolicy.md` and publish it on a web page. Apple requires the link.
3. Create the app in App Store Connect with your bundle ID. Texts are in `AppStore/StoreTexts.md`, answers for the review in `AppStore/ReviewNotes.md`.
4. Take screenshots on your device in light and dark mode.
5. *Product > Archive*, then *Distribute App*. Raise `CURRENT_PROJECT_VERSION` for every upload.

Apple only accepts builds made with a recent SDK. Since 28 April 2026 that is iOS 26, from April 2027 iOS 27.

## 9. Known limits

- **Automatic language detection** listens with two recognisers at once. If the device refuses the second one, the app says so and listens for one language; one tap switches.
- **Speaker labels** are an estimate from the pitch and sound of a voice. iOS has no public interface for this.
- **Sie/du and вы/ты** offline follow grammar rules and word lists. Ambiguous sentences stay as they are.
- **Pack sizes** cannot be shown or chosen; Apple's frameworks do not reveal them.
- **Browser page:** unencrypted and only in the same network, with a random address. It works while the app is open.
- **Alternatives** come from Apple's different models, a detour through English and other forms of address, so sometimes there are none.
- **iOS 18:** the dictation languages have to be added once in the iOS settings.
