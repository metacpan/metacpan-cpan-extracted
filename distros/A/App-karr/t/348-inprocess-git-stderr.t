#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();    # its exit override has to precede any App::karr module
require_git_c();

##############################################################################
# t/348-inprocess-git-stderr.t
{
package P_348_inprocess_git_stderr;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir tempfile );
use Path::Tiny qw( path );

# k335: the in-process runner captures STDERR, but a git child spawned by karr
# (the CLI transport route) inherits file descriptor 2, not the Perl handle.
# With STDERR reopened onto an in-memory scalar that descriptor was still the
# terminal, so git's own message never reached run_karr's `stderr` and anything
# classifying it saw nothing. This runs WITHOUT KARR_TEST_SUBPROC on purpose.

plan skip_all => 'KARR_TEST_SUBPROC is set: this test is about the in-process runner'
    if $ENV{KARR_TEST_SUBPROC};

my $work = tempdir( CLEANUP => 1 );
system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );
is run_karr( "$work/a", 'init' )->{exit}, 0, 'board initialised';

# Point origin at a path that is not a repository: only git itself words the
# refusal ("does not appear to be a git repository").
my $gone = "$work/does-not-exist.git";
system( 'git', '-C', "$work/a", 'remote', 'set-url', 'origin', $gone );

# Watch the real descriptor 2 for the duration: nothing may leak onto it.
open my $saved, '>&', \*STDERR or die "dup STDERR: $!";
my ( $leak_fh, $leak_name ) = tempfile( DIR => $work );
open STDERR, '>&', $leak_fh or die "redirect STDERR: $!";

my $r = run_karr( "$work/a", 'create', 'probe', '--body', 'x' );

open STDERR, '>&', $saved or die "restore STDERR: $!";
my $leaked = path($leak_name)->slurp_raw;

isnt $r->{exit}, 0, 'the push to the missing remote fails';
like $r->{stderr}, qr/does not appear to be a git repository/,
    q{git's own message reaches the captured stderr};
is $leaked, '', 'nothing leaked onto the real stderr'
    or diag $leaked;
}

##############################################################################
# t/349-inprocess-git-stdout.t
{
package P_349_inprocess_git_stdout;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use TestShell ();
use File::Temp qw( tempdir tempfile );
use Path::Tiny qw( path );

# k349: a git CLI child writes push --porcelain results to descriptor 1. The
# in-process runner must give that descriptor to its capture, not leave it
# pointed at TAP. A pre-receive hook makes git emit a rejected porcelain line;
# karr then exposes that parsed result in its user-facing failure.

SKIP: {
skip 'needs a POSIX shell for the pre-receive hook', 1 if not(TestShell::have_sh());

my $work = tempdir( CLEANUP => 1 );
system( 'git', 'init', '-q', '--bare', "$work/origin.git" ) == 0
    or BAIL_OUT('git init --bare failed');
system( 'git', 'clone', '-q', "$work/origin.git", "$work/a" ) == 0
    or BAIL_OUT('git clone failed');
system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' ) == 0
    or BAIL_OUT('git config user.email failed');
system( 'git', '-C', "$work/a", 'config', 'user.name', 'agent-a' ) == 0
    or BAIL_OUT('git config user.name failed');
is run_karr( "$work/a", 'init' )->{exit}, 0, 'board initialised';

my $hook = path("$work/origin.git/hooks/pre-receive");
$hook->spew("#!/bin/sh\nexit 1\n");
chmod 0755, $hook->stringify or BAIL_OUT('chmod pre-receive hook failed');

# Watch descriptor 1 while karr runs. TestKarr captures its own stdout on a
# local glob, so an unfixed CLI child writes its porcelain into this file.
open my $saved, '>&', \*STDOUT or die "dup STDOUT: $!";
my ( $leak_fh, $leak_name ) = tempfile( DIR => $work );
open STDOUT, '>&', $leak_fh or die "redirect STDOUT: $!";

my $r = run_karr( "$work/a", 'create', 'probe', '--body', 'x' );

open STDOUT, '>&', $saved or die "restore STDOUT: $!";
my $leaked = path($leak_name)->slurp_raw;

isnt $r->{exit}, 0, 'the hook rejects the push';
like $r->{stderr}, qr/^Push rejected by the remote\./m,
    'the porcelain rejection reaches karr';
like $r->{stderr}, qr/pre-receive hook declined/,
    'the captured porcelain retains git\'s reason';
is $leaked, '', 'no git porcelain leaked onto descriptor 1'
    or diag $leaked;
}
}

done_testing;
