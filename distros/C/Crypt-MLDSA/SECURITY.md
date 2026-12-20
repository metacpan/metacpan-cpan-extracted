# Security Policy for Crypt::MLDSA

## How to Report a Security Vulnerability

Please report vulnerabilities privately through
[GitHub Security Advisories](https://github.com/stigtsp/Crypt-MLDSA/security/advisories/new).

Please include enough detail to reproduce the issue. Use disposable
keys in examples. Never include a real private key, seed, password,
token, or personal information.

If the issue is urgent, is being actively exploited, or you need
help with triage, please copy the report to the CPAN
Security Group (CPANSec) at <cpan-security@security.metacpan.org>.

Please *do not* use the public issue reporting system on RT or
GitHub issues for reporting security vulnerabilities.

Please do not disclose the security vulnerability in public forums
until past any proposed date for public disclosure, or it has been
made public by the maintainers or CPANSec.  That includes patches or
pull requests.

For more information, see
[Report a Security Issue](https://security.metacpan.org/docs/report.html)
on the CPANSec website.

## Response to Reports

The maintainer(s) aim to acknowledge your security report as soon as
possible.  However, this project is maintained by a single person in
their spare time, and they cannot guarantee a rapid response.  If you
have not received a response from them within 5 days, then
please send a reminder to them and copy the report to CPANSec at
<cpan-security@security.metacpan.org>.

Please note that the initial response to your report will be an
acknowledgement, with a possible query for more information.  It
will not necessarily include any fixes for the issue.

The project maintainer(s) may forward this issue to the security
contacts for other projects where we believe it is relevant.  This
may include embedded libraries, system libraries, prerequisite
modules or downstream software that uses this software.

They may also forward this issue to CPANSec.

## Which Software This Policy Applies To

Any security vulnerabilities in Crypt::MLDSA are covered by this policy.

Security vulnerabilities in versions of any libraries that are
included in Crypt::MLDSA are also covered by this policy.

Security vulnerabilities are considered anything that allows users
to execute unauthorised code, access unauthorised resources, or to
have an adverse impact on accessibility or performance of a system.

Security vulnerabilities in upstream software (prerequisite modules
or system libraries, or in Perl), are not covered by this policy
unless they affect Crypt::MLDSA, or Crypt::MLDSA can
be used to exploit vulnerabilities in them.

Security vulnerabilities in downstream software (any software that
uses Crypt::MLDSA, or plugins to it that are not included with the
Crypt::MLDSA distribution) are not covered by this policy.

## Supported Versions of Crypt::MLDSA

The maintainer(s) will only commit to releasing security fixes for
the latest version of Crypt::MLDSA.

## Installation and Usage Issues

The distribution metadata specifies minimum versions of
prerequisites that are required for Crypt::MLDSA to work.  However, some
of these prerequisites may have security vulnerabilities, and you
should ensure that you are using up-to-date versions of these
prerequisites.

Where security vulnerabilities are known, the metadata may indicate
newer versions as recommended.

## Usage

Please see the software documentation for further information.

This policy was generated with Software::Security::Policy::Individual
0.11 and adapted for Crypt::MLDSA. It follows the CPAN Security Group's
[guidelines for Perl distributions](https://security.metacpan.org/docs/guides/security-policy-for-authors.html)
(version 1.3.0).
