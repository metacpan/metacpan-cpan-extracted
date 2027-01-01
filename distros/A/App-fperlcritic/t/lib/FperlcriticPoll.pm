package FperlcriticPoll;

use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

use Time::HiRes ();

=head1 NAME

FperlcriticPoll - wait in a test for an event, and not for a time

=head1 DESCRIPTION

C<poll> calls code until it returns true, or until a deadline passes.  A test
waits with it for the event that it needs, such as a file that a child
writes, or a process that exits.  So the test goes on as soon as the event
happens, and a slow machine makes it slower, not wrong.  The deadline only
stops a test that waits for an event that never happens.

=cut

# Call code every 50 ms until it returns true, or until the seconds pass.
# Returns the last value of the code, so a false value means the deadline.
sub poll {
    my ( $code, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + ( $seconds // 10 );
    my $value    = $code->();
    while ( !$value && Time::HiRes::time() < $deadline ) {
        Time::HiRes::sleep(0.05);
        $value = $code->();
    }
    return $value;
}

1;
