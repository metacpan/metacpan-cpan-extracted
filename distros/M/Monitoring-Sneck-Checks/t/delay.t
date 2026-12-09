#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use Digest::SHA qw(sha256_hex);
use JSON;
use TestTmp;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;

local $Monitoring::Sneck::Checks::base::STATE_DIR = TestTmp::dir() . '/state';

my $run = sub {
	return Monitoring::Sneck::Checks->run( check => 'delay', args => [@_] );
};

# makes the wrapped check look like it has not been OK for this many seconds
my $failing_for = sub {
	my ( $seconds, @wrapped ) = @_;
	my $file
		= $Monitoring::Sneck::Checks::base::STATE_DIR . '/delay-' . sha256_hex( join( "\0", @wrapped ) ) . '.json';
	open( my $handle, '>', $file ) or die( $file . ', ' . $! );
	print $handle encode_json( { command => \@wrapped, failing_since => time - $seconds } );
	close($handle);
};

my @critical = ( 'perl:testing', '--code', '2', '--out', 'TESTING CRITICAL - down' );
my @ok       = ( 'perl:testing', '--code', '0', '--out', 'TESTING OK - up | value=1' );

# passing through OK as is
my $return = $run->( '-d', '600', '--', @ok );
is( $return->{code},   0,                             'OK is OK' );
is( $return->{stdout}, "TESTING OK - up | value=1\n", 'with its output as is' );

# held, then reported
$return = $run->( '-d', '600', '--', @critical );
is( $return->{code}, 0, 'first CRITICAL is held' );
is(
	$return->{stdout},
	"DELAY OK - held, CRITICAL for 0 of 600 seconds\nTESTING CRITICAL - down\n",
	'saying so, with its output after'
);
$failing_for->( 300, @critical );
like(
	$run->( '-d', '600', '--', @critical )->{stdout},
	qr/\ADELAY OK - held, CRITICAL for 30[01] of 600/,
	'held under the delay'
);
$failing_for->( 600, @critical );
$return = $run->( '-d', '600', '--', @critical );
is( $return->{code},   2,                           'reported at the delay' );
is( $return->{stdout}, "TESTING CRITICAL - down\n", 'with its output as is' );

ok( -e $Monitoring::Sneck::Checks::base::STATE_DIR . '/delay-' . sha256_hex( join( "\0", @critical ) ) . '.json',
	'state kept by a hash of what is after --' );

# the same command, exiting with what is in a file, so it can go from one code to another
my $code_file = TestTmp::dir() . '/code';
my $set_code  = sub {
	open( my $handle, '>', $code_file ) or die( $code_file . ', ' . $! );
	print $handle $_[0];
	close($handle);
};
my @flapping = ( $^X, '-e', 'open( my $handle, "<", $ARGV[0] ); exit( <$handle> + 0 )', $code_file );
$set_code->(2);
$failing_for->( 900, @flapping );
is( $run->( '-d', '600', '--', @flapping )->{code}, 2, 'failing long enough' );
$set_code->(1);
is( $run->( '-d', '600', '--', @flapping )->{code}, 1, 'CRITICAL to WARNING does not start it over' );
$set_code->(0);
is( $run->( '-d', '600', '--', @flapping )->{code}, 0, 'OK' );
$set_code->(2);
is( $run->( '-d', '600', '--', @flapping )->{code}, 0, 'failing again after a OK is held, starting over' );

# --runs, --interval, and --slack
$failing_for->( 590, @critical );
is( $run->( '-d', '600', '--', @critical )->{code}, 0, 'held 10 seconds short' );
$failing_for->( 590, @critical );
is( $run->( '-d', '600', '-s', '10', '--', @critical )->{code}, 2, 'not with --slack 10' );
$failing_for->( 3500, @critical );
is( $run->( '-r', '12', '--', @critical )->{code}, 0, '--runs 12 is 3600 seconds' );
$failing_for->( 3600, @critical );
is( $run->( '-r', '12', '--', @critical )->{code}, 2, 'and reported at it' );
$failing_for->( 600, @critical );
is( $run->( '-r', '2', '-i', '60', '--', @critical )->{code}, 2, '--interval' );
$failing_for->( 100, @critical );
like( $run->( '-r', '2', '-s', '10', '--', @critical )->{stdout}, qr/of 600 seconds/, '--runs times 300 by default' );

