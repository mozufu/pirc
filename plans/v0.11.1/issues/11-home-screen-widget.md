# 11 A widget for Android's home screen

Status: ready-for-agent

Blocked by: [m13 25](../../m13/issues/25-embedded-push.md)

Decision: P103.

## 1. Progress without opening the app

**Want.** One widget in two sizes: running Work with its present step, and the number of
things that need the user. A tap opens the place. It is refreshed by notifications and
at most every 30 minutes otherwise, shows its time, and has a setting that hides titles.

**Done when.** Kotlin tests for sizes, a lost connection and sign-out (then empty).
Goldens in both themes.

**Owner checks.** Two days on the phone, with the battery use.
