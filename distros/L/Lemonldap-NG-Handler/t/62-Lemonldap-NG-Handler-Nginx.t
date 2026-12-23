use Test::More;
use JSON;
use MIME::Base64;
use Data::Dumper;
use URI::Escape;

BEGIN {
    require 't/test-psgi-lib.pm';
    require 't/custom.pm';
}

init('Lemonldap::NG::Handler::Server::Nginx');

my $res;

subtest "Unauthenticated queries without special AJAX handling" => sub {

    # Unauthentified query, not AJAX
    ok( $res = $client->_get('/'), 'Unauthentified query' );
    ok( ref($res) eq 'ARRAY',      'Response is an array' )
      or explain( $res, 'array' );
    ok( $res->[0] == 401, 'Code is 401' ) or explain( $res->[0], 401 );
    my %h = @{ $res->[1] };
    is(
        $h{Location},
        'http://auth.example.com/?url='
          . uri_escape( encode_base64( 'http://test1.example.com/', '' ) ),
        'Redirection points to portal'
    );

    # Unauthentified query, AJAX
    ok(
        $res = $client->_get(
            '/', undef, undef, undef, HTTP_ACCEPT => "application/json"
        ),
        'Unauthentified query'
    );
    ok( ref($res) eq 'ARRAY', 'Response is an array' )
      or explain( $res, 'array' );
    ok( $res->[0] == 401, 'Code is 401' ) or explain( $res->[0], 401 );
    my %h = @{ $res->[1] };
    is(
        $h{Location},
        'http://auth.example.com/?url='
          . uri_escape( encode_base64( 'http://test1.example.com/', '' ) ),
        'Redirection points to portal'
    );
};
count(1);

subtest "Unauthenticated queries with special AJAX handling" => sub {
    Lemonldap::NG::Handler::Main->tsv->{useRedirectAjaxOnUnauthorized} = 0;

    # Unauthentified query, not AJAX
    ok( $res = $client->_get('/'), 'Unauthentified query' );
    ok( ref($res) eq 'ARRAY',      'Response is an array' )
      or explain( $res, 'array' );
    ok( $res->[0] == 401, 'Code is 401' ) or explain( $res->[0], 401 );
    my %h = @{ $res->[1] };
    is(
        $h{Location},
        'http://auth.example.com/?url='
          . uri_escape( encode_base64( 'http://test1.example.com/', '' ) ),
        'Redirection points to portal'
    );

    # Unauthentified query, AJAX
    ok(
        $res = $client->_get(
            '/', undef, undef, undef, HTTP_ACCEPT => "application/json"
        ),
        'Unauthentified query'
    );
    ok( ref($res) eq 'ARRAY', 'Response is an array' )
      or explain( $res, 'array' );
    ok( $res->[0] == 401, 'Code is 401' ) or explain( $res->[0], 401 );
    my %h = @{ $res->[1] };
    ok( !$h{Location}, "No Location header is specified" );
    Lemonldap::NG::Handler::Main->tsv->{useRedirectAjaxOnUnauthorized} = 1;
};
count(1);

# Authentified queries
# --------------------

