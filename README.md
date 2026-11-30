# DotBot

**Think, plan, do — with an AI agent that runs on your phone.**

DotBot combines three things:

1. **Think** — an AI chat to brainstorm. It can turn an idea into a task graph ("Make task"), write new skills ("Write skill") or plan and start a job right away ("Run now").
2. **Plan** — every job is a DAG: a **root** task, **node** tasks (which combine their subtasks) and **leaf** tasks (which do the work with skills). Edit, reorder, test and run single tasks, ask the AI to change the graph, and schedule jobs on a calendar.
3. **Do** — watch a run live on the graph: progress, per-task logs, outputs, pause/stop, and approval prompts for steps marked "Ask me before it runs".

**Skills** are what the agent can do. Prompt skills are plain-language instructions written by you or by the AI; built-in skills read web pages and save notes. Every AI-written skill is marked *untested* until you test it.

## AI

- **On-device** (private, free, offline) via [`flutter_edge_ai`](https://pub.dev/packages/flutter_edge_ai) (formerly `flutter_gemma`) with the LiteRT-LM engine: Gemma 4 E2B (2.6 GB) or Qwen3 0.6B, downloaded in the app.
- **Gemini, bring your own key** — paste a key from Google AI Studio in *Think › settings*. Stored in the phone's secure storage; calls go straight to Google.
- **Auto** uses Gemini when a key is set, otherwise the on-device model.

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

- Scheduled jobs run while the app is open (or the next time you open it); no background runs yet.
- On-device models are small: planning and JSON are much better with Gemini.
- The APK is signed with the debug key (fine for testing, not for the Play Store).
