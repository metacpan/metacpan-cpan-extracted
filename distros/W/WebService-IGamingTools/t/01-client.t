use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::More;
use JSON::PP ();
use Scalar::Util qw(blessed);

use FakeHTTP;
use WebService::IGamingTools;

my $BASE = 'https://i-gaming.tools/api/v1';

sub client {
    my $http = FakeHTTP->new;
    my $igt  = WebService::IGamingTools->new( api_key => 'test-key', http => $http, @_ );
    return ( $igt, $http );
}

sub page { my ( $results, $next ) = @_; return { next => $next, previous => undef, results => $results } }

# Runs code that must die and returns what it died with.
sub dies_with(&) {
    my $code = shift;
    my $ok   = eval { $code->(); 1 };
    return $ok ? undef : $@;
}

subtest 'constructor defaults' => sub {
    my $igt = WebService::IGamingTools->new( api_key => 'k' );
    is( $igt->base_url, $BASE, 'default base URL' );
    is( $igt->timeout,  30,    'default timeout' );
    isa_ok( $igt->{http}, 'HTTP::Tiny' );
    my $custom = WebService::IGamingTools->new( api_key => 'k', base_url => 'http://localhost:8000/api/v1///', timeout => 5 );
    is( $custom->base_url, 'http://localhost:8000/api/v1', 'trailing slashes trimmed' );
    is( $custom->{http}->timeout, 5, 'timeout passed to HTTP::Tiny' );
    ok( dies_with { WebService::IGamingTools->new( api_key => 'k', http => {} ) }, 'http must be an object with get' );
};

subtest 'auth and headers' => sub {
    my ( $igt, $http ) = client( api_key => "  test-key \n" );
    $http->push_json( page( [] ) );
    $igt->list_providers;
    my $req = $http->last_request;
    is( $req->{url}, "$BASE/providers/", 'URL without query' );
    is( $req->{headers}{Authorization}, 'Token test-key', 'Token auth header, key trimmed' );
    is( $req->{headers}{Accept}, 'application/json', 'Accept header' );
    like( $req->{headers}{'User-Agent'}, qr{^igaming-tools-perl/0\.01$}, 'User-Agent' );
    unlike( $req->{url}, qr/test-key/, 'key is not in the URL' );
};

subtest 'search_slots params' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( page( [ { slug => 'big-bass', name => 'Big Bass' } ] ) );
    my $res = $igt->search_slots(
        search        => 'big bass & co',
        provider      => 'pragmatic-play',
        has_bonus_buy => JSON::PP::true,
        rtp_min       => 96,
        rtp_max       => '',
        volatility    => undef,
        page_size     => 20,
    );
    is( $http->last_request->{url},
        "$BASE/slots/?search=big%20bass%20%26%20co&provider=pragmatic-play&has_bonus_buy=true&rtp_min=96&page_size=20",
        'empty and undef dropped, bool as true, escaped, documented order' );
    is_deeply( $res, { results => [ { slug => 'big-bass', name => 'Big Bass' } ], next_cursor => undef }, 'page shape' );
};

subtest 'boolean forms' => sub {
    my ( $igt, $http ) = client();
    my @cases = (
        [ JSON::PP::false, 'false' ], [ \1, 'true' ], [ \0, 'false' ],
        [ 1, 'true' ], [ 0, 'false' ], [ 'true', 'true' ], [ 'false', 'false' ],
    );
    for my $c (@cases) {
        $http->push_json( page( [] ) );
        $igt->search_slots( has_bonus_buy => $c->[0] );
        like( $http->last_request->{url}, qr/\?has_bonus_buy=\Q$c->[1]\E$/, "has_bonus_buy => " . ( ref $c->[0] ? 'ref' : $c->[0] ) );
    }
};

subtest 'hashref params and unknown params' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( page( [] ) );
    $igt->list_regulators( { country => 'Malta', search => 'gaming' } );
    is( $http->last_request->{url}, "$BASE/regulators/?search=gaming&country=Malta", 'hash reference accepted' );

    my $err = dies_with { $igt->list_providers( colour => 'red', country => 'Malta' ) };
    like( $err, qr/Unknown parameter\(s\): colour\. Accepted: search, country, page_size, cursor/, 'unknown param dies' );
    ok( !blessed $err, 'argument error is a plain message' );

    $err = dies_with { $igt->search_slots( search => [ 'a', 'b' ] ) };
    like( $err, qr/"search" must be a string, number or boolean/, 'reference value dies' );

    $err = dies_with { $igt->list_news('odd') };
    like( $err, qr/name => value pairs/, 'odd list dies' );
    is( scalar $http->requests, 1, 'no request for bad arguments' );
};

