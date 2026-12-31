use strict;
use warnings;
use FindBin qw($RealBin);
use Test::More;
use File::Temp qw(tempdir);
use File::Spec::Functions qw(catfile);
use IO::Compress::Gzip qw(gzip $GzipError);
use FASTX::ReaderPaired;

my $data   = catfile($RealBin, '..', 'data');
my $tmpdir = tempdir(CLEANUP => 1);

# ---- helpers ----------------------------------------------------------------

sub make_fastq_gz {
    my ($path, @reads) = @_;
    my $content = '';
    for my $r (@reads) {
        my ($name, $seq, $qual) = @$r;
        $content .= "\@$name\n$seq\n+\n$qual\n";
    }
    gzip \$content => $path or die "gzip failed: $GzipError";
}

sub make_fasta_gz {
    my ($path, @reads) = @_;
    my $content = '';
    for my $r (@reads) {
        my ($name, $seq) = @$r;
        $content .= ">$name\n$seq\n";
    }
    gzip \$content => $path or die "gzip failed: $GzipError";
}

# ---- existing illumina test data --------------------------------------------

my $il1 = catfile($data, 'illumina_1.fq.gz');
my $il2 = catfile($data, 'illumina_2.fq.gz');
my $have_illumina = (-e $il1 && -e $il2);

# ---- 1. Unknown parameter raises error --------------------------------------

{
    eval { FASTX::ReaderPaired->new({ filename => $il1, bad_param => 1 }) };
    ok($@ ne '', 'unknown parameter raises error');
}

# ---- 2. Name mismatch (nocheck=0) causes confess in getReads ---------------

SKIP: {
    skip 'illumina test files not found', 1 unless $have_illumina;

    # Build a R2 whose first read has a different base name so the check fires
    my $bad_r2 = catfile($tmpdir, 'bad_names_R2.fq.gz');
    make_fastq_gz($bad_r2,
        ['DIFFERENT_READ_NAME', 'ACGTACGT', 'IIIIIIII'],
    );
    my $reader = FASTX::ReaderPaired->new({ filename => $il1, rev => $bad_r2 });
    eval { $reader->getReads() };
    ok($@ ne '', 'name mismatch with nocheck=0 raises error: ' . substr($@, 0, 60));
}

# ---- 3. nocheck=1 bypasses name mismatch ------------------------------------

SKIP: {
    skip 'illumina test files not found', 3 unless $have_illumina;

    my $bad_r2 = catfile($tmpdir, 'nocheck_R2.fq.gz');
    make_fastq_gz($bad_r2,
        map { ['MISMATCH_' . $_, 'ACGT', 'IIII'] } 1..7
    );
    my $reader = FASTX::ReaderPaired->new({ filename => $il1, rev => $bad_r2, nocheck => 1 });
    isa_ok($reader, 'FASTX::ReaderPaired');
    my $pe = $reader->getReads();
    ok(defined $pe, 'nocheck=1: getReads() returns a pair despite name mismatch');
    ok(defined $pe->{seq1} && defined $pe->{seq2},
        'nocheck=1: both sequences defined');
}

# ---- 4. /1 /2 suffix stripped from returned pe->{name} ---------------------

{
    my $r1 = catfile($tmpdir, 'slash_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'slash_R2.fq.gz');
    make_fastq_gz($r1, ['read1/1', 'ACGT', 'IIII'], ['read2/1', 'TGCA', 'IIII']);
    make_fastq_gz($r2, ['read1/2', 'TTTT', 'AAAA'], ['read2/2', 'CCCC', 'BBBB']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2 });
    my $pe = $reader->getReads();
    ok(defined $pe,          '/1 /2 suffix: pair parsed successfully');
    is($pe->{name}, 'read1', '/1 /2 suffix stripped from pe->{name}');
    is($pe->{seq1}, 'ACGT',  '/1 /2 suffix: seq1 correct');
    is($pe->{seq2}, 'TTTT',  '/1 /2 suffix: seq2 correct');
}

# ---- 5. _1 _2 suffix stripped -----------------------------------------------

{
    my $r1 = catfile($tmpdir, 'under_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'under_R2.fq.gz');
    make_fastq_gz($r1, ['read1_1', 'ACGT', 'IIII']);
    make_fastq_gz($r2, ['read1_2', 'TTTT', 'AAAA']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2 });
    my $pe = $reader->getReads();
    ok(defined $pe,          '_1 _2 suffix: pair parsed');
    is($pe->{name}, 'read1', '_1 _2 suffix stripped from pe->{name}');
}

