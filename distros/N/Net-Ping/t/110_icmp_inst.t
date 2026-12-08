# Test to make sure object can be instantiated for icmp protocol.
# Root access or a Linux ping socket is required to actually perform icmp testing.

use strict;
use Config;

BEGIN {
  unless (eval "require Socket") {
    print "1..0 \# Skip: no Socket\n";
    exit;
  }
  unless ($Config{d_getpbyname}) {
    print "1..0 \# Skip: no getprotobyname\n";
    exit;
  }
}

use Test::More tests => 2;
BEGIN {use_ok('Net::Ping')};

SKIP: {
  my $p = eval { new Net::Ping "icmp" };
  # no root, or no CAP_NET_RAW and no ping_group_range in a container
  skip "no icmp socket: $@", 1
    if $@ =~ /icmp ping requires root privilege|icmp socket error/;
  isa_ok($p, 'Net::Ping', 'object can be instantiated for icmp protocol');
}
