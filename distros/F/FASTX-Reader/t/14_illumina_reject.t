use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use FASTX::Reader;

# Test that getIlluminaRead returns undef for non-Illumina headers
# and does NOT increment counter or populate a record

my $fq = "\@r1\nACGT\n+\nIIII\n";

my ($fh_tmp, $tmpfile) = tempfile(SUFFIX => '.fq', UNLINK => 1);
print $fh_tmp $fq;
close $fh_tmp;

my $reader = FASTX::Reader->new({ filename => $tmpfile });
my $rec = $reader->getIlluminaRead();

ok(!defined $rec,                                     '[non-Illumina] getIlluminaRead returns undef');
is($reader->{status},  0,                             '[non-Illumina] status set to 0');
ok(!$reader->{counter},                               '[non-Illumina] counter not incremented');
like($reader->{message}, qr/not Illumina naming/,     '[non-Illumina] message mentions naming format');

done_testing();