# ---- 6. _R1 _R2 suffix stripped ---------------------------------------------

{
    my $r1 = catfile($tmpdir, 'rtag_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'rtag_R2.fq.gz');
    make_fastq_gz($r1, ['read1_R1', 'ACGT', 'IIII']);
    make_fastq_gz($r2, ['read1_R2', 'TTTT', 'AAAA']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2 });
    my $pe = $reader->getReads();
    ok(defined $pe,          '_R1 _R2 suffix: pair parsed');
    is($pe->{name}, 'read1', '_R1 _R2 suffix stripped from pe->{name}');
}

# ---- 7. tag1/tag2 custom filename-based R2 auto-detection ------------------

{
    my $tag_fwd = catfile($tmpdir, 'sample_FWD.fq.gz');
    my $tag_rev = catfile($tmpdir, 'sample_REV.fq.gz');
    make_fastq_gz($tag_fwd, ['read1', 'ACGT', 'IIII']);
    make_fastq_gz($tag_rev, ['read1', 'CCCC', 'BBBB']);

    my $reader = FASTX::ReaderPaired->new({
        filename => $tag_fwd,
        tag1     => 'FWD',
        tag2     => 'REV',
    });
    isa_ok($reader, 'FASTX::ReaderPaired');
    my $pe = $reader->getReads();
    ok(defined $pe, 'tag1/tag2: pair parsed with custom filename tags');
    is($pe->{seq2}, 'CCCC',
        'tag1/tag2: correct R2 file opened via tag substitution in filename');
}

# ---- 8. Full iteration returns all pairs and no error at clean EOF ----------

SKIP: {
    skip 'illumina test files not found', 2 unless $have_illumina;

    my $reader = FASTX::ReaderPaired->new({ filename => $il1, rev => $il2 });
    my $count = 0;
    while (my $pe = $reader->getReads()) {
        $count++;
    }
    is($count, 7, 'full iteration: all 7 pairs read from illumina files');
    ok(!defined $reader->{error}, 'full iteration: error attr absent after clean EOF');
}

# ---- 9. Premature EOF sets error attribute, returns undef ------------------

{
    my $r1 = catfile($tmpdir, 'trunc_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'trunc_R2.fq.gz');
    make_fastq_gz($r1,
        ['read1', 'ACGT', 'IIII'],
        ['read2', 'TGCA', 'IIII'],
    );
    make_fastq_gz($r2,
        ['read1', 'TTTT', 'AAAA'],
        # read2 intentionally missing
    );

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2, nocheck => 1 });
    my $pe1 = $reader->getReads();
    ok(defined $pe1, 'premature EOF: first pair returned successfully');
    my $pe2 = $reader->getReads();
    ok(!defined $pe2, 'premature EOF: returns undef when R2 exhausted');
    ok(defined $reader->{error} && $reader->{error} ne '',
        'premature EOF: error attribute is set: ' . ($reader->{error} // ''));
}

# ---- 10. revcompl with IUPAC degenerate bases (bug fix verification) --------

{
    # R2 contains R (purine=A|G) and Y (pyrimidine=C|T)
    # Correct IUPAC RC of "ACGTRYN":
    #   reverse  → NYRTGCA
    #   complement each: N→N, Y→R, R→Y, T→A, G→C, C→G, A→T
    #   result   → NRYACGT
    # Bug would leave R/Y uncomplimented → NYRACGT

    my $r1 = catfile($tmpdir, 'iupac_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'iupac_R2.fq.gz');
    make_fastq_gz($r1, ['read1', 'ACGT',    'IIII']);
    make_fastq_gz($r2, ['read1', 'ACGTRYN', 'IIIIIII']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2, revcompl => 1 });
    my $pe = $reader->getReads();
    ok(defined $pe, 'revcompl IUPAC: pair returned');
    is($pe->{seq2}, 'NRYACGT',
        'revcompl IUPAC: degenerate R/Y correctly complemented to Y/R');
}

# ---- 11. revcompl plain ACGT sanity check -----------------------------------

{
    my $r1 = catfile($tmpdir, 'plain_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'plain_R2.fq.gz');
    make_fastq_gz($r1, ['read1', 'AAAA', 'IIII']);
    make_fastq_gz($r2, ['read1', 'TTTT', 'ABCD']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2, revcompl => 1 });
    my $pe = $reader->getReads();
    is($pe->{seq2},  'AAAA', 'revcompl plain: RC of TTTT is AAAA');
    is($pe->{qual2}, 'DCBA', 'revcompl plain: quality string reversed');
}

# ---- 12. FASTA input always raises an error (ReaderPaired is FASTQ-only) ----

{
    my $r1 = catfile($tmpdir, 'fa_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'fa_R2.fq.gz');
    make_fasta_gz($r1, ['read1', 'ACGT']);
    make_fasta_gz($r2, ['read1', 'CCCC']);

    # Must confess even with nocheck=1 — quality check is unconditional
    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2, nocheck => 1 });
    eval { $reader->getReads() };
    ok($@ ne '', 'FASTA input confesses even with nocheck=1 (FASTQ-only module)');
    like($@, qr/FASTQ/i, 'FASTA confess message mentions FASTQ');
}

