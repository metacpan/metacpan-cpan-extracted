#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

use Developer::Dashboard;

{
    package Local::DashboardExplicitImport;
    use Developer::Dashboard qw(d2 channel);
    ::ok( defined &d2, 'explicit facade import can select d2' );
    ::ok( defined &channel, 'explicit facade import can select a GoRoutine API' );
    ::ok( !defined &go, 'explicit facade import does not add unrequested GoRoutine APIs' );
}

package main;

# R646, as directed by Ryan on Michael's ruling: share leaves the
# exports entirely. Robin's removal of the share export lands
# separately; until it does, the export-contract assertion below
# is red on exactly that one name, by design.
my @api = qw(
    go wait_all channel choose waitgroup context spawn
    process_running process_exited wait_process write_stdin close_stdin terminate_process
);

ok( defined &d2, 'use Developer::Dashboard continues to import d2' );
is_deeply(
    [ sort @Developer::Dashboard::GoRoutine::EXPORT ],
    [ sort @api ],
    'the facade export contract includes every GoRoutine public function',
);

for my $name (@api) {
    ok( Developer::Dashboard->can($name), "Developer::Dashboard defines $name" );
    ok( defined &{$name}, "use Developer::Dashboard imports $name" );
}

# R646 re-pin: go returns nothing waitable (W4) and share carries
# no user-facing state in the ruled contract, so the worker's
# completion and result travel on a named channel instead of a
# shared scalar and a routine handle.
channel( slot => 't248-count', 1 );
go sub { channel( send => 't248-count', 1 ) };
is( channel( receive => 't248-count' ), 1,
    'a value crosses from a worker to the main thread on a named channel' );

our $named_call_count = 0;
channel( slot => 't248-named', 1 );
sub _increment_dashboard_export_count {
    $named_call_count++;
    channel( send => 't248-named', $named_call_count );
}
go _increment_dashboard_export_count();
is( channel( receive => 't248-named' ), 1,
    'GoRoutine named-call shorthand is installed by the facade import' );

channel( slot => 't248-ready', 1 );
channel( send => 't248-ready', 'ready' );
is( channel( receive => 't248-ready' ), 'ready',
    'imported channel creates a working named channel' );

my $pid = spawn( [ $^X, '-e', 'exit 0' ], {} );
ok( process_running($pid), 'spawn returns a process id recognized by process_running' );
is( wait_process($pid), 0, 'wait_process reaps the spawned process' );
ok( process_exited($pid), 'process_exited reports the reaped process as exited' );
ok( !terminate_process($pid, 'TERM'), 'terminate_process reports an already exited process' );

done_testing();

__END__

=pod

=head1 NAME

t/248-dashboard-goroutine-exports.t - verify GoRoutine APIs are exported by Developer::Dashboard

=head1 PURPOSE

This test verifies the public convenience import from C<Developer::Dashboard>
includes the GoRoutine callback, named-channel, choose, waitgroup, context,
and process APIs of the ruled contract.

=head1 WHY IT EXISTS

GoRoutine began as a separate namespaced module. The Dashboard facade is also
expected to provide those functions beside C<d2>, without requiring consumers
to change their existing C<use Developer::Dashboard> statement. This test
protects both symbol availability and representative runtime behavior.

=head1 WHEN TO USE

Run this test when changing the Dashboard import/export surface, the GoRoutine
API, or the XS bundle that implements its native operations.

=head1 HOW TO USE

Run it through the project's dev Docker service:

  d2 docker compose exec -T dev prove -lv t/248-dashboard-goroutine-exports.t

It checks that every public GoRoutine API is callable after importing the
Dashboard facade, exchanges values with workers over named channels, and
starts and reaps a short child process.

=head1 WHAT USES IT

The test uses C<Developer::Dashboard>, C<Developer::Dashboard::GoRoutine>,
the distribution XS extension, and Perl's C<Test::More> harness. It is part of
the standard distribution test suite.

=head1 EXAMPLES

The import contract exercised here is:

  use Developer::Dashboard;
  go sub { ... };
  wait_all();

The same import also provides C<channel>, C<choose>, C<waitgroup>,
C<context>, and the native child process functions such as C<spawn> and
C<wait_process>.

=cut
