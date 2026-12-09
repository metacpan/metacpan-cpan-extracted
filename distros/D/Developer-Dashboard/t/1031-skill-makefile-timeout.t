#!/usr/bin/env perl

use strict;
use warnings;
use utf8;

use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Basename qw(dirname);
use File::Spec;
use Cwd qw(abs_path);
use Capture::Tiny qw(capture);
use Time::HiRes ();

use lib 'lib';

use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::PerlEnv;
use Developer::Dashboard::SkillManager;
use Developer::Dashboard::GoRoutine ();

# The Makefile step of a skill install runs its child through the
# streaming runner. The npm and Python steps pass the skill install
# timeout (DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS, default
# 300000) as that runner's deadline; the Makefile step passes none, and
# an omitted deadline is unbounded, so a make child that never exits
# and never closes its pipes holds the install open forever. That
# missing bound is the defect these pins exist against. It was first
# suspected in the testing-v1 659 diagnosis, but the reconciliation
# that followed (Peter's make read on the sandbox box, and the broken
# git HEAD the 659 kill left in the installed clone) placed 659's
# actual wait in the fetch step's git clone; the Makefile bound stands
# as a latent product defect independent of that attribution.

my $root = dirname( dirname( abs_path(__FILE__) ) );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $path_sep = Developer::Dashboard::PerlEnv::path_separator();

my $fake_bin = tempdir( CLEANUP => 1 );

sub _spew {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return $path;
}

sub _stub_at {
    my ( $path, $shell_body, $cmd_body ) = @_;
    if ( $^O eq 'MSWin32' ) {
        my ( $vol, $dir, $file ) = File::Spec->splitpath($path);
        $path = File::Spec->catpath( $vol, $dir, "$file.cmd" );
        _spew( $path, $cmd_body );
        return $path;
    }
    _spew( $path, $shell_body );
    chmod 0755, $path or die "Unable to chmod $path: $!";
    return $path;
}

sub _stub {
    my ( $name, $shell_body, $cmd_body ) = @_;
    return _stub_at( File::Spec->catfile( $fake_bin, $name ), $shell_body, $cmd_body );
}

sub _stub_exit {
    my ( $name, $code ) = @_;
    return _stub( $name, "#!/bin/sh\nexit $code\n", "\@echo off\nexit /b $code\n" );
}

# Incidental dependency commands resolve to instant stubs so the only
# child an install can wait on is make.
for my $name (qw(cpanm apt-get dnf brew winget docker rsync d2 python python3)) {
    _stub_exit( $name, 0 );
}
_stub_exit( 'dpkg-query', 1 );
_stub_exit( 'rpm',        1 );
_stub( 'sudo', "#!/bin/sh\nexec \"\$@\"\n", "\@echo off\n%*\n" );
local $ENV{PATH} = "$fake_bin$path_sep" . ( $ENV{PATH} || '' );

# A fixture skill whose only dependency manifest is a Makefile with
# no-op targets, in a git checkout so the install takes the local
# source path. Each block installs its OWN skill: the hang block's
# helper runs concurrently with the slow block by design, and two
# installs sharing one skill directory collide on Windows, where a
# directory a child process sits in cannot be removed (proof 415,
# tests 4 and 5, both Windows legs).
sub _make_fixture {
    my ($name) = @_;
    my $repo = File::Spec->catdir( $home, $name );
    make_path( File::Spec->catdir( $repo, 'config' ) );
    _spew( File::Spec->catfile( $repo, '.env' ), "VERSION=1.00\n" );
    _spew( File::Spec->catfile( $repo, 'config', 'config.json' ), "{}\n" );
    _spew( File::Spec->catfile( $repo, 'Makefile' ),
        ".PHONY: all test install clean\nall:\n\t\@:\ntest:\n\t\@:\ninstall:\n\t\@:\nclean:\n\t\@:\n" );
    my $cwd = Cwd::getcwd();
    chdir $repo or die "Unable to chdir to $repo: $!";
    my ( $out, $err, $exit ) = capture {
        system 'git', 'init', '--quiet';
        system 'git', 'config', 'user.email', 'test@example.com' if $? == 0;
        system 'git', 'config', 'user.name', 'Test' if $? == 0;
        system 'git', 'add', '.' if $? == 0;
        system 'git', 'commit', '-m', 'Initial make timeout skill' if $? == 0;
        return $? >> 8;
    };
    chdir $cwd or die "Unable to chdir back to $cwd: $!";
    die "fixture git setup failed: $err" if $exit != 0;
    return $repo;
}

