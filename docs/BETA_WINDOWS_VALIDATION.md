# FedoraWin pre-beta Windows 11 validation gates

**Status: NOT YET APPROVED FOR BETA.** CI success proves only the checks that
actually ran. Every manual gate below must be recorded as PASS on an
unmodified Windows 11 environment; FAIL, BLOCKED, or NOT RUN is not a pass.

This is a release checklist, not evidence of completed testing. Do not
publish a beta archive or label FedoraWin beta until the release owner
reviews real executable captures, logs, and this matrix.

## Environments and evidence

Use an isolated Windows 11 VM or spare PC first; take a snapshot before running
the executable. Test at least one **unmodified Windows 11** installation for
release sign-off. Tiny11/Nano11 may be useful for exploratory smoke tests but
cannot establish compatibility with ordinary Windows 11. A remote VM is suitable
for window, Explorer, and shell checks; physical-device results are required
for hardware Bluetooth, Wi-Fi, brightness, GPU/DPI, sleep/resume and monitors.

Record for each session:

- Commit SHA, CI run URL, executable SHA-256, Windows build and edition
- Test environment (VM or physical hardware), monitor resolutions/scales and GPU
- Baseline Explorer PIDs, whether the Windows taskbar is initially visible,
  FedoraWin's process-tree memory measurements, and cleanup outcome
- A PASS / FAIL / BLOCKED / NOT RUN result for each case, with timestamped
  real screenshots or screen recordings where they demonstrate the behavior
- Reproduction steps and logs for failures; never substitute UI mockups
  or Linux/Wine/OnWorks captures for genuine Windows 11 runtime evidence

CI evidence to review before the manual run: Windows CI (unit/contract/compile/
release build, force-kill frame recovery, taskbar recovery, Explorer restart,
memory budget and executable captures), native Adwaita proof, and disposable
native frame attach/detach proof. CI artifacts are not release approval.

The native GTK4/libadwaita and disposable Win32 frame proof workflows are
required on **every** pull request and every push to the native development
branch, including Rust-only and documentation changes. Path filters must not
silently skip these independent Windows checks. A skipped, missing, or failing
proof cannot be counted as a passing validation gate. Successful CI still does
not replace any of the fourteen interactive Windows 11 manual tests.

## Manual gate matrix

| ID | Gate | Required result | Result |
| --- | --- | --- | --- |
| W11-01 | Startup and clean shutdown | Explorer stays running; panel starts, exits and returns Windows taskbar visibility to baseline | NOT RUN |
| W11-02 | Forced termination | End FedoraWin in Task Manager; independent guardians restore real taskbar and original DWM attributes without restarting Explorer | NOT RUN |
| W11-03 | Explorer restart | While FedoraWin runs, restart Explorer once; new taskbar HWNDs are managed and restored on FedoraWin exit; no shell replacement | NOT RUN |
| W11-04 | Windows-owned caption | Standard Win32 apps retain native minimize/maximize/close, caption drag, double-click, Alt+Space, resizing and keyboard accessibility | NOT RUN |
| W11-05 | Snap behavior | Win+Arrow, Snap Layouts, snapped maximized geometry, and taskbar/panel reserved work area behave correctly | NOT RUN |
| W11-06 | Exclusion and rollback | A user exclusion immediately restores an affected app; it stays excluded on restart; unreadable exclusion policies fail closed | NOT RUN |
| W11-07 | Custom and protected apps | Chromium/Firefox, GTK/Qt custom frames, system/security windows and Explorer shell surfaces are not incorrectly restyled | NOT RUN |
| W11-08 | Activities and workspaces | Open/close Activities, switch actual desktops, move/focus windows and use the launcher; state remains synchronized across focus failures | NOT RUN |
| W11-09 | Panel and popovers | Activities/date menu/Quick Settings are interactive and mutually consistent, including clock/calendar/notification updates | NOT RUN |
| W11-10 | Hardware Quick Settings | Audio, Wi-Fi, Bluetooth and brightness are backed by real device state where supported; unsupported controls show unavailable rather than a fake success | NOT RUN |
| W11-11 | DPI and displays | 100%/150%/200% scale, secondary monitor, display disconnect/reconnect and mixed DPI do not strand overlays or taskbar restoration | NOT RUN |
| W11-12 | Theme and lifecycle | Dark/light/System switches, sleep/resume, lock/unlock and app relaunch preserve native Windows behavior and leave no stale styles | NOT RUN |
| W11-13 | Memory and stress | Whole FedoraWin process tree stays strictly below 300 MiB (314,572,800 bytes) sampled working-set ceiling, with no growing handle/process leak during extended interaction | NOT RUN |
| W11-14 | Portable GTK/libadwaita | Fresh Windows test environment launches packaged FedoraWin-owned native preferences without assuming MSYS2 is installed | NOT RUN |

## Procedure and safety invariants

1. Capture baseline taskbar visibility and Explorer process IDs:
   `Get-Process explorer | Select-Object Id, ProcessName, StartTime`.
   Do not run tests on the main working desktop without a snapshot or restore plan.
2. Launch the **actual CI-built executable** with its corresponding captured
   commit SHA. Do not install kernel hooks, replace Explorer, patch System32/
   uxtheme, disable Windows Update, or add a driver/service for these tests.
3. Use a disposable standard-frame Win32 window for frame interaction before
   testing more applications. Confirm native Windows still owns caption input
   and system actions. Compare the same HWND's DWM state before/after OFF.
   For a controlled owner-change regression, have the test app set a different
   caption/text DWM color after FedoraWin's last write, then exclude it or
   switch FedoraWin OFF before the next watcher tick. The app's newer value
   must survive; unchanged FedoraWin-written colors must return to baseline.
   Record timing and actual attribute values, not just screenshots.
