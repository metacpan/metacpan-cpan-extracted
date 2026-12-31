use 5.012;
use warnings;
use Test::More;
use FindBin qw($RealBin);
use File::Spec::Functions;
use lib $RealBin;
use TestFu;

my $big  = catfile($RealBin, '..', 'data', 'big.fa');
my $sim2 = catfile($RealBin, '..', 'data', 'sim2.fa');

SKIP: {
    skip "missing test data", 7 unless (-e $big and -e $sim2);

    # Default output (single file) with -q: N50 of big.fa is 11840 -> "11,840"
    my ($rc, $out, $err) = run_bin('n50', '-q', $big);
    is($rc, 0,           'n50 -q big.fa executed');
    is($out, '11,840',   'N50 of big.fa formatted with thousands separator');

    # Number under 1000 is unchanged: N50 of sim2.fa is 493
    ($rc, $out, $err) = run_bin('n50', '-q', $sim2);
    is($rc, 0,      'n50 -q sim2.fa executed');
    is($out, '493', 'N50 under 1000 not affected by thousands separator');

    # TSV output with -q: total size of sim2.fa is 7530 -> "7,530"
    ($rc, $out, $err) = run_bin('n50', '--format', 'tsv', '-q', $sim2);
    is($rc, 0, 'n50 --format tsv -q sim2.fa executed');
    my @lines = grep { !/^#/ } split /\n/, $out;
    my @fields = split /\t/, $lines[0];
    is($fields[2], '7,530',  'total size field formatted as 7,530');
    is($fields[3], '493',    'N50 field under 1000 unchanged');
}

done_testing();
