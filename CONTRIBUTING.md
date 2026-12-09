# Contributing

Thanks for helping. This guide explains how to set up the project and what to check before you open a pull request.

## Development setup

1. Install Flutter 3.50 or newer (stable) and the Android SDK. See [README.md](README.md#prerequisites).
2. Run `flutter pub get`.
3. Run `flutter run` on an Android device and finish the in-app **Setup guide**.

To understand how the pieces fit, read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) first.

## Code style

- Format with `dart format .` and keep the default 80-column style.
- `flutter analyze` must report **no issues**. The lints come from `analysis_options.yaml` (`flutter_lints`).
- Every public class, method and provider needs a `///` dartdoc comment in English that explains what it does, its parameters, and its return value where relevant.
- Kotlin code uses KDoc (`/** */`) and explains which Android APIs it calls and why.
- Inline comments explain **why**, not what. Comment non-obvious logic: interpolation edge cases, wake locks, provider cleanup.
- Keep `lib/domain/` free of Flutter, HTTP and storage imports. Add a new external dependency behind an interface in `domain/services` or `domain/repositories`.
- All user-facing strings, comments and documentation are in English.

## Branches and commits

- Branch from `main` with one of these prefixes: `feat/…`, `fix/…`, `docs/…`, `refactor/…`, `test/…` or `chore/…`.
- Write commit messages in the [Conventional Commits](https://www.conventionalcommits.org/) style:

  ```
  feat(routing): add GraphHopper engine
  fix(android): remove stale test providers on service restart
  docs: explain Xcode GPX playback
  ```

- Keep each commit focused on one change, and write the subject in the imperative mood, under 72 characters.

## Running tests

```bash
flutter test                                  # all tests
flutter test test/domain                      # pure Dart: geometry and engine
flutter test test/data                        # codecs, routing (MockClient)
flutter test test/presentation                # widget and controller tests
flutter test --coverage                       # writes coverage/lcov.info
```

New behavior needs tests:

- For the simulation algorithm, add tests in `test/domain/` and use a seeded `Random`.
- For anything that touches routing or HTTP, use `MockClient` from `package:http/testing.dart`.
- For screens and controllers, use the overrides in `test/helpers/fakes.dart`. They replace storage, routing, the platform channels and the background service.

Kotlin code is not covered by automated tests. Check it manually on a device running Android 14+, and on an older one if you can (see the PR checklist).

## Pull request checklist

- [ ] `dart format --set-exit-if-changed .` passes
- [ ] `flutter analyze` reports no issues
- [ ] `flutter test` passes, and new logic has tests
- [ ] Public APIs have dartdoc or KDoc comments
- [ ] Docs are updated (README, `docs/`) if behavior, setup or architecture changed
- [ ] `CHANGELOG.md` has an entry under **Unreleased**
- [ ] For Android changes: tested on a device, including screen-off for 5+ minutes and stopping from the notification. Test providers are gone after Stop: Google Maps shows the real location again.
- [ ] No API keys, personal data or real customer locations in code, tests or sample files
