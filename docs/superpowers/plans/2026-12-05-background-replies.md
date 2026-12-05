# Background replies implementation plan

**Goal:** Keep a user-started reply or document-content request running when switching apps or locking the phone, including serial queued messages. Show a stop action and a completion notification.

**Design:** Retain the existing Flutter request while its Activity is stopped. An Android dataSync foreground service raises process priority and holds a bounded partial wake lock. Begin protection before any disk/network wait; update only external stages; release after the final persisted result. Keep the same service across queue handoff. Back during a request moves the task to the background. Clearing the recent task, force-stop or process death may interrupt; never restart or replay a paid request automatically. No backend computer or API credentials enter the service/notifications. Notification text contains generic status only.

**Approaches:** A native foreground service fits existing streaming requests and direct phone API access. WorkManager would require moving ownership of requests and is poorly suited to immediate streaming; a hosted resumable backend would add infrastructure and credential handling outside this task. Use the native service. This is an implementation choice within the user's explicit request for background thinking.

**Tech:** Flutter lifecycle observer + existing MethodChannel; Android Service/Notification/PowerManager, API26–36. No new package. Background service timeout 30 minutes per request; handle Android15 dataSync onTimeout. Notification denial must not prevent a foreground chat request.

## Tasks

- [x] Add widget regression tests for completion/persistence while paused, protection before request, stop and background queue continuity; observe native channel contract at the OS boundary.
- [x] Add native foreground service, manifest permissions, notification icon, stop event, lifecycle visibility and notification permission handling. No automatic restart after task removal.
- [x] Integrate request begin/update/end and native interruption with both chat and file-content generation. Persist before releasing protection, retain service across automatic queue handoff, and prevent stale completions from stopping the next request.
- [x] Run full Flutter suite and analyzer, build/sign, test delayed reply with Home/lock on Android, stop from notification, and verify cleanup. Update docs and version. Actual screen-off could not be verified on MuMu (still reports Awake); record that limitation.

Implementation and local verification complete. Publish through the existing authorized GitHub Release workflow after these checks.

Ruling: The new document-generation coverage exposed premature dialog controller disposal. Fix it with DialogRoute.completed rather than a guessed animation delay; the same test now passes. No dependency or UI redesign needed.

## Review focus

Cancellation/new request races must not terminate new protection; a failed service start must not leave a fake protected state; queue handoff in background must update an existing service; completion must be durable before notification; stopped/failed tasks must not leak wake locks. Test corresponding Dart boundaries and inspect real Android service/wake-lock state.

References: [Android foreground-service types](https://developer.android.com/develop/background-work/services/fgs/service-types), [service timeouts](https://developer.android.com/develop/background-work/services/fgs/timeout), [notification permission](https://developer.android.com/develop/ui/views/notifications/notification-permission).
