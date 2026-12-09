package Mac::FSEvents;

# A test double for the real Mac::FSEvents, reproducing the load
# semantics of its XS (Mac-FSEvents 0.22) that the item 74 defect
# turns on:
#
#   - watch() returns a handle (here, the read end of a signal
#     pipe) and the stream signals that handle at start, so the
#     handle polls readable while the event queue is still empty.
#   - read_events() does not read the watched handle. It waits on
#     the module's own queue: while the queue is empty it sits in
#     a blocking read with no timeout, exactly as the XS loops on
#     its result pipe, until an event is delivered.
#
# deliver_event() is the test-side stand-in for the operating
# system delivering a filesystem event: it queues an event and
# wakes any blocked read_events().
#
# Setting $Mac::FSEvents::FAKE_QUIET before new() suppresses the
# start signal, for the case where the handle never becomes
# readable at all.

use strict;
use warnings;

our $FAKE_QUIET = 0;

sub new {
    my ( $class, $args ) = @_;
    pipe( my $signal_r, my $signal_w ) or die "pipe: $!";
    pipe( my $queue_r,  my $queue_w )  or die "pipe: $!";
    return bless {
        signal_r => $signal_r,
        signal_w => $signal_w,
        queue_r  => $queue_r,
        queue_w  => $queue_w,
        queue    => [],
        quiet    => $FAKE_QUIET ? 1 : 0,
    }, $class;
}

sub watch {
    my ($self) = @_;
    if ( !$self->{quiet} ) {

        # The stream-start signal: the watched handle becomes
        # readable although no event has been delivered.
        syswrite( $self->{signal_w}, 'S', 1 );
    }
    return $self->{signal_r};
}

sub deliver_event {
    my ($self) = @_;
    push @{ $self->{queue} }, { path => '/fake/event' };
    syswrite( $self->{queue_w}, 'E', 1 );
    return 1;
}

sub read_events {
    my ($self) = @_;
    while ( !@{ $self->{queue} } ) {

        # The XS shape: a blocking read on the module's own pipe,
        # with no timeout, until the queue is populated.
        my $byte;
        my $read = sysread( $self->{queue_r}, $byte, 1 );
        die "fake queue pipe closed\n" if defined $read && $read == 0;
    }
    my @events = @{ $self->{queue} };
    $self->{queue} = [];
    return @events;
}

sub stop { return 1 }

1;

__END__

=pod

=head1 NAME

Mac::FSEvents - a test double reproducing the real module's blocking read semantics

=head1 PURPOSE

Stand in for the real Mac::FSEvents on platforms where it is not
installed, with the two load behaviours the macOS watcher backend
depends on: the watched handle signals readable at stream start
while the event queue is empty, and read_events waits on the
queue with no timeout until an event is delivered.

=head1 WHY IT EXISTS

Item 74: the macOS backend of the indicator watcher polls the
watched handle and then calls read_events, which waits on a
different descriptor with no bound, so a poll can park forever.
The suite's leg is Linux, where the real module and the macOS
backend never run; pinning the defect there needs a double whose
blocking shape is faithful to the real XS, not a stub that
returns at once and hides the defect.

=head1 WHEN TO USE

Use only from tests of the macOS watcher backend, by placing
this file's directory ahead of the real module in @INC for the
duration of the backend's construction. Never use it where the
real Mac::FSEvents is installed, and never in product code.

=head1 HOW TO USE

    local @INC = ( 't/lib-fake', @INC );
    my $backend = Developer::Dashboard::IndicatorStore::Watch::_macos_backend();

The double's deliver_event() method plays the operating system:
it queues an event and wakes a blocked read_events().

=head1 WHAT USES IT

t/1042-macos-watch-bounded-wait.t, the item 74 pins for the
macOS watcher backend's bounded wait.

=head1 EXAMPLES

A stream that has signalled its handle but delivered nothing is
the defect's shape:

    my ( $watch, $error ) = $backend->{configure_paths}->( [$dir] );
    # $watch->{handle} polls readable; $watch->{stream}->read_events
    # would wait indefinitely - the behaviour under pin.

=cut