# ---- 13. interleaved: both reads from one file, full iteration --------------

{
    my $il = catfile($tmpdir, 'interleaved.fq.gz');
    make_fastq_gz($il,
        ['read1/1', 'ACGT', 'IIII'],
        ['read1/2', 'TTTT', 'AAAA'],
        ['read2/1', 'TGCA', 'IIII'],
        ['read2/2', 'CCCC', 'BBBB'],
    );
    my $reader = FASTX::ReaderPaired->new({ filename => $il, interleaved => 1, nocheck => 1 });
    my $pe1 = $reader->getReads();
    my $pe2 = $reader->getReads();
    ok(defined $pe1 && defined $pe2, 'interleaved: both pairs returned');
    is($pe1->{seq1}, 'ACGT',   'interleaved: pair1 seq1 correct');
    is($pe1->{seq2}, 'TTTT',   'interleaved: pair1 seq2 correct');
    is($pe2->{seq1}, 'TGCA',   'interleaved: pair2 seq1 correct');
    is($pe2->{seq2}, 'CCCC',   'interleaved: pair2 seq2 correct');
    ok(!defined $reader->getReads(), 'interleaved: returns undef at EOF');
}

# ---- 14. next() is an alias for getReads() ----------------------------------

{
    my $r1 = catfile($tmpdir, 'next_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'next_R2.fq.gz');
    make_fastq_gz($r1, ['read1', 'ACGT', 'IIII'], ['read2', 'TGCA', 'IIII']);
    make_fastq_gz($r2, ['read1', 'CCCC', 'BBBB'], ['read2', 'GGGG', 'BBBB']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2 });
    my $pe = $reader->next();
    ok(defined $pe,          'next(): returns a pair');
    is($pe->{seq1}, 'ACGT',  'next(): seq1 correct');
    is($pe->{seq2}, 'CCCC',  'next(): seq2 correct');
    ok(defined $reader->next(), 'next(): second pair returned');
    ok(!defined $reader->next(), 'next(): returns undef at EOF');
}

# ---- 15. status=0 after premature EOF ---------------------------------------

{
    my $r1 = catfile($tmpdir, 'st_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'st_R2.fq.gz');
    make_fastq_gz($r1, ['read1', 'ACGT', 'IIII'], ['read2', 'TGCA', 'IIII']);
    make_fastq_gz($r2, ['read1', 'CCCC', 'BBBB']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2, nocheck => 1 });
    is($reader->{status}, 1, 'status: initialised to 1');
    $reader->getReads();                      # pair 1 — OK
    $reader->getReads();                      # pair 2 — premature EOF
    is($reader->{status}, 0, 'status: set to 0 after premature EOF');
}

# ---- 16. nocheck=1 still strips suffix from pe->{name} ----------------------

{
    my $r1 = catfile($tmpdir, 'nc_name_R1.fq.gz');
    my $r2 = catfile($tmpdir, 'nc_name_R2.fq.gz');
    make_fastq_gz($r1, ['read1/1', 'ACGT', 'IIII']);
    make_fastq_gz($r2, ['MISMATCH/2', 'CCCC', 'BBBB']);

    my $reader = FASTX::ReaderPaired->new({ filename => $r1, rev => $r2, nocheck => 1 });
    my $pe = $reader->getReads();
    ok(defined $pe, 'nocheck=1 suffix strip: pair returned despite name mismatch');
    is($pe->{name}, 'read1',
        'nocheck=1 suffix strip: pe->{name} has /1 stripped (not raw with suffix)');
}

done_testing();
