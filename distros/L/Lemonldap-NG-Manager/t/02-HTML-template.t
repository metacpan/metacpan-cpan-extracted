# Verify just that '/' requests returns HTML and some elements

use Test::More;
use strict;
use warnings;

require 't/test-lib.pm';

my $res;

my $client = LLNG::Manager::Test->new;

ok( $res = $client->_get('/'), 'Succeed to get /' );
my %hdrs = @{ $res->[1] };
ok( $res->[0] == 200, 'Return a 200 code' )
  or print STDERR "Received" . Dumper($res);
ok( $hdrs{'Content-Type'} =~ /text\/html$/i, 'Content is declared as HTML' );
ok( $res->[2]->[0]        =~ /<html/si,      'It contains a html tag' );
ok( $res->[2]->[0]        =~ m#<title>Demo Manager</title>#,
    'Instance name found in SPA title' )
  or print STDERR "Instance name" . Dumper( $res->[2]->[0] );
ok( $res->[2]->[0] =~ m#title="Demo" src=#, 'Instance name found in title' )
  or print STDERR "Instance name" . Dumper( $res->[2]->[0] );
ok(
    $res->[2]->[0] =~
      m#<li><a href="https://lemonldap-ng.org/team.html">Demo</a></li>#,
    'Instance name found in li'
) or print STDERR "Instance name" . Dumper( $res->[2]->[0] );
ok( $res->[2]->[0] =~ m#switch-ui="1"#, 'Link to try the new manager' );
unlike( $hdrs{'Content-Security-Policy'},
    qr/unsafe-inline/, 'Legacy interface keeps the strict CSP' );
count(9);

# New (beta) interface, selected by the llngmanagerbeta cookie
sub getBeta {
    my ( $path, $cookie ) = @_;
    return $client->app->( {
            'HTTP_ACCEPT'     => 'text/html',
            'SCRIPT_NAME'     => '',
            'SERVER_NAME'     => '127.0.0.1',
            'QUERY_STRING'    => '',
            'PATH_INFO'       => $path,
            'REQUEST_METHOD'  => 'GET',
            'REQUEST_URI'     => $path,
            'SERVER_PORT'     => '8002',
            'SERVER_PROTOCOL' => 'HTTP/1.1',
            'REMOTE_ADDR'     => '127.0.0.1',
            'HTTP_HOST'       => '127.0.0.1:8002',
            'HTTP_COOKIE'     => "llngmanagerbeta=$cookie",
        }
    );
}

subtest 'Beta interface' => sub {
    my $res = getBeta( '/', 1 );
    is( $res->[0], 200, '/ returns 200' );
    like( $res->[2]->[0], qr#new/home\.min\.js#, 'Home page of new manager' );
    my %h = @{ $res->[1] };
    like(
        $h{'Content-Security-Policy'},
        qr/style-src 'self' 'unsafe-inline'/,
        'Beta CSP'
    );

    $res = getBeta( '/manager.html', 1 );
    like( $res->[2]->[0],
        qr#new/manager\.min\.js#, 'Configuration page of new manager' );

    # Pages without a new template are served from the legacy directory
    $res = getBeta( '/viewer.html', 1 );
    is( $res->[0], 200, 'viewer.html returns 200' );
    unlike( $res->[2]->[0],
        qr#new/\w+\.min\.js#, 'Legacy template used when no new one exists' );
    like( $res->[2]->[0], qr#switch-ui="0"#, 'Link back to legacy manager' );

    # Only "1" enables the new interface
    $res = getBeta( '/manager.html', '../x' );
    unlike( $res->[2]->[0], qr#new/\w+\.min\.js#, 'Other values are ignored' );
    like( $res->[2]->[0], qr#switch-ui="1"#, 'Legacy manager served' );
};
count(1);

# Notification format given to the new interface (JSON or XML)
my $xmlClient = LLNG::Manager::Test->new( ini => { oldNotifFormat => 1 } );
subtest 'Notification format in psgi.js' => sub {
    my $res = $client->_get('/psgi.js');
    is( $res->[0], 200, 'psgi.js returns 200' );
    like( $res->[2]->[0], qr/var notifFormat='JSON';/, 'JSON by default' );
    $res = $xmlClient->_get('/psgi.js');
    like(
        $res->[2]->[0],
        qr/var notifFormat='XML';/,
        'XML with oldNotifFormat'
    );
};
count(1);

done_testing( count() );
