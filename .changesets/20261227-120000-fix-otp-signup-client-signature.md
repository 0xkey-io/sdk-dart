---
title: "Sign OTP sign-ups in the form the service accepts"
date: "2026-12-27"
packages:
  zeroxkey_http: "patch"
  zeroxkey_core: "patch"
  zeroxkey_sdk_flutter: "patch"
---

Creating an account with an email code failed: the client signature named the
new account's details `signupV2`, and the service reads them as `signup`, so it
refused the request after the code had been used. The signed message is now the
same, byte for byte, as that of the JavaScript SDK.

`v1TokenUsage.signupV2` in `zeroxkey_http` is renamed to `signup`.
