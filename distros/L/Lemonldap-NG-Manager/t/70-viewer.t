# Test viewer API

use warnings;
use Test::More;
use strict;
use IO::String;
use JSON qw(from_json);

require 't/test-lib.pm';

my $struct = 't/jsonfiles/70-diff.json';

my ( $len, $body ) = substitute_io_handle($struct);

# Test that key value is sent
my $res = &client->jsonResponse('/view/1/portalDisplayOidcConsents');
ok( $res->{value} eq '$_oidcConsents && $_oidcConsents =~ /\\w+/',
    'Key found' );
count(1);

# Test that hidden key values are NOT sent
$res = &client->jsonResponse('/view/1/portalDisplayLogout');
ok( $res->{value} eq '_Hidden_', 'Key is hidden' )
  or explain( $res, 'value => "_Hidden_"' );
$res = &client->jsonResponse('/view/1/samlIDPMetaDataNodes');
ok( ref($res) eq 'HASH' && $res->{value} eq '_Hidden_', 'Key is hidden' )
  or explain( $res, 'value => "_Hidden_"' );
count(2);

# Try to display latest conf
$res = &client->jsonResponse('/view/latest');
ok( $res->{cfgNum} eq '1', 'Latest conf loaded' )
  or explain( $res, "cfgNum => 1" );
count(1);

ok(
    $res = &client->_post(
        '/confs/', 'cfgNum=1&force=1', $body, 'application/json', $len
    ),
    "Request succeed"
);
ok( $res->[0] == 200, "Result code is 200" );
my $resBody;
ok( $resBody = from_json( $res->[2]->[0] ), "Result body contains JSON text" );
count(3);

foreach my $i ( 0 .. 1 ) {
    ok(
        $resBody->{details}->{__changes__}->[$i]->{key} =~
          /\b(captcha_login_enabled|captcha_mail_enabled)\b/,
        "Details with captcha 'login' or 'mail' found"
    ) or print STDERR Dumper($resBody);
}
count(2);

# Try to compare confs 1 & 2
$res = &client->jsonResponse('/view/diff/1/2');

ok( $res->[1]->{captcha_mail_enabled} eq '0', 'Key found' );

# captcha_login_enabled has changed too, but it is listed in viewerHiddenKeys
ok( !exists $res->[0]->{captcha_login_enabled}, 'Hidden key not sent (old)' )
  or print STDERR Dumper($res);
ok( !exists $res->[1]->{captcha_login_enabled}, 'Hidden key not sent (new)' )
  or print STDERR Dumper($res);
ok( 6 == keys %{ $res->[1] }, 'Right number of keys found' )
  or print STDERR Dumper($res);
count(4);

# The full configuration export must hide viewerHiddenKeys too (#3621)
$res = &client->jsonResponse( '/view/2', 'full=1' );
ok( ref($res) eq 'HASH', 'Full configuration exported' ) or explain($res);
ok( !exists $res->{captcha_login_enabled}, 'Hidden key not in full export' )
  or explain($res);
ok( exists $res->{captcha_mail_enabled}, 'Visible key in full export' )
  or explain($res);
count(3);

# The normal Manager export must not be filtered
$res = &client->jsonResponse( '/confs/2', 'full=1' );
ok( exists $res->{captcha_login_enabled},
    'Hidden key still exported by the Manager' )
  or explain($res);
count(1);

# Hidden keys are removed at any level of the diff, without modifying the
# structures shared with the configurations
{
    my $node = { rp1 => { secret => 's', name => 'n' } };
    my $diff = Lemonldap::NG::Manager::Viewer::_filterHiddenKeys(
        { secret => 1, nodes => $node, list => [ { secret => 2, a => 3 } ] },
        { secret => 1 } );
    is_deeply(
        $diff,
        { nodes => { rp1 => { name => 'n' } }, list => [ { a => 3 } ] },
        'Hidden keys removed at every level'
    );
    ok( $node->{rp1}->{secret}, 'Original structure untouched' );
    count(2);
}

# Try to display previous conf
$res = &client->jsonResponse('/view/1');
ok( $res->{cfgNum} eq '1', 'Browser is allowed' )
  or print STDERR Dumper($res);
count(1);

done_testing( count() );

