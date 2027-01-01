use strict;
use warnings;
use FindBin qw($RealBin);
use Test::More;
use File::Temp qw(tempfile);
use FASTX::Reader;

my $iupac = 'ACGTRYSWKMBDHVNacgturyswkmbdhvn';
my $qual  = 'I' x length($iupac);

# getFastqRead: full IUPAC alphabet (both cases, including U) is accepted
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fq');
    print $fh "\@iupac\n$iupac\n+\n$qual\n";
    close $fh;

    my $r = FASTX::Reader->new({ filename => $fname });
    my $rec = $r->getFastqRead();
    ok(defined $rec,                       '[IUPAC/getFastqRead] record returned');
    is($rec->{seq},  $iupac,               '[IUPAC/getFastqRead] sequence preserved');
    is($rec->{qual}, $qual,                '[IUPAC/getFastqRead] quality preserved');
    is($r->{status}, 1,                    '[IUPAC/getFastqRead] status is 1');
}

# getIlluminaRead: full IUPAC alphabet is accepted and header is parsed
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fq');
    print $fh "\@INST:1:FC:1:1101:100:200 1:N:0:ATCG+GGGG\n$iupac\n+\n$qual\n";
    close $fh;

    my $r = FASTX::Reader->new({ filename => $fname });
    my $rec = $r->getIlluminaRead();
    ok(defined $rec,                       '[IUPAC/getIlluminaRead] record returned');
    is($rec->{seq},  $iupac,               '[IUPAC/getIlluminaRead] sequence preserved');
    is($rec->{qual}, $qual,                '[IUPAC/getIlluminaRead] quality preserved');
    is($r->{status}, 1,                    '[IUPAC/getIlluminaRead] status is 1');
    is($rec->{instrument}, 'INST',         '[IUPAC/getIlluminaRead] instrument parsed');
    is($rec->{index}, 'ATCG',              '[IUPAC/getIlluminaRead] index parsed');
}

# Empty sequence/quality is accepted consistently with getRead()
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fq');
    print $fh "\@empty\n\n+\n\n";
    close $fh;

    my $r = FASTX::Reader->new({ filename => $fname });
    my $rec = $r->getFastqRead();
    ok(defined $rec,                       '[empty/getFastqRead] record returned');
    is($rec->{seq},  '',                   '[empty/getFastqRead] empty sequence');
    is($rec->{qual}, '',                   '[empty/getFastqRead] empty quality');
}

# Non-IUPAC characters are still rejected
{
    my ($fh, $fname) = tempfile(UNLINK => 1, SUFFIX => '.fq');
    print $fh "\@bad\nACGTZ\n+\nIIIII\n";
    close $fh;

    my $r = FASTX::Reader->new({ filename => $fname });
    my $rec = $r->getFastqRead();
    ok(!defined $rec,                      '[bad/getFastqRead] invalid base rejected');
    is($r->{status}, 0,                    '[bad/getFastqRead] status is 0');
    ok(length($r->{message} // '') > 0,    '[bad/getFastqRead] message set');
}

done_testing();
