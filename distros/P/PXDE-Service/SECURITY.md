# Security

Report security problems privately using GitHub's private vulnerability
reporting when available. Otherwise contact the maintainer before posting
details in a public issue.

Run the service only as your normal desktop user. Other programs running as
that same user are trusted by this service. It is not a sandbox for them.

The service requires a private runtime directory and uses a restricted Unix
socket, Linux peer credentials, message size limits and output queue limits.
Never expose the socket through a network proxy.
