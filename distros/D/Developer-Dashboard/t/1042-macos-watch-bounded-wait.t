use strict;
use warnings;

# Item 74: the macOS backend of the indicator watcher polls the
# FSEvents stream's handle, then calls read_events - which waits
# on the module's own event queue with no timeout. When the
# stream signals and the queue stays empty, unchanged() - whose
# contract is a nonblocking poll - parks its caller forever.
# These pins drive the backend handler directly behind the
# t/lib-fake Mac::FSEvents double, whose blocking shape is
# faithful to the real module's XS.

use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

use Developer::Dashboard::IndicatorStore::Watch ();

my $fake_lib = File::Spec->catdir( $FindBin::Bin, 'lib-fake' );

# The double must never shadow a real Mac::FSEvents: where the
# real module is installed these pins have no safe way to run.
my $real_fsevents = eval { require Mac::FSEvents; 1 };
plan skip_all => 'the real Mac::FSEvents is installed; the test double cannot safely stand in for it'
  if $real_fsevents;

# The backend's own wait must be far inside this bound: a poll
# that can wait ten seconds is not a poll. The bound exists so a
# parked call fails this test in seconds instead of hanging it.
my $BOUND_SECONDS = 10;

sub _backend {
    local @INC = ( $fake_lib, @INC );
    return Developer::Dashboard::IndicatorStore::Watch::_macos_backend();
}

sub _bounded_call {
    my ($call) = @_;
    my ( $returned, @result );
    my $timed_out = 0;
    my $finished  = eval {
        local $SIG{ALRM} = sub { $timed_out = 1; die "BOUNDED-CALL-TIMEOUT\n" };
        alarm $BOUND_SECONDS;
        @result   = $call->();
        $returned = 1;
        alarm 0;
        1;
    };
    alarm 0;

    # If the alarm fired, the call did not complete on its own
    # within the bound - even when a layer inside the call caught
    # the timeout die and turned it into a returned error. That
    # distinction is the pin: the backend must bound its own
    # wait, not have the wait broken for it from outside.
    return ( 0, [] ) if $timed_out;
    die $@ if !$finished;
    return ( $returned, \@result );
}

my $backend = _backend();
ok( $backend && ref $backend eq 'HASH' && ref $backend->{configure_paths} eq 'CODE' && ref $backend->{unchanged} eq 'CODE',
    'the macOS backend builds behind the FSEvents double' );

my $dir = tempdir( CLEANUP => 1 );

subtest 'a signalled stream with an empty queue cannot park the poll' => sub {
    my ( $watch, $configure_error ) = $backend->{configure_paths}->( [$dir] );
    ok( $watch && !defined $configure_error, 'the watch configures on the doubled stream' )
      or return;

    # The double's stream has signalled its handle (readable) and
    # delivered nothing: the defect's shape.
    my ( $returned, $result ) = _bounded_call( sub { $backend->{unchanged}->($watch) } );
    ok( $returned, "unchanged returns within $BOUND_SECONDS seconds when the queue stays empty" );
    return if !$returned;

    my ( $unchanged, $error ) = @{$result};
    ok( defined $error || ( defined $unchanged && !$unchanged ),
        'a call that could not read events never reports unchanged' );
};

subtest 'a delivered event is still reported, promptly' => sub {
    my ( $watch, $configure_error ) = $backend->{configure_paths}->( [$dir] );
    ok( $watch && !defined $configure_error, 'the watch configures on the doubled stream' )
      or return;

    $watch->{stream}->deliver_event;
    my ( $returned, $result ) = _bounded_call( sub { $backend->{unchanged}->($watch) } );
    ok( $returned, 'unchanged returns promptly with an event queued' ) or return;
    my ( $unchanged, $error ) = @{$result};
    ok( !defined $error && defined $unchanged && !$unchanged,
        'the queued event is reported as a change' );
};

subtest 'a stream that never signals still polls as unchanged' => sub {
    no warnings 'once';
    local $Mac::FSEvents::FAKE_QUIET = 1;

    # The double is constructed inside configure_paths, so the
    # quiet flag must reach it through the process: the fake
    # module is already loaded, and the flag is a package global.
    my ( $watch, $configure_error ) = $backend->{configure_paths}->( [$dir] );
    ok( $watch && !defined $configure_error, 'the watch configures on the quiet doubled stream' )
      or return;

    my ( $returned, $result ) = _bounded_call( sub { $backend->{unchanged}->($watch) } );
    ok( $returned, 'unchanged returns promptly when the handle is not readable' ) or return;
    my ( $unchanged, $error ) = @{$result};
    ok( !defined $error && defined $unchanged && $unchanged,
        'no signal and no events reads as unchanged' );
};

done_testing();

__END__

=pod

=head1 NAME

t/1042-macos-watch-bounded-wait.t - the macOS watcher backend's poll is bounded

=head1 PURPOSE

Pin the item 74 contract for the macOS backend of
Developer::Dashboard::IndicatorStore::Watch: unchanged() is a
nonblocking poll on every path, a call whose events never
arrive returns within a bound and never answers "unchanged",
and a real delivered event is still reported as a change,
promptly.

=head1 WHY IT EXISTS

On the team's Mac node the full suite parked inside t/03 for
over ten minutes: the backend polls the FSEvents stream's
handle, sees it readable, and calls read_events, which waits on
the module's own event queue with no timeout - a different
descriptor from the one polled. When the stream signals and
the queue stays empty (a virtualised node's FSEvents delivery),
the poll waits forever. The other backends are bounded by
construction; this one was not, and nothing pinned it.

=head1 WHEN TO USE

Run when the macOS watcher backend or its event reading
changes. The pins are the acceptance test for the item 74 fix:
the park pin fails at the pre-fix code for the unbounded wait
itself, inside the test's own time bound.

=head1 HOW TO USE

    prove -Ilib t/1042-macos-watch-bounded-wait.t

The test places t/lib-fake ahead of the real module in @INC so
the backend builds on the double, and skips outright where a
real Mac::FSEvents is installed, since the double must never
shadow it.

=head1 WHAT USES IT

The item 74 branch's proof on the AMD64 leg, and the regression
suite for the watcher's platform backends.

=head1 EXAMPLES

The defect's shape, as the double reproduces it:

    stream signals its handle -> handle polls readable
    event queue stays empty   -> read_events waits, unbounded
    unchanged() never returns -> the caller is parked

=cut
