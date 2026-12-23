use Test::More;
use t::TestPsgi;
use Plack::Test;
use HTTP::Request;

subtest "Check successful init" => sub {
    my $server = Plack::Test->create( t::TestPsgi->run( {} ) );

    my $req = HTTP::Request->new( GET => "/" );
    $req->header( Accept => "text/html" );
    my $res = $server->request($req);
    is( $res->code, 200, "Returned HTTP code 200" );
    like( $res->content, qr/Body lines/, "Found expected message in body" );
};

subtest "sendError escapes the message (#3890)" => sub {
    my $server = Plack::Test->create( t::TestPsgi->run( {} ) );
    my $msg    = '%3Cscript%3Ealert(1)%3C%2Fscript%3E%22%26';

    # HTML page
    my $req = HTTP::Request->new( GET => "/error?msg=$msg" );
    $req->header( Accept => "text/html" );
    my $res = $server->request($req);
    is( $res->code, 400, "Returned HTTP code 400" );
    unlike( $res->content, qr/<script>/, "Message is not injected as HTML" );
    like(
        $res->content,
        qr/&lt;script&gt;alert\(1\)&lt;\/script&gt;&quot;&amp;/,
        "Message is HTML-escaped"
    );
    like(
        $res->header('Content-Security-Policy'),
        qr/default-src 'none'/,
        "Restrictive CSP sent with the error page"
    );
    is( $res->header('X-Content-Type-Options'),
        'nosniff', "nosniff sent with the error page" );

    # SOAP fault
    $req = HTTP::Request->new( GET => "/error?msg=$msg" );
    $req->header( SOAPAction => "test" );
    $res = $server->request($req);
    is( $res->code, 400, "Returned HTTP code 400" );
    unlike( $res->content, qr/<script>/, "Message is not injected as XML" );
    like(
        $res->content,
qr#<Faultstring>&lt;script&gt;alert\(1\)&lt;/script&gt;&quot;&amp;\.</Faultstring>#,
        "Message is XML-escaped"
    );

    # JSON is left to the JSON encoder
    $req = HTTP::Request->new( GET => "/error?msg=$msg" );
    $req->header( Accept => "application/json" );
    $res = $server->request($req);
    is( $res->code, 400, "Returned HTTP code 400" );
    is(
        JSON::from_json( $res->content )->{error},
        '<script>alert(1)</script>"&',
        "JSON error message is unchanged"
    );
};

done_testing();
