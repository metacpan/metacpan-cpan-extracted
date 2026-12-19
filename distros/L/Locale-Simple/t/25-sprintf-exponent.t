#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use Locale::Simple;

# e E g G show two exponent digits in every runtime (t/data/sprintf.json). The CRT
# of an older Windows perl (MSVCRT, Strawberry 5.24) writes three, 1.2e-004,
# and Locale::Simple::_exponent cuts that down to 1.2e-04, with the padding of
# a width grown by the dropped digit. A perl on any other platform writes two
# digits already, so this test hands the helper the CRT form directly.

# Called through a reference, so the scraper of t/50 reads no msgid here.
my $translate = \&l;

l_nolocales(1);

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

can_ok( 'Locale::Simple', '_exponent' );
my $exponent = \&Locale::Simple::_exponent;

# The CRT output of a placeholder, its conversion, flags and width, and what
# a CRT with two exponent digits prints.
my @rows = (
	[ '1.234500e+003',    'e', '',   undef, '1.234500e+03',     '%e' ],
	[ '1.2e-004',         'e', '',   undef, '1.2e-04',          '%.1e' ],
	[ '1.234500E+003',    'E', '',   undef, '1.234500E+03',     '%E' ],
	[ '0.0001',           'g', '',   undef, '0.0001',           '%g, fixed form' ],
	[ '1E-010',           'G', '',   undef, '1E-10',            '%G' ],
	[ '1e+100',           'g', '',   undef, '1e+100',           '%g, three real digits' ],
	[ '1.000000e+308',    'e', '',   undef, '1.000000e+308',    '%e of 1e308 stays' ],
	[ '  1.797693e+308',  'e', '',   15,    '  1.797693e+308',  '%15e of 1e308 keeps its padding' ],
	[ '0.000000e+000',    'e', '',   undef, '0.000000e+00',     '%e of 0' ],
	[ '1.234500e+0003',   'e', '',   undef, '1.234500e+03',     'four digits' ],
	[ '1.234500e+03',     'e', '',   15,    '1.234500e+03',     'two digits come back as they are' ],
	[ '1e+003',           's', '',   undef, '1e+003',           '%s is never touched' ],
	[ '  1.234500e+003',  'e', '',   15,    '   1.234500e+03',  '%15e' ],
	[ '1.234500e+003',    'e', '',   12,    '1.234500e+03',     '%12e, value wider than the width' ],
	[ '1.234500e+003',    'e', '',   13,    ' 1.234500e+03',    '%13e, the CRT value fills the width' ],
	[ '1.234500e+003  ',  'e', '-',  15,    '1.234500e+03   ',  '%-15e' ],
	[ '1.234500e+003  ',  'e', '',   -15,   '1.234500e+03   ',  '%*e with -15' ],
	[ '001.234500e+003',  'e', '0',  15,    '0001.234500e+03',  '%015e' ],
	[ '-01.234500e+003',  'e', '0',  15,    '-001.234500e+03',  '%015e of a negative value' ],
	[ '+01.2e-004',       'e', '+0', 10,    '+001.2e-04',       '%+010.1e' ],
	[ ' 01.234500e+003',  'e', ' 0', 15,    ' 001.234500e+03',  '% 015e' ],
	[ '1.234500e+003  ',  'e', '-0', 15,    '1.234500e+03   ',  '%-015e: - wins over 0' ],
	[ '     1e-010',      'g', '',   11,    '      1e-10',      '%11g, exponent form' ],
	[ '00001E-010',       'G', '0',  10,    '000001E-10',       '%010G, exponent form' ],
	[ '1e-010    ',       'g', '-',  10,    '1e-10     ',       '%-10g, exponent form' ],
	[ '  0.0001',         'g', '',   8,     '  0.0001',         '%8g, fixed form' ],
);

for my $row (@rows) {
	my ( $crt, $conversion, $flags, $size, $want, $name ) = @{$row};
	is( $exponent->( $crt, $conversion, $flags, $size ), $want, 'CRT '.$crt.': '.$name );
}

