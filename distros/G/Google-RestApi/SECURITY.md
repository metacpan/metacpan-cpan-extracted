# Security Policy for Google::RestApi

## Reporting a vulnerability

Please report security issues privately through GitHub's private
vulnerability reporting:
<https://github.com/mvsjes2/p5-google-restapi/security/advisories/new>.
Do not open a public GitHub issue or pull request for them.

Include the version of Google::RestApi, a description of the problem and,
if you can, a way to reproduce it. You should get a reply within a week.

If you can't use GitHub, or don't hear back, contact the CPAN Security
Group at <cpan-security@security.metacpan.org>.

## Scope

Google::RestApi handles OAuth2 client secrets, access and refresh tokens,
and service account keys. Issues that could expose those, or let one
user's credentials act on another's behalf, are in scope. So are problems
in `google_restapi_oauth_token_creator`, which runs a temporary local web
server during authorization.

## Supported versions

Only the latest release on CPAN receives security fixes.
