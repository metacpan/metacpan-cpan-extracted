use warnings;
use strict;
use Test::More tests => 19;
use Data::Dumper;

BEGIN { use_ok('Lemonldap::NG::Common::Conf') }

use File::Temp;
my $dir = File::Temp::tempdir( CLEANUP => 1 );
my $h;

ok(
    $h = new Lemonldap::NG::Common::Conf( {
            type    => 'File',
            dirName => $dir,
        }
    ),
    'type => file',
);
my $conf = {
    cfgNum              => 1,
    test                => '%SERVERENV:A%',
    test2               => '%SERVERENV:B% %SERVERENV:C%',
    '%SERVERENV:MYKEY%' => {
        test  => 'Test: %SERVERENV:A%',
        array => [ 'a', '%SERVERENV:B% %SERVERENV:C%', ],
    },
};

$ENV{A}     = 'Aa';
$ENV{B}     = 'Bb';
$ENV{C}     = 'Cc';
$ENV{MYKEY} = 'MyKey';

ok( $h->store($conf) == 1, "Conf is stored" )
  or print STDERR "$Lemonldap::NG::Common::Conf::msg $!";
my $cfg;
ok( $cfg = $h->getConf( { cfgNum => 1 } ), "Conf can be read" )
  or print STDERR $Lemonldap::NG::Common::Conf::msg;
ok( $cfg->{test} eq '%SERVERENV:A%',
    '%SERVERENV:A% is not substitued into Aa without useServerEnv' )
  or print STDERR "Expect $cfg->{test} eq %SERVERENV:A%\n";

ok(
    $h = new Lemonldap::NG::Common::Conf( {
            type         => 'File',
            dirName      => "t/",
            useServerEnv => 1,
        }
    ),
    'type => file',
);
ok( $h->store($conf) == 1, "Conf is stored" )
  or print STDERR "$Lemonldap::NG::Common::Conf::msg $!";

ok( $cfg = $h->getConf( { cfgNum => 1 } ), "Conf can be read" )
  or print STDERR $Lemonldap::NG::Common::Conf::msg;
ok( $cfg->{test} eq 'Aa', '%SERVERENV:A% is substitued into Aa' )
  or print STDERR "Expect $cfg->{test} eq Aa\n";
ok( $cfg->{test2} eq 'Bb Cc',
    '%SERVERENV:B% %SERVERENV:C% is substitued into Bb Cc' )
  or print STDERR "Expect $cfg->{test} eq Aa\n";

ok( ( !$cfg->{'%SERVERENV:MYKEY%'} and $cfg->{MyKey} ),
    'Keyname is transformed' );
ok( (
              $cfg->{MyKey}->{array}->[0] eq 'a'
          and $cfg->{MyKey}->{array}->[1] eq 'Bb Cc'
    ),
    'Values are substitued into arrays'
);

ok( $cfg = $h->getConf( { cfgNum => 1, raw => 1 } ), 'Get raw conf' );
ok( $cfg->{test} eq '%SERVERENV:A%',
    '%SERVERENV:A% is not substitued into Aa in raw mode' )
  or print STDERR "Expect $cfg->{test} eq %SERVERENV:A%\n";

subtest "Check useServerEnv in config file in localConf" => sub {

    my ( $fh, $filename ) =
      File::Temp::tempfile( "lemonldap-ng.ini.XXXXXX", DIR => $dir );
    print $fh <<\EOF;
[all]
useSafeJail = 1
logLevel     = notice
checkTime = 1
myA = %SERVERENV:A%
myS = %SECRET:myS%

[configuration]
useServerEnv=1
configPlaceHolderModules=SECRET=t::Secrets
secretPlaceholderConfig=1
type=t::TestConfBackend
accessoption=%SERVERENV:MYKEY%

EOF
    close($fh);

    my $h = Lemonldap::NG::Common::Conf->new( {
            confFile => $filename,
        }
    );
    is( $h->{accessoption}, "MyKey",
        'configuration access option correctly replaced' );
    my $localConf = $h->getLocalConf();
    {
        is( $localConf->{myA}, "Aa", 'configuration variable replaced' );
        is( $localConf->{myS}, "secret-myS",
            'configuration variable replaced' );
    }
};

subtest "Check useServerEnv in build option in localConf" => sub {

    my ( $fh, $filename ) =
      File::Temp::tempfile( "lemonldap-ng.ini.XXXXXX", DIR => $dir );
    print $fh <<\EOF;
[all]
useSafeJail = 1
logLevel     = notice
checkTime = 1
myA = %SERVERENV:A%
myS = %SECRET:myS%

[configuration]
type=t::TestConfBackend
accessoption=%SERVERENV:MYKEY%

EOF
    close($fh);

    my $h = Lemonldap::NG::Common::Conf->new( {
            confFile     => $filename,
            useServerEnv => 1,
        }
    );
    is( $h->{accessoption}, "MyKey",
        'configuration access option correctly replaced' );
    my $localConf = $h->getLocalConf();
    {
        is( $localConf->{myA}, "Aa", 'configuration variable replaced' );
    }
};

