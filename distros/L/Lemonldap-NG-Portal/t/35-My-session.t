use warnings;
use Test::More;
use strict;
use IO::String;
use MIME::Base64;
use URI::Escape;

BEGIN {
    require 't/test-lib.pm';
}

my ( $client, $res, $id );

$client = LLNG::Manager::Test->new(
    { ini => { logLevel => 'error', restSessionServer => 0 } } );

# Try to authenticate
# -------------------
ok(
    $res = $client->_post(
        '/',
        IO::String->new('user=dwho&password=dwho'),
        length => 23
    ),
    'Auth query'
);
count(1);
expectOK($res);
$id = expectCookie($res);

# Test mysession endpoint
ok(
    $res = $client->_get(
        '/mysession',
        query  => 'authorizationfor=aHR0cDovL3Rlc3QxLmV4YW1wbGUuY29t',
        cookie => "lemonldap=$id"
    ),
    'Check for test1'
);
count(1);
expectOK($res);
$res = eval { JSON::from_json( $res->[2]->[0] ) };
if ($@) {
    fail("Bad JSON response: $@");
    count(1);
}
ok( $res->{result} == 1, ' http//test1.example.com is ganted' );
count(1);

ok(
    $res = $client->_get(
        '/mysession',
        query  => 'authorizationfor=aHR0cDovL3Rlc3Q0LmV4YW1wbGUuY29t',
        cookie => "lemonldap=$id"
    ),
    'Check for test1'
);
count(1);
expectOK($res);

# Test myapplications endpoint
ok(
    $res = $client->_get(
        '/myapplications', cookie => "lemonldap=$id"
    ),
    'Request for my applications'
);
count(1);
expectOK($res);
$res = eval { JSON::from_json( $res->[2]->[0] ) };
if ($@) {
    fail("Bad JSON response: $@");
    count(1);
}
ok( $res->{result} == 1, ' Result == 1' );
count(1);
ok( $res->{myapplications}->[0]->{Category} eq 'Sample applications',
    ' "Sample applications" category found' );
ok( scalar @{ $res->{myapplications}->[0]->{Applications} } == 2,
    ' Two applications found' );
ok(
    $res->{myapplications}->[0]->{Applications}->[0]->{'Application Test 1'}
      ->{AppDesc} eq 'A simple application displaying authenticated user',
    ' Description app1 found'
);
ok(
    $res->{myapplications}->[0]->{Applications}->[0]->{'Application Test 1'}
      ->{AppLogo} eq 'http://auth.example.com/static/common/apps/demo.png',
    ' Logo app1 found'
);
ok(
    $res->{myapplications}->[0]->{Applications}->[1]->{'Application Test 2'}
      ->{AppUri} =~ m#http://test2\.example\.com/#,
    ' URI app2 found'
);
count(5);

# authorizationfor: the URL is percent-decoded and normalized by the web
# server before the request is routed to the application, so rules must be
# tested against the same canonical value, else they can be bypassed with an
# encoded URL (#3723)
sub authorizationfor {
    my ($url) = @_;
    ok(
        my $res = $client->_get(
            '/mysession',
            query => 'authorizationfor='
              . uri_escape( encode_base64( $url, '' ) ),
            cookie => "lemonldap=$id"
        ),
        "Check for $url"
    );
    count(1);
    expectOK($res);
    return JSON::from_json( $res->[2]->[0] );
}

foreach my $url (
    'http://test1.example.com/deny',           # no encoding
    'http://test1.example.com/%64eny',         # "d" encoded
    'http://test1.example.com/den%79',         # "y" encoded
    'http://test1.example.com/./deny',         # dot segment
    'http://test1.example.com/foo/../deny',    # dot segment
    'http://test1.example.com//deny',          # duplicate slash
    'http://test1.example.com/%2Fdeny',        # encoded slash
  )
{
    is( authorizationfor($url)->{result}, 0, " $url is refused" );
    count(1);
}

# Decoded as /denY: the rule ^/deny doesn't apply
is( authorizationfor('http://test1.example.com/den%59')->{result},
    1, ' http://test1.example.com/den%59 is granted' );
count(1);

