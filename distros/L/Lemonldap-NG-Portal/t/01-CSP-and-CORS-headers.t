use warnings;
use Test::More;
use strict;
use IO::String;
use MIME::Base64;

require 't/test-lib.pm';

my $res;

my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel          => 'error',
            useSafeJail       => 1,
            corsAllow_Origin  => '',
            corsAllow_Methods => 'POST',
            cspFormAction     => '*',
            cspFrameAncestors => 'test.example.com',
            customToTrace     => 'mail',
            checkStateSecret  => 'x',
            checkState        => 1,
        }
    }
);

# Test request from alternate vhost to portal
checkCorsAllowed( $client, "http://auth.example.com",    1 );
checkCorsAllowed( $client, "http://auth.example.com:80", 1 );
checkCorsAllowed( $client, "http://auth.example.comm",   0 );
checkCorsAllowed( $client, "http://auth.example.co",     0 );
checkCorsAllowed( $client, "http://example.com",         0 );
checkCorsAllowed( $client, "https://auth.example.com",   0 );

# Test normal first access
# ------------------------
ok( $res = $client->_get('/'), 'Unauth JSON request' );
count(1);
expectReject($res);

ok( $res = $client->_get('/ping'), 'Unauth JSON request' );
count(1);
checkCorsPolicy($res);

# Test "first access" with good url
ok(
    $res =
      $client->_get( '/', query => 'url=aHR0cDovL3Rlc3QxLmV4YW1wbGUuY29tLw==' ),
    'Unauth ajax request with good url'
);
count(1);
expectReject($res);

# Login page with good url: its host is allowed in form-action
ok(
    $res = $client->_get(
        '/',
        query  => 'url=aHR0cDovL3Rlc3QxLmV4YW1wbGUuY29tLw==',
        accept => 'text/html'
    ),
    'Unauth request with good url'
);
count(1);
like(
    getHeader( $res, 'Content-Security-Policy' ),
    qr%form-action \* http://test1\.example\.com;%,
    ' urldc host added to CSP form-action'
);
count(1);
expectNoCrLfInHeaders($res);

# Percent-encoded delimiters in the host of url (#3861)
foreach my $url (
    'https://test1.example.com%2F%0D%0ARefresh:%200;url=https:%2F%2Fevil.tld',
    'https://test1.example.com%2F%0D%0AX-Injected:%201',
    'https://test1.example.com%2F%20report-uri%20https:%2F%2Fevil.tld',
  )
{
    ok(
        $res = $client->_get(
            '/',
            query  => 'url=' . encode_base64( $url, '' ),
            accept => 'text/html'
        ),
        "Unauth request with url $url"
    );
    count(1);
    expectPortalError( $res, 37, ' Bad url refused' );
    expectNoCrLfInHeaders($res);
    unlike( getHeader( $res, 'Content-Security-Policy' ),
        qr/evil|Injected/, ' Nothing injected in CSP' );
    count(1);

    ok(
        $res = $client->_get(
            '/', query => 'url=' . encode_base64( $url, '' )
        ),
        "Unauth JSON request with url $url"
    );
    count(1);
    expectReject( $res, 401, 37 );
}

# sendError (#2380)
ok( $res = $client->_get( '/checkstate', accept => 'text/html' ),
    'Get error page' );
count(1);
checkCorsPolicy($res);

ok( $res = $client->_options( '/', accept => 'text/html' ), 'Get Menu' );
count(1);

checkCorsPolicy($res);

ok( $res = $client->_get( '/', accept => 'text/html' ), 'Get Menu' );
ok( $res->[2]->[0] =~ m%<span id="languages"></span>%, ' Language icons found' )
  or print STDERR Dumper( $res->[2]->[0] );
count(2);

checkCorsPolicy($res);

my %headers = @{ $res->[1] };

#CSP
ok(
    $headers{'Content-Security-Policy'} =~
m%default-src 'self';img-src 'self' data:;style-src 'self';font-src 'self';connect-src 'self';script-src 'self';form-action \*;frame-ancestors test\.example\.com;%,
    'CSP header values found'
) or print STDERR Dumper( $res->[1] );
ok( $headers{'X-Frame-Options'} eq 'ALLOW-FROM test.example.com;',
    'X-Frame-Options "ALLOW-FROM" found' )
  or print STDERR Dumper( $res->[1] );
count(2);

# Try to authenticate with good password
# --------------------------------------
ok(
    $res = $client->_post(
        '/',
        IO::String->new('user=dwho&password=dwho'),
        length => 23,
    ),
    'Auth query'
);
count(1);
expectOK($res);
my $id        = expectCookie($res);
my $rawCookie = getHeader( $res, 'Set-Cookie' );
ok( $rawCookie =~ /;\s*SameSite=Lax/, 'Found SameSite=Lax (default)' );
count(1);

