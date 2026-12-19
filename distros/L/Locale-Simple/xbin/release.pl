#!/usr/bin/env perl
use strict;
use warnings;

# Usage:
#   xbin/release.pl python-prep   <perl-version>   (run_before_release)
#   xbin/release.pl python-upload                  (run_after_release)
#
# python-prep checks the PyPI credentials first (nothing is published yet, so a
# missing credential stops the release before CPAN): ~/.pypirc with a [pypi]
# password/token, or TWINE_PASSWORD together with TWINE_USERNAME (or a pypi-
# token). No secret is ever printed.
#
# Only a changed port is published (one version series, but not every release moves every
# port): python-prep first asks PyPI for the published version and compares python/ with that
# version's tag (git diff --quiet v<published>.0 HEAD -- python/). Unchanged: it prints
#   python: unchanged since <version>, no upload
# bumps nothing, builds nothing, needs no credentials and leaves the marker python/.release-unchanged
# (gitignored), which makes python-upload do nothing and say so (it removes the marker).
# Registry unreachable or unreadable: python-prep dies, nothing is published blind. Package
# never published (404) or the tag of the published version missing: it publishes and says so.
#
# python-upload runs after the CPAN upload, when the release can no longer be
# taken back. A failed twine upload therefore prints the command that retries it
# by hand to STDERR and exits 0, so the tag, the push and the GitHub release
# (and the npm, crates.io, Packagist, Go and binary publishes behind them) go on.
#
# Split so the Python version bump happens in run_before_release — that way
# Git::Commit (AfterRelease) includes the bumped locale_simple.py in the
# release commit instead of leaving it dirty in the working tree forever.
#
# JS is intentionally NOT handled here — it is published by
# .github/workflows/publish-js.yml on tag push using npm Trusted Publishing
# (OIDC), so a flaky `npm publish` can never poison a dzil release.

use Cwd ();
use JSON::MaybeXS ();
use File::Spec;
use FindBin qw($Bin);

my ( $action, $perl_version ) = @ARGV;
die "usage: $0 python-prep <perl-version> | python-upload\n"
    unless $action and ( $action eq 'python-prep' or $action eq 'python-upload' );

my $root = Cwd::abs_path( "$Bin/.." );

# True when ~/.pypirc has a [pypi] section whose key $want is set.
sub pypirc_value {
    my ($want) = @_;
    my $home = $ENV{HOME};
    return unless defined $home and length $home;
    open my $fh, '<', "$home/.pypirc" or return;
    my $in_pypi = 0;
    my $found;
    while ( my $line = <$fh> ) {
        if ( $line =~ /^\s*\[([^\]]*)\]/ ) { $in_pypi = $1 eq 'pypi'; next }
        next unless $in_pypi;
        $found = 1 if $line =~ /^\s*\Q$want\E\s*[=:]\s*\S/;
    }
    close $fh;
    return $found;
}

sub check_pypi_credentials {
    my $env_pass = defined $ENV{TWINE_PASSWORD} && length $ENV{TWINE_PASSWORD};
    my $env_user = defined $ENV{TWINE_USERNAME} && length $ENV{TWINE_USERNAME};
    return 1 if pypirc_value('password');
    return 1 if $env_pass and ( $env_user or $ENV{TWINE_PASSWORD} =~ /^pypi-/ or pypirc_value('username') );
    my $home = defined $ENV{HOME} ? $ENV{HOME} : '(HOME unset)';
    die "python-prep: no PyPI credentials, the upload after the CPAN release would fail.\n"
      . "  missing: a [pypi] section with a password or token in $home/.pypirc,\n"
      . "  or TWINE_USERNAME and TWINE_PASSWORD in the environment\n"
      . "  (TWINE_PASSWORD alone works with a __token__ user from ~/.pypirc or a pypi- token).\n";
}

my $marker = 'python/.release-unchanged';
my $pypi_url = 'https://pypi.org/pypi/locale-simple/json';

