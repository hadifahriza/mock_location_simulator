# Security Policy

## Intended use

Mock Location Simulator is a **testing and development tool**. It is meant for:

- testing location-aware features in apps you build or are authorized to test;
- reproducing movement scenarios during QA;
- learning how Android location providers and routing work.

**Do not** use it to deceive third-party services in ways that break their terms of service. That includes faking check-ins, cheating in location-based games, manipulating ride-hailing or delivery platforms, or getting around geo-restrictions. Never use it to defeat location-based security, fraud or identity controls. This kind of misuse may be illegal where you live, and the maintainers will not help with it.

Android marks every mocked fix with `Location.isMock()`. This project will not add features that hide this flag or otherwise evade mock-location detection.

## Supported versions

| Version | Supported |
|---|---|
| 0.1.x | ✅ |

## Reporting a vulnerability

Please **don't open a public issue** for security problems.

1. Use the repository's private vulnerability reporting (GitHub: *Security → Report a vulnerability*), or contact the maintainers privately through the contact listed in the repository profile.
2. Include the affected version, the device and Android version, steps to reproduce, and the impact you expect.
3. You'll get an acknowledgement within **7 days**. After a fix is released, you'll be credited unless you'd rather not be.

Examples of issues in scope:

- test location providers left active after a simulation stops;
- API keys exposed outside the device's local storage;
- exported or imported files that can crash the app or run code;
- the foreground service or wake lock outliving a stopped simulation.

## Handling secrets

- Never commit API keys. The Google Directions key is entered in the app at runtime and stored only on the device.
- Sample routes in `examples/` use public landmarks, not anyone's real trips.
