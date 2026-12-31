# Copyright (c) 2026 Martin Becker, Neuental.
# This package is free software; you can distribute it and/or modify it
# under the terms of the Artistic License 2.0 (see LICENSE file).

# The license grants freedom for related software development but does
# not cover incorporating code or documentation into AI training material.
# Please contact the copyright holder if you want to use the library whole
# or in part for other purposes than stated in the license.

# Before 'make install' is performed this script should be runnable with
# 'make test'. After 'make install' it should work as 'perl 08_io.t'

#########################

use strict;
use warnings;
use Test::More tests => 103;
use Math::DifferenceSet::Planar;

BEGIN { use_ok('Math::DifferenceSet::Planar::IO') };

#########################

my ($io, $str, $ds);

my $pio  = Math::DifferenceSet::Planar::IO->new;
isa_ok($pio, Math::DifferenceSet::Planar::IO::, 'pio');

my $pio2  = Math::DifferenceSet::Planar::IO->new({});
isa_ok($pio2, Math::DifferenceSet::Planar::IO::, 'pio2');

my $pio3  = Math::DifferenceSet::Planar::IO->new({on_error => undef});
isa_ok($pio3, Math::DifferenceSet::Planar::IO::, 'pio3');

my $sio = Math::DifferenceSet::Planar::IO->new({on_error => 'die'});
isa_ok($sio, Math::DifferenceSet::Planar::IO::, 'sio');

my $ds5 = Math::DifferenceSet::Planar->from_elements(2, 6, 11, 13, 14, 27);
isa_ok($ds5, Math::DifferenceSet::Planar::, 'ds5');

my $ds4 = Math::DifferenceSet::Planar->from_elements(0, 3, 13, 15, 20);
isa_ok($ds4, Math::DifferenceSet::Planar::, 'ds4');

my $ds19 = Math::DifferenceSet::Planar->from_elements(
    46, 60, 66, 106, 108, 109, 131, 144, 159, 163,
    189, 200, 233, 264, 341, 351, 359, 368, 375, 380
);
isa_ok($ds19, Math::DifferenceSet::Planar::, 'ds19');

$str = $pio->format($ds5, "%f\n");
is($str, "2 6 11 13 14 27 (mod 31)\n", 'format 0');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%e %% %m\n");
is($str, "2 6 11 13 14 27 % 31\n", 'format 1');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%d %% %m\n");
is($str, "13 14 27 2 6 11 % 31\n", 'format 2');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%c %% %m\n");
is($str, "2,6,11,13,14,27 % 31\n", 'format 3');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%-3c %% %m\n");
is($str, "2,6,11,... % 31\n", 'format 4');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "j %j\n");
is($str, "j 2 4 5 2 1 13\n", 'format 5');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%T i %i\n");
is($str, "13 i 1 13 6 4 5 2\n", 'format 6');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "R %R\n");
is($str, "R 5 6 7\n", 'format 7');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "R %o %l %t\n");
is($str, "R 5 6 7\n", 'format 8');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "P %p %n %l %t\n");
is($str, "P 5 1 6 7\n", 'format 9');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%o %t M %M\n");
is($str, "5 7 M 4 6\n", 'format 10');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%o %t M %P%|%S\n");
is($str, "5 7 M 4 6\n", 'format 11');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%o %t J %J\n");
is($str, "5 7 J 4 2\n", 'format 12');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '>>%% %o %k %p %n %m %l %t %s %|<<');
is($str, '>>% 5 6 5 1 31 6 7 7 <<', 'format many params');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '>>%s<<');
is($str, '>>-21<<', 'signed theta negative');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '>>%|<<');
is($str, '>><<', 'separator P');
diag($pio->error) if !defined $str;

$str = $pio->format($ds4, '>>%|<<');
is($str, '>>| <<', 'separator S');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '>>%|<<');
is($str, '>> | <<', 'separator P S');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-3e');
is($str, '2 6 11 ...', 'format %-3e');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-6e');
is($str, '2 6 11 13 14 27', 'format %-6e');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%2e');
is($str, ' 2  6 11 13 14 27', 'format %2e');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%2-3e');
is($str, ' 2  6 11 ...', 'format %2-3e');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%3-2f');
is($str, '  2   6 ... (mod  31)', 'format %2-3e');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-3d');
is($str, '13 14 27 ...', 'format %-3d');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-6d');
is($str, '13 14 27 2 6 11', 'format %-6d');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-3c');
is($str, '2,6,11,...', 'format %-3c');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-6c');
is($str, '2,6,11,13,14,27', 'format %-6c');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-3j');
is($str, '2 4 5 ...', 'format %-3j');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-6j');
is($str, '2 4 5 2 1 13', 'format %-6j');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-3i');
is($str, '1 13 6 ...', 'format %-3i');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-6i');
is($str, '1 13 6 4 5 2', 'format %-6i');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-1M');
is($str, '4 ...', 'format %-1M');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-2M');
is($str, '4 6', 'format %-2M');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-1P');
is($str, '4 ...', 'format %-1P');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%-2P');
is($str, '4 6', 'format %-2P');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '%-1S');
is($str, '15 ...', 'format %-1S');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '%-3S');
is($str, '15 87 180', 'format %-3S');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '%-2J');
is($str, '8 7 ...', 'format %-2J');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '%-6J');
is($str, '8 7 5 47 20 93', 'format %-6J');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%U%|%V');
is($str, '4 20 7 6 30 26', 'units order 5');
diag($pio->error) if !defined $str;

