use strict;
use Test::More;
use Plack::Test;
use Lemonldap::NG::Common::PSGI::Request;

use JSON;
use HTTP::Request;
use HTTP::Message::PSGI;

# UTF-8 awareness
use utf8;
my $builder = Test::More->builder;
binmode $builder->output,         ":encoding(utf8)";
binmode $builder->failure_output, ":encoding(utf8)";
binmode $builder->todo_output,    ":encoding(utf8)";

sub build_json_request {
    my ($href) = @_;
    my $header = [ 'Content-Type' => 'application/json; charset=UTF-8' ];
    return HTTP::Request->new( 'POST', "http://www.example.com", $header,
        encode_json($href) );
}

subtest "Request ID" => sub {
    my $req = Lemonldap::NG::Common::PSGI::Request->new(
        HTTP::Request->new( GET => 'http://www.example.com/' )->to_psgi );

    my $request_id = $req->request_id;
    like( $request_id, qr/^\w{16}$/, "Generated request ID" );
    is( $req->request_id, $request_id, "Request ID is stable across calls" );

    my $req2 = Lemonldap::NG::Common::PSGI::Request->new(
        HTTP::Request->new( GET => 'http://www.example.com/' )->to_psgi );
    isnt( $req2->request_id, $request_id,
        "Request ID is different for each request" );

    my $req3 = Lemonldap::NG::Common::PSGI::Request->new(
        HTTP::Request->new( GET => 'http://www.example.com/' )
          ->to_psgi( UNIQUE_ID => 123456 ) );

    is( $req3->request_id, "123456",
        "Request ID is read from UNIQUE_ID env if set" );
};

subtest "Request JSON body" => sub {
    my $req = Lemonldap::NG::Common::PSGI::Request->new(
        build_json_request( { key1 => 123, key2 => "€ncoded" } )->to_psgi );

    ok(1);
    ok( my $obj = $req->jsonBodyToObj, "Found JSON body" );
    is( $obj->{key1}, "123", "Found correct ascii value" );

  TODO: {
        local $TODO = "UTF-8 handling in request is broken, see #2748";
        is( $obj->{key2}, "€ncoded", "Found correct UTF-8 value" );
    }

    # Only the application/json media type is accepted (#3876)
    foreach my $type ( 'application/json', 'Application/JSON;charset=utf-8' ) {
        my $r = Lemonldap::NG::Common::PSGI::Request->new(
            HTTP::Request->new(
                POST => "http://www.example.com",
                [ 'Content-Type' => $type ], '{"a":1}'
            )->to_psgi
        );
        is( eval { $r->jsonBodyToObj->{a} }, 1, "$type is accepted" );
    }
    foreach my $type (
        'text/plain; x=application/json',
        'text/plain;application/json',
        'application/x-www-form-urlencoded; a=application/json',
        'application/jsonp',
      )
    {
        my $r = Lemonldap::NG::Common::PSGI::Request->new(
            HTTP::Request->new(
                POST => "http://www.example.com",
                [ 'Content-Type' => $type ], '{"a":1}'
            )->to_psgi
        );
        is( $r->jsonBodyToObj, undef,              "$type is refused" );
        is( $r->error,         'Data is not JSON', 'Error is set' );
    }
};

subtest "set_param" => sub {

    # set_param() before any read of query_parameters(): the query string must
    # not be replaced by a hash containing only the new parameter (#3771)
    my $req = Lemonldap::NG::Common::PSGI::Request->new(
        HTTP::Request->new( GET => 'http://www.example.com/?a=1&b=2&a=3' )
          ->to_psgi );

    is( $req->set_param( 'x', 'foo' ), 'foo', "set_param returns the value" );

    my $qp = $req->query_parameters;
    is( ref($qp), 'Hash::MultiValue', "query_parameters is a Hash::MultiValue" )
      or diag explain $qp;
    is( $qp->get('x'), 'foo', "New parameter present in query_parameters" );
    is( $qp->get('a'),  3,     "First parameter kept" );
    is( $qp->get('b'),  2,     "Second parameter kept" );
    is_deeply( [ $qp->get_all('a') ], [ 1, 3 ],
        "Repeated parameter kept in query_parameters" );

    is( $req->param('x'), 'foo', "New parameter present in param()" );
    is( $req->param('b'), 2,     "Other parameter present in param()" );

    # Same when query_parameters() has already been read
    my $req2 = Lemonldap::NG::Common::PSGI::Request->new(
        HTTP::Request->new( GET => 'http://www.example.com/?a=1' )->to_psgi );
    is( $req2->query_parameters->get('a'), 1, "query_parameters read first" );
    $req2->set_param( 'x', 'foo' );
    is( $req2->query_parameters->get('a'), 1, "Existing parameter still there" );
    is( $req2->query_parameters->get('x'), 'foo', "New parameter present" );

    # A POST request: body parameters are preserved
    my $req3 = Lemonldap::NG::Common::PSGI::Request->new(
        HTTP::Request->new(
            POST         => 'http://www.example.com/?a=1',
            [ 'Content-Type' => 'application/x-www-form-urlencoded' ],
            'c=3'
        )->to_psgi
    );
    $req3->set_param( 'x', 'foo' );
    is( $req3->query_parameters->get('a'), 1, "Query parameter preserved" );
    is( $req3->body_parameters->get('c'),  3, "Body parameter preserved" );
    is( $req3->param('x'), 'foo', "New parameter present in param()" );
};

done_testing();
