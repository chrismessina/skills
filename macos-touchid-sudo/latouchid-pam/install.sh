#!/bin/sh
# Installs the Touch ID PAM module and its helper, root-owned and not
# group/world writable (they are loaded by setuid-root sudo).
# Does NOT touch /etc/pam.d/sudo_local; that step is separate and reversible.
set -e

SRC="$(cd "$(dirname "$0")" && pwd)"

install -d -o root -g wheel -m 0755 /usr/local/libexec
install -d -o root -g wheel -m 0755 /usr/local/lib/pam
install -o root -g wheel -m 0755 "$SRC/sudo-touchid" /usr/local/libexec/sudo-touchid
install -o root -g wheel -m 0644 "$SRC/pam_la_touchid.so" /usr/local/lib/pam/pam_la_touchid.so

# Superseded by sudo-touchid.
rm -f /usr/local/libexec/latouchid-helper

# Isolated PAM service so the module can be exercised without risking sudo.
printf '%s\n' \
  '# test service for pam_la_touchid; safe to delete' \
  'auth       required       /usr/local/lib/pam/pam_la_touchid.so' \
  'account    required       pam_permit.so' \
  > /etc/pam.d/tidtest
chown root:wheel /etc/pam.d/tidtest
chmod 0644 /etc/pam.d/tidtest

ls -l /usr/local/libexec/sudo-touchid /usr/local/lib/pam/pam_la_touchid.so /etc/pam.d/tidtest