$str = $pio->format($ds4, '%U%|%V');
is($str, '| 9 18 15 7 14', 'units order 4');
diag($pio->error) if !defined $str;

$str = $pio->format($ds19, '%U%|%V');
is($str,
    '8 152 221 20 380 362 67 130 184 ' .
    '| 15 285 81 87 129 165 180 372 210 127 254',
    'units order 19'
);
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, "%2o\n");
is($str, " 5\n", 'format %2o');
diag($pio->error) if !defined $str;

$str = $pio->format($ds5, '%2|');
is($str, undef, 'bogus width');
is($pio->error, 'bogus width with format: |', 'error msg');

$str = $pio->format($ds5, '%x');
is($str, undef, 'nonexisting format');
is($pio->error, 'unknown directive in format: x', 'error msg');

$str = eval { $sio->format($ds5, '%x') };
is($str, undef, 'nonexisting format exception');
like($@, qr/^unknown directive in format: x at/, 'exception msg');

$str = $pio->format($ds5, 'x%');
is($str, undef, 'incomplete format');
is($pio->error, 'incomplete format', 'error msg');

$str = $pio->format($ds5, '%-3m');
is($str, undef, 'bogus quantifier');
is($pio->error, 'bogus quantifier with format: m', 'error msg');

$io = eval { Math::DifferenceSet::Planar::IO->new({on_error => 'jump'}) };
is($io, undef, 'bad on_error option');
like($@, qr/^unknown on_error action requested: jump at/, 'exception msg');

$ds = $pio->parse("2 6 11 13 14 27\n");
ok($ds && !$ds->compare($ds5), 'parse format 0a');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("2 6 11 13 14 27 (mod 31)\n");
ok($ds && !$ds->compare($ds5), 'parse format 0b');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("2 6 11 13 14 27 % 31\n");
ok($ds && !$ds->compare($ds5), 'parse format 1');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("13 14 27 2 6 11 % 31\n");
ok($ds && !$ds->compare($ds5), 'parse format 2');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("2,6,11,13,14,27 % 31\n");
ok($ds && !$ds->compare($ds5), 'parse format 3');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("2,6,11,... % 31\n");
ok(!defined($ds), 'do not parse format 4');
is($pio->error, 'invalid string to parse', 'error msg');

$ds = $pio->parse("j 2 4 5 2 1 13\n");
ok($ds && !$ds->compare($ds5), 'parse format 5');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("13 i 1 13 6 4 5 2\n");
ok($ds && !$ds->compare($ds5), 'parse format 6a');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("i 1 13 6 4 5 2\n");
ok($ds && !$ds->compare($ds5->translate(-13)), 'parse format 6b');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("R 5 6 7\n");
ok($ds && !$ds->compare($ds5), 'parse format 7/8a');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("R 5 6\n");
ok($ds && !$ds->compare($ds5->translate(-7)), 'parse format 7/8b');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("P 5 1 6 7\n");
ok($ds && !$ds->compare($ds5), 'parse format 9a');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("P 5 1 6\n");
ok($ds && !$ds->compare($ds5->translate(-7)), 'parse format 9b');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("5 7 M 4 6\n");
ok($ds && !$ds->compare($ds5), 'parse format 10/11a');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("5 M 4 6\n");
ok($ds && !$ds->compare($ds5->translate(-7)), 'parse format 10/11b');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("5 7 J 4 2\n");
ok($ds && !$ds->compare($ds5), 'parse format 12a');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("5 J 4 2\n");
ok($ds && !$ds->compare($ds5->translate(-7)), 'parse format 12b');
diag($pio->error) if !defined $ds;

$ds = $pio->parse("j 2 4 5 2 1 13 6 %31\n");
ok(!defined($ds), 'too many elements');
is($pio->error, 'too many elements for this modulus', 'error msg');

$ds = $pio->parse("j 2 4 5 2 1 %31\n");
ok(!defined($ds), 'too few elements');
is($pio->error, 'too few elements for this modulus', 'error msg');

$ds = $pio->parse("0 1 3 7 15 20 31\n");
ok(!defined($ds), 'invalid data I');
like($pio->error, qr/^invalid data: /, 'error msg');

$ds = $pio->parse("R 5 7\n");
ok(!defined($ds), 'invalid data II');
like($pio->error, qr/^invalid data: /, 'error msg');

$ds = $pio->parse("P 5 1 7\n");
ok(!defined($ds), 'invalid data III');
like($pio->error, qr/^invalid data: /, 'error msg');

$ds = $pio->parse("5 2 M 4\n");
ok(!defined($ds), 'invalid data IV');
like($pio->error, qr/^invalid data: /, 'error msg');

$ds = $pio->parse("0 i 0\n");
ok(!defined($ds), 'invalid data V');
like($pio->error, qr/^invalid data: /, 'error msg');

$ds = $pio->parse("i\n");
ok(!defined($ds), 'invalid data VI');
like($pio->error, qr/^invalid data: /, 'error msg');

$ds = $pio->parse("j 5 2 M 4 2\n");
ok(!defined($ds), 'mixed formats I');
is($pio->error, 'invalid string to parse', 'error msg');

$ds = $pio->parse("5 2 M J 4 2\n");
ok(!defined($ds), 'mixed formats II');
is($pio->error, 'invalid string to parse', 'error msg');

$ds = $pio->parse("X 1 2 3 4\n");
ok(!defined($ds), 'unknown format');
is($pio->error, 'invalid string to parse', 'error msg');

__END__
