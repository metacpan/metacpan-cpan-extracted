## Name

Test::Which - Skip tests if external programs are missing from PATH (with version checks)

## Version

Version 0.08

## Synopsis

Each pattern below is separate. Use the one that fits your test.

Pattern 1: skip the whole test file.

```perl
use strict;
use warnings;
use Test::Which 'ffmpeg' => '>=6.0', 'convert' => '>=7.1';
use Test::More;

ok(1, 'this runs only if both programs are good enough');
done_testing();
```

Pattern 2: skip one subtest only.

```perl
use Test::More;
use Test::Which qw(which_ok);

subtest 'needs ffmpeg' => sub {
    which_ok 'ffmpeg' => '>=6.0' or return;   # "or return" is important
    ok(1, 'tests that use ffmpeg go here');
};

done_testing();
```

Pattern 3: choose what to run with `if`.

```perl
if (which_ok('git', 'make')) {
    # tests that use git and make
}
```

Pattern 4: match the version with a regular expression.

```perl
which_ok 'bash', { version => qr/^5\./ };
```

Pattern 5: the program uses an unusual option to print its version.

```perl
which_ok 'java', { version => '>=11.0.0', version_flag => '-version' };
```

Pattern 6: find the version yourself.

```perl
which_ok 'myprogram', {
    version   => '>=2.0.0',
    extractor => sub {
        my $output = shift;
        return unless defined $output;   # the program printed nothing
        return $output =~ /Build (\d+\.\d+\.\d+)/ ? $1 : undef;
    },
};
```

Pattern 7: give the full path of the program.

```perl
which_ok '/usr/local/bin/myprogram' => '>=1.0.0';
```

## Description