4. Record a real video of Task Manager force termination and recovery, and
   verify the *same baseline Explorer process* remained alive. On failure,
   restore a VM snapshot; do not claim recovery based on a screenshot alone.
5. For independent window/desktop testing, avoid making the test depend on
   working third-party cross-process injection: that frame engine is only an
   RFC, not a current implemented FedoraWin feature.
6. Run the hardware controls on an actual laptop when possible. Remote Desktop
   redirection may not expose Wi-Fi, Bluetooth, brightness or display behavior
   representative of local hardware.
7. Switch FedoraWin OFF and close it; verify original taskbar visibility,
   caption behavior, application content and window-state continuity. Preserve
   logs of any stranded HWND and block release until fixed.

## Activities action identity checks

Activities cards now carry the **enumerated** owning PID and process creation
timestamp as an opaque decimal string (avoiding JavaScript precision loss).
Focus and close must return that original snapshot identity. Missing, malformed,
unreadable, or changed process lifetimes fail closed; a recycled HWND cannot
silently acquire a new identity at click time. Both actions recheck identity
immediately before dispatch. This is best-effort, not an atomic HWND lease.

For **W11-08**, test a window disappearing between enumeration and click,
rapid close/reopen cycles, minimized activation, and an old card after a new
window reuses its handle. Verify no unrelated window is focused or closed.
Record the original card identity and error outcome in manual evidence.

Workspace moves now require a live, actionable Activities app window:
desktop/taskbar shell classes, hidden or owned tool windows, and FedoraWin
windows cannot initiate moves. Undo checks the same shell/tool/owner exclusions
and process lifetime but permits a now-cloaked app window on another desktop.
Test W11-08 by moving an ordinary File Explorer window (CabinetWClass) to
another workspace and undoing the move; confirm that primary/secondary
taskbars and desktop shell HWNDs cannot be moved even with a manually supplied
handle. These guards are best-effort HWND checks, not a substitute for
interactive Windows 11 verification or an atomic window-handle lease.

For **W11-08 undo ordering**, move app A from desktop 1 to desktop 2,
then app B from desktop 1 to desktop 2, then move app A again to desktop 3.
"Undo last" must restore **A** to desktop 1 first (not B, and not A's
intermediate desktop 2); the next undo must restore **B** to desktop 1.
Confirm that moving the same app multiple times does not create duplicate
undo records and that closing/recreating a window does not apply its stale
undo record to a new process lifetime. Rust tests cover journal ordering,
not real COM window moves; record a genuine Windows 11 video.

For **W11-08 Activities thumbnail lifetime**, open Activities with a
normal application window, close that app, and reopen new app windows while
refreshing the overview. Existing DWM thumbnail registrations must not be
reused for a different owning process lifetime, including when Windows
recycles an HWND. Verify real content, no obsolete previews, and cleanup after
Activities closes. The process-lifetime guard is best-effort and cannot prove
an atomic HWND lease or distinguish same-process same-lifetime reuse. Record
real interactive Windows 11 video; unit tests alone do not pass this gate.

For **W11-08 closed-window undo**, move app A and then app B to another
desktop, close B, and press Undo once. A must return directly to its original
desktop without a first-click error caused by B's stale entry. Repeat with
multiple closed windows, then with no live moved windows: Undo must report
nothing pending and must never move a recycled HWND. Keep a recording and the
original process-lifetime identities. These are best-effort identity checks,
not atomic HWND leases, and Rust unit tests do not replace interactive proof.

For desktop switching, FedoraWin injects Win+Ctrl+Left/Right through Windows
`SendInput`. If Windows accepts only part of the six-event shortcut, FedoraWin
attempts to release only synthetic keys still held by that accepted prefix,
reports the accepted/cleanup counts, and returns an error. The cleanup is
best-effort: blocked injection can also block key-up events. During **W11-08**,
verify normal switching and error recovery on the actual interactive desktop;
CI unit tests only validate the partial-batch cleanup plan, not OS delivery.

## Activities latency evidence (W11-08 and W11-13)

Use the same exact executable and display configuration for cold and warm
measurements. Record Windows build, refresh rate, scaling, power mode and
whether WebView2 was already running. Keep cold launches (fresh FedoraWin
session) separate from repeated open/close cycles in one session.

Record at least ten cold and thirty warm attempts, including failures and
timeouts. For each attempt record the native invocation ID when available,
input source, outcome, and observed input-to-first-visible-overview latency.
Use an external high-frame-rate recording or another independently validated
measurement method for visible latency; a native toggle completion or
JavaScript callback is not proof that a frame reached the display. Report
sample counts, median, p95 (nearest rank), maximum and failure count separately
for cold and warm attempts. Do not silently discard failed attempts.

Record process-tree working set during the same workload, including the
guardians and WebView2 children. Repeat after closing Activities and check for
persistent process or handle growth. Keep raw evidence with the tested SHA.
These measurements establish a baseline, not a new release threshold or a
PASS for either manual gate. Do not enable resident WebView2 pre-warming solely
on the basis of native invocation completion timings.

## Release decision

A reviewer may mark a gate PASS only with reproducible evidence from the
specified platform. Record evidence links in the PR/release record rather
than editing this template into a misleading permanent all-PASS matrix.

**No public beta ZIP** until the automated Windows/native gates are green,
W11-01 through W11-14 have the required manual/physical coverage, critical
regressions have been resolved, and the intended release build has been tested.
Do not update the website with synthetic desktop pictures or unevaluated builds.
