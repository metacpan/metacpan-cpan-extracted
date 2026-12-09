#!/usr/bin/env perl
use strict;
use warnings;

# t/1032-skill-clone-timeout.t
# Verifies the fetch step of a skill install: the git clone that brings
# a remote or file:// skill source in must observe the skill install
# timeout, so a stalled clone returns a timeout error inside a bounded
# time instead of holding the install open until an outside timeout
# kills the whole command mid-write.
#
# Pins: Developer::Dashboard::SkillManager->_clone_skill_branch runs
# git clone under capture and system with no bound at all. A clone that
# stalls - the testing-v1 659 shape, where the kill left a half-written
# clone with a broken HEAD on the box - must be terminated at the
# bound and reported as a timeout error. A timed-out attempt does not
# fall through to the other branch: the master-then-main retry exists
# for a branch miss, and a timeout speaks about the transport, not the
# branch. The branch fallback itself stays intact as a control.

use Test::More;
use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);

use lib 'lib';
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillManager;

my $root = getcwd();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete $ENV{XDG_CONFIG_HOME};
delete $ENV{XDG_DATA_HOME};
delete $ENV{XDG_STATE_HOME};
chdir $home or die "Unable to chdir $home: $!";

my $fake_bin = File::Spec->catdir( $home, 'fake-bin' );
make_path($fake_bin);

my $is_windows = $^O eq 'MSWin32' ? 1 : 0;

sub _stub_at {
    my ( $dir, $name, $sh_body, $cmd_body ) = @_;
    if ($is_windows) {
        my $cmd_path = File::Spec->catfile( $dir, $name . '.cmd' );
        open my $cfh, '>', $cmd_path or die "Unable to write $cmd_path: $!";
        print {$cfh} $cmd_body;
        close $cfh;
    }
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $sh_body;
    close $fh;
    chmod 0755, $path if !$is_windows;
    return $path;
}

sub _stub {
    my ( $name, $sh_body, $cmd_body ) = @_;
    return _stub_at( $fake_bin, $name, $sh_body, $cmd_body );
}

for my $tool (qw(cpanm apt-get dnf brew winget docker rsync d2 python python3 make)) {
    _stub( $tool, "#!/bin/sh\nexit 0\n", "\@echo off\nexit /b 0\n" );
}
for my $tool (qw(dpkg-query rpm)) {
    _stub( $tool, "#!/bin/sh\nexit 1\n", "\@echo off\nexit /b 1\n" );
}
_stub( 'sudo', "#!/bin/sh\nexec \"\$@\"\n", "\@echo off\n\%*\n" );

my $path_sep = $is_windows ? ';' : ':';
local $ENV{PATH} = join $path_sep, $fake_bin, ( $ENV{PATH} || () );

my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );

sub _write_file {
    my ( $path, $content ) = @_;
    my ( undef, $dirs, undef ) = File::Spec->splitpath($path);
    make_path($dirs) if $dirs && !-d $dirs;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh;
}

sub _make_skill_repo {
    my ( $name, $branch ) = @_;
    my $repo = File::Spec->catdir( $home, $name );
    make_path( File::Spec->catdir( $repo, 'config' ) );
    _write_file( File::Spec->catfile( $repo, '.env' ), "VERSION=1.00\n" );
    _write_file( File::Spec->catfile( $repo, 'config', 'config.json' ), "{}\n" );
    my @git = (
        [ 'init', '-q', $repo ],
        [ '-C', $repo, 'config', 'user.email', 'a@example.test' ],
        [ '-C', $repo, 'config', 'user.name',  'A' ],
        [ '-C', $repo, 'add', '.' ],
        [ '-C', $repo, 'commit', '-qm', 'init' ],
    );
    push @git, [ '-C', $repo, 'branch', '-m', $branch ] if $branch && $branch ne 'master';
    for my $args (@git) {
        system( 'git', @{$args} ) == 0 or die "git @{$args} failed";
    }
    return $repo;
}

# Control: a real clone under a generous setting of the timeout.
my $repo = _make_skill_repo('clone-timeout-skill');
{
    local $ENV{DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS} = 10000;
    my $result = $manager->install( 'file://' . $repo );
    ok( !$result->{error}, 'a real clone under the bound installs cleanly' )
      or diag $result->{error};
    ok( -f File::Spec->catfile( $paths->skills_root, 'clone-timeout-skill', '.env' ),
        'the real clone tree is in place in the skills root' );
}

# Control: the branch fallback still works under the bound - a fixture
# whose only branch is main installs after the master attempt misses.
my $repo_main = _make_skill_repo( 'clone-fallback-skill', 'main' );
{
    local $ENV{DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS} = 10000;
    my $result = $manager->install( 'file://' . $repo_main );
    ok( !$result->{error}, 'a main-only source still installs under the bound: the branch fallback is intact' )
      or diag $result->{error};
    ok( -f File::Spec->catfile( $paths->skills_root, 'clone-fallback-skill', '.env' ),
        'the main-only clone tree is in place in the skills root' );
}