# Every combination of flags, width and precision: the CRT output of a width w
# is the two-digit output of the width w - 1 with the third digit added (the
# value is one character longer). The helper must turn it into what this perl
# prints for the width w.
SKIP: {
	skip 'this perl writes '.CORE::sprintf( '%e', 1 ), 1 unless CORE::sprintf( '%e', 1 ) eq '1.000000e+00';
	my @differ;
	for my $conversion (qw( e E g G )) {
		for my $flags ( '', '-', '0', '+', ' ', '#', '-+', '+0', ' 0', '-0' ) {
			for my $precision ( '', '.0', '.1', '.10' ) {
				my $format = '%'.$flags.'*'.$precision.$conversion;
				for my $value ( 1234.5, -0.00012, 0, 1e-10, 1e100, 1e300 ) {
					for my $width ( 0, 1, 5, 12, 13, 14, 20, -14, -20 ) {
						my $two = CORE::sprintf( $format, $width, $value );
						my $body = CORE::sprintf( $format, 0, $value );
						my $crt = $body =~ /[eE][-+][0-9]{2}$/
							? CORE::sprintf( $format, $width < 0 ? $width + 1 : $width > 0 ? $width - 1 : 0, $value )
								=~ s/([eE][-+])([0-9]{2})(?![0-9])/${1}0$2/r
							: $two;
						my $got = $exponent->( $crt, $conversion, $flags, $width );
						push @differ, $format.' of '.$width.', '.$value.': '.$got.' vs '.$two unless $got eq $two;
					}
				}
			}
		}
	}
	is_deeply( \@differ, [], 'the helper turns the CRT output into the two-digit output' );
}

# The placeholder hands the helper its conversion, flags and width, a * width
# too, and the '<char> path its unpadded value. The CRT output is faked here:
# the helper gets the three-digit form of what this perl formatted. On a perl
# with two digits the output is right without the helper too, so each row
# also counts that the helper got the three-digit form exactly once. A perl
# that writes three digits itself formats the rows of t/25-sprintf.t through
# the real path instead.
SKIP: {
	skip 'this perl writes '.CORE::sprintf( '%e', 1 ), 1 unless CORE::sprintf( '%e', 1 ) eq '1.000000e+00';
	my $hits;
	my %crt = (
		'1.234500e+03'    => '1.234500e+003',
		'   1.234500e+03' => '  1.234500e+003',
		'1.234500e+03   ' => '1.234500e+003  ',
		'0001.234500e+03' => '001.234500e+003',
		'1E-10'           => '1E-010',
	);
	no warnings 'redefine';
	local *Locale::Simple::_exponent = sub {
		my ( $text, @rest ) = @_;
		$hits++ if exists $crt{$text};
		return $exponent->( exists $crt{$text} ? $crt{$text} : $text, @rest );
	};
	my @placeholders = (
		[ '%e',      [1234.5],      '1.234500e+03' ],
		[ '%G',      [1e-10],       '1E-10' ],
		[ '[%15e]',  [1234.5],      '[   1.234500e+03]' ],
		[ '[%-15e]', [1234.5],      '[1.234500e+03   ]' ],
		[ '[%015e]', [1234.5],      '[0001.234500e+03]' ],
		[ '[%*e]',   [15, 1234.5],  '[   1.234500e+03]' ],
		[ '[%*e]',   [-15, 1234.5], '[1.234500e+03   ]' ],
		[ "[%'*15e]", [1234.5],     '[***1.234500e+03]' ],
		[ "[%-'*15e]", [1234.5],    '[1.234500e+03***]' ],
	);
	for my $row (@placeholders) {
		my ( $format, $args, $want ) = @{$row};
		my $name = 'CRT through the placeholder: '.$format.' of '.join( ', ', @{$args} );
		$hits = 0;
		is( $translate->( $format, @{$args} ), $want, $name );
		is( $hits, 1, $name.', the helper got the three-digit form' );
	}
}

is_deeply( \@warnings, [], 'no warnings' );

done_testing;
