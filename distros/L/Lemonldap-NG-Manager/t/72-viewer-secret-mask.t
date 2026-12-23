# The viewer must never disclose a password attribute, whatever
# viewerHiddenKeys contains: viewerHiddenKeys lists UI node names
# (oidcRPMetaDataNodes...) while secrets are stored under the real attribute
# names (oidcRPMetaDataOptionsClientSecret...). See #3867 / #3621.
use warnings;
use strict;
use Test::More;
use JSON;
no warnings 'once';

require 't/test-lib.pm';

my $dir = "$main::tmpdir/conf";
open my $f, '<', 't/conf/lmConf-1.json' or die $!;
my $base = decode_json( do { local $/; <$f> } );
close $f;

sub write_conf {
    my ( $n, $secret ) = @_;
    my %c = %$base;
    $c{cfgNum}                     = $n;
    $c{githubClientSecret}         = "gh-$secret";    # top-level password
    $c{oidcRPMetaDataExportedVars} = { rp => {} };
    $c{oidcRPMetaDataOptions}      = {
        rp => {
            oidcRPMetaDataOptionsClientID     => 'rpid',
            oidcRPMetaDataOptionsClientSecret => $secret,    # nested password
        }
    };
    $c{viewerAllowBrowser} = 0;    # restricted operator
    $c{viewerAllowDiff}    = 1;
    $c{viewerHiddenKeys} =
      'samlIDPMetaDataNodes samlSPMetaDataNodes oidcRPMetaDataNodes';
    open my $o, '>', "$dir/lmConf-$n.json" or die $!;
    print $o encode_json( \%c );
    close $o;
}
write_conf( 1, 'rpsecret1' );
write_conf( 2, 'rpsecret2' );

my $client = LLNG::Manager::Test->new( { ini => { logLevel => 'error' } } );

# 1. Single-key view: nested client secret is masked, non-secret kept
my $res = $client->jsonResponse('/view/1/oidcRPMetaDataOptions');
is( $res->{value}->{rp}->{oidcRPMetaDataOptionsClientSecret},
    '_Hidden_', 'Nested OIDC client secret masked in /view' )
  or explain($res);
is( $res->{value}->{rp}->{oidcRPMetaDataOptionsClientID},
    'rpid', 'Non-secret option still visible' )
  or explain($res);

# 2. Top-level password attribute is masked
$res = $client->jsonResponse('/view/1/githubClientSecret');
is( $res->{value}, '_Hidden_', 'Top-level password attribute masked in /view' )
  or explain($res);

# 3. The diff must not disclose secrets either
$res = $client->jsonResponse('/view/diff/1/2');
my $dump = encode_json($res);
unlike( $dump, qr/rpsecret[12]/, 'No OIDC secret value in the diff' )
  or diag $dump;
unlike( $dump, qr/gh-rpsecret[12]/, 'No top-level secret value in the diff' )
  or diag $dump;

# 4. Backup path (Manager, not viewer) still exports the real secrets
$res = $client->_get( '/confs/1', 'full=1' );
like( $res->[2]->[0],
    qr/rpsecret1/,
    'Manager full export still contains secrets (backup intact)' );

done_testing();
