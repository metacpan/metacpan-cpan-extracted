use Test::More;
use JSON;
use MIME::Base64;
use LWP::UserAgent;

BEGIN {
    require 't/test-psgi-lib.pm';
}

init('Lemonldap::NG::Handler::Server');

my $res;

# Authorized queries
ok(
    $res = $client->_get(
        '/',                 undef,
        'test3.example.com', "lemonldap=$sessionId",
        VHOSTTYPE => 'DevOps',
    ),
    'Authorized query'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
my %headers = @{ $res->[1] };
ok( $headers{User} eq 'dwho', "'User' => 'dwho'" )
  or explain( \%headers, 'dwho' );
ok( $headers{Name} eq '', "'Name' => ''" ) or explain( \%headers, 'No Name' );
ok( $headers{Mail} eq '', "'Mail' => ''" ) or explain( \%headers, 'No Mail' );
ok( keys %headers == 7,   "Seven headers sent" )
  or explain( \%headers, 'Seven headers' );
count(6);

ok(
    $res = $client->_get(
        '/testyes',          undef,
        'test3.example.com', "lemonldap=$sessionId",
        VHOSTTYPE => 'DevOps',
    ),
    'Authorized query'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
count(2);

# Denied queries
ok(
    $res = $client->_get(
        '/deny',             undef,
        'test3.example.com', "lemonldap=$sessionId",
        VHOSTTYPE => 'DevOps',
    ),
    'Denied query'
);
ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
count(2);

ok(
    $res = $client->_get(
        '/testno',           undef,
        'test3.example.com', "lemonldap=$sessionId",
        VHOSTTYPE => 'DevOps',
    ),
    'Denied query'
);
ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
count(2);

# A DevOps request can't replace the rules of a virtual host defined in the
# configuration, even when no rules.json is found for it
foreach my $type ( 'DevOps', undef ) {
    ok(
        $res = $client->_get(
            '/deny',             undef,
            'test1.example.com', "lemonldap=$sessionId",
            ( $type ? ( VHOSTTYPE => $type ) : () ),
        ),
        'Query to a configured vhost' . ( $type ? " as $type" : '' )
    );
    ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
    count(2);
}

# Same for a virtual host matched by a wildcard of the configuration
foreach my $type ( 'DevOps', undef ) {
    ok(
        $res = $client->_get(
            '/orgdeny',        undef,
            'foo.example.org', "lemonldap=$sessionId",
            ( $type ? ( VHOSTTYPE => $type ) : () ),
        ),
        'Query to a wildcard vhost' . ( $type ? " as $type" : '' )
    );
    ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
    count(2);
}

# Wildcard virtual hosts still resolve after a DevOps load (here a new
# DevOps vhost without rules.json, so the default rule is applied)
ok(
    $res = $client->_get(
        '/',                  undef,
        'devops.example.com', "lemonldap=$sessionId",
        VHOSTTYPE => 'DevOps',
    ),
    'DevOps query without rules.json'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
ok(
    $res =
      $client->_get( '/', undef, 'bar.example.org', "lemonldap=$sessionId", ),
    'Query to a wildcard vhost'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
count(4);

# A virtual host loaded by DevOps is forgotten on a configuration reload, so
# that a wildcard added to the configuration applies to it
ok(
    $res = $client->_get(
        '/',                 undef,
        'stale.example.net', "lemonldap=$sessionId",
        VHOSTTYPE => 'DevOps',
    ),
    'DevOps query without rules.json'
);
ok( $res->[0] == 200, 'Code is 200' ) or explain( $res->[0], 200 );
count(2);

{
    open my $fh, '<', 't/lmConf-1.json' or die $!;
    my $conf = from_json( join '', <$fh> );
    close $fh;
    $conf->{locationRules}->{'*.example.net'} = { default => 'deny' };
    Lemonldap::NG::Handler::Main->locationRulesInit($conf);
    Lemonldap::NG::Handler::Main->headersInit($conf);
}

foreach my $type ( 'DevOps', undef ) {
    ok(
        $res = $client->_get(
            '/',                 undef,
            'stale.example.net', "lemonldap=$sessionId",
            ( $type ? ( VHOSTTYPE => $type ) : () ),
        ),
        'Query to a vhost now matched by a wildcard'
          . ( $type ? " as $type" : '' )
    );
    ok( $res->[0] == 403, 'Code is 403' ) or explain( $res->[0], 403 );
    count(2);
}

done_testing( count() );

clean();

# Redefine LWP methods for tests
no warnings 'redefine';

sub LWP::UserAgent::request {
    my ( $self, $req ) = @_;

    # No rules.json on other virtual hosts
    return HTTP::Response->new( 404, 'Not Found' )
      unless $req->header('host') eq 'test3.example.com';
    ok( $req->header('host') eq 'test3.example.com', 'Host header found' )
      or explain( $req->headers(), 'test3.example.com' );
    ok( $req->as_string() =~ m#http://127.0.0.1:80/rules.json#,
        'Rules file URL found' )
      or explain( $req->as_string(), 'GET http://127.0.0.1:80/rules.json' );
    count(2);
    my $httpResp;
    my $s = '{
  "rules": {
    "^/deny": "deny",
    "^/testno": "$uid ne qq{dwho}",
    "^/testyes": "$uid eq qq{dwho}",
    "default": "accept"
  },
  "headers": {
    "User": "$uid",
    "Mail": "$mail",
    "Name": "$cn"
  }
}';
    $httpResp = HTTP::Response->new( 200, 'OK' );
    $httpResp->header( 'Content-Type',   'application/json' );
    $httpResp->header( 'Content-Length', length($s) );
    $httpResp->content($s);
    return $httpResp;
}