# UNKNOWN is held too
my @unknown = ( 'perl:testing', '--die', 'oops' );
is( $run->( '-d', '600', '--', @unknown )->{code}, 0, 'UNKNOWN held' );
like(
	$run->( '-d', '600', '--', @unknown )->{combined},
	qr/held, UNKNOWN.*\nTESTING UNKNOWN - oops/s,
	'with its errors'
);

# a string of args, as sneck gives it
$return
	= Monitoring::Sneck::Checks->run( check => 'delay', args => q{-d 600 -- perl:testing --out 'TESTING OK - a b'} );
is( $return->{stdout}, "TESTING OK - a b\n", 'args as a string' );

# commands
my @command = ( $^X, '-e', 'print "CMD WARNING - meh"; exit 1' );
$return = $run->( '-d', '600', '--', @command );
is( $return->{code},   0,                                                                    'command WARNING held' );
is( $return->{stdout}, "DELAY OK - held, WARNING for 0 of 600 seconds\nCMD WARNING - meh\n", 'with its output' );
$failing_for->( 600, @command );
is( $run->( '-d', '600', '--', @command )->{code}, 1, 'and reported' );
is( $run->( '-d', '600', '--', $^X, '-e', 'exit 7' )->{code}, 0, 'unknown exit held as UNKNOWN' );
like( $run->( '-d', '600', '--', $^X, '-e', 'exit 7' )->{stdout}, qr/held, UNKNOWN/, 'saying so' );

# timing out is UNKNOWN and held
$return = Monitoring::Sneck::Checks->run(
	check   => 'delay',
	args    => [ '-d', '600', '--', 'perl:testing', '--sleep', '5' ],
	timeout => 2
);
is( $return->{code}, 0, 'wrapped check timing out held' );
like( $return->{combined}, qr/held, UNKNOWN.*timed out after 1 seconds/s, 'saying it timed out' );
$return = Monitoring::Sneck::Checks->run(
	check   => 'delay',
	args    => [ '-d', '600', '--', $^X, '-e', 'sleep 5' ],
	timeout => 2
);
is( $return->{code}, 0, 'command timing out held' );
like( $return->{combined}, qr/held, UNKNOWN.*timed out after 1 seconds/s, 'saying it timed out' );

# can not be loaded or run, UNKNOWN straight away
$return = $run->( '-d', '600', '--', 'perl:no_such_check' );
is( $return->{code}, 3, 'a check that can not be loaded is UNKNOWN' );
like( $return->{stdout}, qr/\ADELAY UNKNOWN - could not run perl:no_such_check, failed to load/, 'saying why' );
$return = $run->( '-d', '600', '--', $FindBin::Bin . '/no/such/program' );
is( $return->{code}, 3, 'a command that can not be run is UNKNOWN' );
like( $return->{stdout}, qr/\ADELAY UNKNOWN - could not run .*can not run/, 'saying why' );

# bad args
foreach my $bad (
	[ [ '--', @ok ],                                  qr/one of --delay or --runs is required/ ],
	[ [ '-d', '600', '-r', '2', '--', @ok ],          qr/one of --delay or --runs is required, but not both/ ],
	[ [ '-d', '600' ],                                qr/a check to run must be given after --/ ],
	[ [ '-d', '600', '--' ],                          qr/a check to run must be given after --/ ],
	[ [ '-d', '0', '--', @ok ],                       qr/--delay must be 1 or more/ ],
	[ [ '-r', '2', '-i', '0', '--', @ok ],            qr/--interval must be 1 or more/ ],
	[ [ '-d', '600', '-s', '-1', '--', @ok ],         qr/--slack must be 0 or more/ ],
	[ [ '-d', '600', '-s', '600', '--', @ok ],        qr/--slack must be under the delay, 600 seconds/ ],
	[ [ '-d', '600', '--', 'perl:delay', '-d', '1' ], qr/delay can not run delay/ ],
	[ [ '-d', '600', 'extra', '--', @ok ],            qr/unexpected arg "extra"/ ],
	)
{
	$return = $run->( @{ $bad->[0] } );
	is( $return->{code}, 3, join( ' ', @{ $bad->[0] } ) . ' is UNKNOWN' );
	like( $return->{combined}, $bad->[1], 'saying why' );
} ## end foreach my $bad ( [ [ '--', @ok ], qr/one of --delay or --runs is required/...])
is( Monitoring::Sneck::Checks->run( check => 'delay', args => q{-d 600 -- perl:testing --out 'a} )->{code},
	3, 'unbalanced quotes are UNKNOWN' );

done_testing();
