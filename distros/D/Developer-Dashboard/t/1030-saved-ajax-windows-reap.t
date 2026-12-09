#!/usr/bin/env perl

use strict;
use warnings;

# The waitpid recorder is installed before PageRuntime is compiled, so
# every Perl-level waitpid the product makes from that point is logged
# (and faithfully delegated to the real builtin). The reap this file
# pins is defined as a waitpid the product itself makes on the Windows
# branch of _saved_ajax_child_exited; a collection that happens inside
# another layer, or never happens at all, is exactly what the pins
# below exist to tell apart.
our @WAITPID_LOG;
BEGIN {
    *CORE::GLOBAL::waitpid = sub {
        my $result = CORE::waitpid( $_[0], defined $_[1] ? $_[1] : 0 );
        push @main::WAITPID_LOG, [ $_[0], $result ];
        return $result;
    };
}

use Test::More;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use POSIX qw(:sys_wait_h);
use Symbol qw(gensym);
use Time::HiRes qw(sleep time);

use lib 'lib';

use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::GoRoutine ();

my $home    = tempdir( CLEANUP => 1 );
my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths );

# spawn_open3_worker($code)
# Launches one worker exactly the way stream_saved_ajax_file launches a
# saved ajax worker - a direct open3 child of this process, so the child
# sits in this process's own child table until something waitpids it.
# Input: Perl code string for the worker. Output: the worker pid.
sub spawn_open3_worker {
    my ($code) = @_;
    my $in  = gensym;
    my $out = gensym;
    my $err = gensym;
    my $pid = open3( $in, $out, $err, $^X, '-e', $code );
    close $in;
    return $pid;
}

# child_exited_windows_branch($pid)
# Calls _saved_ajax_child_exited with is_windows forced on, the shape
# the saved ajax cleanup takes on a Windows host. Input: worker pid.
# Output: the (exited, status) pair the sub returns.
sub child_exited_windows_branch {
    my ($pid) = @_;
    no warnings 'redefine';
    local *Developer::Dashboard::PageRuntime::is_windows = sub { return 1 };
    return $runtime->_saved_ajax_child_exited($pid);
}

{
    # The gate: a worker that has not exited is reported not-exited, and
    # no collection is attempted for it - the reap is post-confirmation
    # only, never a blocking wait in place of the confirmation.
    my $pid = spawn_open3_worker('sleep 30');
    @WAITPID_LOG = ();
    my ( $exited, $status ) = child_exited_windows_branch($pid);
    is( $exited, 0, 'a worker that has not exited reports not-exited on the Windows branch' );
    is( $status, undef, 'a worker that has not exited carries no status on the Windows branch' );
    ok( !grep( { $_->[0] == $pid } @WAITPID_LOG ),
        'no waitpid is attempted for a worker whose exit is not confirmed' );
    Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
    CORE::waitpid( $pid, 0 );
}

{
    # The reap: the worker exits on its own with a known code, its exit
    # is confirmed through process_exited, and the Windows branch must
    # then collect it itself and hand back its real wait status.
    my $pid = spawn_open3_worker('select(undef, undef, undef, 0.3); exit 7');
    my $deadline = time() + 10;
    while ( !Developer::Dashboard::GoRoutine::process_exited($pid) && time() < $deadline ) {
        sleep 0.02;
    }
    ok( Developer::Dashboard::GoRoutine::process_exited($pid),
        'the worker exit is confirmed through process_exited before the reap is due' );

    @WAITPID_LOG = ();
    my ( $exited, $status ) = child_exited_windows_branch($pid);
    is( $exited, 1, 'the Windows branch reports the confirmed worker as exited' );
    is( defined $status ? $status >> 8 : undef, 7,
        'the status word carries the worker real exit code, not the fabricated 255' );
    ok( grep( { $_->[0] == $pid } @WAITPID_LOG ),
        'the Windows branch collects the confirmed worker through waitpid' );
    is( CORE::waitpid( $pid, WNOHANG ), -1,
        'no child is left for the caller to reap after the Windows branch collects it' );
}

done_testing;

__END__

=head1 NAME

t/1030-saved-ajax-windows-reap.t - pins for the Windows collection of a saved ajax worker

=head1 PURPOSE

This test pins the collection contract of
C<Developer::Dashboard::PageRuntime::_saved_ajax_child_exited> on its
Windows branch: once C<process_exited> has confirmed that a saved ajax
worker has exited, the product collects the worker itself through
C<waitpid>, and the status word it returns carries the worker's real
exit code.

=head1 WHY IT EXISTS

A saved ajax worker is an C<open3> child, so on Windows it is held in
Perl's own child table, and only a C<waitpid> releases that table's
handle. The Windows branch historically confirmed the exit through
C<process_exited> and then "collected" through
C<GoRoutine::wait_process>, whose wrapper answers the 255 unknown
sentinel for any pid the GoRoutine spawn registry never held - which
is every saved ajax worker. The collection silently never happened:
the returned status word was the fabricated 255 instead of the
worker's real exit code, and the child-table handle stayed open, so
existence checks on the dead worker kept answering "still there" for
a variable while afterwards (the shape behind the t/12 test 166
failures in builds 658 and 412). The POSIX branch of the same sub
already collects through C<waitpid>; these pins hold the Windows
branch to the same contract.

=head1 WHEN TO USE

Use this file when changing how the page runtime confirms or collects
a finished saved ajax worker on Windows, how the GoRoutine wait
wrapper treats pids outside its spawn registry, or what status
C<stream_saved_ajax_file> reports for a worker it terminated or found
already exited.

=head1 HOW TO USE

Run it on its own with C<prove -lv t/1030-saved-ajax-windows-reap.t>
while iterating, then keep it green under C<prove -lr t> and under
the Devel::Cover gate. The Windows branch is exercised by forcing
C<is_windows> on, so the pins run on any platform; the collection
pin reads a waitpid recorder installed before the runtime is loaded,
so it reports whether the branch itself made the collection call.

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> run, and the
all-metric coverage gate rely on this file together with
t/12-legacy-helper-coverage.t to keep the saved ajax lifecycle
honest on both platforms.

=head1 EXAMPLES

Example 1:

  prove -lv t/1030-saved-ajax-windows-reap.t

Run the reap pins by themselves while working on the collection.

Example 2:

  prove -lr t

Put the change back through the entire repository suite before release.

=head1 EXPECTED STATE

The gate block reports a still-running worker as not-exited with no
collection attempted. The reap block confirms a self-exited worker
through C<process_exited>, then sees the Windows branch report it
exited, return its real exit code in the status word, collect it
through C<waitpid>, and leave no child behind for the caller to reap.

=cut