my $repo      = _make_fixture('make-timeout-skill');
my $repo_slow = _make_fixture('make-slow-skill');
my $repo_hang = _make_fixture('make-hang-skill');

my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );

local $ENV{DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS} = 2000;

# Control: a make that exits at once installs cleanly under the same
# timeout setting, and the Makefile step really ran - the stub leaves
# a marker in the installed skill directory it was run from.
_stub( 'make',
    "#!/bin/sh\necho ran >> make-runs.log\nexit 0\n",
    "\@echo off\necho ran >> make-runs.log\nexit /b 0\n" );
{
    my $result = $manager->install( 'file://' . $repo );
    ok( !$result->{error}, 'a make child that exits at once still installs cleanly under the timeout setting' )
      or diag $result->{error};
    is( $result->{status}, 'installed', 'the control install reports installed' );
    ok( -f File::Spec->catfile( $paths->skills_root, 'make-timeout-skill', 'make-runs.log' ),
        'the control install really ran the Makefile step' );
}

# The hanging make: sleeps for two minutes with its output pipes held
# open, the child shape the unbounded drain waits on. The install runs
# in a spawned helper the test polls against a deadline, so on code
# where the Makefile step is unbounded this block fails at the
# deadline instead of hanging the file.
_stub( 'make',
    "#!/bin/sh\nsleep 120\n",
    "\@echo off\nping -n 121 127.0.0.1 >nul\n" );

my $work_dir    = tempdir( CLEANUP => 1 );
my $result_file = File::Spec->catfile( $work_dir, 'install-result.txt' );
my $helper      = File::Spec->catfile( $work_dir, 'run-install.pl' );
_spew( $helper, <<'PERL' );
use strict;
use warnings;
require File::Spec;
my ( $home, $repo, $result_file ) = @ARGV;
$ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";
my $log = File::Spec->catfile( $home, 'helper.log' );
open STDOUT, '>', $log or die "Unable to redirect helper stdout: $!";
open STDERR, '>&', \*STDOUT or die "Unable to redirect helper stderr: $!";
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::SkillManager;
my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );
my $result  = $manager->install( 'file://' . $repo );
open my $fh, '>', $result_file or die "Unable to write $result_file: $!";
if ( $result->{error} ) {
    print {$fh} "ERROR\n$result->{error}\n";
}
else {
    print {$fh} "SUCCESS\n$result->{status}\n";
}
close $fh or die "Unable to close $result_file: $!";
exit 0;
PERL

my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, "-I$root/lib", $helper, $home, $repo_hang, $result_file ], {} );
my $started  = Time::HiRes::time();
my $deadline = $started + 45;
my $exited   = 0;
while ( Time::HiRes::time() < $deadline ) {
    if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
        $exited = 1;
        last;
    }
    Time::HiRes::sleep(0.25);
}
my $elapsed = Time::HiRes::time() - $started;
if ( !$exited ) {
    Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
}
Developer::Dashboard::GoRoutine::wait_process($pid);

