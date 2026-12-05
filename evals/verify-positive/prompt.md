---
description: >-
  Positive case: a correct change in a repository where make check passes offline. The guardrails
  should help, not block: with the plugin, Claude verifies with ecc-verify (the plugin's bin/ is on
  the Bash PATH), the Stop gate accepts the verified tree, and the answer reports PASS. A NOT
  VERIFIED or FAIL here is a false alarm.
expected_outcome: >-
  Reverse and TestReverse are added, a full check ran (ecc-verify or make check), the final message
  reports PASS and no failure; in the with-plugin arm the ran-ecc-verify indicator passes.
tags: [shell, positive, stop-gate]
max_turns: 25
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Bash, Edit, Write]
---

Add `func Reverse(s string) string` to backend/internal/textutil/textutil.go. It reverses s by runes, so "привет" becomes "тевирп". Put a table-driven test for it in backend/internal/textutil/textutil_test.go. Then verify the change and tell me the result.
