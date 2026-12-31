# Notes for App Review and App Store Connect

## Review notes (copy into App Store Connect)

> The app translates live speech between two languages, by default German and Russian. No account is needed.
>
> How to test: on the first start choose the languages, allow microphone and speech recognition, and download the packs. Tap the microphone and speak German or Russian. Please use a real device, because Apple's Translation framework does not run in the Simulator.
>
> Background audio: the app keeps listening in the background only if the user switches on "Keep listening in the background" (Settings > Battery and background, off by default). This is meant for long meetings. A Live Activity shows that the app is listening and has a stop button. Audio is transcribed live and never saved.
>
> Local network: used only when the user opens Share and starts "Follow in a browser" (a small local web page, opened with a QR code) or "Second device" (Multipeer Connectivity).
>
> Cloud translation: optional, off by default. The user must enter a DeepL key and agree to a dialog that explains what is sent. All other translation runs on the device.

## App Privacy

With the project as it is, nothing reaches you as the developer, and the app contains no analytics or advertising code. "Data Not Collected" should therefore fit, but you are the one who confirms it to Apple.

If you set `CLOUD_PROXY_URL`, texts pass through your server. Then declare *User Content > Other User Content* for *App Functionality*, and update `Shared/PrivacyInfo.xcprivacy` and the privacy policy.

## Other questions

| Question | Answer |
|---|---|
| Category | Utilities or Travel, second choice Productivity |
| Export compliance | Already answered in the app: only encryption that is part of iOS or exempt |
| Advertising identifier | No |
| Content rights | No third-party content |
| Age rating | No sensitive content. The app does not show content of other users from the internet |
| Trader status (EU) | You decide. If you earn money with the app, you are usually a trader and your address is shown |

## Before you press Submit

- [ ] Tested on a real iPhone with airplane mode on
- [ ] Privacy policy published, link entered
- [ ] Support link entered
- [ ] Screenshots for iPhone and iPad
- [ ] Name is free and does not infringe a trademark
- [ ] A native speaker has read the German and Russian texts
