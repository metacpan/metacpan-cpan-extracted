use v5.24;
use warnings;
use Test::More;

use App::ansisubstr;

my $s = "0123456789";
for my $off (-12 .. 12) {
    for my $len (undef, -12 .. 12) {
	my $expect = do {
	    no warnings 'substr';
	    defined $len ? substr($s, $off, $len) : substr($s, $off);
	};
	my @r = App::ansisubstr::range(10, $off, $len);
	my $got = @r ? substr($s, $r[0], $r[1]) : undef;
	is $got, $expect, sprintf "range(10, %d, %s)", $off, $len // 'undef';
    }
}

done_testing;
