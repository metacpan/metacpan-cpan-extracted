# Security Policy

## Supported Versions

Only the most recent release on CPAN and the `main` branch receive security
patches.

## Reporting a Vulnerability

If you discover a security vulnerability in **QIB::OpenRouter**, please report
it privately by emailing the maintainer or by opening a security advisory
on GitHub:

- **Email**: Open an issue requesting contact details, or reach the author
  via GitHub.
- **GitHub Advisory**: Go to the repository's **Security** tab and click
  **Report a vulnerability**.

Do **not** report security issues via public GitHub issues.

You should receive a response within 72 hours. If you don't, please follow up.

## Scope

- The `QIB::OpenRouter` Perl module itself — argument validation, API key
  handling, URL construction.
- Transport behavior that could leak credentials (e.g. SSL verification
  defaults, redirect handling).

## Out of Scope

- Vulnerabilities in `HTTP::Tiny`, `JSON::PP`, or other upstream dependencies.
  Report those to the respective maintainers.
- Misconfiguration by the end user (e.g. hardcoding API keys in source code).

## Security Considerations for Users

- **API keys**: The client reads `OPENROUTER_API_KEY` from the environment by
  default. Prefer environment variables over hardcoded strings.
- **HTTPS**: The default transport requires TLS and rejects invalid
  certificates (`verify_SSL => 1`). Avoid overriding the transport or setting
  `server_url` to plain HTTP in production.
- **Attribution**: The `HTTP-Referer` and `X-OpenRouter-Title` headers can be
  set per-request or via environment variables. These are not secrets, but
  be mindful of what information they expose.