subtest 'list_news params' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( page( [ { title => 'x' } ] ) );
    my $res = $igt->list_news( brand_slug => 'mga', language => 'en', published_after => '2026-01-01T00:00:00+00:00', page_size => 5 );
    is( $http->last_request->{url},
        "$BASE/news/?brand_slug=mga&language=en&published_after=2026-01-01T00%3A00%3A00%2B00%3A00&page_size=5", 'news query' );
    is( scalar @{ $res->{results} }, 1, 'one article' );
};

subtest 'pagination' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( page( [ { slug => 'a' } ], "$BASE/providers/?country=Malta&cursor=cD0yMDI2LTA%3D&page_size=1" ) );
    $http->push_json( page( [ { slug => 'b' } ], undef ) );
    my %params = ( country => 'Malta', page_size => 1 );
    my @seen;
    while (1) {
        my $page = $igt->list_providers(%params);
        push @seen, map { $_->{slug} } @{ $page->{results} };
        last unless defined $page->{next_cursor};
        is( $page->{next_cursor}, 'cD0yMDI2LTA=', 'cursor parsed and unescaped from next' );
        $params{cursor} = $page->{next_cursor};
    }
    is_deeply( \@seen, [qw(a b)], 'walked both pages' );
    is( ( $http->requests )[1]{url}, "$BASE/providers/?country=Malta&page_size=1&cursor=cD0yMDI2LTA%3D", 'cursor sent with same filters' );

    for my $next ( '', "$BASE/providers/", "$BASE/providers/?page_size=1", "$BASE/providers/?cursor=" ) {
        $http->push_json( page( [], $next ) );
        is( $igt->list_providers->{next_cursor}, undef, "no cursor in '$next'" );
    }
    $http->push_json( page( [], "$BASE/news/?cursor=a+b%2Fc&x=1" ) );
    is( $igt->list_news->{next_cursor}, 'a b/c', 'plus and percent decoded' );
};

subtest 'get_slot unwraps data' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( { data => { slug => 'big-bass', rtp_variants => [ { variant => 'default', rtp => 96.71 } ] }, screenshots => [] } );
    my $slot = $igt->get_slot(' /big-bass/ ');
    is( $http->last_request->{url}, "$BASE/slots/big-bass/", 'slug trimmed' );
    is( $slot->{slug}, 'big-bass', 'data unwrapped' );
    ok( !exists $slot->{screenshots}, 'envelope dropped' );

    $http->push_json( { slug => 'flat' } );
    is( $igt->get_slot('flat')->{slug}, 'flat', 'answer without data returned as is' );
};

subtest 'get_provider' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( { slug => 'pragmatic-play', name => 'Pragmatic Play', licences => [] } );
    my $p = $igt->get_provider('pragmatic-play');
    is( $http->last_request->{url}, "$BASE/providers/pragmatic-play/", 'provider URL' );
    is( $p->{name}, 'Pragmatic Play', 'record returned' );

    $http->push_json( { slug => 'x' } );
    $igt->get_provider('a b?c');
    is( $http->last_request->{url}, "$BASE/providers/a%20b%3Fc/", 'slug escaped' );
};

subtest 'slug validation' => sub {
    my ( $igt, $http ) = client();
    for my $bad ( undef, '', '   ', '/', '.', '..', '/../', 'a/b', [] ) {
        my $err = dies_with { $igt->get_slot($bad) };
        like( $err, qr/Give one slug/, 'get_slot rejects ' . ( defined $bad ? "'$bad'" : 'undef' ) );
        $err = dies_with { $igt->get_provider($bad) };
        like( $err, qr/Give one slug/, 'get_provider rejects it too' );
    }
    is( scalar $http->requests, 0, 'no request sent' );
};

subtest 'list_regulators and search_slots return pages' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( page( [ { slug => 'mga' } ], "$BASE/regulators/?cursor=abc" ) );
    is_deeply( $igt->list_regulators( page_size => 1 ), { results => [ { slug => 'mga' } ], next_cursor => 'abc' }, 'regulators page' );
};

done_testing;
