#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Config;
use Test::InDistDir;
use Capture::Tiny 'capture';
use File::Copy 'copy';
use Path::Tiny;

# xbin/release.pl in a throw-away tree, with a fake twine and a fake python first on PATH: no
# network, no real python. The fakes are shell scripts, so the test needs a shell and a temp dir
# that may run them.
plan skip_all => 'fake twine and python are shell scripts, they do not run on MSWin32'
  if $^O eq 'MSWin32';

my $root = Path::Tiny->tempdir;
$root->child('xbin')->mkpath;
$root->child('python/dist')->mkpath;
$root->child('fakebin')->mkpath;
copy( 'xbin/release.pl', $root->child('xbin/release.pl')->stringify ) or die "copy: $!";
$root->child('python/dist/locale_simple-0.200.tar.gz')->spew('x');
$root->child('python/dist/locale_simple-0.200-py3-none-any.whl')->spew('x');
$root->child('python/locale_simple.py')->spew(qq{__version__ = "0.1"\n});

my $twine = $root->child('fakebin/twine');
# Both fakes also report the shell start-file variables in their process environment. They ask
# env(1), not the shell: ksh93 (Solaris /bin/sh) sets a shell variable ENV=$HOME/.kshrc of its own,
# which says nothing about what release.pl handed over. An empty list "[]" means neither is there.
my $report = q{start=$(env | sed -n -e '/^ENV=/p' -e '/^BASH_ENV=/p' | tr '\\n' ' ')};
$twine->spew("#!/bin/sh\necho \"fake twine: \$*\" >&2\n$report\necho \"fake twine env: [\$start]\" >&2\nexit 1\n");
$twine->chmod(0755);

# python stops the credential-pass cases at `python -m build`, whatever python the box has.
my $python = $root->child('fakebin/python');
$python->spew("#!/bin/sh\necho \"fake python: \$*\" >&2\n$report\necho \"fake python env: [\$start]\" >&2\nexit 1\n");
$python->chmod(0755);

# Fake curl stands in for the PyPI JSON API: FAKE_PYPI_CODE / FAKE_PYPI_BODY answer, FAKE_PYPI_FAIL
# makes it fail like an unreachable host. It prints body, newline, status code, like
# `curl -w '\n%{http_code}'`.
my $curl = $root->child('fakebin/curl');
$curl->spew(<<'SH');
#!/bin/sh
echo "fake curl: $*" >&2
[ -n "$FAKE_PYPI_FAIL" ] && exit 7
printf '%s\n%s' "$FAKE_PYPI_BODY" "$FAKE_PYPI_CODE"
SH
$curl->chmod(0755);

