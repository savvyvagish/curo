# Spotify live test — September 23, 2026

This is a real run of the installed signed Curo, not the synthetic latency fixture.
The user explicitly authorized desktop control and a Spotify playlist test.
The requested playlist was `Curo Speed Test`, containing the currently loaded
track, “Trance (with Travis Scott & Young Thug)” by Metro Boomin. Playback was paused
and was not intentionally changed.

## Outcome: failed / incomplete

No playlist was created and no song was added. The first submission was dismissed
after about 0.56 seconds, before any model call; the cause was not established.
The second submission reached its first guidance, immediately reanalyzed without
a mouse click, retried, and ultimately entered a blocked state after one step.
The local conditional-plan fast path was not demonstrated in this workflow.

| Real measurement | Result |
|---|---:|
| Second submission | 20:01:46.946 IST |
| First target published | 20:02:09.376 IST |
| Submission to first target | 22.43 s |
| First vision response duration | 21.39 s |
| First ScreenCaptureKit capture (service log) | 81 ms |
| PNG encoding average, 3 frames | 46.58 ms |
| AX read average / p95, 15 reads across attempts | 22.82 / 115.49 ms |
| Verification average / p95, 9 checks | 13.17 / 33.16 ms |
| Stabilization average / p95, 6 waits | 776.83 / 1724.43 ms |
| Subsequent vision durations, including timeout retry | 64.23 s; 59.65 s |
| Observed HTTP attempts | 8 |
| Screenshots captured | 3 |
| Retry counter (network + stale-state retries) | 4 |
| Guidance steps presented | 1 |
| Successful test mouse clicks | 0 |
| Blocked state | 20:04:34.228 IST |
| Submission to blocked state | 167.28 s |

These wall times include real API variability. The complete 167.28-second interval
is a failed run, **not task completion time**. The test operator's inspection and
tool overhead are not a useful user-action-speed benchmark. No average successful
action-to-next-guidance latency can be computed because no mouse action succeeded.

## Evidence and interpretation

- The accepted first plan logged `semantic false`: it used vision fallback.
  Spotify's observed AX hierarchy exposed nested groups and window controls, with
  little useful content. This is evidence that the synthetic complete-tree benchmark
  did not represent this real Spotify screen; it does not establish the cause of
  every AX acquisition issue.
- Click observation stopped about 95 ms after starting, reporting **0 clicks**,
  and guidance changed to analyzing. A non-click observer event triggered progression.
  The exact notification/source is not recorded; do not attribute it conclusively
  to a particular app-focus or AX event without more instrumentation.
- Network error `-1001` occurred twice. Each timed-out attempt was retried once.
- Later model responses were not published as useful new guidance. The task ended
  blocked, with one recorded guidance step. Retry metrics include stale-state retries.
- macOS allowed earlier UI reads, command-bar text entry and keyboard shortcuts,
  but rejected the attempted coordinate click with
  `osascript is not allowed assistive access. (-25211)`. The click was **not** performed.
  The failed click must not be counted as a Spotify state transition.

## Cleanup and next investigation

The profiling process was stopped and Curo relaunched normally, idle. The temporary
screen image was removed; it was not committed. Playlist/library content was not
intentionally changed. Timing logs contain operational metadata, not screenshot
bytes or API keys. No product code was changed during this test.

The next engineering work should reproduce and identify the unsolicited observer
trigger, explain Spotify's inadequate semantic tree, and prevent repeated model
work for unchanged UI. The 52 ms synthetic continuation timing does **not** describe
the observed Spotify experience. Mouse-control permission must also be resolved
before a complete hands-on playlist test can be claimed.
