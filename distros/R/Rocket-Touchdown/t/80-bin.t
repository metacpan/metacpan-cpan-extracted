#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Config;

# The program itself, as it is run.

plan skip_all => 'run from the distribution' unless -e 'bin/touchdown';

sub ran {
    my ($program, @argv) = @_;
    my $inc = join ' ', map { qq{"-I$_"} } grep { !ref } @INC;
    my $out = `"$^X" $inc bin/$program @argv 2>&1`;
    return ($out, $? >> 8);
}

my ($out, $status) = ran('touchdown', '--headless', '--seed=3');
is($status, 0, 'touchdown');
like($out, qr/^seed 3: LANDED/m, 'lands');
($out, $status) = ran('touchdown', '--bogus');
is($status, 2, 'or says what is wrong');
like($out, qr/unknown option/, 'with it');

done_testing;
