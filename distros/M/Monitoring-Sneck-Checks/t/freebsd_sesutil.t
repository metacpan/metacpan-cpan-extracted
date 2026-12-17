#!perl
use 5.014;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin . '/lib';
use Test::More;
use File::Slurp qw(read_file write_file);
use JSON;
use TestTmp;
use Monitoring::Sneck::Checks;
use Monitoring::Sneck::Checks::base;
use Monitoring::Sneck::Checks::freebsd_sesutil;

my $dir = TestTmp::dir();
local $Monitoring::Sneck::Checks::base::OS = 'freebsd';

# a stand in sesutil, printing map.json, and stderr.txt to stderr if it is there
my $sesutil = $dir . '/sesutil';
write_file( $sesutil, '#!' . $^X . "\n" . <<"END" );
if ( open( my \$err, '<', '$dir/stderr.txt' ) ) { print STDERR <\$err>; }
open( my \$fh, '<', '$dir/map.json' ) or exit 1;
print <\$fh>;
END
chmod( 0755, $sesutil );
local $Monitoring::Sneck::Checks::freebsd_sesutil::SESUTIL = $sesutil;

# sesutil map --libxo json from a LSI SAS2X28 backplane, 11 of 16 slots filled, with fans and power
# supplies it says Unknown or Not Available for
my $map     = decode_json( read_file( $FindBin::Bin . '/data/freebsd_sesutil/map.json' ) );
my $element = sub {
	my ($description) = @_;
	return ( grep { $_->{description} eq $description } @{ $map->{sesutil}{enclosures}[0]{elements} } )[0];
};
my $run = sub {
	my (@args) = @_;
	write_file( $dir . '/map.json', encode_json($map) );
	return Monitoring::Sneck::Checks->run( check => 'freebsd_sesutil', args => \@args, timeout => 5 );
};

is(
	$run->()->{stdout},
	"FREEBSD_SESUTIL OK - 1 enclosure, 11 drives installed | ses0_Temperature=21\n"
		. "ses0 LSI CORP SAS2X28 0417, 67 elements, drives da5 da4 da3 da1 da10 da7 da2 da6 da9 da8 da0\n",
	'healthy, Unknown and Not Available fans and power supplies are OK'
);
is( $run->( '-i', '11' )->{code}, 0, 'as many drives as --installed' );
like(
	$run->( '-i', '12' )->{stdout},
	qr/\AFREEBSD_SESUTIL WARNING - 1 enclosure, 11 drives installed, 11 drives installed, wanted 12 \|/,
	'fewer drives than --installed'
);

$element->('Power Supply 1')->{status}      = 'Critical';
$element->('Power Supply 1')->{status_code} = '0x02 0x00 0x00 0x00';
$element->('Slot 03')->{status_code}        = '0x41 0x00 0x00 0x00';
is(
	$run->()->{stdout},
	"FREEBSD_SESUTIL CRITICAL - 1 enclosure, 11 drives installed, ses0 Slot 03 (da3) OK, predicted failure,"
		. " ses0 Power Supply 1 Critical | ses0_Temperature=21\n"
		. "ses0 LSI CORP SAS2X28 0417, 67 elements, drives da5 da4 da3 da1 da10 da7 da2 da6 da9 da8 da0\n",
	'Critical, and a predicted drive failure'
);
like(
	$run->( '-x', '^ses0 Power Supply' )->{stdout},
	qr/\AFREEBSD_SESUTIL WARNING - 1 enclosure, 11 drives installed, ses0 Slot 03 \(da3\) OK, predicted failure \|/,
	'--exclude'
);

$element->('Temperature')->{status}      = 'Noncritical';
$element->('Temperature')->{status_code} = '0x03 0x00 0x41 0x00';
like(
	$run->( '-x', 'Power Supply', '-x', 'Slot 03' )->{stdout},
	qr/\AFREEBSD_SESUTIL WARNING - .*, ses0 Temperature Noncritical \|/,
	'Noncritical is WARNING'
);
is( $run->( '-x', '(' )->{code},    3, 'bad --exclude' );
is( $run->( '-i', 'many' )->{code}, 3, 'bad --installed' );

write_file( $dir . '/stderr.txt', "sesutil: unable to access SES device: /dev/ses0: Permission denied\n" );
$map = { '__version' => '1', sesutil => { enclosures => [] } };
is(
	$run->()->{stdout},
	"FREEBSD_SESUTIL UNKNOWN - unable to access SES device: /dev/ses0: Permission denied\n",
	'not root, though it exits 0'
);
unlink( $dir . '/stderr.txt' );
is( $run->()->{stdout},     "FREEBSD_SESUTIL OK - no SES enclosures\n",      'no enclosures' );
is( $run->('-r')->{stdout}, "FREEBSD_SESUTIL WARNING - no SES enclosures\n", 'no enclosures, --required' );

unlink( $dir . '/map.json' );
is(
	Monitoring::Sneck::Checks->run( check => 'freebsd_sesutil', args => [] )->{stdout},
	'FREEBSD_SESUTIL UNKNOWN - ' . $sesutil . " map exited 1\n",
	'sesutil failing'
);

{
	local $Monitoring::Sneck::Checks::base::OS = 'linux';
	is( $run->()->{code}, 3, 'not FreeBSD is UNKNOWN' );
}

done_testing();
