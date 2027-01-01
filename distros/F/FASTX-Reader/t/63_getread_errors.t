use strict;
use warnings;
use FindBin qw($RealBin);
use Test::More;
use File::Temp qw(tempfile);
use FASTX::Reader;

# A: truncated FASTQ — quality hits EOF before reaching sequence length
{
    my $f = "$RealBin/../data/truncated_qual.fastq";
    if (! -e $f) {
        print STDERR "Skip: $f not found\n";
        done_testing(); exit 0;
    }
    my $r = FASTX::Reader->new({ filename => $f });
    my $seq = $r->getRead();
    ok(!defined $seq,                                    "[trunc] getRead() returns undef on truncated FASTQ");
    ok(defined $r->{status} && $r->{status} == 0,       "[trunc] status is 0 after truncated FASTQ");
    ok(defined $r->{message} && length($r->{message}),  "[trunc] message set: " . ($r->{message} // ''));
}

# B: quality line longer than sequence — trimmed to sequence length, message set
{
    my $f = "$RealBin/../data/long_qual.fastq";
    if (! -e $f) {
        print STDERR "Skip: $f not found\n";
        done_testing(); exit 0;
    }
    my $r = FASTX::Reader->new({ filename => $f });
    my $seq = $r->getRead();
    ok(defined $seq,                                              "[longqual] getRead() returns a record");
    ok(length($seq->{qual}) == length($seq->{seq}),              "[longqual] qual trimmed to seq length");
    ok(defined $r->{message} && $r->{message} =~ /[Tt]rimmed/,  "[longqual] message mentions trimming: " . ($r->{message} // ''));
}

# C: header immediately followed by EOF — no sequence, $c stays undef, no warning
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fa');
    print $fh ">header_only\n";
    close $fh;
    my $r = FASTX::Reader->new({ filename => $fname });
    my $seq;
    my $ok = eval { $seq = $r->getRead(); 1 };
    ok($ok,                                       "[header-only] no crash on header-only FASTA");
    ok(defined $seq && defined $seq->{name},      "[header-only] record has a name");
    ok(defined $seq && length($seq->{seq}) == 0,  "[header-only] seq is empty");
}

# D: binary (non-gzip) file — constructor must set status=0
{
    my ($fh, $fname) = tempfile(UNLINK => 1);
    binmode $fh;
    print $fh "\x00\x01\x02\x03" x 20;
    close $fh;
    my $r = FASTX::Reader->new({ filename => $fname });
    ok(defined $r->{status} && $r->{status} == 0,              "[binary] status is 0 (not 1)");
    ok(defined $r->{message} && $r->{message} =~ /[Bb]inary/,  "[binary] message mentions binary: " . ($r->{message} // ''));
}

# E: truncated FASTQ followed by a valid record must not swallow the next header
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fq');
    print $fh "\@r1\nACGTACGTAC\n+\nII\n\@r2\nGGGG\n+\nIIII\n";
    close $fh;
    my $r = FASTX::Reader->new({ filename => $fname });
    my $seq = $r->getRead();
    ok(!defined $seq,                                   "[trunc-next] getRead() returns undef, not a corrupted record");
    ok(defined $r->{status} && $r->{status} == 0,      "[trunc-next] status is 0");
    ok(defined $r->{message} && $r->{message} =~ /truncat/i,
       "[trunc-next] message reports truncation: " . ($r->{message} // ''));
}

# F: legitimate multiline quality whose continuation starts with '@' is not
# mistaken for a new record, and a pending next header is not lost.
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fq');
    print $fh "\@q1\nACGTACGT\n+\nII\n\@IIIII\n\@q2\nGGGG\n+\nIIII\n";
    close $fh;
    my $r = FASTX::Reader->new({ filename => $fname });
    my $first = $r->getRead();
    ok(defined $first,                        "[multiline-\@] first record returned");
    is($first->{qual}, 'II@IIIII',            "[multiline-\@] quality line starting with \@ kept as quality");
    my $second = $r->getRead();
    ok(defined $second,                       "[multiline-\@] second record returned");
    is($second->{name}, 'q2',                 "[multiline-\@] next record name preserved");
    is($second->{seq},  'GGGG',               "[multiline-\@] next record sequence preserved");
}

done_testing();
