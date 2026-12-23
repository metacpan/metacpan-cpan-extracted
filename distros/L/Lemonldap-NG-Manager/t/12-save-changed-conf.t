# Verify that a modified configuration can be saved and that all changes are
# detected

use warnings;
use Test::More;
use strict;
use JSON;
require 't/test-lib.pm';

my $struct = 't/jsonfiles/12-modified.json';
my $confFiles =
  [ "$main::tmpdir/conf/lmConf-1.json", "$main::tmpdir/conf/lmConf-2.json" ];

# CSRF (#3876): a request sent by a page of another origin, or with a non-JSON
# media type that a browser sends cross-site without preflight, is refused
# and saves nothing
{
    my ( undef, $fh ) = substitute_io_handle($struct);
    my $json = do { local $/; <$fh> };
    ( undef, $fh ) = get_conf_body_from_fixture("t/conf/lmConf-1.json");
    my $raw = do { local $/; <$fh> };
    foreach my $t (
        [ 'Non-JSON media type', 'text/plain; a=application/json', {}, 400 ],
        [
            'Cross-site request',                 'application/json',
            { 'Sec-Fetch-Site' => 'cross-site' }, 403
        ],
        [
            'Same-site request',                 'application/json',
            { 'Sec-Fetch-Site' => 'same-site' }, 403
        ],
        [
            'Foreign Origin',                         'application/json',
            { Origin => 'https://evil.example.com' }, 403
        ],
        [ 'Opaque Origin', 'application/json', { Origin => 'null' }, 403 ],
      )
    {
        my ( $name, $type, $hdrs, $code ) = @$t;
        my $res =
          browserRequest( 'POST', '/confs/', 'cfgNum=1&force=1', $type, $json,
            %$hdrs );
        is( $res->[0], $code, "$name: refused with $code" );
        ok( !-f $confFiles->[1], "$name: no configuration saved" );
        $res = browserRequest( 'POST', '/confs/raw', '', $type, $raw, %$hdrs );
        is( $res->[0], $code, "$name: raw configuration refused with $code" );
        ok( !-f $confFiles->[1], "$name: no raw configuration saved" );
        count(4);
    }

    # Requests sent by the Manager pages are accepted
    foreach my $t (
        [ 'Same-origin request', { 'Sec-Fetch-Site' => 'same-origin' } ],
        [
            'Same-origin request with Origin',
            {
                'Sec-Fetch-Site' => 'same-origin',
                Origin           => 'http://127.0.0.1:8002'
            }
        ],
        [ 'Own Origin', { Origin => 'http://127.0.0.1:8002' } ],
      )
    {
        my ( $name, $hdrs ) = @$t;
        my $res =
          browserRequest( 'POST', '/confs/newEcKeys', '',
            'application/json;charset=utf-8',
            '{}', %$hdrs );
        is( $res->[0], 200, "$name: accepted" );
        count(1);
    }
}

my ( $len, $body ) = substitute_io_handle($struct);

my ( $res, $resBody );
ok(
    $res =
      &client->_post( '/confs/', 'cfgNum=1', $body, 'application/json', $len ),
    "Request succeed"
);
ok( $res->[0] == 200,                       "Result code is 200" );
ok( $resBody = from_json( $res->[2]->[0] ), "Result body contains JSON text" );
ok( $resBody->{result} == 1, "JSON response contains \"result:1\"" )
  or print STDERR Dumper($resBody);
ok(
    $resBody->{details}->{__warnings__}
      && ( @{ $resBody->{details}->{__warnings__} } == 2
        or @{ $resBody->{details}->{__warnings__} } == 3 ),
    'JSON response contains 2 warnings'
) or print STDERR Dumper($resBody);

my $found = 0;
foreach ( @{ $resBody->{details}->{__warnings__} } ) {
    $found++ if $_->{message} =~ /\b(cross-domain-authentication)\b/;
}
ok( $found, "Warning with 'CDA' found" ) or print STDERR Dumper($resBody);

ok(
    $resBody->{details}->{__changes__}
      && @{ $resBody->{details}->{__changes__} } == 24,
    'JSON response contains 24 changes'
) or print STDERR Dumper($resBody);
ok( $resBody->{details}->{__changes__}->[23]->{confCompacted} == 1,
    'Conf. has been compacted' )
  or print STDERR Dumper($resBody);

my @removedKeys = split /; /,
  $resBody->{details}->{__changes__}->[23]->{removedKeys};
ok( @removedKeys == 60, 'All removed keys found' )
  or print STDERR Dumper( \@removedKeys );

#print STDERR Dumper($resBody);
ok( -f $confFiles->[1], 'File is created' );
count(6);

my @changes = @{&changes};
my @cmsg    = @{ $resBody->{details}->{__changes__} };
my $bug;

while ( my $c = shift @{ $resBody->{details}->{__changes__} } ) {
    my $cmp1 = @changes;
    my $cmp2 = @cmsg;

    @changes = grep { ( $_->{key} || '' ) ne ( $c->{key} || '' ) } @changes;
    @cmsg    = grep { ( $_->{key} || '' ) ne ( $c->{key} || '' ) } @cmsg;
    if ( $c->{key} and $c->{key} eq 'applicationList' ) {
        pass qq("$c->{key}" found);
        count(1);
    }
    elsif ( $c->{key} ) {
        ok( ( $cmp1 - @changes ) == ( $cmp2 - @cmsg ), qq("$c->{key}" found) )
          or print STDERR 'Expect: '
          . ( $cmp1 - @changes )
          . ', got: '
          . ( $cmp2 - @cmsg )
          . "\nChanges "
          . Dumper( \@changes )
          . "Cmsg: "
          . Dumper( \@cmsg );
        count(1);
    }
}
ok( !@changes, 'All changes detected' ) or $bug = 1;

