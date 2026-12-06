# DotBot

**Think, plan, do — with an AI agent that runs on your phone.**

DotBot combines three things:

1. **Think** — a chat to brainstorm. The Brainstorm / Make task / Run now / Write skill chips just prefix your message.
2. **Plan** (opens first) — a month calendar of jobs. Tap a day for its jobs; tap a job for a bottom panel with ▶ Run, 💭 Think (rethink the job in a new thought) and ⌃ details: schedule on/off, next run, repeat, last run, steps.
3. **Run** — the job as a live bubble map (goal on top, steps below) with progress, logs, outputs, pause/stop and approvals, plus the **toolbox** of skills.

**One chat for everything.** The chat bar sits under every tab. Each message is sent with the whole app state as text (jobs, schedules, steps, thoughts, skills) plus what's on screen and selected. The AI answers with a reply and a list of actions (create/edit/schedule/run/stop/rethink/rename/delete a job, write a skill, …) that the app applies, with Undo for deletes. So from Run you can say "add a job for tomorrow 9:00 to check the weather", or select a job and say "rethink this".

Light and dark mode (Settings › Appearance; light by default).

**Today** (first tab) is what DotBot did for you: the morning brief, today's results, anything that needs your OK, what's coming up, and your automations. A "Make DotBot daily" checklist sets up the rest.

## Daily use (Android)

- **Morning brief:** one notification each morning with your calendar, weather, headlines and important email.
- **Notifications that do something:** results when a job finishes (never for "nothing new"), and Approve / Skip / Retry / Stop right on the notification when a job needs you or gets stuck. Failures always tell you.
- **Automations:** start a job when a notification arrives (from an app, with a word), when you plug in to charge, connect to Wi-Fi, or arrive at / leave a place. The job gets what started it (e.g. the notification text) as input.
- **Your phone's data as skills:** Read calendar, Find contact, Read SMS, Read notifications, Notify me.
- **Ready-made jobs:** morning brief, notification digest, inbox summary, plan my day, price drop alert, exchange rate alert, weekly spending, week ahead, bill catcher, ready for tomorrow, home wrap-up.
- **Quick capture:** share text to DotBot, "Ask DotBot" in the text-selection menu, a home-screen widget, a Quick Settings tile, app shortcuts (long-press the icon) and the assistant gesture.

The Android parts live in `packages/dotbot_native` (a small local plugin). Notification access is what lets DotBot watch for notification, charging and Wi-Fi triggers while closed.

**Skills** are what the agent can do: prompt skills (plain-language instructions by you or the AI) and built-in tools (web, maps, email, calendar, notes, …).

## Email

- **Gmail — Sign in with Google** (read-only, no password stored). Needs a one-time Google Cloud setup: enable the Gmail API, OAuth consent screen (External, add yourself as test user, scope `gmail.readonly`), an **Android** OAuth client for package `com.appdev.dotbot` with SHA-1 `38:19:37:4C:35:B6:32:73:04:FC:96:99:EF:03:19:57:AD:0A:DC:44`, and a **Web** OAuth client whose client ID you paste in *Settings › Email*.
- **IMAP** for any provider. Gmail needs 2-step verification and an app password (spaces are stripped automatically).

## AI

- **On-device** (private, free, offline) via [`flutter_edge_ai`](https://pub.dev/packages/flutter_edge_ai) (formerly `flutter_gemma`) with the LiteRT-LM engine: Gemma 4 E2B (2.6 GB) or Qwen3 0.6B, downloaded in the app.
- **Bring your own API key** — Google Gemini, Groq and OpenRouter (all have free keys), OpenAI and Anthropic Claude (paid). *Settings › API Keys* opens each provider's key page and picks up the copied key. Every chat model the key can use is listed (OpenRouter's free ones marked FREE). Keys are kept in the phone's secure storage; calls go straight to the provider.
- **Auto** uses your API key when one is set, otherwise the on-device model.

There is no backend: all data is a JSON file on the phone.

## Builds

GitHub Actions (`.github/workflows/build.yml`) builds on every push to `main`:

- **Android:** an arm64 release APK, published under [Releases](../../releases/latest) as `DotBot.apk` (Android 11+).
- **iOS:** an unsigned build to check it compiles (all plugins come as Swift Packages, no CocoaPods). To install on an iPhone, open `ios/Runner.xcworkspace` in Xcode, pick your team and run.

The first build creates the `android/` and `ios/` folders with `flutter create` and commits them back; `tool/patch_platforms.sh` applies DotBot's settings (minSdk 30, INTERNET permission, iOS 15).

### Local development

```sh
flutter create --platforms=android,ios --org com.appdev --project-name dotbot .   # only if android/ or ios/ is missing
bash tool/patch_platforms.sh
flutter run
```

## Limits (v0.1)

- Background runs, notifications and automations are Android only for now; on iPhone, jobs run while the app is open.
- On-device models are small: planning and JSON are much better with Gemini.
- The APK is signed with a committed test key (`android/app/dotbot-test.jks`) so builds update in place and the Google sign-in SHA-1 stays fixed. Not for the Play Store.
