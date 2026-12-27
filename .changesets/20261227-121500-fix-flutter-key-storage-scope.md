---
title: "Security: stop deleting data the app keeps in secure storage. Upgrade from 0.1.1 and earlier"
date: "2026-12-27"
packages:
  zeroxkey_core: "patch"
  zeroxkey_sdk_flutter: "patch"
---

**If your app uses 0.1.1 or earlier, upgrade now.** Those versions can delete
data that your app, or another package in it, keeps with
`flutter_secure_storage`.

- **What happened:** the SDK kept its keys in the default storage of
  `flutter_secure_storage` and treated every entry there as its own. After each
  successful login, and after a failed login, sign-up or session refresh, it
  deleted all entries that were not the key of a session.
- **Who is affected:** apps that store anything with a default
  `FlutterSecureStorage()`. On iOS and macOS, entries under your own
  `accountName` were not affected.
- **What to do:** upgrade. The SDK cannot restore deleted entries, so check
  whether data your app needs is missing, such as tokens, PINs or backups.

Now the SDK lists and deletes only entries it created. They have their own
prefix and, on iOS and macOS, their own Keychain service. Users stay signed in:
the keys of stored sessions are moved on the first start. Older entries that
cannot be tied to a session are left alone.

Also changed:

- A failed email or SMS code, login or sign-up no longer deletes any key. The
  user can retry, and an active session keeps working.
- Logging in under a session key that is in use replaces that session. It used
  to remove the session and then fail.
