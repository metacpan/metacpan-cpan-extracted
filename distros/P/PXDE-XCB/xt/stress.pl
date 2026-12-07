use strict;
use warnings;
use lib 't';
use Server;
use PXDE::XCB;
my $server = Server->start;
my $count = $ENV{PXDE_XCB_STRESS_CYCLES} || 1000;
sub rss {
    open my $status, '<', '/proc/self/status' or return 'unavailable';
    while (<$status>) { return $1 if /^VmRSS:\s+(.*)/ }
    return 'unavailable';
}
print "Initial RSS: ", rss(), "\n";
my @before = glob '/proc/self/fd/*';
for (1 .. $count) {
    my $x = PXDE::XCB->new(display => $server->display);
    die 'screen missing' unless $x->screen->{root};
    if ($_ % 2) { $x->close; $x->close }
    eval { die "intentional exception\n" };
    eval { PXDE::XCB->new(display => "bad\0display") };
    print "Connection cycle $_ RSS: ", rss(), "\n" if $_ % 1000 == 0;
}
my @after = glob '/proc/self/fd/*';
die 'file descriptor leak' unless @before == @after;
print "Completed $count connection cycles; descriptor count unchanged.\n";
my $x = PXDE::XCB->new(display => $server->display);
my $root = $x->screen->{root};
my $w = $x->create_window($root, 10, 10);
my $atom = $x->intern_atom('_PXDE_STRESS');
$x->select_input($w, 1<<22);
my $events = 0;
for (1..$count) {
    $x->change_property($w, $atom, $atom, 32, pack('L*', $_, 0xffffffff));
    die 'bad property' unless $x->get_property($w, $atom)->{value} eq pack('L*', $_, 0xffffffff);
    $events++ while $x->poll_event;
    my $result = $x->request('get_geometry', 0)->wait;
    die 'missing error' unless $result->{status} eq 'error';
    eval { $x->change_property(0, $atom, $atom, 8, 'bad') };
    die 'missing exception' unless $@ =~ /protocol error/;
}
die 'event loss' unless $events == $count;
# Cross the 16-bit wire-sequence boundary, collect in reverse order, and
# retain one old cookie while many newer requests finish.
my $old = $x->request('get_geometry', $root);
my $requests = $ENV{PXDE_XCB_STRESS_REQUESTS} || 70000;
for (my $i=0; $i<$requests; $i+=100) {
    my @q = map { $x->request('query_tree', $root) } 1..100;
    $x->flush;
    for my $q (reverse @q) { die 'bad reply' unless $q->wait->{status} eq 'reply' }
}
die 'old cookie lost' unless $old->wait->{status} eq 'reply';
my @abandoned = map { $x->request('query_tree', $root) } 1..100;
$x->close;
@abandoned = ();
print "Completed $count property/event/error cycles and $requests async replies across 16-bit wrap.\n";
my @final = glob '/proc/self/fd/*';
die 'descriptor leak after protocol stress' unless @final == @before;
print "Final RSS: ", rss(), "\n";