# The published version on PyPI: undef when the package was never published (404). Anything else
# that is not a readable answer dies.
sub published_version {
    my $pid = open my $fh, '-|', 'curl', '-sS', '-L', '--max-time', '30', '-w', "\n%{http_code}", $pypi_url
        or die "python-prep: cannot run curl for $pypi_url: $!\n";
    my $raw = do { local $/; <$fh> };
    close $fh or die "python-prep: PyPI ($pypi_url) not reachable (curl exit @{[ $? >> 8 ]}), publishing nothing\n";
    $raw = '' unless defined $raw;
    my ( $body, $code ) = $raw =~ /\A(.*)\n(\d+)\z/s
        or die "python-prep: PyPI ($pypi_url) answered nothing readable, publishing nothing\n";
    return undef if $code == 404;
    die "python-prep: PyPI ($pypi_url) answered status $code, publishing nothing\n" unless $code == 200;
    my $data = eval { JSON::MaybeXS::decode_json($body) };
    my $v = ref $data eq 'HASH' && ref $data->{info} eq 'HASH' ? $data->{info}{version} : undef;
    die "python-prep: PyPI ($pypi_url) answer has no info.version, publishing nothing\n"
        unless defined $v and length $v;
    return $v;
}

# 0.200 and 0.200.0 are both tag v0.200.0.
sub version_tag {
    my ($v) = @_;
    return "v$1.$2.0" if $v =~ /\A(\d+)\.(\d+)\z/;
    return "v$v"      if $v =~ /\A\d+\.\d+\.\d+\z/;
    return undef;
}

# True when python/ differs between the tag of the published version and HEAD; also true (with
# a line on STDOUT) when the package is new or the tag is missing.
sub python_changed {
    my $v = published_version();
    unless ( defined $v ) { print "python: never published on PyPI, publishing\n"; return ( 1, undef ) }
    my $tag = version_tag($v);
    my $have = $tag && system( 'git', '-C', $root, 'cat-file', '-e', "refs/tags/$tag^{commit}" ) == 0;
    unless ($have) {
        my $shown = defined $tag ? $tag : "v$v";
        print "python: tag $shown of the published version $v is missing, publishing\n";
        return ( 1, $v );
    }
    my $rc = system( 'git', '-C', $root, 'diff', '--quiet', $tag, 'HEAD', '--', 'python/' ) >> 8;
    die "python-prep: git diff against $tag failed (exit $rc)\n" if $rc > 1;
    return ( $rc, $v );
}

sub run {
    my @cmd = @_;
    print "+ @cmd\n";
    system( @cmd ) == 0 or die "command failed (exit @{[ $? >> 8 ]}): @cmd\n";
}

if ( $action eq 'python-prep' ) {
    die "python-prep needs a version argument\n" unless $perl_version;
    unlink "$root/$marker";
    my ( $changed, $published ) = python_changed();
    unless ($changed) {
        print "python: unchanged since $published, no upload\n";
        open my $m, '>', "$root/$marker" or die "write $marker: $!";
        print $m "$published\n";
        close $m or die "write $marker: $!";
        exit 0;
    }
    chdir "$root/python" or die "chdir python: $!";
    check_pypi_credentials();

    my $file = 'locale_simple.py';
    open my $in,  '<', $file or die "read $file: $!";
    my @lines = <$in>;
    close $in;
    for ( @lines ) {
        s/__version__ = .*/__version__ = "$perl_version"/;
    }
    open my $out, '>', $file or die "write $file: $!";
    print $out @lines;
    close $out;

    run( 'rm', '-rf', 'dist' );
    run( 'python', '-m', 'build' );
    run( 'twine', 'check', glob 'dist/*' );
}
elsif ( $action eq 'python-upload' ) {
    if ( open my $m, '<', "$root/$marker" ) {
        chomp( my $published = <$m> // '' );
        close $m;
        unlink "$root/$marker";
        print "python: unchanged since $published, no upload\n";
        exit 0;
    }
    chdir "$root/python" or die "chdir python: $!";
    my @dist;
    if ( opendir my $dh, 'dist' ) {
        @dist = sort grep { !/^\./ } readdir $dh;
        closedir $dh;
    }
    my @files = map { "python/dist/$_" } @dist;
    my $retry = @files
      ? "cd $root && twine upload @files"
      : "cd $root/python && python -m build && twine upload dist/*";
    my $ok = @files && system( 'twine', 'upload', map { "dist/$_" } @dist ) == 0;
    unless ($ok) {
        print STDERR <<"END";

==============================================================================
PyPI upload FAILED. CPAN is released, so the release goes on (tag, push,
GitHub release, npm, crates.io, Packagist, Go, binaries).
Upload the Python package by hand:

  $retry

==============================================================================
END
    }
    exit 0;
}