# Authorized query
ok(
    $res =
      $client->_get( '/', undef, 'test4.example.com', "lemonldap=$sessionId" ),
    'Authentified query'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
count(2);

# Check headers
%h = @{ $res->[1] };
ok(
    $h{'Lm-Remote-Custom'} eq
'dwho@badwolf.org alias Doctor_Who:users; timelords by using Mozilla/5.0 (X11; VAX4000; rv:43.0) Gecko/20100101 Firefox/143.0 Iceweasel/143.0.1',
    'Lm-Remote-Custom is overwriten'
  )
  or explain(
    \%h,
'Lm-Remote-Custom => "dwho@badwolf.org alias Doctor_Who:users; timelords by using Mozilla/5.0 (X11; VAX4000; rv:43.0) Gecko/20100101 Firefox/143.0 Iceweasel/143.0.1"'
  );
count(1);

# Check that cookie is removed
{
    my $previous, $success;
    my $cookie_count = 0;
    for ( @{ $res->[1] } ) {
        if ( $_ eq "Cookie" ) {
            $success = $previous =~ /^Deleteheader/;
            $cookie_count++;
        }
        $previous = $_;
    }
    is( $cookie_count, 1, "One occurence of Cookie in response headers" );
    ok( $success, "Cookie occurence appears after a Deleteheader instruction" );
    count(2);
}

# Authorized query with cookie
ok(
    $res = $client->_get(
        '/', undef, 'test4.example.com', "a=b; lemonldap=$sessionId; x=y"
    ),
    'Authentified query'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
count(2);

# Check that cookie is modified
{
    %h = @{ $res->[1] };
    my @cookie_occurences = grep { $_ eq "Cookie" } @{ $res->[1] };
    is( scalar(@cookie_occurences),
        1, "One occurence of Cookie in response headers" );
    is( $h{Cookie}, "a=b; x=y", "Correct cookie value" );
    count(2);
}

# Authorized query
ok( $res = $client->_get( '/', undef, undef, "lemonldap=$sessionId" ),
    'Authentified query' );
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
count(2);

# Check headers
%h = @{ $res->[1] };
ok( $h{'Headername1'} eq 'Auth-User', 'Headername1 is set to "Auth-User"' )
  or explain( \%h, 'Headername1 => "Auth-User"' );
ok( $h{'Headervalue1'} eq 'dwho', 'Headervalue1 is set to "dwho"' )
  or explain( \%h, 'Headervalue1 => "dwho"' );
ok(
    $h{'Lm-Remote-Custom'} eq 'dwho@badwolf.org',
    'Lm-Remote-Custom is set "dwho@badwolf.org"'
) or explain( \%h, 'Lm-Remote-User => "dwho@badwolf.org"' );
count(3);

# Control characters in session data must not inject headers (#3888)
my $evilId = 'f5eec18ebb9bc96352595e2d8ce962e8ecf7af7c9a98cb9a43f9cd181cf4b546';
Lemonldap::NG::Common::Session->new( {
        hashStore            => $ENV{LLNG_HASHED_SESSION_STORE},
        storageModule        => 'Apache::Session::File',
        storageModuleOptions => { Directory => 't/sessions' },
        id                   => $evilId,
        force                => 1,
        kind                 => 'SSO',
        info                 => {
            uid => "dwho\nHeadername2: Auth-User\r\nHeadervalue2: admin\0",
            _whatToTrace        => "dwho\nLm-Remote-User: admin",
            mail                => "dwho\@badwolf.org\nLm-Remote-Custom: x",
            groups              => 'users',
            hGroups             => { users => {} },
            ipAddr              => '127.0.0.1',
            authenticationLevel => 2,
            _utime              => time,
        }
    }
);
ok(
    $res = $client->_get( '/', undef, undef, "lemonldap=$evilId" ),
    'Authentified query with control characters in session data'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
%h = @{ $res->[1] };
is( scalar( grep { defined $_ and /[\r\n\0]/ } @{ $res->[1] } ),
    0, 'No control character in response headers' );
is( $h{'Headername1'}, 'Auth-User', 'Headername1 is set to "Auth-User"' );
is(
    $h{'Headervalue1'},
    'dwho Headername2: Auth-User Headervalue2: admin ',
    'Control characters are replaced by a space in Headervalue1'
);
ok( !$h{'Headername2'}, 'No injected Headername2' );
is(
    $h{'Lm-Remote-User'},
    'dwho Lm-Remote-User: admin',
    'Control characters are replaced by a space in Lm-Remote-User'
);
is(
    $h{'Lm-Remote-Custom'},
    'dwho@badwolf.org Lm-Remote-Custom: x',
    'Control characters are replaced by a space in Lm-Remote-Custom'
);
count(8);

# Request an URI protected by custom function -> allowed
ok(
    $res =
      $client->_get( '/test-uri1/dwho', undef, undef, "lemonldap=$sessionId" ),
    'Authentified query'
);
ok( $res->[0] == 200, '/test-uri1 -> Code is 200' ) or explain( $res, 200 );
count(2);

# Request an URI protected by custom function -> allowed
ok(
    $res = $client->_get(
        '/test-uri2/dwho/dummy', undef, undef, "lemonldap=$sessionId"
    ),
    'Authentified query'
);
ok( $res->[0] == 200, '/test-uri2 -> Code is 200' ) or explain( $res, 200 );
count(2);

# Request an URI protected by custom function -> denied
ok(
    $res =
      $client->_get( '/test-uri1/dwho/', undef, undef, "lemonldap=$sessionId" ),
    'Denied query'
);
ok( $res->[0] == 403, '/test-uri1 -> Code is 403' )
  or explain( $res->[0], 403 );
count(2);

# Request an URI protected by custom function -> denied
ok(
    $res =
      $client->_get( '/test-uri1/dwh', undef, undef, "lemonldap=$sessionId" ),
    'Denied query'
);
ok( $res->[0] == 403, '/test-uri1 -> Code is 403' )
  or explain( $res->[0], 403 );
count(2);

# Denied query
ok( $res = $client->_get( '/deny', undef, undef, "lemonldap=$sessionId" ),
    'Denied query' );
ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
count(2);

# Required AuthnLevel = 1
ok( $res = $client->_get( '/AuthWeak', undef, undef, "lemonldap=$sessionId" ),
    'Weak Authentified query' );
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res, 200 );
count(2);

# Required AuthnLevel = 5
ok(
    $res = $client->_get( '/AuthStrong', undef, undef, "lemonldap=$sessionId" ),
    'Strong Authentified query'
);
ok( $res->[0] == 401, 'Code is 401' ) or explain( $res, 401 );
%h = @{ $res->[1] };
ok(
    $h{Location} eq 'http://auth.example.com//upgradesession?url='
      . uri_escape(
        encode_base64( 'http://test1.example.com/AuthStrong', '' ) ),
    'Redirection points to http://test1.example.com/AuthStrong'
  )
  or explain(
    \%h,
    'http://auth.example.com//upgradesession?url='
      . uri_escape( encode_base64( 'http://test1.example.com/AuthStrong', '' ) )
  );
count(3);

# Bad cookie
ok(
    $res = $client->_get(
        '/deny',
        undef,
        'manager.example.com',
'lemonldap=e5eec18ebb9bc96352595e2d8ce962e8ecf7af7c9a98cb9a43f9cd181cf4b545'
    ),
    'Bad cookie'
);
ok( $res->[0] == 401, 'Code is 401' ) or explain( $res->[0], 401 );
unlink(
't/sessions/lock/Apache-Session-e5eec18ebb9bc96352595e2d8ce962e8ecf7af7c9a98cb9a43f9cd181cf4b545.lock'
);
count(2);

# Required AuthnLevel = 1
ok(
    $res = $client->_get(
        '/AuthWeak', undef, 'test2.example.com', "lemonldap=$sessionId"
    ),
    'Weak Authentified query'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res, 200 );
count(2);

# Required AuthnLevel = 5
ok(
    $res =
      $client->_get( '/', undef, 'test2.example.com', "lemonldap=$sessionId" ),
    'Default Authentified query'
);
ok( $res->[0] == 401, 'Code is 401' ) or explain( $res, 401 );
%h = @{ $res->[1] };
ok(
    $h{Location} eq 'http://auth.example.com//upgradesession?url='
      . uri_escape( encode_base64( 'http://test2.example.com/', '' ) ),
    'Redirection points to http://test2.example.com/'
  )
  or explain(
    \%h,
    'http://auth.example.com//upgradesession?url='
      . uri_escape( encode_base64( 'http://test2.example.com/', '' ) )
  );
count(3);

# Clean headers
ok(
    $res = $client->_get(
        '/skipif/zz', undef, 'test1.example.com', undef,
        HTTP_AUTH_USER => 'rtyler'
    ),
    'Test skip() with forged header'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res, 200 );
count(2);
%h = @{ $res->[1] };
my %delete;
foreach ( keys %h ) {
    /^Deleteheader\d$/ and $delete{ $h{$_} }++;
}
foreach (qw(Cookie HTTP_COOKIE Auth-User HTTP_AUTH_USER)) {
    ok( $delete{$_}, "Delete command for $_" )
      or explain( \%h, 'Delete* headers' );
    ok( !$h{$_}, "$_ is deleted" ) or explain( \%h, 'Delete* headers' );
    count(2);
}

# Encoded URLs (#3723)
# --------------------
# Nginx gives in X_ORIGINAL_URI the URI it routed on ($original_uri, already
# decoded and normalized), while the other variables are those of the /lmauth
# subrequest: rules are tested against X_ORIGINAL_URI as is. Nginx transforms
# 302 redirections in 401.
foreach my $t (
    [ '/deny',         403, $sessionId ],
    [ '/alwaysskip',   200 ],
    [ '/%61lwaysskip', 401 ],    # Nginx value for /%2561lwaysskip
  )
{
    my ( $uri, $code, $id ) = @$t;
    ok(
        $res = $client->_get(
            '/lmauth', undef, undef,
            ( $id ? "lemonldap=$id" : undef ),
            X_ORIGINAL_URI => $uri
        ),
        "X_ORIGINAL_URI $uri"
    );
    ok( $res->[0] == $code, " Code is $code" ) or explain( $res->[0], $code );
    count(2);
}

# Without X_ORIGINAL_URI, REQUEST_URI is the URI as sent by the client: it is
# decoded and normalized before testing the rules
foreach my $uri (
    '/deny',        '/%64eny', '/den%79', '/./deny',
    '/foo/../deny', '//deny',  '/%2Fdeny'
  )
{
    ok(
        $res = $client->_get(
            '/lmauth', undef, undef, "lemonldap=$sessionId",
            X_ORIGINAL_URI => undef,
            REQUEST_URI    => $uri
        ),
        "REQUEST_URI $uri"
    );
    ok( $res->[0] == 403, " Code is 403" ) or explain( $res->[0], 403 );
    count(2);
}

# SSOaaS Apache client (#3875)
# ----------------------------
# Lemonldap::NG::SSOaaS::Apache::Client asks this FastCGI server for the
# authorization and must apply its whole answer to the request that httpd
# forwards to the application
subtest "SSOaaS Apache client applies the handler's answer" => sub {
    plan skip_all => "SSOaaS Apache client not available: $@"
      unless eval { require Lemonldap::NG::SSOaaS::Apache::Client; 1 };

    my $r;

    # Unprotected request (skip rule): forged headers are removed
    $r = ssoaasRequest(
        '/alwaysskip',
        'Auth-User' => 'rtyler',
        'auth_user' => 'rtyler',
        'X-Other'   => 'kept',
    );
    is( $r->{status}, Apache2::Const::DECLINED(), 'Skip: request is passed' );
    is( $r->headers_in->get('Auth-User'), undef,  ' Auth-User is removed' );
    is( $r->headers_in->get('auth_user'), undef,  ' auth_user is removed' );
    is( $r->headers_in->get('X-Other'),   'kept', ' Other headers are kept' );

    # Protected request: SSO cookie is removed, headers are overwritten
    $r = ssoaasRequest(
        '/',
        Cookie      => "a=b; lemonldap=$sessionId; x=y",
        'Auth-User' => 'rtyler',
        'auth_user' => 'rtyler',
    );
    is( $r->{status}, Apache2::Const::DECLINED(), 'Protected: request passed' );
    is( $r->headers_in->get('Cookie'), 'a=b; x=y', ' SSO cookie is removed' );
    is( $r->headers_in->get('Auth-User'), 'dwho',  ' Auth-User is set' );
    is( $r->headers_in->get('auth_user'), undef,   ' auth_user is removed' );
    is( $r->user,                         'dwho',  ' User is set' );

    # Protected request with the SSO cookie only: no cookie left
    $r = ssoaasRequest( '/', Cookie => "lemonldap=$sessionId" );
    is( $r->{status}, Apache2::Const::DECLINED(), 'Protected: request passed' );
    is( $r->headers_in->get('Cookie'), undef,     ' Cookie header is removed' );

    # Headers computed as '' or 0 overwrite the client's ones
    {
        my $tsv = Lemonldap::NG::Handler::Main->tsv;
        local $tsv->{forgeHeaders}->{'test1.example.com'} =
          sub { ( 'Auth-User' => 'dwho', 'Auth-Cn' => '', 'Auth-Zero' => 0 ) };
        $r = ssoaasRequest(
            '/',
            Cookie      => "lemonldap=$sessionId",
            'Auth-Cn'   => 'forged',
            'Auth-Zero' => 'forged',
        );
    }
    is( $r->{status}, Apache2::Const::DECLINED(), 'Protected: request passed' );
    is( $r->headers_in->get('Auth-Cn'),   '',     ' Empty Auth-Cn is set' );
    is( $r->headers_in->get('Auth-Zero'), '0',    ' Auth-Zero is set to 0' );

    # Denied request
    $r = ssoaasRequest( '/deny', Cookie => "lemonldap=$sessionId" );
    is( $r->{status}, 403, 'Denied: 403' );
};
count(1);

# SSOaaS Apache client (#3889)
# ----------------------------
# Lemonldap::NG::SSOaaS::Apache::Client gives the URI httpd routed on ($r->uri,
# already decoded and normalized) in X_ORIGINAL_URI: the handler must test the
# rules against it, without decoding it a second time
subtest "SSOaaS Apache client: rules are tested against the routed URI" => sub {
    plan skip_all => "SSOaaS Apache client not available: $@"
      unless eval { require Lemonldap::NG::SSOaaS::Apache::Client; 1 };

    my $r;

    # GET /deny/%252e%252e/x: httpd routes on /deny/%2e%2e/x
    $r = ssoaasRequest( [ '/deny/%2e%2e/x', '/deny/%252e%252e/x' ],
        Cookie => "lemonldap=$sessionId" );
    is( $r->{status}, 403, '/deny/%252e%252e/x is denied' );
    is( $r->{fcgiEnv}->{X_ORIGINAL_URI},
        '/deny/%2e%2e/x', ' X_ORIGINAL_URI is the routed URI' );
    is( $r->{fcgiEnv}->{REQUEST_URI},
        '/deny/%252e%252e/x', ' REQUEST_URI is the URI as sent' );

    # GET /%2561lwaysskip: httpd routes on /%61lwaysskip, not on /alwaysskip
    $r = ssoaasRequest( [ '/%61lwaysskip', '/%2561lwaysskip' ] );
    is(
        $r->{status},
        Apache2::Const::REDIRECT(),
        '/%2561lwaysskip is not skipped'
    );

    # GET /%61lwaysskip?a=b: httpd routes on /alwaysskip
    $r = ssoaasRequest( [ '/alwaysskip?a=b', '/%61lwaysskip?a=b' ] );
    is( $r->{status}, Apache2::Const::DECLINED(), '/%61lwaysskip is skipped' );
    is( $r->{fcgiEnv}->{X_ORIGINAL_URI},
        '/alwaysskip?a=b', ' X_ORIGINAL_URI keeps the query string' );

    # GET /./deny: httpd routes on /deny
    $r =
      ssoaasRequest( [ '/deny', '/./deny' ], Cookie => "lemonldap=$sessionId" );
    is( $r->{status}, 403, '/./deny is denied' );
};
count(1);

done_testing( count() );

clean();

# Run Lemonldap::NG::SSOaaS::Apache::Client for a fake httpd request: the
# FastCGI server is this test application, its PSGI response is returned as
# a FastCGI one
sub ssoaasRequest {
    my ( $uri, @headers ) = @_;
    my $r = SSOaaSFakeRequest->new( $uri, @headers );
    no warnings 'redefine';
    local *IO::Socket::INET::new         = sub { bless {}, 'SSOaaSFakeSock' };
    local *FCGI::Client::Connection::new = sub { bless {}, $_[0] };
    local *FCGI::Client::Connection::request = sub {
        my ( $self, $env ) = @_;
        $r->{fcgiEnv} = $env;
        my $res = $client->app->( {%$env} );
        my $out = "Status: $res->[0] Status\r\n";
        my @h   = @{ $res->[1] };
        while ( my ( $k, $v ) = splice( @h, 0, 2 ) ) {
            $out .= "$k: " . ( $v // '' ) . "\r\n";
        }
        return ( "$out\r\n" . join( '', @{ $res->[2] } ), '', 0 );
    };
    $r->{status} = Lemonldap::NG::SSOaaS::Apache::Client->handler($r);
    return $r;
}

# Minimal fake Apache request
package SSOaaSFakeRequest;

# $uri: URI as sent by the client, or [ URI httpd routed on, URI as sent ]
sub new {
    my ( $class,  $uri, @headers ) = @_;
    my ( $routed, $unparsed ) = ref $uri ? @$uri : ( $uri, $uri );
    my ( $path,   $args )     = split /\?/, $routed, 2;
    return bless {
        uri          => $path,
        args         => $args,
        unparsed_uri => $unparsed,
        headers_in   => SSOaaSFakeTable->new(@headers),
        headers_out  => SSOaaSFakeTable->new,
    }, $class;
}

sub uri             { return $_[0]->{uri} }
sub args            { return $_[0]->{args} }
sub unparsed_uri    { return $_[0]->{unparsed_uri} }
sub hostname        { return 'test1.example.com' }
sub connection      { return bless {}, 'SSOaaSFakeConnection' }
sub get_server_port { return 80 }
sub method          { return 'GET' }
sub headers_in      { return $_[0]->{headers_in} }
sub err_headers_out { return $_[0]->{headers_out} }
sub subprocess_env  { return }

sub dir_config {
    return $_[1] eq 'LLNG_SERVER' ? '127.0.0.1:9090' : undef;
}

sub user {
    my ( $self, $user ) = @_;
    $self->{user} = $user if ( defined $user );
    return $self->{user};
}

package SSOaaSFakeConnection;

sub client_ip { return '127.0.0.1' }

# Minimal APR::Table: case insensitive
package SSOaaSFakeTable;

sub new {
    my ( $class, @headers ) = @_;
    my $self = bless {}, $class;
    while ( my ( $k, $v ) = splice( @headers, 0, 2 ) ) {
        $self->{$k} = $v;
    }
    return $self;
}

sub _key {
    my ( $self, $key ) = @_;
    my ($k) = grep { lc($_) eq lc($key) } keys %$self;
    return $k;
}

sub get {
    my ( $self, $key ) = @_;
    my $k = $self->_key($key);
    return defined $k ? $self->{$k} : undef;
}

sub set {
    my ( $self, $key, $value ) = @_;
    $self->unset($key);
    $self->{$key} = $value;
}

sub unset {
    my ( $self, $key ) = @_;
    while ( defined( my $k = $self->_key($key) ) ) {
        delete $self->{$k};
    }
}

sub do {
    my ( $self, $sub ) = @_;
    foreach ( keys %$self ) {
        last unless $sub->($_);
    }
    return 1;
}
