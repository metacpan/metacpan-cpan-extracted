use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use FASTX::Reader;

# Test that gzipped CRLF FASTQ files are parsed correctly (no trailing \r in seq/qual)

eval { require IO::Compress::Gzip; IO::Compress::Gzip->import('gzip') };
if ($@) {
    plan skip_all => 'IO::Compress::Gzip not available';
}

my $fq_crlf = "\@read1\r\nACGT\r\n+\r\nIIII\r\n";

my ($fh_tmp, $tmpfile) = tempfile(SUFFIX => '.fq.gz', UNLINK => 1);
close $fh_tmp;

gzip(\$fq_crlf => $tmpfile) or die 'gzip failed';

# --- getRead ---
{
    my $reader = FASTX::Reader->new({ filename => $tmpfile });
    my $rec = $reader->getRead();
    ok(defined $rec,                              '[CRLF.GZ getRead] record defined');
    is($rec->{seq},  'ACGT',                      '[CRLF.GZ getRead] seq has no trailing \\r');
    is($rec->{qual}, 'IIII',                      '[CRLF.GZ getRead] qual has no trailing \\r');
    is(length($rec->{seq}), length($rec->{qual}), '[CRLF.GZ getRead] seq and qual same length');
}

# --- getFastqRead ---
{
    my $reader = FASTX::Reader->new({ filename => $tmpfile });
    my $rec = $reader->getFastqRead();
    ok(defined $rec,            '[CRLF.GZ getFastqRead] record defined');
    is($reader->{status}, 1,    '[CRLF.GZ getFastqRead] status is 1 (no error)');
    is($rec->{seq},  'ACGT',    '[CRLF.GZ getFastqRead] seq has no trailing \\r');
    is($rec->{qual}, 'IIII',    '[CRLF.GZ getFastqRead] qual has no trailing \\r');
}

done_testing();
