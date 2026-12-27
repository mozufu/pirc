# 25 Notifications on Android without another app

Status: ready-for-agent

Blocked by: 24

Decision: P95. The app brings a distributor (UnifiedPush `embedded-fcm-distributor`,
Apache 2.0) that uses Google's service with the Gateway's own VAPID keys (P74), so no
project account and no relay of pirc is needed. ntfy and other distributors can still be
chosen.

## 1. The user has to install a distributor first

**Want.** First a small trial on the owner's phone: does it register, does a message
arrive with the app closed, in Doze and after a restart, and what happens without Play
services. Its result goes into the comments. Then it becomes the default: turning
notifications on needs one tap. Without Play services the present choice of a
distributor appears, with an explanation. The page says which way is used and that
Google sees the time and size, not the text.

**Done when.** Kotlin tests for choosing, changing and losing the distributor; the
licence is in the notices; the APK grows by less than 1 MB or the owner is asked.

**Owner checks.** The trial, and a day of normal use.
