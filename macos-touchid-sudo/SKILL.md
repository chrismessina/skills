---
name: macos-touchid-sudo
description: Diagnose and fix Touch ID for sudo and other macOS authorization dialogs, including the case where screen capture (DisplayLink, screen recording, screen sharing) silently disables biometrics. Use when sudo asks for a password instead of Touch ID, when an admin dialog offers no fingerprint option, or when working on the latouchid-pam module.
---

# Touch ID for sudo on macOS

Investigated and fixed on macOS 26.4, Apple silicon.

## Symptom

`sudo` raises a system dialog titled sudo with the username prefilled and a
password field, and no Touch ID option. The same happens for any admin prompt,
for example `osascript -e 'do shell script "..." with administrator privileges'`.
Touch ID still unlocks the Mac from the lock screen.

## Root cause

macOS refuses biometrics in authorization dialogs while anything is capturing the
screen. `SecurityAgent` checks this before it ever builds its Touch ID UI:

    SecurityAgent: "Screen is being watched, no Touch ID, Watch or SmartCard
                    support is allowed"

The check is `CGSIsScreenWatcherPresent()`, called ahead of `createTouchIdProvider`
inside `/System/Library/Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle/Contents/MacOS/SecurityAgent`.
It disables Touch ID, Apple Watch and smart card together. The watcher in the
case studied here was a **Thunderbolt dock with DisplayLink**, which drives its
displays by capturing the screen continuously. Screen recording, meeting screen
share and screen sharing do the same thing.

How sudo reaches that dialog at all: `pam_tid.so` probes LocalAuthentication
non-interactively, gets `-1004 "User interaction is required"`, then calls
`AuthorizationCopyRights` for the right `com.apple.security.sudo`, and that right
is what raises the `SecurityAgent` panel. `pam_tid` no longer arms the sensor from
the terminal itself.

The key asymmetry: LocalAuthentication itself does not care about the watcher.
The lock screen keeps accepting Touch ID, and so does any app-level `LAContext`
prompt. Only the `SecurityAgent` dialog refuses.

## Diagnosis recipe

Confirm the watcher (1 means biometrics are disabled in auth dialogs):

```c
extern int CGSIsScreenWatcherPresent(void);   // link -framework ApplicationServices
```

Find the message directly:

```
log show --last 30m --style compact --info --debug \
  --predicate 'eventMessage CONTAINS "Screen is being watched"'
```

Watch a full auth attempt:

```
log show --start '<HH:MM:SS>' --style compact --info --debug \
  --predicate 'process == "sudo" OR process == "SecurityAgent" OR
               process == "coreauthd" OR process == "authd" OR
               (process == "biometrickitd" AND eventMessage CONTAINS "matchResult")'
```

Readings that matter:

- `mechanisms: ()` in SecurityAgent's `Donating to ... LocalAuthentication.UI.Dialogs`
  record means the dialog offered no biometric mechanism. `successfulMechanism: 2`
  means a password answered it.
- `canEvaluatePolicy:1 ... returned YES` followed by no `evaluatePolicy` means
  biometrics were available and deliberately not used.
- `biometrickitd: matchResult MATCH <uid>` proves the sensor and template are fine.
- Note `log` may be shadowed by a shell function, so call `/usr/bin/log`.

Find what is capturing: look for DisplayLink (`DisplayLinkUserAgent` at steady
high CPU is a tell), BetterDisplay, screen recorders, `screencaptureui`,
Sidecar, or an active meeting share. The dock's identity shows up in
`ioreg -l | grep -i displaylink`.

## Ruled out, do not re-investigate

- `/etc/pam.d/sudo_local` contents, `pam_tid.so` presence, file permissions.
- Fingerprint enrollment (`bioutil -r -s`, `bioutil -c`) and biometric lockout.
- The 48 hour biometric timeout. The lock screen still took Touch ID.
- tmux, ssh, and missing graphic access. The audit session had flags `0x6030`
  (graphic access, tty, console access, authenticated).
- Clamshell mode, smart card enforcement, managed preferences, crashes.
- Restarting `coreauthd` and `coreautha`. No effect.
- Whether sudo was launched with or without a tty. Both take the same path.

## The fix: latouchid-pam

Sources are bundled in `latouchid-pam/` next to this file.

A PAM module that prompts through the public `LAContext` API instead of handing
off to `SecurityAgent`, so it keeps working while the screen is captured.

- `sudo-touchid.m` runs **as the invoking user** and calls
  `evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics`.
  Exit 0 authenticated, 1 refused, 2 timed out after 30 seconds.
