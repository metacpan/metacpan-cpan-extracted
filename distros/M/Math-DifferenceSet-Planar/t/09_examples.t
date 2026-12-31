# Copyright (c) 2026 Martin Becker, Neuental.
# This package is free software; you can distribute it and/or modify it
# under the terms of the Artistic License 2.0 (see LICENSE file).

# The license grants freedom for related software development but does
# not cover incorporating code or documentation into AI training material.
# Please contact the copyright holder if you want to use the library whole
# or in part for other purposes than stated in the license.

# Before 'make install' is performed this script should be runnable with
# 'make test'. After 'make install' it should work as 'perl 09_examples.t'

# Check whether example scripts are runnable and produce plausible output.
# If running under Devel::Cover, coverage for example code is only collected
# when an environment variable COVER_EXAMPLE_SCRIPTS is set to a true value.

#########################

use strict;
use warnings;
use FindBin;
use File::Spec;
use File::Temp ();
use lib 't/lib';
use Test::MyUtils qw(this_perl);

use Test::More tests => 78;

my $PERL = this_perl();
my $EXAMPLES_DIR = File::Spec->catdir($FindBin::Bin, '..', 'examples');

#########################

sub check_run {
    my ($input, $exp_output, $script, @args) = @_;
    my $path = File::Spec->catfile($EXAMPLES_DIR, $script);
    local $/;
    my $child_pid = open my $fh, '-|';
    die "Cannot fork: $!\n" if !defined $child_pid;
    if (!$child_pid) {
        if (defined $input) {
            close STDIN;
            my $fh = File::Temp->new or exit 93;
            print $fh $input         or exit 94;
            $fh->seek(0, 0)          or exit 95;
            open STDIN, '<&=', $fh   or exit 96;
            close $fh                or exit 97;
        }
        else {
            close STDIN;
            open STDIN, '<', File::Spec->devnull or exit 98;
        }
        if (!$ENV{'COVER_EXAMPLE_SCRIPTS'}) {
            my $opt = $ENV{'PERL5OPT'};
            delete $ENV{'PERL5OPT'}
                if defined($opt) && $opt =~ /^-MDevel::Cover=/;
        }
        exec $PERL, "-Mlib=$INC[1]", $path, @args;
        exit 99;
    }
    my $ok = 1;
    my $output = <$fh>;
    if (!close $fh) {
        my ($err, $code, $sig) = ($!, $? >> 8, $? & 255);
        diag("error:     $err")  if $err;
        diag("exit code: $code") if $code;
        diag("signal:    $sig")  if $sig;
        $ok = 0;
    }
    ok($ok, "script exited normally: $script");
    is($output, $exp_output, "script worked: $script");
}

#########################

check_run(undef, <<'EOT', 'A333852.pl', '2');
# b-file for OEIS A333852
# order 1: 1 set
1 0
2 1
# order 2: 2 sets
3 0
4 1
5 3
6 0
7 1
8 5
EOT

check_run(undef, <<'EOT', 'A353077.pl', '3');
# b-file for OEIS A353077
# row 1
1 0
# row 2
2 0
3 1
# row 3
4 0
5 1
6 3
EOT

check_run(undef, <<'EOT', 'A373514.pl', '3');
# b-file for OEIS A373514
1 0
2 1
3 1
# highest order: 3
EOT

check_run(undef, <<'EOT', 'A383574.pl', '3');
# b-file for OEIS A383574
4 9
5 14
6 8
EOT

check_run(undef, <<'EOT', 'A401165.pl', '4');
# b-file for OEIS A401165
1 2
2 4
3 7
4 10
# highest order: 4
EOT

check_run("0 1 3 9\n", "1 2 6 4\n", 'numlist_deltas');

check_run("1 2 6 4\n", "0 1 3 9\n", 'numlist_deltas', '-i');

check_run(<<'EOI', <<'EOO', 'numlist_sort', '-i');
0 6
1 7
2 5
3 4
EOI
3 4
2 5
0 6
1 7
EOO

check_run(<<'EOI', <<'EOO', 'numlist_sort', '-r');
0 6
0 7
2 4
3 4
EOI
3 4
2 4
0 7
0 6
EOO

check_run("3 4 6 12\n", "0 1 3 9\n", 'pds_canonize', '-l');

check_run("1 5 11 24 25 27\n", "1+24=25 5+27=1 11+25=5\n", 'pds_conjugates');

my $db_dir = File::Spec->catdir('t', 'db');
check_run(undef, <<"EOT", 'pds_databases', $db_dir);
$db_dir
pds_71.db:            71 sets,           2 <= order <=     257
pds.db:                7 sets,           2 <= order <=       9
pds.db:                7 std refs,       2 <= order <=       9
pds.db:                7 lex refs,       2 <= order <=       9
pds.db:                7 gap refs,       2 <= order <=       9
pds.db:                7 spaces,         2 <= order <=       9
extra.db:              2 sets,          11 <= order <=      13
extra.db:              1 std refs,      11 <= order <=      11
extra.db:              2 lex refs,      11 <= order <=      13
extra.db:              1 gap refs,      11 <= order <=      11
extra.db:              1 spaces,        11 <= order <=      11
EOT

