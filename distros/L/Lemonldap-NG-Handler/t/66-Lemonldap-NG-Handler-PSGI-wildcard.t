use Test::More;
use JSON;
use MIME::Base64;

BEGIN {
    require 't/test-psgi-lib.pm';
    require 't/custom.pm';
}

init('Lemonldap::NG::Handler::PSGI');

my $res;

# Unauthentified query
ok( $res = $client->_get( '/', undef, 'test.example.org' ),
    'Unauthentified query' );
ok( ref($res) eq 'ARRAY', 'Response is an array' ) or explain( $res, 'array' );
ok( $res->[0] == 302,     'Code is 302' )          or explain( $res->[0], 302 );
my %h = @{ $res->[1] };
ok(
    $h{Location} eq 'http://auth.example.com/?url='
      . encode_base64( 'http://test.example.org/', '' ),
    'Redirection points to portal'
  )
  or explain(
    \%h,
    'Location => http://auth.example.com/?url='
      . encode_base64( 'http://test.example.org/', '' )
  );

count(4);

# Authentified queries
# --------------------

# Authorized query
ok(
    $res =
      $client->_get( '/', undef, 'test.example.org', "lemonldap=$sessionId" ),
    'Authentified query'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res, 200 );
count(2);

# Denied query
ok(
    $res = $client->_get(
        '/orgdeny', undef, 'test.example.org', "lemonldap=$sessionId"
    ),
    'Denied query'
);
ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
count(2);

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
ok( $res->[0] == 302, 'Code is 302' ) or explain( $res->[0], 302 );
unlink(
't/sessions/lock/Apache-Session-e5eec18ebb9bc96352595e2d8ce962e8ecf7af7c9a98cb9a43f9cd181cf4b545.lock'
);
count(2);

# The vhost is resolved once per request, again if HTTP_HOST changes (#3949)
subtest 'Vhost resolved once per request' => sub {
    my $h   = 'Lemonldap::NG::Handler::Main';
    my $req = Lemonldap::NG::Common::PSGI::Request->new( {
            HTTP_HOST   => 'zzz.example.org:8080',
            PATH_INFO   => '/',
            REQUEST_URI => '/',
        }
    );
    my $calls = 0;
    no warnings 'redefine';
    my $orig = \&Lemonldap::NG::Handler::Main::_resolveAlias;
    local *Lemonldap::NG::Handler::Main::_resolveAlias =
      sub { $calls++; $orig->(@_) };
    is( $h->resolveAlias($req), '*.example.org', 'Wildcard vhost' );
    is( $h->resolveAlias($req), '*.example.org', 'Same vhost' );
    is( $calls,                 1,               'Resolved once' );
    $req->{env}->{HTTP_HOST} = 'test1.example.com';
    is( $h->resolveAlias($req), 'test1.example.com', 'New HTTP_HOST' );
    is( $calls,                 2,                   'Resolved again' );
    is( $h->resolveAlias('zzz.example.org:80'),
        '*.example.org', 'Host given as a string' );
    is( $h->resolveAlias($req), 'test1.example.com', 'Request kept' );
    is( $calls,                 3, 'Strings are not memoized' );
    my $cfgNum = $h->cfgNum;
    $h->cfgNum( $cfgNum + 1 );
    is( $h->resolveAlias($req), 'test1.example.com', 'New configuration' );
    is( $calls,                 4,                   'Resolved again' );
    $h->cfgNum($cfgNum);
};
count(1);

done_testing( count() );
clean();

sub Lemonldap::NG::Handler::PSGI::handler {
    my ( $self, $req ) = @_;
    ok( $req->env->{HTTP_AUTH_USER} eq 'dwho', 'Header is given to app' )
      or explain( $req->env->{HTTP_AUTH_USER}, 'dwho' );
    count(1);
    return [ 200, [ 'Content-Type', 'text/plain' ], ['Hello'] ];
}
