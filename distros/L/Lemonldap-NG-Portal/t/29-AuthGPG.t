use warnings;
use Test::More;
use IO::String;
use strict;

require 't/test-lib.pm';

my $mainTests = 19;

SKIP: {
    skip "Manual skip of GPG test", $mainTests if ( $ENV{LLNG_SKIP_GPG_TEST} );
    eval "use IPC::Run 0.93 'run',";
    skip "Missing dependency", $mainTests if ($@);
    my $gpg = eval { `which gpg` };
    skip "Missing gpg", $mainTests if $@ or not $gpg;
    chomp $gpg;
    my $res;

    # Auth::GPG forces the C locale while running gpg: it must restore the
    # previous environment on every path
    local $ENV{LANG} = 'C.UTF-8';
    delete local $ENV{LANGUAGE};
    use_ok('Lemonldap::NG::Common::FormEncode');

    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel       => 'error',
                authentication => 'GPG',
                userDB         => 'Null',
                gpgDb          => 't/gpghome/key.asc',
                requireToken   => 1,
            }
        }
    );
    ok( $res = $client->_get( '/', accept => 'text/html' ), 'First access' );
    my ( $host, $url, $query ) =
      expectForm( $res, '#', undef, 'user', 'token' );
    $query =~ s/user=/user=llng\@lemonldap-ng.org/;
    $query =~ /token=([^&]+)/;
    my $token = $1 or fail('No token');
    ok( $res->[2]->[0] =~ /echo -n "$token"/m, "Found instructions" );
    my ( $out, $err );
    run( [ 'gpg', '--clear-sign', '--homedir', 't/gpghome' ],
        \$token, \$out, \$err, IPC::Run::timeout(10) );

    if ( $? == 0 ) {
        pass 'Succeed to sign';
    }
    else {
        run( [ 'gpg', '--clearsign', '--homedir', 't/gpghome' ],
            \$token, \$out, \$err, IPC::Run::timeout(10) );
        unless ( $? == 0 ) {
            skip "Local GPG signature fails, aborting", 2;
        }
        pass("Succeed to sign");
    }
    $query .= '&' . build_urlencoded( password => $out );
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
        ),
        'Post data'
    );
    expectOK($res);
    expectCookie($res);
    my $oldSigned  = $out;
    my $firstToken = $token;
    is( $ENV{LANG}, 'C.UTF-8', 'LANG restored after a successful login' );
    ok( !exists $ENV{LANGUAGE},
        'LANGUAGE still unset after a successful login' );

    # Bad signature containing the token: gpgv fails and the module returns
    # early
    ok( $res = $client->_get( '/', accept => 'text/html' ), 'New form' );
    ( $host, $url, $query ) = expectForm( $res, '#', undef, 'user', 'token' );
    $query =~ s/user=/user=llng\@lemonldap-ng.org/;
    $query =~ /token=([^&]+)/;
    $token = $1;
    $query .= '&'
      . build_urlencoded( password => "-----BEGIN PGP SIGNED MESSAGE-----\n"
          . "Hash: SHA512\n\n$token\n-----BEGIN PGP SIGNATURE-----\n\n"
          . "AAAA\n-----END PGP SIGNATURE-----\n" );
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'application/json',
        ),
        'Post bad signature'
    );
    expectReject( $res, 401, 5 );
    is( $ENV{LANG}, 'C.UTF-8', 'LANG restored after a failed verification' );
    ok( !exists $ENV{LANGUAGE},
        'LANGUAGE still unset after a failed verification' );

    # The fresh token must be the signed data: a fresh token added around
    # an old valid signature must be rejected (#3874)
    foreach my $tpl ( "%s\n%s", "%2\$s\n%1\$s\n" ) {
        ok( $res = $client->_get( '/', accept => 'text/html' ), 'New form' );
        ( $host, $url, $query ) =
          expectForm( $res, '#', undef, 'user', 'token' );
        $query =~ s/user=/user=llng\@lemonldap-ng.org/;
        $query =~ /token=([^&]+)/;
        $token = $1;
        $query .= '&'
          . build_urlencoded( password => sprintf( $tpl, $token, $oldSigned ) );
        ok(
            $res = $client->_post(
                '/',
                IO::String->new($query),
                length => length($query),
                accept => 'application/json',
            ),
            'Post fresh token with an old signature'
        );
        expectReject( $res, 401, 5 );
    }

    # Without requireToken, GPG still provides and checks its challenge
    $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel       => 'error',
                authentication => 'GPG',
                userDB         => 'Null',
                gpgDb          => 't/gpghome/key.asc',
                requireToken   => 0,
            }
        }
    );
    ok( $res = $client->_get( '/', accept => 'text/html' ),
        'First access without requireToken' );
    ( $host, $url, $query ) = expectForm( $res, '#', undef, 'user', 'token' );
    $query =~ s/user=/user=llng\@lemonldap-ng.org/;
    $query =~ /token=([^&]+)/;
    $token = $1;
    ok( $token, 'Token provided without requireToken' );
    $query .= '&' . build_urlencoded( password => "$token\n$oldSigned" );
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'application/json',
        ),
        'Post fresh token with an old signature without requireToken'
    );
    expectReject( $res, 401 );

    # Replay of the old signature with its own (already used) token
    $query = 'user=llng%40lemonldap-ng.org&'
      . build_urlencoded( password => $oldSigned, token => $firstToken );
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'application/json',
        ),
        'Replay an old signature without requireToken'
    );
    expectReject( $res, 401 );
}

clean_sessions( count($mainTests) );
done_testing();
