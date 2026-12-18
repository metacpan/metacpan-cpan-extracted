use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/lib";

# Hide URI::Escape so the module falls back to its own RFC 3986 escaping.
BEGIN {
    unshift @INC, sub { die "hidden for this test\n" if $_[1] eq 'URI/Escape.pm'; return };
}

use Test::More tests => 3;
use FakeHTTP;
use WebService::IGamingTools;

ok( !$INC{'URI/Escape.pm'}, 'URI::Escape not loaded' );

my $http = FakeHTTP->new;
my $igt  = WebService::IGamingTools->new( api_key => 'k', http => $http );
$http->push_json( { next => undef, results => [] } );
$igt->search_slots( search => "Gem's & \x{2603} ~a_b.c-d", released_after => '2025-01-01' );
is( $http->last_request->{url},
    'https://i-gaming.tools/api/v1/slots/?search=Gem%27s%20%26%20%E2%98%83%20~a_b.c-d&released_after=2025-01-01',
    'escaped as UTF-8, unreserved kept' );

$http->push_json( { slug => 'x' } );
$igt->get_provider('a b');
is( $http->last_request->{url}, 'https://i-gaming.tools/api/v1/providers/a%20b/', 'slug escaped' );