# Try to get a redirection for an auth user with a valid url
# ----------------------------------------------------------
ok(
    $res = $client->_get(
        '/',
        query  => 'url=aHR0cDovL3Rlc3QxLmV4YW1wbGUuY29tLw==',
        cookie => "lemonldap=$id",
        accept => 'text/html'
    ),
    'Auth ajax request with good url'
);
count(1);
expectRedirection( $res, 'http://test1.example.com/' );
expectAuthenticatedAs( $res, 'dwho' );

ok(
    $res = $client->_get(
        'http://test1.example.com/',
        cookie => "lemonldap=$id",
        accept => 'text/html'
    ),
    'Get test1'
);
count(1);

%headers = @{ $res->[1] };

# Lm-Remote headers
ok( $headers{'Lm-Remote-User'} eq 'dwho', "Lm-Remote-User found" )
  or print STDERR Dumper( $res->[1] );
ok( $headers{'Lm-Remote-Custom'} eq 'dwho@badwolf.org',
    "Lm-Remote-Custom found" )
  or print STDERR Dumper( $res->[1] );
ok( $headers{'X-Frame-Options'} eq 'ALLOW-FROM test.example.com;',
    'X-Frame-Options "ALLOW-FROM" found' )
  or print STDERR Dumper( $res->[1] );
count(3);

checkCorsPolicy($res);

$client->logout($id);

subtest "Test cspGetHost function" => sub {
    my @cases = (
        [ undef                             => undef ],
        [ ""                                => undef ],
        [ "invalid"                         => undef ],
        [ "/relative/url"                   => undef ],
        [ "http://test.com/test"            => "http://test.com" ],
        [ "http://test.com:80/test"         => "http://test.com" ],
        [ "http://test.com:81/test"         => "http://test.com:81" ],
        [ "https://test.com/test"           => "https://test.com" ],
        [ "https://test.com:443/test"       => "https://test.com" ],
        [ "custom.scheme://something?param" => "custom.scheme:" ],
        [ "https://a_b.test.com/test"       => "https://a_b.test.com" ],
        [ "http://[::1]:81/test"            => "http://[::1]:81" ],
        [ "http://[::1]/"                   => "http://[::1]" ],
        [ "javascript:alert(1)"             => undef ],
        [ "data:text/html,x"                => undef ],
        [ "file:///etc/passwd"              => undef ],

        # URI->host is percent-decoded (#3861)
        [ "https://test.com%2F%0D%0AX-Injected:%201"         => undef ],
        [ "https://test.com%2F%20report-uri%20https:%2F%2Fa" => undef ],
        [ "https://test.com%3B:81/"                          => undef ],
        [ "https://[::1%0D%0AX-Injected:%201]/"              => undef ],
    );
    while ( my $case = shift @cases ) {
        my ( $input, $output ) = @$case;
        is( $client->p->cspGetHost($input),
            $output, "Correct CSP source for $input" );
    }
};
count(1);

clean_sessions();

done_testing( count() );

sub expectNoCrLfInHeaders {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ($res) = @_;
    my @bad = grep { /[\r\n]/ } @{ $res->[1] };
    ok( !@bad, ' No CR or LF in response headers' )
      or explain( \@bad, 'no CR or LF' );
    count(1);
}

sub checkCorsAllowed {
    my ( $client, $origin, $result ) = @_;
    ok(
        my $res = $client->_get( '/', custom => { HTTP_ORIGIN => "$origin" } ),
        "Unauth JSON request from $origin"
    );
    my %headers = @{ $res->[1] };
    if ($result) {
        is( $headers{'Access-Control-Allow-Origin'},
            $origin, "$origin is allowed" );
    }
    else {
        ok( !$headers{'Access-Control-Allow-Origin'},
            "$origin is not allowed" );
    }
    count(2);
}

sub checkCorsPolicy {
    my ($res) = @_;
    my %headers = @{ $res->[1] };

    ok( !defined $headers{'Access-Control-Allow-Origin'},
        "CORS origin '' found" )
      or print STDERR Dumper( $res->[1] );
    ok( $headers{'Access-Control-Allow-Credentials'} eq 'true',
        "CORS credentials 'true' found" )
      or print STDERR Dumper( $res->[1] );
    ok( $headers{'Access-Control-Allow-Headers'} eq '*',
        "CORS headers '*' found" )
      or print STDERR Dumper( $res->[1] );
    ok( $headers{'Access-Control-Allow-Methods'} eq 'POST',
        "CORS methods 'POST' found" )
      or print STDERR Dumper( $res->[1] );
    ok( $headers{'Access-Control-Expose-Headers'} eq '*',
        "CORS expose-headers '*' found" )
      or print STDERR Dumper( $res->[1] );
    ok( $headers{'Access-Control-Max-Age'} eq '86400',
        "CORS max-age '86400' found" )
      or print STDERR Dumper( $res->[1] );
    count(6);
}