check_run("0 1 3\n", <<'EOT', 'pds_enumerate', '-c');
0 1 3
1 2 4
2 3 5
3 4 6
4 5 0
5 6 1
6 0 2
EOT

check_run("0 1 3 9\n", "0 1 4 6\n", 'pds_find_any_ref', '-g');

check_run("3 6 7 12 14\n", "6 7 7 12\n", 'pds_find_delta', '1', '5');

check_run("3 6 7 12 14\n", "0 1 4 14 16\n", 'pds_find_lex_ref', '-f');

check_run(undef, "7 1 [2^6 5^2]\n", 'pds_find_space', '7', '1');

check_run("2 6 11 13 14 27\n", <<'EOT', 'pds_find_std_ref', '-t', '-1/2');
# best factor in part 1/2: 8
5 M 1 17
EOT

check_run("2 6 11 13 14 27\n", <<'EOT', 'pds_find_std_ref');
1 5 11 24 25 27
EOT

check_run("5 M 1 17\n5 M 1 11\n", <<'EOT', 'pds_format', '%f');
1 5 17 22 23 25 (mod 31)
1 5 11 24 25 27 (mod 31)
EOT

check_run(<<'EOI', <<'EOO', 'pds_from_lambda');
5 6
5 6 7
2 5 0 2
EOI
4 6 7 20 26 30
2 6 11 13 14 27
7 9 14 15 18
EOO

check_run("2 6 11 13 14 27\n", "5 6 7\n", 'pds_identify');

my $h =
    join q[ ],
    qw(
        largest_gap _ _ order order_base order_exponent modulus n_planes
        n_sets start_element peak_elements _ min_element max_element
        eta zeta theta lambda n_mult phi_modulus sigma tau tau_zero n_elems
        n_princ n_suppl n_deriv n_princ_deriv n_suppl_deriv n_fill elems
    );
my $r =
    join q[ ],
    qw(
        14 27 13 5 5 1 31 10 310 13 27 11 2
        27 28 28 7 6 3 30 6 6 6 6 2 0 4 4 0 0
    ),
    q(2,6,11,13,14,...);
check_run(
    "2 6 11 13 14 27\n", "$h\n$r\n",
    qw(pds_info -h -a --largest_gap)
);

check_run("2 6 11 13 14 27\n", <<'EOT', 'pds_iterate', '-l', '3', '5');
0 1 3 9
0 1 4 14 16
0 1 3 8 12 18
EOT

my $o =
    join q[],
    map { join("\t", @{$_}), "\n" }
    (
        [3, 3, 1, 13,  4,  52, 3, 1, 0, 2, 1],
        [4, 2, 2, 21,  2,  42, 6, 0, 1, 2, 2],
        [5, 5, 1, 31, 10, 310, 3, 2, 0, 4, 0],
    );
check_run(undef, $o, 'pds_iterate_properties', '-x', '3', '5');

check_run(undef, "4: 2^6 [5^2]\n", 'pds_iterate_spaces', '4', '4');

check_run(<<'EOI', <<'EOO', 'pds_linear_maps', '-N', 'A');
0 1 4 6
0 2 5 6
0 2 3 7
0 4 5 7
EOI
B == 4 * A + 2 (mod 13)
C == 8 * A + 7 (mod 13)
C == 2 * B + 3 (mod 13)
D == 2 * A + 5 (mod 13)
D == 7 * B + 4 (mod 13)
D == 10 * C + 0 (mod 13)
EOO

check_run("R 7 5\n", "5 | 30 (mod 57)\n", 'pds_main_elements');

check_run(undef, "1 2 4 8 16 11\n", 'pds_multipliers', '2', '2');

check_run("0 1 4 6\n", "3 4 11 0\n", 'pds_multiply', '-c', '4');

check_run("3 6 7 12 14\n", <<'EOT', 'pds_optable', '-d', '-m', '21');
+--+------------------------+
|  |      3   6   7  12  14 |
|  +--+---------------------+
|   3 |   0  18  17  12  10 |
|   6 |   3   0  20  15  13 |
|   7 |   4   1   0  16  14 |
|  12 |   9   6   5   0  19 |
|  14 |  11   8   7   2   0 |
+-----+---------------------+
EOT

check_run(undef, <<'EOT', 'pds_planes', '-l', '2', '2');
0 1 6 8 18
0 1 4 14 16
EOT

check_run("3 4 6 12\n", "0 1 3 9\n", 'pds_randomize', '-s', '-l');

check_run(undef, "1\n2\n4\n7\n", 'pds_rotators', '-m', '3', '1');

check_run(undef, "0 1 3 9\n", 'pds_sample', '-l', '3', '1');

check_run("3 6 7 12 14\n", "6 7 12 14 3\n", 'pds_sort_elements', '-c');

check_run("3 6 7 12 14\n", "0 1 6 8 18\n", 'pds_translate', '-6');

check_run(
    "0 1 3 13 32 36 43 52\n",
    "1 7 49 | 6 42 9 19 38\n",
    'pds_unit_elements'
);

check_run("1 5 25 11 24 27\n", "1 5 25 11 24 27\n", 'pds_verify', '-q');

__END__