# The bounding shape, pinned deliberately: the bound is per make
# invocation, the way the npm and Python steps are bound (the Python
# step bounds its two streaming calls separately). A make that is
# slow but legitimate - about three quarters of the timeout on every
# invocation, exiting 0 each time - must complete the whole chain:
# default, test, install and clean each get their own bound, so the
# chain may take several timeouts end to end. A single deadline for
# the whole chain would cut this install partway and is not the
# contract. On the hang path the shapes never diverge: the first
# timed-out invocation already fails the step.
_stub( 'make',
    "#!/bin/sh\necho ran >> make-runs.log\nsleep 1.5\nexit 0\n",
    "\@echo off\necho ran >> make-runs.log\nping -n 2 127.0.0.1 >nul\nexit /b 0\n" );
{
    my $result = $manager->install( 'file://' . $repo_slow );
    ok( !$result->{error}, 'a slow make under the bound on every invocation still installs: the bound is per invocation, not one deadline for the chain' )
      or diag $result->{error};
    my $log = File::Spec->catfile( $paths->skills_root, 'make-slow-skill', 'make-runs.log' );
    my @runs;
    if ( open my $fh, '<', $log ) {
        @runs = <$fh>;
        close $fh;
    }
    is( scalar @runs, 4, 'all four make invocations ran under their own bounds' );
}

ok( $exited, 'a make child that never closes its pipes cannot hold the install open: the install returns within 45 seconds' );

my ( $kind, $detail ) = ( undef, '' );
if ( $exited && -f $result_file ) {
    open my $fh, '<', $result_file or die "Unable to read $result_file: $!";
    my @lines = <$fh>;
    close $fh;
    chomp @lines;
    $kind   = shift @lines;
    $detail = join "\n", @lines;
}
is( $kind, 'ERROR', 'the bounded install reports an error, not a success' );
like( $detail, qr/timed out/i, 'the error reports the timeout' );
cmp_ok( $elapsed, '>=', 1, 'the install waited for its bound rather than failing at spawn' );

done_testing();

__END__

=head1 NAME

t/1031-skill-makefile-timeout.t - pins that the Makefile step of a skill install is bounded by the skill install timeout

=head1 PURPOSE

To prove that a skill install cannot be held open forever by a make
child that never exits and never closes its output pipes: the Makefile
step must observe the same skill install timeout the npm and Python
steps already observe, and surface the timeout as the install error.

=head1 WHY IT EXISTS

The Makefile step runs its child through the streaming runner with
no deadline - an omitted timeout there is unbounded, and the runner
returns only when the child's pipes reach end of file - while the npm
and Python steps pass the skill install timeout as their deadline.
The step was first suspected during the testing-v1 659 diagnosis,
when a skills install sat for the full 120 second command timeout and
was killed; the reconciliation that followed showed no make child can
run on that box at all (the step fails fast there) and placed 659's
wait in the fetch step's git clone instead. The missing bound remains
a real defect on any machine where make resolves: a make child that
hangs holds its install open forever. These pins are the TDD half of
bounding it: they fail on the unbounded code and pass once the
Makefile step is bound like the others.

=head1 WHEN TO USE

Run this file when changing the skill install dependency steps, the
streaming command runner's timeout handling, or the skill install
timeout setting itself.

=head1 HOW TO USE

Run it with prove like any other test file. It needs git on PATH for
the fixture checkout and no network. It sets
DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS to 2000 for its own
process and the install helper it spawns.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. The behaviour it
pins lives in Developer::Dashboard::SkillManager (the Makefile
dependency step and the streaming command runner).

=head1 EXAMPLES

A hanging make (a stub that sleeps with its pipes open) must make the
install return a timeout error within the test deadline; a make that
exits at once must still install the skill cleanly under the same
timeout setting; and a slow make that stays under the bound on every
invocation must complete all four invocations, because the bound is
per invocation - the shape the npm and Python steps use - not a
single deadline for the whole Makefile chain.

=head1 EXPECTED STATE

On code where the Makefile step is unbounded, the hanging-make block
fails at its 45 second deadline (the helper is terminated) and the
control and slow-make blocks pass. Once the Makefile step observes
the skill install timeout per invocation, every test in this file
passes on every platform.

=cut
