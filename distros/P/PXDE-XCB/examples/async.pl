use strict;
use warnings;
use PXDE::XCB;
use Data::Dumper;
my $x = PXDE::XCB->new(display => $ARGV[0]);
my @pending = (
    $x->request('intern_atom', '_NET_CLIENT_LIST'),
    $x->request('query_tree', $x->screen->{root}),
);
$x->flush;
my $deadline = time + 10;
while (@pending) {
    my $progress = 0;
    while (my $event = $x->poll_event) { print Dumper($event); $progress = 1 }
    @pending = grep {
        my $result = $_->poll;
        if (defined $result) { print Dumper($result); $progress = 1; 0 } else { 1 }
    } @pending;
    while (my $event = $x->poll_queued_event) { print Dumper($event); $progress = 1 }
    last unless @pending;
    next if $progress;
    die "X11 reply timeout\n" if time >= $deadline;
    my $read = '';
    vec($read, $x->file_descriptor, 1) = 1;
    select($read, undef, undef, 0.25);
}
$x->close;
