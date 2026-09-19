# macos-touchid-sudo

Touch ID stops working for `sudo` and for every other macOS authorization dialog
while anything is capturing the screen, such as a DisplayLink dock, a screen
recording, or a screen share. The sensor keeps working on the lock screen, which
makes it look like a `sudo` configuration problem. It is not.

**The full write-up, diagnosis recipe and fix are in [SKILL.md](SKILL.md).**

`latouchid-pam/` holds the fix: a PAM module that prompts through
LocalAuthentication directly rather than handing off to `SecurityAgent`, which is
the component that refuses biometrics while the screen is watched.

A side benefit of owning the prompt is that it can say who is actually asking.
Instead of an anonymous password box, every request names the process that
invoked `sudo`, what it is running inside, the terminal, the target user, and the
full command. That matters when a coding agent runs `sudo` on your behalf and you
want to see what you are approving before you touch the sensor.

![The Touch ID prompt, naming the requester and the command](prompt.png)