# Wildcards in mySessionAuthorizedRWKeys: "*" matches any string, the rest
# is literal, the configuration is not modified (#3946)
subtest 'Wildcard keys of mySessionAuthorizedRWKeys' => sub {
    my $keys = [ '_appsListOrder', '_my.App*' ];
    my $wc   = LLNG::Manager::Test->new( {
            ini => {
                logLevel                  => 'error',
                restSessionServer         => 0,
                mySessionAuthorizedRWKeys => [@$keys],
            }
        }
    );
    my $id    = $wc->login('dwho');
    my $token = sub {
        my $res = $wc->_get(
            '/mysession',
            query  => 'gettoken',
            accept => 'application/json',
            cookie => "lemonldap=$id"
        );
        return JSON::from_json( $res->[2]->[0] )->{token};
    };
    my $put = sub {
        my ($params) = @_;
        return $wc->_put(
            '/mysession/persistent',
            { token => $token->(), %$params },
            accept => 'application/json',
            cookie => "lemonldap=$id"
        );
    };
    my $psession = sub { $wc->p->getPersistentSession('dwho')->data };

    # The pattern used to grow at each request
    for my $i ( 1 .. 3 ) {
        my $res = $put->( { '_my.AppX' => "v$i" } );
        is( $res->[0], 200, "Update $i accepted" );
        is_deeply( JSON::from_json( $res->[2]->[0] )->{modifiedKeys},
            ['_my.AppX'], ' modified key is the parameter' );
    }
    is( $psession->()->{'_my.AppX'}, 'v3', 'Value stored under its name' );
    ok( !( grep { /\*/ } keys %{ $psession->() } ),
        'No pattern stored as a key' );
    is_deeply( $wc->p->conf->{mySessionAuthorizedRWKeys},
        $keys, 'Configuration not modified' );

    is( $put->( { '_myxAppY'  => 1 } )->[0], 403, '"." is not a wildcard' );
    is( $put->( { 'x_my.AppY' => 1 } )->[0], 403, 'The pattern is anchored' );

    for my $i ( 1 .. 3 ) {
        $put->( { '_my.AppX' => 1 } ) if $i > 1;
        my $res = $wc->_delete(
            '/mysession/persistent/_my.AppX',
            query  => 'token=' . $token->(),
            accept => 'application/json',
            cookie => "lemonldap=$id"
        );
        is( $res->[0], 200, "Delete $i accepted" );
        ok( !exists $psession->()->{'_my.AppX'}, ' key deleted' );
    }
    is(
        $wc->_delete(
            '/mysession/persistent/_myxAppX',
            query  => 'token=' . $token->(),
            accept => 'application/json',
            cookie => "lemonldap=$id"
        )->[0],
        403,
        'Delete: "." is not a wildcard'
    );
    $wc->logout($id);
};
count(1);

# _appsListOrder is user-writable and printed in the menu's init block
# (#3880)
sub putAppsListOrder {
    my ($order) = @_;
    ok(
        my $res = $client->_get(
            '/mysession/',
            query  => 'gettoken',
            cookie => "lemonldap=$id",
        ),
        'Get token'
    );
    count(1);
    my $token = expectJSON($res)->{token};
    my $query = buildForm( { token => $token, _appsListOrder => $order } );
    ok(
        $res = $client->_put(
            '/mysession/persistent', IO::String->new($query),
            length => length($query),
            cookie => "lemonldap=$id",
        ),
        "Put _appsListOrder=$order"
    );
    count(1);
    return $res;
}

sub menuInit {
    ok(
        my $res = $client->_get(
            '/',
            cookie => "lemonldap=$id",
            accept => 'text/html'
        ),
        'Get menu'
    );
    count(1);
    my ($init) =
      $res->[2]->[0] =~ m#<script type="application/init">(.*?)</script>#s;
    ok( $init, 'Found init block' );
    my $json = eval { JSON::from_json($init) };
    ok( $json, 'Init block is valid JSON' ) or diag $@;
    count(2);
    return ( $res, $json );
}

my $menu;
expectOK( putAppsListOrder('sort_2,sort_1') );
( $res, $menu ) = menuInit();
is( $menu->{appslistorder}, 'sort_2,sort_1', 'Order is restored' );
count(1);

my $evil = 'a"}</script><b id="evil">';
$res = putAppsListOrder($evil);
is( $res->[0], 403, 'Bad order is refused' );
is( $client->p->getPersistentSession('dwho')->data->{_appsListOrder},
    'sort_2,sort_1', 'Order unchanged' );
count(2);

# A value stored before the upgrade is copied into the next sessions, but not
# displayed
$client->p->getPersistentSession('dwho')->update( { _appsListOrder => $evil } );
$client->logout($id);
$id = $client->login('dwho');
( $res, $menu ) = menuInit();
ok( $res->[2]->[0] !~ /id="evil"/, 'No injected markup' );
is( $menu->{appslistorder}, '', 'Bad order is not displayed' );
count(2);

# Test logout
$client->logout($id);

# The "connected as" attribute may be user-controlled: it is escaped
$client = LLNG::Manager::Test->new( {
        ini => {
            logLevel       => 'error',
            whatToTrace    => 'uid',
            portalUserAttr => 'evilName',
            macros         => { evilName => '"<b id=\'user\'>Who</b>"' },
        }
    }
);
$id = $client->login('dwho');
ok(
    $res = $client->_get(
        '/',
        cookie => "lemonldap=$id",
        accept => 'text/html'
    ),
    'Get menu'
);
ok( $res->[2]->[0] !~ /<b id='user'>/,                  'No injected markup' );
ok( $res->[2]->[0] =~ /&lt;b id=&#39;user&#39;&gt;Who/, 'User is escaped' )
  or diag( ( $res->[2]->[0] =~ /(connectedAs.{0,120})/s )[0] );
count(3);
$client->logout($id);

#print STDERR Dumper($res);

clean_sessions();

done_testing();
