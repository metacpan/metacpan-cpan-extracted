# Working on SimpleDNSPlus

These notes are for whoever changes the module. They describe the
[repository](https://github.com/Zarabozo/SimpleDNSPlus): the distribution on CPAN has the
module and the tests in `t`, and leaves out `xt`, `tools` and `docs`, which are named below.

Bugs, questions and requests go to the
[issues](https://github.com/Zarabozo/SimpleDNSPlus/issues). A report is most useful with the
version of Simple DNS Plus, the call that was made and the error that came back.

## What a change needs

- A test in `t` for what it changes. The tests run every statement, branch and condition of
  the module, and the checks of the repository fail when that stops being so.
- An entry under `{{NEXT}}` in `Changes`, when a user of the module can see the change.
- Documentation in the POD of the module it changes. When it changes what works on which
  server version, `lib/SimpleDNSPlus/Compatibility.pod` says so too; `t/70-compatibility.t`
  compares that page with the module.
- Code as Perl::Tidy leaves it with the `.perltidyrc` of the repository, and nothing that
  Perl::Critic reports with its `.perlcriticrc`.

The module supports Perl 5.14, so it uses nothing later than that.

## The tests

```
perl Makefile.PL
make test
```

or, without building:

```
prove -lr t
```

### Tests without a server

The tests in `t` never open a connection. `t/fixtures/capture` holds what real servers of
every supported version answered to some two thousand requests, recorded by
`tools/capture.pl`, and `t/lib/Local/Replay.pm` gives a test a client that gets those answers
back.

The `module-*` recordings are of the module itself: `tools/capture.pl --only module` has it
carry out its operations on each server and keeps every request it sends with the answer it
gets, so those tests run on exactly what the module asks. `--only module-zone-files` records
one area alone.

`docs/api-by-version.md` describes what each server version really does, with what was found
out about it along the way. It was written from those recordings.

### Author tests

They check the repository: the formatting, Perl::Critic, the POD and what it covers, the
links between the pages of the documentation, the examples of every module, which are run,
and `Changes`. They need Perl::Tidy (the release named in `Makefile.PL`, since each release
formats a little differently), Perl::Critic, Test::Pod and Test::Pod::Coverage:

```
prove -lr xt/author
```

`xt/dist` measures the Kwalitee of a built distribution and needs Module::CPANTS::Analyse; it
skips when there is no tarball in the directory.

### Coverage

`tools/coverage.pl` needs Devel::Cover. It prints how much of each module the tests in `t`
run, and fails when the statements, branches, conditions or subroutines that were run are
less than `--min`, or when no test loads a module:

```
perl tools/coverage.pl --min 100
```

### Tests against real servers

`xt/live` sends real requests, and is skipped unless the environment says where to:

| Variable | Value |
|---|---|
| `SDNSPLUS_TEST_SERVERS` | A `name=url` for each server, with spaces between them: `5.0=http://192.0.2.10:8053 9.1=http://192.0.2.11:8053` |
| `SDNSPLUS_TEST_USER` | The user name of the HTTP API, the same on every server |
| `SDNSPLUS_TEST_PASS` | Its password |
| `SDNSPLUS_TEST_SWITCH_AUTH` | Optional. When true, the servers from 6.0 on are switched to Digest authentication and back to Basic |

```
prove -lr xt/live
```

These tests create and delete zones under `sdnsplus-live.test` and a zone group called
`sdnsplus-live`, so run them only against servers where that does no harm.

A server that is reached over HTTPS takes an `https://` address in `SDNSPLUS_TEST_SERVERS`.
When its certificate is signed by an authority of your own, or by the server itself,
`PERL_LWP_SSL_CA_FILE` names the file with the certificate to trust.

## What runs on every push

`.github/workflows/ci.yml` runs the tests in `t` on Linux with every second release of Perl
from 5.14 on, and on macOS and Windows with the latest. Then it runs the author tests, the
coverage with `--min 100`, and the build of a distribution with its Kwalitee.

## A release

Every module carries the version of the distribution, and `tools/set-version.pl` writes it
in all of them:

```
perl tools/set-version.pl 4.01
```

A version that ends in an underscore and two digits, `4.01_01`, makes a trial release: CPAN
keeps it for whoever asks for it by name and goes on offering the release before it.

`Changes` starts with `{{NEXT}}` between releases. For a release that line becomes the
version and the date, `4.01  2027-01-31`, and `make dist` refuses to pack anything else: it
runs `tools/check-changes.pl` on the copy it is about to pack.

The prerequisites in `Makefile.PL` name the oldest releases the tests were run with. To
check one again, put its `lib` directory first in `PERL5LIB` and run the tests, those
against real servers too.
