use strict;
use warnings;
use PXDE::XCB qw(PROPERTY_CHANGE);
my $x = PXDE::XCB->new(display => $ARGV[0]);
$x->select_input($x->screen->{root}, PROPERTY_CHANGE);
$x->flush;
my $running = 1;
$SIG{INT} = sub { $running = 0 };
print "Watching root properties; Ctrl-C to stop.\n";
while ($running) {
    # A budget lets the surrounding application do other work between batches.
    my $count = 0;
    while ($count < 64 && (my $event = $x->poll_event)) {
        $count++;
        next unless $event->{name} eq 'PropertyNotify';
        printf "Atom %u changed on window %u (state %u)\n",
            @$event{qw(atom window state)};
    }
    # Put other application work here; do not sleep when the budget was used.
    next if $count == 64;
    my $read = '';
    vec($read, $x->file_descriptor, 1) = 1;
    select($read, undef, undef, 0.25);
}
$x->close;
