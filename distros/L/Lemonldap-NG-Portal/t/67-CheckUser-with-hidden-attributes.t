use warnings;
use Test::More;
use strict;
use IO::String;

require 't/test-lib.pm';

my $res;
my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel                         => 'error',
            authentication                   => 'Demo',
            userDB                           => 'Same',
            checkUser                        => 1,
            hiddenAttributes                 => ' /hGrou|Level/  ',
            checkUserDisplayHiddenAttributes => '$uid eq "dwho"'
        }
    }
);

## Try to authenticate
ok( $res = $client->_get( '/', accept => 'text/html' ), 'Get Menu', );
my ( $host, $url, $query ) = expectForm( $res, '#', undef, 'user', 'password' );
$query =~ s/user=/user=dwho/;
$query =~ s/password=/password=dwho/;
ok(
    $res = $client->_post(
        '/',
        IO::String->new($query),
        length => length($query),
        accept => 'text/html',
    ),
    'Auth query'
);
count(2);
my $id = expectCookie($res);
expectRedirection( $res, 'http://auth.example.com/' );

# CheckUser form
# ------------------------
ok(
    $res = $client->_get(
        '/checkuser', cookie => "lemonldap=$id"
    ),
    'GET CheckUser',
);

my $data = eval { JSON::from_json( $res->[2]->[0] ) };
ok( not($@), ' Content is JSON' )
  or explain( [ $@, $res->[2] ], 'JSON content' );
my @hiddenAttributes =
  map { $_->{key} =~ /\b(?:hGroups|authenticationLevel)\b/ ? $_ : () }
  @{ $data->{ATTRIBUTES} };
ok( @hiddenAttributes == 2, 'Hidden attributes found' )
  or explain( \@hiddenAttributes, 'Hidden attributes' );
count(3);
$client->logout($id);

## Try to authenticate
ok( $res = $client->_get( '/', accept => 'text/html' ), 'Get Menu', );
( $host, $url, $query ) = expectForm( $res, '#', undef, 'user', 'password' );
$query =~ s/user=/user=msmith/;
$query =~ s/password=/password=msmith/;
ok(
    $res = $client->_post(
        '/',
        IO::String->new($query),
        length => length($query),
        accept => 'text/html',
    ),
    'Auth query'
);
count(2);
$id = expectCookie($res);
expectRedirection( $res, 'http://auth.example.com/' );

# CheckUser form
# ------------------------
ok(
    $res = $client->_get(
        '/checkuser', cookie => "lemonldap=$id"
    ),
    'GET CheckUser',
);

$data = eval { JSON::from_json( $res->[2]->[0] ) };
ok( not($@), ' Content is JSON' )
  or explain( [ $@, $res->[2] ], 'JSON content' );
@hiddenAttributes =
  map { $_->{key} =~ /\b(?:hGroups|authenticationLevel)\b/ ? $_ : () }
  @{ $data->{ATTRIBUTES} };
ok( @hiddenAttributes == 0, 'No hidden attribute found' )
  or explain( \@hiddenAttributes, 'No hidden attribute' );
count(3);
$client->logout($id);

# Credentials kept in another user's session are never displayed, even to a
# user allowed to see hidden attributes (#3885)
$client = LLNG::Manager::Test->new( {
        ini => {
            logLevel                         => 'error',
            authentication                   => 'Demo',
            userDB                           => 'Same',
            requireToken                     => 0,
            securedCookie                    => 2,
            https                            => 1,
            checkUser                        => 1,
            checkUserDisplayHiddenAttributes => '$uid eq "dwho"',
        }
    }
);
my $rid   = $client->login('rtyler');
my $rhttp = getSession($rid)->data->{_httpSession};
ok( $rhttp, 'rtyler has a _httpSession' );
count(1);

# CheckUser displays the main or the HTTP session (same _utime)
foreach ( $rid, $rhttp ) {
    $client->p->getApacheSession(
        $_,
        info => {
            _oidc_access_token  => 'rtylerAccessToken',
            _oidc_refresh_token => 'rtylerRefreshToken',
            _oidc_id_token      => 'rtylerIdToken',
            _password           => 'rtylerPassword',
        }
    );
}

$id    = $client->login('dwho');
$query = 'user=rtyler';
ok(
    $res = $client->_post(
        '/checkuser',
        IO::String->new($query),
        cookie => "lemonldap=$id",
        length => length($query),
        accept => 'application/json',
    ),
    'POST checkuser for rtyler'
);
$data = expectJSON($res);
my %attrs = map { $_->{key} => $_->{value} } @{ $data->{ATTRIBUTES} };
is( $attrs{uid}, 'rtyler', 'rtyler session found' );
count(2);
foreach (
    qw(_httpSession _oidc_access_token _oidc_refresh_token _oidc_id_token
    _password _session_id)
  )
{
    ok( !exists $attrs{$_}, "$_ of rtyler not displayed" );
    count(1);
}
foreach ( $rid, $rhttp, 'rtylerRefreshToken', 'rtylerPassword' ) {
    ok( $res->[2]->[0] !~ /\Q$_\E/, 'No rtyler credential in response' );
    count(1);
}

# Own session is still fully displayed
$query = 'user=dwho';
ok(
    $res = $client->_post(
        '/checkuser',
        IO::String->new($query),
        cookie => "lemonldap=$id",
        length => length($query),
        accept => 'application/json',
    ),
    'POST checkuser for dwho'
);
$data  = expectJSON($res);
%attrs = map { $_->{key} => $_->{value} } @{ $data->{ATTRIBUTES} };
ok( $attrs{_httpSession}, 'Own _httpSession displayed' );
count(2);
$client->logout($id);
$client->logout($rid);

clean_sessions();

done_testing( count() );
