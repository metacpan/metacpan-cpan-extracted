# Security

Please report security problems privately to the maintainer through
GitHub private vulnerability reporting if available. Do not post working
exploits in public issues.

Run PXDE as your desktop user, not root. Session configuration is trusted:
it can name any executable. Do not run configuration from unknown sources.

The optional logout socket is limited to a private runtime directory owned
by the current user (0700) and has mode 0600. Any process running as that
user can request logout. It is not a boundary between apps of the same user.
Use a different runtime directory for isolated development sessions.