- `pam_la_touchid.c` is plain C. It resolves the PAM user to a uid, forks, drops
  privileges with `initgroups`/`setgid`/`setuid`, and execs the helper. Plain C
  plus an immediate exec means no Obj-C runtime state crosses the fork. It refuses
  uid 0, and every non-success return falls through to the rest of the PAM stack.
- `pamtest.c` drives an isolated `tidtest` PAM service as root, for validating
  changes without risking sudo.

Root alone has no enrolled biometry, which is why the helper must run as the user.
Apple's `pam_tid` instead targets a uid through a private LocalAuthentication
option (`1019`); dropping privileges avoids needing any private SPI.

The prompt names the requester and the command, which the stock password dialog
never does. Inside sudo, `_NSGetArgv()` yields sudo's own argv, and `libproc`
walks the ancestor chain past shells to whatever actually asked. Use
`proc_pidpath()` basenames, not `proc_name()`, whose `p_comm` is truncated and can
return nonsense like a version number for the Claude Code binary. Interpolated
values have control characters stripped so nothing can forge extra lines, the
command is wrapped at 44 columns since the sheet has no width control, and
commands over 200 characters keep their head and tail around a ` ... ` so
`rm -rf ... /important/path` still reads correctly at both ends.

![The Touch ID prompt, naming the requester and the command](prompt.png)

### Build and install

```
clang -fobjc-arc -O2 -o sudo-touchid sudo-touchid.m \
    -framework Foundation -framework LocalAuthentication
clang -O2 -Wall -bundle -o pam_la_touchid.so pam_la_touchid.c -lpam
clang -O2 -o pamtest pamtest.c -lpam
sudo sh install.sh
```

Then `/etc/pam.d/sudo_local`:

```
# sudo_local: local config file which survives system update and is included for sudo
auth       sufficient     /usr/local/lib/pam/pam_la_touchid.so
auth       sufficient     pam_tid.so
```

Back up first (`cp -p /etc/pam.d/sudo_local /etc/pam.d/sudo_local.bak`) and keep a
root shell open (`sudo -s`) while editing. Recovery is restoring the `.bak`.
A broken module is not a lockout, since `sufficient` falls through to `pam_tid`
and then to password auth, but a crash inside setuid-root sudo would be.

### Verify

```
log show --last 2m --info --debug --predicate 'process == "sudo-touchid"'
```

A working sudo shows `evaluatePolicy` from `sudo-touchid`, then
`biometrickitd: matchResult MATCH <uid>`, and no `SecurityAgent` at all. Roughly
1.5 seconds end to end, including with no tty.

## What the LA sheet can and cannot do

Available, all public API on `LAContext`:

- `localizedReason`, a plain string, the only text we control. Newlines work, so
  wrap long text yourself.
- `localizedCancelTitle` and `localizedFallbackTitle`, the two button labels.
  An empty fallback title hides that button.
- Policy choice. `LAPolicyDeviceOwnerAuthentication` puts a password field in the
  same sheet, keeping a refused touch inside the LA path instead of dropping to
  the `SecurityAgent` dialog. `...WithBiometricsOrWatch` accepts an Apple Watch,
  which `SecurityAgent` refuses while the screen is watched.
- `touchIDAuthenticationAllowableReuseDuration` (max 300 s) reuses a match only
  within one `LAContext` instance, so it does nothing across separate sudo calls.
  Use sudo's `timestamp_timeout` to cut prompt frequency.

Not available at any price: extra buttons, dialog width, fonts, colors, icons, or
custom views. Escaping those limits means either printing detail to the terminal
where monospace already exists, or arming the sensor through BiometricKit private
API and dropping the sheet entirely.

## Gotchas

- Claude Code's auto-mode classifier blocks installing PAM modules as
  "Unauthorized Persistence". The install and the `sudo_local` edit must be run by
  the user in their own shell. Hand over exact commands.
- A macOS update can replace `sudo_local` or break the module. Rebuild from the bundled
  sources and reinstall.
- Both installed files must stay root:wheel and not group or world writable, since
  setuid-root sudo loads them. `install.sh` sets this.
- `/etc/pam.d/tidtest` exists only for `pamtest` and can be deleted.
- Without a tty, sudo refuses the password path entirely ("a terminal is required
  to read the password"), so a cancelled Touch ID prompt ends in that error rather
  than a password fallback.
- Unplugging the dock is the fastest way to confirm the diagnosis: the watcher
  probe flips to 0 and Touch ID returns to every dialog immediately.
