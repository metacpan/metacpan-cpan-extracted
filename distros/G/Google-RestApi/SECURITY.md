# Security Policy for Google::RestApi

## Reporting a vulnerability

Please report security issues privately by email to Robin Murray
<mvsjes@cpan.org>. Do not open a public GitHub issue or pull request for
them.

Include the version of Google::RestApi, a description of the problem and,
if you can, a way to reproduce it. You should get a reply within a week.

If you don't hear back, you can also contact the CPAN Security Group at
<cpan-security@security.metacpan.org>.

## Scope

Google::RestApi handles OAuth2 client secrets, access and refresh tokens,
and service account keys. Issues that could expose those, or let one
user's credentials act on another's behalf, are in scope. So are problems
in `google_restapi_oauth_token_creator`, which runs a temporary local web
server during authorization.

## Supported versions

Only the latest release on CPAN receives security fixes.
