
BEGIN {
  unless ($ENV{RELEASE_TESTING}) {
    print qq{1..0 # SKIP these tests are for release candidate testing\n};
    exit
  }
}

use strict;
use warnings;
use Test::More;
use FindBin qw($RealBin);
use File::Spec::Functions;
use lib $RealBin;
use TestFu;

# Regression test: fu-rename --verbose must not write verbose messages to
# STDOUT (they corrupted pipeline output before 1.7.1).

my $file = catfile($RealBin, "..", "data", "small_test.fa");

SKIP: {
    skip "Input file not found: $file" unless (-e "$file");
    skip "Failed calling \$^X externally" if (not has_perl());

    my ($status, $out, $err) = run_bin("fu-rename", "--verbose", $file);
    ok($status == 0, "fu-rename --verbose exited cleanly");

    # Every line of stdout must be a FASTA header or sequence — no verbose text
    my @stdout_lines = grep { $_ ne '' } split(/\n/, $out);
    my @non_fasta = grep { $_ !~ /^[>ACGTNRYSWKMBDHV]/i } @stdout_lines;
    ok(scalar(@non_fasta) == 0,
        "stdout contains only FASTA content (no verbose messages): "
        . join("; ", @non_fasta));

    # Verbose output must appear on stderr
    ok(length($err) > 0, "verbose messages went to stderr");
}

done_testing();