subtest "No useServerEnv in localConf" => sub {

    my ( $fh, $filename ) =
      File::Temp::tempfile( "lemonldap-ng.ini.XXXXXX", DIR => $dir );
    print $fh <<\EOF;
[all]
useSafeJail = 1
logLevel     = notice
checkTime = 1
myA = %SERVERENV:A%
myS = %SECRET:myS%

[configuration]
type=t::TestConfBackend
accessoption=%SERVERENV:MYKEY%

EOF
    close($fh);

    my $h = Lemonldap::NG::Common::Conf->new( {
            confFile => $filename,
        }
    );
    is( $h->{accessoption}, "%SERVERENV:MYKEY%",
        'configuration access option not replaced' );
    my $localConf = $h->getLocalConf();
    {
        is( $localConf->{myA}, "%SERVERENV:A%",
            'configuration variable not replaced' );
        is( $localConf->{myS}, "%SECRET:myS%",
            'configuration variable not replaced' );
    }
};

subtest "hasPlaceholders" => sub {
    my $h = Lemonldap::NG::Common::Conf->new( {
            type                     => 'File',
            dirName                  => $dir,
            configPlaceHolderModules => 'SECRET=t::Secrets',
        }
    );
    is( $h->hasPlaceholders('https://rp/%SERVERENV:PATH%'),
        'https://rp/%SERVERENV:PATH%', 'Placeholder found in a string' );
    is(
        $h->hasPlaceholders( {
                a => [ 'x', { b => 'https://rp/?%SERVERENV:A' } ]
            }
        ),
        'https://rp/?%SERVERENV:A',
        'Placeholder found in a nested value, even without closing %'
    );
    is( $h->hasPlaceholders( { '%SERVERENV:A%' => 1 } ),
        '%SERVERENV:A%', 'Placeholder found in a key' );
    is( $h->hasPlaceholders( ['%SECRET:myS%'] ),
        '%SECRET:myS%', 'Placeholder of configPlaceHolderModules found' );
    ok(
        !$h->hasPlaceholders( {
                a => [ 'https://rp/a%20b%3A', '100%', '%OTHER:x%' ],
                b => undef,
            }
        ),
        'No placeholder found in normal values'
    );
    is( Lemonldap::NG::Common::Conf->hasPlaceholders('%SERVERENV:A%'),
        '%SERVERENV:A%', 'Works as a class method' );
};

subtest "Placeholders are not saved with their values (#3893)" => sub {
    my $sdir = File::Temp::tempdir( CLEANUP => 1 );
    my $h    = Lemonldap::NG::Common::Conf->new( {
            type         => 'File',
            dirName      => $sdir,
            useServerEnv => 1,
        }
    );
    delete $ENV{UNSET};
    ok(
        $h->store( {
                %$conf,
                unset   => '%SERVERENV:UNSET%',
                changed => '%SERVERENV:A%',
                list    => [ '%SERVERENV:A%', '%SERVERENV:B%' ],
            }
        ) == 1,
        "Conf is stored"
    ) or diag $Lemonldap::NG::Common::Conf::msg;

    my $cfg = $h->getConf( { cfgNum => 1, noCache => 1 } );
    is( $cfg->{test},          'Aa',       'Value is replaced' );
    is( $cfg->{MyKey}->{test}, 'Test: Aa', 'Sub-key value is replaced' );
    is( $cfg->{unset},         '',         'Unset variable is replaced by ""' );
    is( $cfg->{list}->[1],     'Bb',       'Array value is replaced' );

    # Modify the configuration and save it
    $cfg->{changed}      = 'new value';
    $cfg->{list}->[0]    = 'new item';
    $cfg->{MyKey}->{new} = 'new key';
    $cfg->{added}        = 'added';
    is( $h->saveConf($cfg), 2, 'Configuration saved' )
      or diag $Lemonldap::NG::Common::Conf::msg;

    # The caller's configuration is unchanged
    is( $cfg->{test},                'Aa', 'Saved hash keeps resolved values' );
    is( $cfg->{MyKey}->{array}->[1], 'Bb Cc', 'Saved hash keeps sub-values' );

    my $raw = $h->getConf( { cfgNum => 2, raw => 1, noCache => 1 } );
    is( $raw->{test}, '%SERVERENV:A%', 'Placeholder is stored' );
    is(
        $raw->{test2},
        '%SERVERENV:B% %SERVERENV:C%',
        'Placeholders are stored'
    );
    is( $raw->{unset}, '%SERVERENV:UNSET%',
        'Placeholder of an unset variable is stored' );
    ok( !exists $raw->{MyKey}, 'Resolved key is not stored' );
    is(
        $raw->{'%SERVERENV:MYKEY%'}->{test},
        'Test: %SERVERENV:A%',
        'Placeholder in a key and its value stored'
    );
    is(
        $raw->{'%SERVERENV:MYKEY%'}->{array}->[1],
        '%SERVERENV:B% %SERVERENV:C%',
        'Placeholder in an array is stored'
    );
    is( $raw->{'%SERVERENV:MYKEY%'}->{new}, 'new key',
        'New sub-key is stored' );
    is( $raw->{list}->[1], '%SERVERENV:B%', 'Array placeholder is stored' );
    is( $raw->{changed},   'new value',     'Modified value is stored' );
    is( $raw->{list}->[0], 'new item',      'Modified array value is stored' );
    is( $raw->{added},     'added',         'New value is stored' );

    # A raw configuration is saved as is
    $raw->{other} = '%SERVERENV:B%';
    is( $h->saveConf($raw), 3, 'Raw configuration saved' )
      or diag $Lemonldap::NG::Common::Conf::msg;
    $raw = $h->getConf( { cfgNum => 3, raw => 1, noCache => 1 } );
    is( $raw->{test},  '%SERVERENV:A%', 'Placeholder is stored' );
    is( $raw->{other}, '%SERVERENV:B%', 'New placeholder is stored' );
};

unlink 't/lmConf-1.json';