`Test::Which` mirrors [Test::Needs](https://metacpan.org/pod/Test%3A%3ANeeds) but checks for executables in PATH.
It can also check version constraints using a built-in heuristic that tries
common version flags (--version, -version, -v, -V) and extracts version numbers
from the output.

If a version is requested but cannot be determined, the requirement fails.

Key features:

- Compile-time and runtime checking of program availability
- Version comparison with standard operators (>=, >, <, <=, ==, !=)
- Regular expression matching for version strings
- Custom version flag support for non-standard programs
- Custom version extraction for unusual output formats
- Caching to avoid repeated program execution
- Cross-platform support (Unix, Linux, macOS, Windows)

## Terms Used in This Document

- **PATH**

    A list of folders, held in an environment variable. Your computer looks in
    these folders when you type the name of a program.

- **Program**

    A file that your computer can run, such as `ffmpeg` or `git`.
    It is not a Perl module. To check for Perl modules, use [Test::Needs](https://metacpan.org/pod/Test%3A%3ANeeds).

- **Constraint**

    A rule about the version, such as `'>=6.0'` ("6.0 or newer").

- **Skip**

    A test that is reported as "not run". A skip is not a failure.

- **Subtest**

    A named group of tests, made with `subtest` from [Test::More](https://metacpan.org/pod/Test%3A%3AMore).

- **Version flag**

    The option that makes a program print its version, such as `--version`.

- **Extractor**

    Your own Perl function that reads the program's output and returns the
    version.

- **Hashref**

    A set of `name => value` pairs inside `{ }`.

### Before You Start

You need Perl 5.8 or newer and the module [File::Which](https://metacpan.org/pod/File%3A%3AWhich).
[IPC::Run3](https://metacpan.org/pod/IPC%3A%3ARun3) is optional. It is used if it is installed.

**The module runs the programs that it checks**, to read their versions.
Only check programs that you trust.

## Common Pitfalls

### Which\_Ok Does Not Stop Your Code

When a check fails, `which_ok` records one skip and returns false.
The lines after it still run. Always test the result:

```
which_ok 'ffmpeg' or return;       # inside a subtest
if (which_ok('ffmpeg')) { ... }    # anywhere
```

Write `or return`, not `|| return`. Without parentheses, `||` binds to
the last argument, so the result of `which_ok` is never tested.

### A Successful Which\_Ok Counts as a Test

It records one passing test. Count it if you use
`use Test::More tests => N`.

### Constraints Must Be Written in an Exact Form

A string is read as a constraint only if it starts with `>=`, `<=`,
`==`, `=`, `!=`, `>` or `<`, or if it is only digits and dots.
Any other string is read as the name of the next program. These are all
reported as missing programs:

```perl
which_ok 'git' => ' >=2.0';   # space at the start
which_ok 'git' => 'v2.0';     # letter "v"
```

Versions with letters, such as `'>=1.0-beta'`, cannot be compared.
The check fails with a warning.

### Undef Is Not "No Constraint"

`which_ok 'git', undef` fails. `undef` is read as a second program with
no name. To mean "any version", write nothing after the name.
`{ version => undef }` also fails, with a Perl warning.

### Hashref Constraints Are Not Merged

A hashref must contain the `version` key. `{ version_flag => '-v' }`
alone fails, and so does `{ extractor => \&f }` alone.

Perl keeps only the last of two equal keys, so this checks only `<4.0.0`:

```perl
{ version => '>=3.0.0', version => '<4.0.0' }      # wrong
```

For a range, name the program twice. Each entry is checked separately, and
all of them must pass:

```perl
which_ok 'python3' => '>=3.8.0', 'python3' => '<4.0.0';
```

Options are not shared between the two entries. Unknown keys are ignored,
so check the spelling of each key.

### The Exit Status of the Program Is Ignored

Any output is searched for a number, even an error message such as
`error 7: unknown option`. That number can then pass your check. If a
program rejects the usual flags, set `version_flag` or `extractor`.

### Verbose Output Also Runs Programs

When verbose output is on (see ["VERBOSE OUTPUT"](#verbose-output)), programs are also run
if they have no constraint. For the others, the version shown is the one
that the check found, including one from your `extractor`.

### The Time Limit Uses Alarm

An `alarm` that your own code started is cancelled.

### The Import List Contains Programs

In `use Test::Which ...`, every item except `which_ok` and `:all` is
treated as a program name or a constraint. `which_ok` is exported even if
you do not ask for it.

Put the `use Test::Which` line before any test plan or test. If a plan
already exists when a check fails, Perl stops with an error.

### Calling Which\_Ok With Nothing Passes

An empty list, such as an empty array, records a passing test.

## Encoding

The safe choice is ASCII. The details are:

- **Program names and paths**

    Non-ASCII names, including UTF-8 names, work when you pass the same bytes
    that the file system uses. In a script saved as UTF-8, this is the normal
    result when you do **not** write `use utf8`. With `use utf8` (or with
    decoded text), a name may or may not be found. Encode it first with
    `Encode::encode('UTF-8', $name)`. Emoji are only safe as encoded bytes.
    Messages that contain decoded non-ASCII text can cause a
    `Wide character` warning.

- **Constraint strings**

    ASCII only. Digits from other alphabets are rejected.

- **Program output**

    It is read as raw bytes and is not decoded. UTF-8 text and emoji around the
    version number do no harm. If your `extractor` needs characters, call
    `Encode::decode` yourself.

- **version\_flag**

    Passed to the program without any conversion. Use ASCII, or encoded bytes.

## Examples

### Basic Usage

Check for program availability without version constraints:

```perl
use Test::Which qw(which_ok);

which_ok 'perl', 'ffmpeg', 'convert';
```

### Version Constraints

Check programs with minimum version requirements:

```perl
# String constraints with comparison operators
which_ok 'perl' => '>=5.10';
which_ok 'ffmpeg' => '>=4.0', 'convert' => '>=7.1';

# Exact version match
which_ok 'node' => '==18.0.0';

# Version range
which_ok 'python' => '>=3.8', 'python' => '<4.0';
```

### Hashref Syntax

Use hashrefs for more complex constraints:

```perl
# String version in hashref
which_ok 'perl', { version => '>=5.10' };

# Regex matching
which_ok 'perl', { version => qr/5\.\d+/ };
which_ok 'ffmpeg', { version => qr/^[4-6]\./ };
```

### Custom Version Flags

Some programs use non-standard flags to display version information:

```perl
# Java uses -version (single dash)
which_ok 'java', {
    version => '>=11',
    version_flag => '-version'
};

# Try multiple flags in order
which_ok 'myprogram', {
    version => '>=2.0',
    version_flag => ['--show-version', '-version', '--ver']
};

# Program prints version without any flag
which_ok 'sometool', {
    version => '>=1.0',
    version_flag => '',
    timeout => 10,    # seconds - the default is 5
};

# Windows-specific flag
which_ok 'cmd', {
    version => qr/\d+/,
    version_flag => '/?'
} if $^O eq 'MSWin32';
```

If `version_flag` is not specified, the module tries these flags in order:
`--version`, `-version`, `-v`, `-V` (and `/?`, `-?` on Windows)

### Custom Version Extraction

For programs with unusual version output formats:

```perl
which_ok 'myprogram', {
    version => '>=1.0',
    extractor => sub {
        my $output = shift;
        return undef unless defined $output;
        return $1 if $output =~ /Build (\d+\.\d+)/;
        return undef;
    }
};
```

The extractor receives the program's output and should return the version
string or undef if no version could be found.
The output is undef if the program printed nothing.
If the extractor dies, your test dies too.

### Mixed Usage

Combine different constraint types:

```perl
which_ok
    'perl' => '>=5.10',           # String constraint
    'ffmpeg',                      # No constraint
    'convert', { version => qr/^7\./ };  # Regex constraint
```

### Compile-Time Checking

Skip entire test files if requirements aren't met:

```perl
use Test::Which 'ffmpeg' => '>=6.0', 'convert' => '>=7.1';

# Test file is skipped if either program is missing or the version is too old
# No tests below this line will run if requirements aren't met
```

### Runtime Checking in Subtests

Check requirements for individual subtests:

```perl
use Test::Which qw(which_ok);

subtest 'video conversion' => sub {
    which_ok 'ffmpeg' => '>=4.0' or return;
    # ... tests using ffmpeg
};

subtest 'image processing' => sub {
    which_ok 'convert' => '>=7.0' or return;
    # ... tests using ImageMagick
};
```

### Absolute Paths

You can specify absolute paths instead of searching PATH:

```perl
which_ok '/usr/local/bin/myprogram' => '>=1.0';
```

The program must be executable.

## Version Detection

The module attempts to detect version numbers using these strategies in order:

- 1. Look for version near the word "version" (case-insensitive)

    Matches patterns like: `ffmpeg version 4.2.7`, `Version: 2.1.0`

- 2. Extract dotted version from first line of output

    Common for programs that print version info prominently

- 3. Find any dotted version number in output

    Fallback for less standard formats

- 4. Look for single number near "version"

    For programs that use simple integer versioning

- 5. Use any standalone number found

    Last resort - least reliable

## Version Comparison

Version comparison uses Perl's [version](https://metacpan.org/pod/version) module. Versions are normalized
to have the same number of components before comparison to avoid
`version.pm`'s parsing quirks.

For example:

- `2020.10` becomes `2020.10.0`
- `2020.10.15` stays `2020.10.15`
- Then they are compared correctly

Supported operators: `>=`, `>`, `<=`, `<`, `==`, `=` (the same as `==`), `!=`

## Caching

Version detection results are cached to avoid repeated program execution.
Each unique combination of program path and version flags creates a separate
cache entry.

A run that is stopped by the time limit is not cached.

Cache benefits:

- Faster repeated checks in test suites
- Reduced system load
- Works across multiple test files in the same process

The cache persists for the lifetime of the Perl process.

## Verbose Output

Set environment variables to see detected versions:

```
TEST_WHICH_VERBOSE=1 prove -v t/mytest.t
TEST_VERBOSE=1 perl t/mytest.t
prove -v t/mytest.t  # HARNESS_IS_VERBOSE is set automatically
```

Output includes the detected version for each checked program:

```
# perl: version 5.38.0
# ffmpeg: version 6.1.1
```

## Platform Support

- **Unix/Linux/macOS**: Full support for all features
- **Windows**: Basic functionality supported. Complex shell features
(STDERR redirection, empty flags) may have limitations.

## Diagnostics

Common error messages:

- `Missing required program 'foo'`

    The program 'foo' could not be found in PATH.
    If the name shown is a version or says `Undefined program name`, check the
    argument list. See ["COMMON PITFALLS"](#common-pitfalls).

- `Version issue for /x/foo: found at /x/foo but not executable`

    You gave a full path, and there is no file that can be run at that path.
    The same message is used if the file does not exist.

- `Version issue for foo: no version detected`

    The program exists but the module couldn't extract a version number from
    its output. Try specifying a custom `version_flag` or `extractor`.

- `Version issue for foo: found 1.0 but need `=2.0>

    The program's version doesn't meet the constraint.

- `Version issue for foo: found version 1.0 but doesn't match pattern`

    For regex constraints, the detected version didn't match the pattern.

- `hashref constraint must contain 'version' key`

    When using hashref syntax, you must include a `version` key.

- `invalid constraint 'foo'`

    The version constraint string couldn't be parsed. Use formats like
    `'`=1.2.3'>, `'`2.0'>, or `'1.5'`.

- `Missing required program 'Undefined program name at position N, skipping'`

    An argument where a name was expected is `undef`.

- `Missing required program 'Program name at position N cannot be a reference, skipping'`

    A reference, such as an arrayref, was given where a name was expected.

- `Version issue for foo: no version detected for hashref constraint`

    As `no version detected`, for a hashref constraint. It is also given when
    `extractor` returns `undef` or is not a code reference.

- `Version issue for foo: invalid constraint in hashref 'x' (expected format: ...)`

    The `version` string in a hashref could not be parsed.

- `Version issue for foo: unsupported version spec type in hashref: ARRAY`

    `version` must be a string or a `qr//` pattern.

- `Version issue for foo: invalid timeout 'x' (expected a whole number of seconds)`

    `timeout` must be 0 or a positive whole number.

- `Test::Which requirements not met: ...`

    A check on the `use` line failed, so the whole file is skipped.

- `Failed to parse found version 'x'` and `Failed to parse required version 'x'`

    Warnings. A version could not be compared, so the check fails.

- `Invalid version_flag type: HASH`

    A warning. `version_flag` must be a string or an arrayref.

- `Unsafe version_flag ignored: x`

    A warning, on Windows only. The flag holds a character that `cmd.exe` treats
    specially, such as `&` or `|`, so it is not used.

## Functions/Methods

### Which\_Ok @Programs\_or\_Pairs

Checks the named programs (with optional version constraints).
If any requirement is not met, the current test or subtest is skipped
via [Test::Builder](https://metacpan.org/pod/Test%3A%3ABuilder).

Returns true if all requirements are met, false otherwise.

"Skipped" means that one skip is recorded. Your code continues, so use
`or return` or `if`.

**Arguments:** a list. Each program name may be followed by one constraint:

- a string, such as `'>=1.2.3'`, `'<2.0.0'` or `'1.5.0'` (exactly 1.5.0)
- a hashref with these keys
    - `version` (required): a constraint string, or a `qr//` pattern
    - `version_flag` (optional): a string, or an arrayref of strings tried in order
    - `extractor` (optional): a code reference. If it is not a code
    reference, no version is found.
    - `timeout` (optional): whole seconds to wait for the program, for this
    check only. `0` means no limit. The default is `$Test::Which::TIMEOUT`,
    which is 5.

**Example:**

```perl
which_ok('git', 'perl' => '>=5.10.0') or return;
```

#### Api Specification

##### Input

The arguments are a flat list. This schema describes one program and its
optional constraint; the pair may be repeated. To validate a pair with
[Params::Validate::Strict](https://metacpan.org/pod/Params%3A%3AValidate%3A%3AStrict), pass it as the named values `name` and
`constraint`.

```perl
{
    name       => { type => 'string', min => 1 },
    constraint => { type => ['string', 'hashref'], optional => 1 },
}
```

The keys of a hashref constraint are:

```perl
{
    version      => { type => ['string', 'regex'] },
    version_flag => { type => ['string', 'arrayref'], optional => 1 },
    extractor    => { type => 'coderef', optional => 1 },
    timeout      => { type => 'integer', min => 0, optional => 1 },
}
```

A bad argument does not make `which_ok` die. It records a skip.

##### Output

```perl
{ type => 'boolean' }
```

### Import

Perl calls this method for you when it reads `use Test::Which ...`.
You do not normally call it yourself.

It does two things. First, it gives your file the `which_ok` function.
Second, if the line names any programs, it checks them at once, before the
rest of your file is compiled. The arguments are the same as for `which_ok`.

If a check fails, the whole test file is skipped and the script stops.
If all checks pass, nothing is counted as a test. It returns nothing useful.

**Example:**

```perl
use Test::Which 'git', 'perl' => '>=5.10.0';
```

#### Api Specification

##### Input

```perl
{
    class    => { type => 'string', min => 1, position => 0 },
    programs => { type => 'arrayref', optional => 1, position => 1 },
}
```

`programs` stands for the rest of the list, in the same form as for
`which_ok`.

##### Output

```perl
{ type => 'void' }
```

## Support

This module is provided as-is without any warranty.

## See Also

- [Test Dashboard](https://nigelhorne.github.io/Test-Which/coverage/)
- [Test::Needs](https://metacpan.org/pod/Test%3A%3ANeeds) - Similar module for checking Perl module availability
- [File::Which](https://metacpan.org/pod/File%3A%3AWhich) - Used internally to locate programs
- [version](https://metacpan.org/pod/version) - Used for version comparison
- [Test::Builder](https://metacpan.org/pod/Test%3A%3ABuilder) - Used for test integration

## Limitations

- Version detection is heuristic-based and may fail for programs with
unusual output formats.
Use custom `version_flag` or `extractor` for such cases,
though even those may break.
- Each program run has a time limit (5 seconds by default). The limit
uses `alarm`, which may not work on all systems, such as Windows. A program
that is stopped this way may continue to run in the background.
- Cache persists for process lifetime - updated programs won't be re-detected
without restarting the test process.
- Requires programs to be in PATH or specified with absolute paths.

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Formal Specification

This section uses the Z notation. You do not need it to use the module.

Shared definitions:

```
[NAME, VERSION, TEXT]

Result ::= pass | missing | bad

State
  cache   : PATH × FLAGS ⇸ TEXT ∪ {none}
  timeout : ℕ
  log     : seq {ok, skip, skip_all}

Init
  State
  cache = ∅ ∧ timeout = 5 ∧ log = ⟨⟩

check : NAME × CONSTRAINT → Result
check(n, c) = missing   ⇔ n is relative ∧ n ∉ dom PATH
check(n, c) = pass      ⇔ executable(n) ∧ (c = none ∨ satisfies(found(n, c), c))
check(n, c) = bad       otherwise
```

### Which\_Ok

```
WhichOk
  ΔState
  reqs? : seq (NAME × CONSTRAINT)
  r!    : 𝔹

  r! ⇔ (∀ q : ran reqs? • check(q) = pass)
  timeout' = timeout
  r! ⇒ log' = log ⁀ ⟨ok⟩
  ¬ r! ⇒ log' = log ⁀ ⟨skip⟩
  cache ⊆ cache'
```

### Import

```
Import
  ΔState
  reqs? : seq (NAME × CONSTRAINT)

  timeout' = timeout
  reqs? = ⟨⟩ ⇒ θState' = θState
  (∀ q : ran reqs? • check(q) = pass) ⇒ log' = log
  (∃ q : ran reqs? • check(q) ≠ pass) ⇒ log' = log ⁀ ⟨skip_all⟩
  cache ⊆ cache'
```

## State Diagram

The life of one test file:

```perl
              +---------------------+
              |       START         |
              | cache empty,        |
              | timeout = 5         |
              +---------------------+
                         |
                         | use Test::Which ...
                         | (which_ok is exported)
                         v
              +---------------------+  a check fails    +---------------+
              |  COMPILE CHECK      |------------------>| FILE SKIPPED  |
              | (only if programs   |  plan skip_all    | (script ends) |
              |  are named)         |                   +---------------+
              +---------------------+
                         |
                         | all pass, or no programs named
                         v
              +---------------------+
       +----->|       READY         |<-----+
       |      +---------------------+      |
       |                 |                 |
       |                 | which_ok(...)   |
       |                 v                 |
       |      +---------------------+      |
       |      |      CHECKING       |      |
       |      | find, run, compare  |      |
       |      +---------------------+      |
       |          |            |           |
       | all pass |            | any fail  |
       | log ok,  |            | log skip, |
       | return 1 |            | return 0  |
       +----------+            +-----------+
```

Side effects of CHECKING (and of COMPILE CHECK):

- A program that has not been run with these flags is run, and its
output (or "no output") is stored in the cache, unless the time limit
stopped it.
- A `timeout` key sets the time limit for that one check.
- With verbose output on, versions are printed after all checks pass.

The cache is never emptied while the process runs.

## Licence and Copyright

Copyright 2025-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
