#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
BEGIN {
    plan skip_all => 'no git wrapper on MSWin32: perl starts git through '
        . 'CreateProcess, which finds git.exe and never a script before it'
        if $^O eq 'MSWin32';
}
use Cwd qw( abs_path );
use Config;
use File::Temp qw( tempdir );
use IPC::Open3 qw( open3 );
use Path::Tiny qw( path );
use Symbol qw( gensym );

# k360: karr supports Git 2.4 and newer.  TestGit gates every Git-using test,
# while t/171 alone uses cat-file --batch-all-objects, which Git 2.6 added.
# A PATH wrapper makes both version boundaries deterministic without claiming
# that this test has run in a container with an older Git.

my $ROOT = abs_path('.');
my $T_LIB = "$ROOT/t/lib";
my $REAL_GIT = find_git();
my $repo = tempdir( CLEANUP => 1 );
system( $REAL_GIT, 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');

my $bin = path( tempdir( CLEANUP => 1 ) );
write_git_wrapper($bin);

sub find_git {
    for my $dir ( split /\Q$Config::Config{path_sep}\E/, $ENV{PATH} // q{} ) {
        my $candidate = path($dir)->child('git');
        return "$candidate" if -x $candidate;
    }
    BAIL_OUT('git executable not found');
}

sub write_git_wrapper {
    my ($dir) = @_;
    my $wrapper = $dir->child('git');
    $wrapper->spew_utf8( <<'SH' );
#!/bin/sh
if [ "$#" -eq 1 ] && [ "$1" = --version ]; then
    printf 'git version %s\n' "$KARR_TEST_GIT_VERSION"
    exit 0
fi
for arg in "$@"; do
    [ "$arg" = --batch-all-objects ] && exit 129
done
exec "$KARR_TEST_REAL_GIT" "$@"
SH
    chmod 0755, "$wrapper" or BAIL_OUT("chmod $wrapper failed: $!");
    return;
}

sub run_with_git_version {
    my ( $version, @command ) = @_;
    local $ENV{PATH} = join $Config::Config{path_sep}, $bin, $ENV{PATH};
    local $ENV{KARR_TEST_GIT_VERSION} = $version;
    local $ENV{KARR_TEST_REAL_GIT} = $REAL_GIT;

    my $stderr = gensym;
    my $pid = open3( undef, my $stdout, $stderr, @command );
    my $out = do { local $/; <$stdout> } // q{};
    my $err = do { local $/; <$stderr> } // q{};
    waitpid( $pid, 0 );
    return { exit => $? >> 8, stdout => $out, stderr => $err };
}

sub git_gate_command {
    return (
        $^X,
        "-I$T_LIB",
        '-MTest::More',
        '-MTestGit=require_git_c',
        '-e',
        q{require_git_c(); pass('after version gate'); done_testing();},
    );
}

subtest 'Git 2.3 skips through the shared support-floor gate' => sub {
    my $result = run_with_git_version( '2.3.9', git_gate_command() );
    is( $result->{exit}, 0, 'skip exits successfully' );
    like( $result->{stdout}, qr/\A1\.\.0 # SKIP git 2\.3\.9 too old \(need >= 2\.4/,
        'the gate explains the 2.4 support floor' );
    unlike( $result->{stdout}, qr/after version gate/, 'the test body does not run' );
    is( $result->{stderr}, q{}, 'the skip is quiet on stderr' );
};

subtest 'Git 2.4 continues past the shared support-floor gate' => sub {
    my $result = run_with_git_version( '2.4.0', git_gate_command() );
    is( $result->{exit}, 0, 'supported Git exits successfully' );
    like( $result->{stdout}, qr/ok 1 - after version gate/, 'the test body runs' );
    is( $result->{stderr}, q{}, 'the supported version is quiet on stderr' );
};

subtest 't/171 skips Git 2.5 before its 2.6-only object enumerator' => sub {
    my $result = run_with_git_version(
        '2.5.9', $^X, "-I$T_LIB", "$ROOT/t/171-activity-log-segments.t" );
    is( $result->{exit}, 0, 'the file skips successfully' );
    like( $result->{stdout}, qr/\A1\.\.0 # SKIP git version 2\.5\.9 has no cat-file --batch-all-objects/,
        'the file names the unavailable Git 2.6 feature' );
    is( $result->{stderr}, q{}, 'the skip is quiet on stderr' );
};

done_testing;