# A real git tree: v0.200.0 is the commit before python/ changed, v0.201.0 the one that changed it,
# and the HEAD commit touches only Changes, so python/ is unchanged since v0.201.0.
plan skip_all => 'git is needed for the python/ comparison' unless eval { capture { system 'git', '--version' }; $? == 0 };
sub git {
    my @cmd = ( 'git', '-C', "$root", '-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'commit.gpgsign=false', '-c', 'tag.gpgsign=false', @_ );
    my ( undef, $e ) = capture { system @cmd };
    die "git @_ failed: $e" if $?;
}
{
    local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
    git( 'init', '-q' );
    git( 'add', 'xbin', 'python/locale_simple.py' );
    git( 'commit', '-q', '-m', 'one' );
    git( 'tag', 'v0.200.0' );
    $root->child('python/extra.txt')->spew("changed\n");
    git( 'add', 'python/extra.txt' );
    git( 'commit', '-q', '-m', 'two' );
    git( 'tag', 'v0.201.0' );
    $root->child('Changes')->spew("entry\n");
    git( 'add', 'Changes' );
    git( 'commit', '-q', '-m', 'three' );
}

# The temp dir may be mounted noexec: run the fake once and skip when it does not answer.
{
    my ( undef, $probe ) = capture { system "$twine", 'probe' };
    plan skip_all => 'no shell script runs from the temp dir (fake twine did not answer)'
      unless $probe =~ /fake twine: probe/;
}

my $home   = Path::Tiny->tempdir;    # no .pypirc

# A smoker's start file, like the one that sources $HOME/.cargo/env: it fails once HOME is the
# empty temp dir. A sh that reads $ENV (NetBSD does, for every script) dies on it before the fake
# twine or python runs; dash and bash read it for interactive shells only, so the fakes report
# what they inherit and release() has to hand them neither ENV nor BASH_ENV.
my $start = Path::Tiny->tempfile;
$start->spew(qq{. "\$HOME/.cargo/env"\n});
$ENV{ENV} = $ENV{BASH_ENV} = "$start";
my $script = $root->child('xbin/release.pl')->stringify;
my $path   = join $Config{path_sep}, $root->child('fakebin')->stringify, $ENV{PATH};

# Sets what the fake PyPI answers for the next run: a version, or a status code and body.
sub pypi {
    my ( $version, $code, $body ) = @_;
    $ENV{FAKE_PYPI_CODE} = $code // 200;
    $ENV{FAKE_PYPI_BODY} = $body // qq({"info":{"version":"$version"}});
}

# Runs the script with a clean credential environment plus %env.
sub release {
    my ( $args, %env ) = @_;
    local %ENV = ( %ENV, HOME => "$home", PATH => $path );
    delete @ENV{qw( TWINE_USERNAME TWINE_PASSWORD ENV BASH_ENV FAKE_PYPI_FAIL )};
    pypi('0.200');    # default: PyPI has 0.200, python/ changed since its tag
    @ENV{ keys %env } = values %env;
    my ( $out, $err ) = capture { system $^X, $script, @{$args} };
    return ( $out, $err, $? >> 8 );
}

# python-upload: twine fails, the release goes on
my ( $out, $err, $rc ) = release( ['python-upload'] );
is $rc, 0, 'python-upload exits 0 although twine failed';
like $err, qr{fake twine: upload dist/locale_simple-0\.200-py3-none-any\.whl dist/locale_simple-0\.200\.tar\.gz},
  'twine got the dist files';
like $err, qr/PyPI upload FAILED/, 'the failure is announced on STDERR';
# release.pl prints the resolved directory (Cwd::abs_path): /private/var/... for /var/... on
# darwin, /boot/system/cache/tmp/... for /tmp/... on Haiku.
my $real = $root->realpath;
like $err,
  qr{cd \Q$real\E && twine upload python/dist/locale_simple-0\.200-py3-none-any\.whl python/dist/locale_simple-0\.200\.tar\.gz},
  'the retry command names the repo root and the exact files';

like $err, qr/fake twine env: \[\]/,
  'the child sh gets no ENV or BASH_ENV start file';

# python-upload with no dist files is not fatal either
{
    my $empty = Path::Tiny->tempdir;
    $empty->child('xbin')->mkpath;
    $empty->child('python/dist')->mkpath;
    copy( 'xbin/release.pl', $empty->child('xbin/release.pl')->stringify ) or die;
    my ( undef, $e ) = capture { system $^X, $empty->child('xbin/release.pl')->stringify, 'python-upload' };
    is $? >> 8, 0, 'python-upload without dist files exits 0';
    like $e, qr/python -m build && twine upload dist/, 'and names the rebuild and upload';
}

# python-prep: credentials are checked before anything is touched
( $out, $err, $rc ) = release( [ 'python-prep', '0.200' ] );
isnt $rc, 0, 'python-prep stops without PyPI credentials';
like $err, qr/no PyPI credentials/,               'and says so';
like $err, qr/\.pypirc/,                          'it names ~/.pypirc';
like $err, qr/TWINE_USERNAME and TWINE_PASSWORD/, 'and the TWINE variables';
is $root->child('python/locale_simple.py')->slurp, qq{__version__ = "0.1"\n}, 'the version was not bumped';

# Each documented source passes the check (the run then stops at the fake python).
$home->child('.pypirc')->spew("[pypi]\nusername = __token__\npassword = pypi-SECRET\n");
( undef, $err ) = release( [ 'python-prep', '0.200' ] );
unlike $err, qr/no PyPI credentials/, '~/.pypirc [pypi] password is enough';
like $err, qr/fake python: -m build/, 'and the run went on to python -m build, which the fake stopped';
like $err, qr/fake python env: \[\]/, 'python runs without an ENV or BASH_ENV start file';
unlike $err, qr/SECRET/,              'no secret is printed';

$home->child('.pypirc')->spew("[testpypi]\npassword = x\n");
( undef, $err ) = release( [ 'python-prep', '0.200' ] );
like $err, qr/no PyPI credentials/, 'a password in another section does not count';

( undef, $err ) = release( [ 'python-prep', '0.200' ], TWINE_USERNAME => 'me', TWINE_PASSWORD => 'hunter2' );
unlike $err, qr/no PyPI credentials/, 'TWINE_USERNAME + TWINE_PASSWORD are enough';
unlike $err, qr/hunter2/,             'the password is not printed';

( undef, $err ) = release( [ 'python-prep', '0.200' ], TWINE_PASSWORD => 'pypi-abc' );
unlike $err, qr/no PyPI credentials/, 'TWINE_PASSWORD with a token is enough';

( undef, $err ) = release( [ 'python-prep', '0.200' ], TWINE_PASSWORD => 'plain' );
like $err, qr/no PyPI credentials/, 'TWINE_PASSWORD alone, neither token nor user, is not';

# python-prep and the registry: only a changed python/ is published
my $marker = $root->child('python/.release-unchanged');
my $pyfile = $root->child('python/locale_simple.py')->slurp;    # whatever the tests above left

# unchanged since the published version: no bump, no build, no credentials, a marker
( $out, $err, $rc ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_BODY => '{"info":{"version":"0.201"}}' );
is $rc, 0, 'unchanged python/: python-prep exits 0 without credentials';
like $out, qr/^python: unchanged since 0\.201, no upload$/m, 'and says so on STDOUT';
like $err, qr{fake curl: .*https://pypi\.org/pypi/locale-simple/json}s, 'it asked the PyPI JSON API';
unlike $err, qr/fake python|fake twine/, 'no build, no twine check';
unlike $err, qr/no PyPI credentials/, 'no credential check';
is $root->child('python/locale_simple.py')->slurp, $pyfile, 'the version was not bumped';
ok $marker->exists, 'the skip marker is written';

# python-upload reads the marker: nothing to upload, says so, takes the marker away
( $out, $err, $rc ) = release( ['python-upload'] );
is $rc, 0, 'python-upload with the marker exits 0';
like $out, qr/^python: unchanged since 0\.201, no upload$/m, 'and repeats that nothing is uploaded';
unlike $err, qr/fake twine|PyPI upload FAILED/, 'twine is not called';
ok !$marker->exists, 'the marker is consumed';
( undef, $err, $rc ) = release( ['python-upload'] );
like $err, qr/PyPI upload FAILED/, 'the next python-upload without a marker tries the upload again (no dist left, so it prints the retry)';

# the published version is written 0.201.0, the same tag
( $out, undef, $rc ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_BODY => '{"info":{"version":"0.201.0"}}' );
like $out, qr/unchanged since 0\.201\.0/, 'a SemVer published version maps to the same tag';
$marker->remove;

# changed since the published version (0.200 -> v0.200.0): the old path, marker gone
$marker->spew('stale');
( $out, $err, $rc ) = release( [ 'python-prep', '0.202' ] );
unlike $out, qr/unchanged since/, 'changed python/: not skipped';
like $err, qr/no PyPI credentials/, 'the credential check runs';
ok !$marker->exists, 'a stale marker is removed first';

# never published (404): publish, and say so
( $out, $err ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_CODE => 404, FAKE_PYPI_BODY => '{"message":"Not Found"}' );
like $out, qr/never published/, '404: says the package was never published';
like $err, qr/no PyPI credentials/, 'and goes on to the credential check';

# tag of the published version missing: publish, and say so
( $out, $err ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_BODY => '{"info":{"version":"0.150"}}' );
like $out, qr/tag v0\.150\.0 .*missing/, 'missing tag: says so';
like $err, qr/no PyPI credentials/, 'and goes on to the credential check';

# registry unreachable or unreadable: fail loudly, publish nothing
( $out, $err, $rc ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_FAIL => 1 );
isnt $rc, 0, 'registry unreachable: python-prep fails';
like $err, qr/PyPI/, 'and names PyPI';
unlike $err, qr/no PyPI credentials/, 'before any credential talk';
( $out, $err, $rc ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_CODE => 500, FAKE_PYPI_BODY => 'oops' );
isnt $rc, 0, 'status 500: python-prep fails';
( $out, $err, $rc ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_BODY => 'not json' );
isnt $rc, 0, 'unreadable answer: python-prep fails';
( $out, $err, $rc ) = release( [ 'python-prep', '0.202' ], FAKE_PYPI_BODY => '{"info":{}}' );
isnt $rc, 0, 'answer without info.version: python-prep fails';
ok !$marker->exists, 'no marker after a failure';
is $root->child('python/locale_simple.py')->slurp, $pyfile, 'the version was still not bumped';

done_testing;
