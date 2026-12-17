#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use System::InvAndConf::Target;
use System::InvAndConf::Util;

my $normalize = \&System::InvAndConf::Target::normalize;
is_deeply( $normalize->( undef, 'jail' ), {}, 'undef is the host' );
is_deeply(
	$normalize->( { jail => 'www', machine => undef }, qw(jail machine) ),
	{ jail => 'www' },
	'undef keys dropped'
);
is_deeply( $normalize->( { machine => 'web-01' }, qw(jail machine) ), { machine => 'web-01' }, 'machine' );
is_deeply( $normalize->( { root    => '/' },      qw(root jail) ),    {}, 'root of / is the host' );
is_deeply(
	$normalize->( { root => '/jails/www', jail => 'www' }, qw(root jail) ),
	{ root => '/jails/www', jail => 'www' },
	'root and jail together'
);
my $given = { jail => 'www', root => undef };
$normalize->( $given, qw(root jail) );
ok( exists( $given->{root} ), 'what is given is left as it is' );

my %dies = (
	'unknown target key root'                     => [ { root    => '/' },                 'jail' ],
	'unknown target key host'                     => [ { host    => 'db01' },              qw(root jail) ],
	'jail name "-x" is not valid'                 => [ { jail    => '-x' },                'jail' ],
	'machine name "a b" is not valid'             => [ { machine => 'a b' },               'machine' ],
	'a target may only be one of jail or machine' => [ { jail    => 'a', machine => 'b' }, qw(jail machine) ],
	'root "relative" is not an absolute path'      => [ { root    => 'relative' },          'root' ],
	'target must be a hash ref'                   => [ 'www', 'jail' ],
);

foreach my $why ( sort( keys(%dies) ) ) {
	ok( !eval { $normalize->( @{ $dies{$why} } ); 1 }, 'dies, ' . $why );
	is( $@, $why . "\n", 'saying so' );
}

ok( System::InvAndConf::Target::is_host( {} ),                 'host' );
ok( !System::InvAndConf::Target::is_host( { jail => 'www' } ), 'jail is not the host' );
ok( System::InvAndConf::Util::valid_jail_name('db.example'),   'dots' );
ok( !System::InvAndConf::Util::valid_jail_name('.x'),          'no leading dot' );
ok( !System::InvAndConf::Util::valid_jail_name('a b'),         'no spaces' );

done_testing;