if ($bug) {
    print STDERR 'Expected not found: '
      . Dumper( \@changes )
      . 'Changes announced and not found: '
      . Dumper( \@cmsg );
}

count(5);

# TODO: check result of this
ok( $res = &client->jsonResponse('/diff/1/2'), 'Diff called' );
my ( @c1, @c2 );
ok( ( @c1 = sort keys %{ $res->[0] } ), 'diff() detects changes in conf 1' );
ok( ( @c2 = sort keys %{ $res->[1] } ), 'diff() detects changes in conf 2' );
ok( @c1 == 11, '11 keys changed in conf 1' )
  or print STDERR "Expect: 11 keys, get: " . join( ', ', @c1 ) . "\n";
ok( @c2 == 15, '15 keys changed or created in conf 2' )
  or print STDERR "Expect: 15 keys, get: " . join( ',', @c2 ) . "\n";

count(5);

ok( $res = &client->jsonResponse('/confs/latest'), 'Get last config metadata' );
ok( $res->{prev}->{cfgNum} == 1, ' Get previous configuration' );
count(2);

# Raw save (used by the new manager) must also reload other servers
subtest 'Raw save applies configuration' => sub {
    my $conf = &client->jsonResponse( '/confs/latest', 'full=1' );
    $conf->{reloadUrls} =
      { '127.0.0.1:1' => 'http://reload.example.com/reload' };
    $conf->{reloadTimeout} = 1;
    my $json = to_json($conf);
    my $res  = &client->_post( '/confs/raw', '', IO::String->new($json),
        'application/json', length($json) );
    is( $res->[0], 200, 'Result code is 200' );
    my $body = from_json( $res->[2]->[0] );
    is( $body->{result}, 1, 'Raw configuration saved' )
      or diag explain $body;
    like(
        $body->{details}->{__applyResult__}->[0]->{message},
        qr/^127\.0\.0\.1:1: /,
        'Reload request sent'
    ) or diag explain $body;
    unlink "$main::tmpdir/conf/lmConf-$body->{cfgNum}.json"
      if $body->{cfgNum};
};
count(1);

unlink $confFiles->[1];

#eval { rmdir$main::tmpdir; };
done_testing( count() );

sub changes {
    return [
        {
            'key' => 'portal',
            'new' => 'http://auth2.example.com/',
            'old' => 'http://auth.example.com/'
        },
        {
            'new' => 0,
            'old' => 1,
            'key' => 'portalDisplayLogout'
        },
        {
            'key' =>
              'applicationList, Sample applications, Application Test 1, uri',
            'old' => 'http://test1.example.com/',
            'new' => 'http://testex.example.com/'
        },
        {
            'new' => 'Application Test 3',
            'key' => 'applicationList, Sample applications'
        },
        {
            'new' => 'Changes in cat(s)/app(s)',
            'key' => 'applicationList',
        },
        {
            'key' => 'applicationList',
            'old' => 'Documentation',
            'new' => 'Administration',
        },
        {
            'key' => 'applicationList',
            'old' => 'Administration',
            'new' => 'Sample applications',
        },
        {
            'key' => 'applicationList',
            'old' => 'Sample applications',
            'new' => 'Documentation',
        },
        {
            'key' => 'userDB',
            'new' => 'LDAP',
            'old' => 'Demo'
        },
        {
            'key' => 'passwordDB',
            'new' => 'LDAP',
            'old' => 'Demo'
        },
        {
            'key' => 'openIdSPList',
            'new' => '1;bad.com'
        },
        {
            'new' => 'Uid',
            'key' => 'exportedVars'
        },
        {
            'key' =>
              'locationRules, test1.example.com, (?#Logout comment)^/logout',
            'new' => 'logout_sso',
            'old' => undef
        },
        {
            'old' => '^/logout',
            'key' => 'locationRules, test1.example.com'
        },
        {
            'key' => 'locationRules, test3.example.com, ^/logout',
            'new' => 'logout_sso',
            'old' => undef
        },
        {
            'key' => 'locationRules, test3.example.com, default',
            'old' => undef,
            'new' => 'accept'
        },
        {
            'key' => 'locationRules',
            'new' => 'test3.example.com'
        },
        {
            'key' => 'exportedHeaders, test3.example.com, Auth-User',
            'old' => undef,
            'new' => '$uid'
        },
        {
            'key' => 'exportedHeaders, test3.example.com, cipherId',
            'old' => undef,
            'new' => 'encrypt($uid)'
        },
        {
            'key' => 'exportedHeaders, test3.example.com, encodeId',
            'old' => undef,
            'new' => 'encode_base64($uid)'
        },
        {
            'new' => 'test3.example.com',
            'key' => 'exportedHeaders'
        },
        {
            'key' => 'locationRules, test.ex.com, default',
            'old' => undef,
            'new' => 'deny'
        },
        {
            'key' => 'locationRules',
            'new' => 'test.ex.com'
        },
        {
            'key' => 'virtualHosts',
            'new' => 'test3.example.com',
            'old' => 'test2.example.com'
        },
        {
            'key' => 'virtualHosts',
            'old' => 'test2.example.com'
        },
        {
            'confCompacted' => '1',
            'removedKeys'   => 'some; keys'
        },
        {
            'key' => 'cookieExpiration',
            'old' => undef,
            'new' => '10'
        },
    ];
}
