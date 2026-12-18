use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test::More;
use Scalar::Util qw(blessed);

use FakeHTTP;
use WebService::IGamingTools;

sub client {
    my $http = FakeHTTP->new;
    return ( WebService::IGamingTools->new( api_key => 'test-key', http => $http, @_ ), $http );
}

sub error_of(&) {
    my $code = shift;
    return eval { $code->(); 1 } ? undef : $@;
}

sub is_error {
    my ( $err, $name ) = @_;
    ok( blessed $err && $err->isa('WebService::IGamingTools::Error'), "$name: Error object" )
      or diag( "got: " . ( defined $err ? $err : 'no error' ) );
}

subtest 'no key' => sub {
    my ( $igt, $http ) = client( api_key => '   ' );
    my $err = error_of { $igt->list_providers };
    is_error( $err, 'no key' );
    is( $err->status, 0, 'status 0' );
    is( $err->message, 'No iGaming Tools API key is set.', 'message' );
    is( "$err", $err->message, 'stringifies to message' );
    is( scalar $http->requests, 0, 'no request sent' );
    $igt = WebService::IGamingTools->new( http => $http );
    is_error( error_of { $igt->get_slot('x') }, 'undef key' );
};

subtest 'detail' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( { detail => 'Invalid token.' }, 401 );
    my $err = error_of { $igt->list_providers };
    is_error( $err, '401' );
    is( $err->status, 401, 'status' );
    is( $err->detail, 'Invalid token.', 'detail' );
    is( $err->message, 'iGaming Tools API answered HTTP 401: Invalid token.', 'message' );
    is( $err->code, undef, 'no code' );
    is_deeply( $err->field_errors, {}, 'no field errors' );
    unlike( "$err", qr/test-key/, 'key not echoed' );
};

subtest 'code and field_errors' => sub {
    my ( $igt, $http ) = client();
    $http->push_json(
        { detail => 'Validation error.', code => 'validation_error', field_errors => { rtp_min => ['Enter a number.'], ordering => 'Bad value.' } },
        400 );
    my $err = error_of { $igt->search_slots( rtp_min => 'abc' ) };
    is_error( $err, '400' );
    is( $err->status, 400,                 'status' );
    is( $err->detail, 'Validation error.', 'detail' );
    is( $err->code,   'validation_error',  'code' );
    is_deeply( $err->field_errors, { rtp_min => ['Enter a number.'], ordering => ['Bad value.'] }, 'field errors as lists' );

    $http->push_json( { detail => 'Not found.', code => 'not_found' }, 404 );
    $err = error_of { $igt->get_slot('nope') };
    is( $err->status, 404, '404 status' );
    is( $err->code, 'not_found', '404 code' );
};

subtest 'field errors without detail are joined' => sub {
    my ( $igt, $http ) = client();
    $http->push_json( { rtp_min => ['A valid number is required.'], ordering => 'Bad value.' }, 400 );
    my $err = error_of { $igt->search_slots( rtp_min => 'abc' ) };
    is( $err->detail, 'ordering: Bad value.; rtp_min: A valid number is required.', 'sorted, joined' );
};

subtest 'non-JSON error body' => sub {
    my ( $igt, $http ) = client();
    $http->push_raw( status => 502, reason => 'Bad Gateway', content => '<html>Bad gateway</html>' );
    my $err = error_of { $igt->get_provider('x') };
    is_error( $err, '502' );
    is( $err->status, 502, 'status' );
    is( $err->detail, 'Bad Gateway', 'reason phrase' );

    $http->push_raw( status => 500, reason => '', content => '' );
    is( ( error_of { $igt->get_provider('x') } )->detail, 'error', 'fallback detail' );

    $http->push_raw( status => 400, reason => 'Bad Request', content => '["one","two"]' );
    is( ( error_of { $igt->list_news } )->detail, '["one","two"]', 'non-object JSON body' );
};

subtest 'transport failure' => sub {
    my ( $igt, $http ) = client();
    $http->push_raw( status => 599, reason => 'Internal Exception', content => "Could not connect to 'i-gaming.tools:443': timeout\n" );
    my $err = error_of { $igt->list_regulators };
    is_error( $err, '599' );
    is( $err->status, 0, 'status 0' );
    like( $err->message, qr/^Could not reach the iGaming Tools API: Could not connect .*timeout$/, 'message' );
};

subtest 'bad success answers' => sub {
    my ( $igt, $http ) = client();
    $http->push_raw( status => 200, reason => 'OK', content => 'not json' );
    like( error_of { $igt->get_slot('x') }, qr/not JSON/, 'not JSON' );
    $http->push_raw( status => 200, reason => 'OK', content => '[1,2]' );
    like( error_of { $igt->get_slot('x') }, qr/not an object/, 'not an object' );
    $http->push_json( { next => undef } );
    my $err = error_of { $igt->list_news };
    is_error( $err, 'no results' );
    is( $err->message, 'Unexpected list answer from /news/.', 'list without results' );
};

subtest 'error object API' => sub {
    my $e = WebService::IGamingTools::Error->new( message => 'm', status => 418, detail => 'd', code => 'c', field_errors => { f => ['x'] } );
    is( $e->message, 'm' );
    is( $e->status,  418 );
    is( $e->detail,  'd' );
    is( $e->code,    'c' );
    is_deeply( $e->field_errors, { f => ['x'] } );
    ok( $e, 'true in boolean context' );
    my $thrown = error_of { WebService::IGamingTools::Error->throw( message => 'boom' ) };
    is( ref $thrown, 'WebService::IGamingTools::Error', 'throw dies with the object' );
};

done_testing;
