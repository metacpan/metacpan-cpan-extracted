use strict;
use warnings;
use FindBin qw($RealBin);
use Test::More;

use FASTX::Reader;
my $seq_file = "$RealBin/../data/comments.fastq";

# Check required input file
if (! -e $seq_file) {
  print STDERR "ERROR TESTING: $seq_file not found\n";
  exit 0;
}

# TEST: getRead() preserves full comments
my $data = FASTX::Reader->new({ filename => "$seq_file" });
my $count = 0;
while (my $seq = $data->getRead() ) {
        $count++;
        my $comment = $seq->{comment};
        ok( length( $comment ) > 0, "[getRead] SEQ$count comment found: $comment");
}
ok( $count == 6, "[getRead] read 6 records from comments.fastq");

# TEST: getFastqRead() also preserves full comments (same file)
my $data2 = FASTX::Reader->new({ filename => "$seq_file" });
$count = 0;
while (my $seq = $data2->getFastqRead() ) {
        $count++;
        my $comment = $seq->{comment};
        ok( length( $comment ) > 0, "[getFastqRead] SEQ$count comment found: $comment");
        ok( ! exists $seq->{comments}, "[getFastqRead] SEQ$count does not have old 'comments' key");
}
ok( $count == 6, "[getFastqRead] read 6 records from comments.fastq");

done_testing();
