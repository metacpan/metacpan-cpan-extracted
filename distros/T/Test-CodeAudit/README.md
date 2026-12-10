# Test::CodeAudit

`Test::CodeAudit` runs grep-style code audits as ordinary tests. Each `code_audit_ok` call searches files and directories for a pattern and fails if any file matches, listing them all.

It is for the rules that belong to one codebase, where a Perl::Critic policy would take longer to write than the rule is worth. When a cleanup removes every use of a deprecated module, or moves every caller to a wrapper, an audit of a few lines keeps the old pattern from coming back. It doesn't parse Perl, so a pattern matches in comments, POD and strings too. It needs only core modules, Path::Tiny and Exporter::Tiny, and runs on Perl 5.8.1 and later.

```perl
# t/code-audit.t
use Test::More tests => 2;
use Test::CodeAudit;

# Start child processes with safe_fork(), which wraps fork() in our
# boilerplate for starting a new process.
code_audit_ok(
    name                => 'Always use safe_fork() over fork()',
    paths               => [ 'lib', 'bin' ],
    exclude_paths       => [ 'lib/Legacy', 'lib/Process/Fork.pm' ],
    pattern             => qr/^[^#]*\bfork\(\)/,
    unless_line_matches => qr/# safe_fork exception/,
) or diag 'Use safe_fork(); add "# safe_fork exception" if you truly need fork().';

# Make temporary directories with Test::TempDir::Tiny, which keeps them
# after a failed test, so you can see what went wrong.
code_audit_ok(
    name  => 'tests make their temp directories with Test::TempDir::Tiny',
    paths => 't',
    rules => [
        {   name    => 'Path::Tiny->tempdir or ->tempfile',
            pattern => qr/\bPath::Tiny\s*->\s*temp(?:dir|file)\b/,
        },
        {   name    => 'File::Temp',
            pattern => qr/\bFile::Temp\b/,
        },
    ],
) or diag 'Use tempdir() from Test::TempDir::Tiny instead.';
```

Put audits in `t/` for an application, so a broken rule fails the build, or in `xt/` for a CPAN distribution, so it can't stop anyone installing it. Relative paths resolve against the current directory, as for most tools, so run `prove` from the top of your distribution. To run a test from anywhere, turn on `find_root`, and the root is found above the test file instead (the nearest `.git`, with fallbacks). The POD covers every argument, `rules` for several patterns under one test, and how the root is found.

## Development

```bash
perl Makefile.PL && make test
```

```bash
prove -lr t xt
```

See [CONTRIBUTING.md](https://github.com/tmhall/perl-Test-CodeAudit/blob/main/CONTRIBUTING.md) for the branch and commit format.
