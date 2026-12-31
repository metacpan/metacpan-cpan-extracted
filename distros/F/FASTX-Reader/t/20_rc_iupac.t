use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec::Functions qw(catfile);
use IO::Compress::Gzip qw(gzip $GzipError);
use FASTX::ReaderPaired;

# Tests for the IUPAC-aware _rc() function in FASTX::ReaderPaired.
# _rc() is a private sub but accessible in Perl for testing purposes.
# It must match the IUPAC complement table used by FASTX::Seq::rc().

# ---- direct unit tests for _rc() ----------------------------------------

# Basic ACGT + N
is(FASTX::ReaderPaired::_rc('ACGT'), 'ACGT', '_rc: ACGT is a palindrome');
is(FASTX::ReaderPaired::_rc('A'),    'T',    '_rc: A -> T');
is(FASTX::ReaderPaired::_rc('T'),    'A',    '_rc: T -> A');
is(FASTX::ReaderPaired::_rc('C'),    'G',    '_rc: C -> G');
is(FASTX::ReaderPaired::_rc('G'),    'C',    '_rc: G -> C');
is(FASTX::ReaderPaired::_rc('N'),    'N',    '_rc: N -> N (self-complement)');
is(FASTX::ReaderPaired::_rc('n'),    'n',    '_rc: n -> n (lowercase self-complement)');
is(FASTX::ReaderPaired::_rc('NACGT'), 'ACGTN', '_rc: leading N reversed and complemented');

# IUPAC single-base round-trips (uppercase)
is(FASTX::ReaderPaired::_rc('R'), 'Y', '_rc: R (A/G)   -> Y (C/T)');
is(FASTX::ReaderPaired::_rc('Y'), 'R', '_rc: Y (C/T)   -> R (A/G)');
is(FASTX::ReaderPaired::_rc('S'), 'S', '_rc: S (G/C)   -> S (self-complement)');
is(FASTX::ReaderPaired::_rc('W'), 'W', '_rc: W (A/T)   -> W (self-complement)');
is(FASTX::ReaderPaired::_rc('K'), 'M', '_rc: K (G/T)   -> M (A/C)');
is(FASTX::ReaderPaired::_rc('M'), 'K', '_rc: M (A/C)   -> K (G/T)');
is(FASTX::ReaderPaired::_rc('B'), 'V', '_rc: B (C/G/T) -> V (A/C/G)');
is(FASTX::ReaderPaired::_rc('D'), 'H', '_rc: D (A/G/T) -> H (A/C/T)');
is(FASTX::ReaderPaired::_rc('H'), 'D', '_rc: H (A/C/T) -> D (A/G/T)');
is(FASTX::ReaderPaired::_rc('V'), 'B', '_rc: V (A/C/G) -> B (C/G/T)');

# IUPAC single-base round-trips (lowercase)
is(FASTX::ReaderPaired::_rc('r'), 'y', '_rc: r -> y');
is(FASTX::ReaderPaired::_rc('y'), 'r', '_rc: y -> r');
is(FASTX::ReaderPaired::_rc('s'), 's', '_rc: s -> s (self-complement)');
is(FASTX::ReaderPaired::_rc('w'), 'w', '_rc: w -> w (self-complement)');
is(FASTX::ReaderPaired::_rc('k'), 'm', '_rc: k -> m');
is(FASTX::ReaderPaired::_rc('m'), 'k', '_rc: m -> k');
is(FASTX::ReaderPaired::_rc('b'), 'v', '_rc: b -> v');
is(FASTX::ReaderPaired::_rc('d'), 'h', '_rc: d -> h');
is(FASTX::ReaderPaired::_rc('h'), 'd', '_rc: h -> d');
is(FASTX::ReaderPaired::_rc('v'), 'b', '_rc: v -> b');

# Full IUPAC sequence — expected value verified against FASTX::Seq::rc()
# (see t/52_methods_seq.t which tests Seq::rc with the same input/output)
is(FASTX::ReaderPaired::_rc('ACGTRYSWKMBDHV'), 'BDHVKMWSRYACGT',
    '_rc: full IUPAC uppercase sequence');
is(FASTX::ReaderPaired::_rc('acgtryswkmbdhv'), 'bdhvkmwsryacgt',
    '_rc: full IUPAC lowercase sequence');

# Mixed case
is(FASTX::ReaderPaired::_rc('AcGt'), 'aCgT', '_rc: mixed case AcGt -> aCgT');
is(FASTX::ReaderPaired::_rc('Rr'),   'yY',   '_rc: mixed case Rr -> yY');

# ---- integration test through getReads(revcompl => 1) -------------------

{
    my $tmpdir = tempdir(CLEANUP => 1);

    # R1: pure ACGT read
    # R2: contains IUPAC ambiguity codes — RC must handle them correctly
    my $r1_content = "\@read1\nACGT\n+\nIIII\n";
    my $r2_content = "\@read1\nACGTRYSWKMBDHV\n+\nIIIIIIIIIIIIII\n";

    my $r1 = catfile($tmpdir, 'r1.fq.gz');
    my $r2 = catfile($tmpdir, 'r2.fq.gz');
    gzip \$r1_content => $r1 or die "gzip: $GzipError";
    gzip \$r2_content => $r2 or die "gzip: $GzipError";

    my $reader = FASTX::ReaderPaired->new({
        filename => $r1,
        rev      => $r2,
        revcompl => 1,
        nocheck  => 1,
    });

    my $pe = $reader->getReads();
    is($pe->{seq2}, 'BDHVKMWSRYACGT',
        'getReads(revcompl=1): IUPAC R2 reverse-complemented correctly');
}

done_testing();