# The hang: a git stub that logs every invocation and then sleeps with
# its pipes held open, swapped in only now that the fixtures are built
# and the controls are done. The install runs in a helper the test
# polls against a deadline, so the pin fails at the deadline on
# unbounded code instead of hanging.
my $repo_hang  = _make_skill_repo('clone-hang-skill');
my $git_log    = File::Spec->catfile( $home, 'git-calls.log' );
my $win_log    = $git_log;
$win_log =~ s{/}{\\}g;
_stub( 'git',
    "#!/bin/sh\necho \"\$@\" >> $git_log\nsleep 120\n",
    "\@echo off\necho %* >> $win_log\nping -n 121 127.0.0.1 >nul\n" );

my $work = tempdir( CLEANUP => 1 );
my $helper = File::Spec->catfile( $work, 'install-helper.pl' );
my $result_file = File::Spec->catfile( $work, 'result.txt' );
_write_file( $helper, <<"PERL" );
use strict;
use warnings;
use File::Spec;
require File::Spec;
my ( \$home_arg, \$repo_arg, \$out ) = \@ARGV;
my \$lib = File::Spec->catdir( '$root', 'lib' );
unshift \@INC, \$lib;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::SkillManager;
open STDOUT, '>', File::Spec->catfile( \$home_arg, 'helper.log' ) or die \$!;
open STDERR, '>&', \*STDOUT or die \$!;
my \$paths = Developer::Dashboard::PathRegistry->new( home => \$home_arg );
my \$mgr   = Developer::Dashboard::SkillManager->new( paths => \$paths );
my \$result = \$mgr->install( 'file://' . \$repo_arg );
open my \$fh, '>', \$out or die \$!;
if ( \$result->{error} ) { print {\$fh} "ERROR\n\$result->{error}\n" }
else { print {\$fh} "SUCCESS\n" }
close \$fh;
PERL

my ( $exited, $elapsed ) = ( 0, 0 );
{
    local $ENV{DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS} = 2000;
    my $started = time();
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, "-I$root/lib", $helper, $home, $repo_hang, $result_file ], {} );
    my $deadline = $started + 45;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last; }
        select undef, undef, undef, 0.25;
    }
    $elapsed = time() - $started;
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process($pid);
    }
    Developer::Dashboard::GoRoutine::wait_process($pid);
}

my ( $kind, $detail ) = ( 'NONE', '' );
if ( open my $rfh, '<', $result_file ) {
    local $/;
    my $content = <$rfh>;
    close $rfh;
    ( $kind, $detail ) = split /\n/, ( $content || '' ), 2;
    $detail = '' if !defined $detail;
}

my @git_calls;
if ( open my $gfh, '<', $git_log ) {
    @git_calls = <$gfh>;
    close $gfh;
}

ok( $exited, 'a clone that never finishes cannot hold the install open: the install returns within 45 seconds' );
is( $kind, 'ERROR', 'the stalled clone returns an error result' );
like( $detail, qr/timed out/i, 'the clone error reports the timeout' );
is( scalar @git_calls, 1, 'the stalled attempt makes exactly one clone call: a timeout does not fall through to the other branch' );
cmp_ok( $elapsed, '>=', 1, 'the install waited for its bound rather than failing at spawn' );

done_testing();

__END__

=head1 NAME

t/1032-skill-clone-timeout.t - pins that the skill install clone step observes the skill install timeout

=head1 PURPOSE

Holds the fetch step of a skill install to a bound: the git clone in
Developer::Dashboard::SkillManager->_clone_skill_branch must observe
DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS, so a stalled clone
returns a timeout error inside a bounded time instead of holding the
install open until an outside timeout kills the command mid-write.

=head1 WHY IT EXISTS

_clone_skill_branch runs git clone under capture and system with no
bound at all. In testing-v1 build 659 a skills install on the sandbox
leg sat for the full 120 second command timeout and was killed; the
reconciliation (Peter's surviving-state read, accepted by Ryan)
placed the wait in this clone - the kill left the target clone
half-written, its HEAD pointing at a ref that never landed, and
re-running the command failed at the branch check on that broken
tree. A clone step with its own bound returns a clone error and
leaves the caller in control; an unbounded one can be killed
mid-write by any outside limit. These pins are the TDD half of
bounding it: they fail on the unbounded code and pass once the clone
observes the timeout.

=head1 WHEN TO USE

Run this file when changing the skill install fetch step, the clone
retry shape, or the skill install timeout plumbing, and in the full
suite on every platform.

=head1 HOW TO USE

Run with prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1032-skill-clone-timeout.t

The test builds its own fixture skills in a temporary HOME, stubs the
incidental external commands, and needs no network: every source is a
local file:// checkout.

=head1 WHAT USES IT

Nothing in lib/ uses this file. It exercises
Developer::Dashboard::SkillManager, Developer::Dashboard::PathRegistry
and Developer::Dashboard::GoRoutine.

=head1 EXAMPLES

A stalled clone (the git stub sleeps with its pipes open) must make
the install return a timeout error within the test deadline, after
exactly one clone call; a real clone under a generous setting of the
same timeout, and a main-only source reached through the branch
fallback, must still install cleanly.

=head1 EXPECTED STATE

On code where the clone is unbounded, the hanging block fails at its
45 second deadline (the helper is terminated) and the control blocks
pass. Once the clone observes the skill install timeout, every test
in this file passes on every platform.

=cut
