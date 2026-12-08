# Test the async icmp mode: ping() only sends, ack() collects the replies.
# Root access or a Linux ping socket is required.

use strict;
use Config;
use Test::More;

BEGIN {
  unless (eval "require Socket") {
    plan skip_all => 'no Socket';
  }
  unless ($Config{d_getpbyname}) {
    plan skip_all => 'no getprotobyname';
  }
}
use Net::Ping;

eval { Net::Ping->new({proto => "tcp", async => 1}) };
like($@, qr/async is only supported with the "icmp" and "icmpv6" protocols/,
     "async requires icmp");

SKIP: {
  skip "icmp ping requires root privileges.", 13 if $^O eq 'MSWin32';
  my $p = eval { Net::Ping->new({proto => "icmp", async => 1, timeout => 2}) };
  # no root, or no CAP_NET_RAW and no ping_group_range in a container
  skip "no icmp socket: $@", 13 unless $p;

  is_deeply([$p->ack], [], "ack without ping");
  # Hopefully this is never a routeable host
  my $fail_ip = $ENV{NET_PING_FAIL_IP} || "192.0.2.0";
  is($p->ping("127.0.0.1"), 1, "ping 127.0.0.1 sends #$_") for 1..3;
  # fails to send without a route
  $p->ping($fail_ip, 1);

  my %seqs;
  while (my ($host, $rtt, $ip, $seq, $ttl) = $p->ack) {
    is("$host $ip", "127.0.0.1 127.0.0.1", "ack from 127.0.0.1 seq $seq");
    $seqs{$seq}++;
    if ($p->{dgram}) {
      ok(!defined $ttl, "no reply ttl with a ping socket");
    } else {
      like($ttl, qr/^\d+$/, "reply ttl");
    }
  }
  is(scalar keys %seqs, 3, "3 replies with distinct sequence numbers");
  ok($p->nack($fail_ip), "no reply from $fail_ip: " . $p->nack($fail_ip));

  $p->close;
  is($p->ping("127.0.0.1"), 1, "ping after close");
  is(scalar $p->ack, "127.0.0.1", "ack after close");

  SKIP: {
    skip "127.0.0.2 is not local on $^O", 3 unless $^O eq 'linux';
    $p->ping("127.0.0.1");
    $p->ping("127.0.0.2");
    is(scalar $p->ack("127.0.0.2"), "127.0.0.2", "ack(host) returns that host");
    is(scalar $p->ack, "127.0.0.1", "ack() returns the other host");
    is_deeply([$p->ack], [], "all replies collected");
  }
}

done_testing;
