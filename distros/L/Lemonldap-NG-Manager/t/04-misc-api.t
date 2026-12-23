# Test Providers API

use warnings;
use Test::More;
use strict;
use JSON;
use IO::String;
require 't/test-lib.pm';

sub LLNG::Manager::Test::getStatus {
    my ( $client, $test, $expectCode ) = @_;
    my $res;
    ok( $res = $client->_get( "/api/v1/status", '' ),
        "$test: Request succeed" );
    is( $res->[0], $expectCode || 200, "$test: correct status code" );
    count(1);
    return from_json( $res->[2]->[0] );
}

my $client = LLNG::Manager::Test->new;

# "break" config file
rename "$main::tmpdir/conf/lmConf-1.json",
  "$main::tmpdir/conf/lmConf-1.json.broken";
my $brokenconfig = $client->getStatus( "Broken config backend", 503 );
is( $brokenconfig->{status},        'ko', 'Got expected global status' );
is( $brokenconfig->{status_config}, 'ko', 'Got expected config status' );
rename "$main::tmpdir/conf/lmConf-1.json.broken",
  "$main::tmpdir/conf/lmConf-1.json";

my $allfine = $client->getStatus("Back to normal");
is( $allfine->{status},           'ok',      'Got expected global status' );
is( $allfine->{status_config},    'ok',      'Got expected config status' );
is( $allfine->{status_sessions},  'unknown', 'Not implemented yet' );
is( $allfine->{status_psessions}, 'unknown', 'Not implemented yet' );

# Access to the API through the main Manager (#3894)
# Without "enabledModules", the main Manager does not load the API
{
    my $noApi = LLNG::Manager::Test->new( ini => { enabledModules => '' } );
    my $res   = $noApi->_get( '/api/v1/status', '' );
    is( $res->[0], 400, 'API is not loaded by default' );
    $res = $noApi->_get( '/confs/latest', '' );
    is( $res->[0], 200, 'Configuration module is loaded by default' );
    count(2);
}

# The shipped Manager rules reserve the API, the configuration diff and the
# URL loader to configuration administrators instead of letting them fall to
# the "default" rule (#3894, #4021)
{
    require Lemonldap::NG::Manager::Conf::Zero;
    open my $fh, '<', '../_example/conf/lmConf-1.json' or die $!;
    my $example = from_json( do { local $/; <$fh> } );
    close $fh;
    foreach my $t ( [
            'Default configuration',
            Lemonldap::NG::Manager::Conf::Zero::zeroConf()->{locationRules}
              ->{'manager.example.com'}
        ],
        [
            'Example configuration',
            $example->{locationRules}->{'manager.__DNSDOMAIN__'}
        ],
      )
    {
        my ( $name, $rules ) = @$t;
        foreach my $uri (
            '/api/v1/menu/cat',
            '/manager.psgi/api/v1/providers/oidc/rp/rp1',
            '/manager.fcgi/api/v1/status',
            '/diff/1/2',
            '/manager.psgi/diff/1/2',
            '/diff.html',
            '/prx',
            '/manager.fcgi/prx',
          )
        {
            # Like the handler: first matching rule in sorted order
            my ($rule) =
              map { $rules->{$_} }
              grep { $_ ne 'default' and $uri =~ /$_/ } sort keys %$rules;
            is( $rule, 'inGroup("timelords")',
                "$name: $uri is reserved to configuration administrators" );
            count(1);
        }
    }
}

# Clean up generated files, except for "lmConf-1.json"
unlink grep { $_ ne "$main::tmpdir/conf/lmConf-1.json" }
  glob "$main::tmpdir/conf/lmConf-*.json";

done_testing();
