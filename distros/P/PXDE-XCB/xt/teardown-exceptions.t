# Build with DEFINE=-DPXDE_XCB_TEST_FAULTS before running this maintainer test.
use strict;
use warnings;
use Test::More;
use lib 't';
use Server;
use PXDE::XCB;
my $server = Server->start;
my $x = PXDE::XCB->new(display => $server->display);
my $root = $x->screen->{root};
my $caught = 0;
for (1..1000) {
    local $ENV{PXDE_XCB_FAIL_DECODE} = 1;
    eval { $x->query_tree($root) };
    $caught++ if $@ =~ /Injected reply decode exception/;
}
is($caught, 1000, 'all native reply decoding exceptions caught');
is($x->get_geometry($root)->{width}, 800, 'connection survives decoder exceptions');
$x->close;
done_testing;
