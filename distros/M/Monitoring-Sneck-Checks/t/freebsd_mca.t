#!perl
use 5.014;
use strict;
use warnings;
no warnings 'portable';
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;
use Monitoring::Sneck::Checks::freebsd_mca;

# hw.mca.records as what record returns, ( status, address, bank, cpu )
my $corrected_memory = [ 0x9c0000000000009f, 0x100002a40, 7, 3 ];
my $corrected_cache  = [ 0x9800000000000135, 0,           0, 1 ];
my $uncorrected_bus  = [ 0xf600000000000e0f, 0x1000,      4, 0 ];

my %sysctl;
my @records;
{
	no warnings qw(once redefine);
	$INC{'BSD/Sysctl.pm'}                           = __FILE__;
	*BSD::Sysctl::sysctl                            = sub { return $sysctl{ $_[0] } };
	*Monitoring::Sneck::Checks::freebsd_mca::record = sub {
		my ( $self, $index ) = @_;
		die( 'can not read hw.mca.records.' . $index . ", No such file or directory\n" )
			if !defined( $records[$index] );
		return @{ $records[$index] };
	};
}
my $run = sub {
	my (@args) = @_;
	$sysctl{'hw.mca.count'} = scalar(@records);
	return Monitoring::Sneck::Checks->run( check => 'freebsd_mca', args => \@args );
};

local $Monitoring::Sneck::Checks::base::OS = 'freebsd';

%sysctl = ( 'hw.mca.enabled' => 1 );
is(
	$run->()->{stdout},
	"FREEBSD_MCA OK - 0 records, 0 corrected, 0 uncorrected | corrected=0;0;;0 uncorrected=0;;0;0\n",
	'no records'
);

@records = ( $corrected_memory, $corrected_cache, $corrected_memory );
is(
	$run->()->{stdout},
	"FREEBSD_MCA WARNING - 3 records, 3 corrected, 0 uncorrected, bank 0 cache 1 corrected,"
		. " bank 7 memory controller 2 corrected | corrected=3;0;;0 uncorrected=0;;0;0\n"
		. "record 0, cpu 3, bank 7, memory controller, corrected, address 0x100002a40\n"
		. "record 1, cpu 1, bank 0, cache, corrected\n"
		. "record 2, cpu 3, bank 7, memory controller, corrected, address 0x100002a40\n",
	'corrected, by bank and type'
);
is( $run->( '-w', '10' )->{code}, 0, 'corrected under --warning' );
is( $run->( '-w', '10', '-c', '2' )->{code}, 2, 'corrected over --critical' );

push( @records, $uncorrected_bus );
is(
	$run->( '-w', '10' )->{stdout},
	"FREEBSD_MCA CRITICAL - 4 records, 3 corrected, 1 uncorrected, bank 0 cache 1 corrected,"
		. " bank 4 bus 1 uncorrected, bank 7 memory controller 2 corrected | corrected=3;10;;0 uncorrected=1;;0;0\n"
		. "record 0, cpu 3, bank 7, memory controller, corrected, address 0x100002a40\n"
		. "record 1, cpu 1, bank 0, cache, corrected\n"
		. "record 2, cpu 3, bank 7, memory controller, corrected, address 0x100002a40\n"
		. "record 3, cpu 0, bank 4, bus, uncorrected, address 0x1000, overflowed\n",
	'uncorrected is CRITICAL whatever --warning is'
);

@records = ( ($corrected_cache) x 12 );
my $output = $run->()->{stdout};
like( $output, qr/\AFREEBSD_MCA WARNING - 12 records, 12 corrected, 0 uncorrected, bank 0 cache 12 corrected \|/,
	'many records' );
is( scalar( () = $output =~ /^record /mg ), 10, 'only the newest ten records get a line' );
like( $output, qr/^record 2, /m, 'the newest kept' );
unlike( $output, qr/^record 1, /m, 'the oldest left out' );

$sysctl{'hw.mca.count'} = 1;
@records = ();
is( Monitoring::Sneck::Checks->run( check => 'freebsd_mca', args => [] )->{code},
	3, 'a record not readable is UNKNOWN' );

%sysctl = ( 'hw.mca.enabled' => 0 );
is( $run->()->{stdout},     "FREEBSD_MCA OK - MCA disabled\n",      'disabled' );
is( $run->('-r')->{stdout}, "FREEBSD_MCA WARNING - MCA disabled\n", 'disabled, --required' );
%sysctl = ();
is( $run->()->{stdout},     "FREEBSD_MCA OK - MCA not supported\n",      'not there, as on arm64' );
is( $run->('-r')->{stdout}, "FREEBSD_MCA WARNING - MCA not supported\n", 'not there, --required' );

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
