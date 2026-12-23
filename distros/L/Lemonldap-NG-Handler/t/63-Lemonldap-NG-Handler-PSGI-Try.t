use Test::More;
use JSON;
use MIME::Base64;

require 't/test-psgi-lib.pm';

my $app;

use_ok('Lemonldap::NG::Handler::PSGI::Try');
ok( $app = module( Lemonldap::NG::Handler::PSGI::Try->new() ), 'New object' );

init();
ok(
    $app->init( {
            configStorage       => { type => 'File', dirName => 't' },
            localSessionStorage => '',
            logLevel            => 'warn',
            cookieName          => 'lemonldap',
            securedCookie       => 2,
            https               => 1,
            userLogger          => 'Lemonldap::NG::Common::Logger::Null',
        }
    ),
    'initialization'
);
ok( $app->addAuthRoute( test => sub { [ 200, [], ['Auth'] ] }, ['GET'] ),
    'Set auth route' );
ok( $app->addUnauthRoute( test => sub { [ 200, [], ['Unauth'] ] }, ['GET'] ),
    'Set auth route' );
ok(
    $app->addAuthRoute(
        alwaysskip => sub {
            ok( !$_[1]->userData->{uid}, "Cache was cleared" );
            count(1);
            [ 200, [], ['Auth'] ];
        },
        ['GET']
    ),
    'Set auth route'
);
ok( $app->addAuthRouteWithRedirect( redir => sub { [ 200, [], ['Auth'] ] } ),
    'Set auth route with redirect' );
count(6);

my $res;

# Unauth tests
ok( $res = $client->_get('/test'), 'Get response' );
ok( $res->[0] == 200,              'Response code is 200' )
  or print "Expect 200, got $res->[0]\n";
ok( $res->[2]->[0] eq 'Unauth', 'Get unauth result' )
  or print "Expect Unauth, got $res->[2]->[0]\n";
count(3);

ok( $res = $client->_head('/test'), 'Get response with HEAD method' );
ok( $res->[0] == 200,               'Response code is 200' )
  or print "Expect 200, got $res->[0]\n";
ok( ref( $res->[2] ) eq 'ARRAY', 'Get array ref' )
  or print 'Expect array ref, got ' . ref( $res->[2] ) . "\n";
count(3);

# Auth tests
ok( $res = $client->_get( '/test', undef, undef, "lemonldap=$sessionId" ),
    'Get response' );
ok( $res->[0] == 200, 'Response code is 200' )
  or print "Expect 200, got $res->[0]\n";
ok( $res->[2]->[0] eq 'Auth', 'Get auth result' )
  or print "Expect Auth, got $res->[2]->[0]\n";
count(3);

# Skip bug
ok( $res = $client->_get( '/alwaysskip', undef, undef, undef ),
    'Get response' );
ok( $res->[0] == 200, 'Response code is 200' )
  or print "Expect 200, got $res->[0]\n";
ok( $res->[2]->[0] eq 'Auth', 'Get auth result' )
  or print "Expect Auth, got $res->[2]->[0]\n";
count(3);

# Bad path test

ok( $res = $client->_get('/[]/test'), 'Try a bad path' );
ok( $res->[0] == 400,                 'Response is 400' );
count(2);

# Responses of the handler returned by Try keep their redirection (#3950)
subtest 'Redirections under Try' => sub {
    my $redirect = [
        302,
        [
            Location => 'http://auth.example.com/?url='
              . 'aHR0cHM6Ly90ZXN0MS5leGFtcGxlLmNvbTo4MC9yZWRpcg%3D%3D'
        ],
        []
    ];
    no warnings 'redefine';
    my $built  = 0;
    my $encode = \&Lemonldap::NG::Handler::Main::encodeUrl;
    local *Lemonldap::NG::Handler::Main::encodeUrl =
      sub { $built++; $encode->(@_) };

    ok( $res = $client->_get('/test'), 'Unauth request' );
    is( $built, 0, 'Redirection dropped by Try not built' );

    ok( $res = $client->_get('/redir'), 'Unauth route with redirect' );
    is_deeply( $res, $redirect, 'Redirection to portal' ) or explain $res;
    is( $built, 1, 'Redirection of the route built once' );

    # noTry: the response of the handler is returned
    {
        my $run = \&Lemonldap::NG::Handler::Main::run;
        local *Lemonldap::NG::Handler::Main::run = sub {
            $_[1]->data->{noTry} = 1;
            $run->(@_);
        };
        ok( $res = $client->_get('/redir'), 'Request with noTry' );
        is_deeply( $res, $redirect, 'Redirection to portal' )
          or explain $res;
        is( $built, 2, 'Redirection of the handler built once' );
    }

    # Maintenance: the response of the handler is returned
    {
        my $tsv = Lemonldap::NG::Handler::Main->tsv;
        local $tsv->{maintenance}->{'test1.example.com'} = 1;
        ok( $res = $client->_get('/test'), 'Request in maintenance mode' );
        is_deeply(
            $res,
            [
                302,
                [
                    Location => 'http://auth.example.com//lmerror/503?url='
                      . 'aHR0cHM6Ly90ZXN0MS5leGFtcGxlLmNvbTo4MC8%3D'
                ],
                []
            ],
            'Redirection to the maintenance page'
        ) or explain $res;
    }

    ok( $res = $client->_get('/test'), 'Back to normal' );
    is( $res->[2]->[0], 'Unauth', 'Get unauth result' );
};
count(1);

clean();

done_testing( count() );

