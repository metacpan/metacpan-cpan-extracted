use Test::More;

use strict;
use warnings;
use lib 't/lib';

use SPVM 'TestCase::IO::Socket::IP';

my $api = SPVM::api();

my $start_memory_blocks_count = $api->get_memory_blocks_count;

{
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_new);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_peerport);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_sockport);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_peerhost);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_sockhost);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_sockaddr);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_peeraddr);
  
  ok(SPVM::TestCase::IO::Socket::IP->ipv4_sockaddr);
}

ok(SPVM::TestCase::IO::Socket::IP->accept);

# TODO
# ok(SPVM::TestCase::IO::Socket::IP->accept_timeout_only_field_value);
# ok(SPVM::TestCase::IO::Socket::IP->read_timeout);

ok(SPVM::TestCase::IO::Socket::IP->udp);

ok(SPVM::TestCase::IO::Socket::IP->udp_send);

$api->destroy_runtime_permanent_vars;

my $end_memory_blocks_count = $api->get_memory_blocks_count;
is($end_memory_blocks_count, $start_memory_blocks_count);

done_testing;

