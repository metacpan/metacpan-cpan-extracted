use 5.012;
use warnings;
use Test::More;
use FASTX::Seq;

# Sequence:  C  A  G  A  T  A  N  N
# Quality:   B  A  I  8  ,  ,  !  !
# Phred+33: 33 32 40 23 11 11  0  0

my $SEQ  = 'CAGATANN';
my $QUAL = 'BAI8,,!!';

# -----------------------------------------------------------------------
# trim_after(qual_value): trim at first base with quality <= qual_value
# -----------------------------------------------------------------------

{
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_after(0);
    is($r->seq,  'CAGATA', 'trim_after(0): removes trailing Q=0 bases');
    is($r->qual, 'BAI8,,', 'trim_after(0): qual matches trimmed seq');
    is(length($r->seq), length($r->qual), 'trim_after(0): seq/qual lengths match');
}

{
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_after(10);
    is($r->seq,  'CAGATA', 'trim_after(10): 11 > 10 survives, 0 <= 10 cuts');
    is($r->qual, 'BAI8,,', 'trim_after(10): qual matches trimmed seq');
}

{
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_after(11);
    is($r->seq,  'CAGA', 'trim_after(11): first Q=11 at index 4 cuts there');
    is($r->qual, 'BAI8', 'trim_after(11): qual matches trimmed seq');
    is(length($r->seq), length($r->qual), 'trim_after(11): seq/qual lengths match');
}

{
    # Q=23 at index 3 is > 22, survives; first Q<=22 is Q=11 at index 4
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_after(22);
    is($r->seq,  'CAGA', 'trim_after(22): Q=23 > 22 survives, cuts at Q=11');
    is($r->qual, 'BAI8', 'trim_after(22): qual matches trimmed seq');
}

{
    # threshold equals first base quality (33): entire sequence removed
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_after(33);
    is($r->seq,  '', 'trim_after(33): Q=33 of first base <= 33, result empty');
    is($r->qual, '', 'trim_after(33): qual is empty after full trim');
}

{
    # threshold below all base qualities: nothing trimmed
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_after(50);
    is($r->seq,  '', 'trim_after(50): all bases <= 50, first base cuts → empty');
}

{
    # threshold that leaves the whole sequence intact (below minimum quality)
    # Min quality is 0, so trim_after(-1) would leave all... but -1 fails validation.
    # Instead use a fresh sequence where all bases are well above the threshold.
    my $r = FASTX::Seq->new('ACGT', 'seq1', undef, 'IIII'); # all Q=40
    $r->trim_after(5);
    is($r->seq, 'ACGT', 'trim_after(5) on all-Q40 seq: nothing trimmed, full seq kept');
    is(length($r->seq), length($r->qual), 'trim_after on all-high-qual: seq/qual sync');
}

{
    # invalid (non-integer) argument raises error
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    eval { $r->trim_after('bad') };
    ok($@ ne '', 'trim_after("bad"): non-integer argument raises error');
}

# -----------------------------------------------------------------------
# trim_until(qual_value): trim leading bases until first base with quality >= qual_value
# -----------------------------------------------------------------------

{
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_until(40);
    is($r->seq,  'GATANN', 'trim_until(40): trims until first Q=40 at index 2');
    is($r->qual, 'I8,,!!', 'trim_until(40): qual matches trimmed seq');
    is(length($r->seq), length($r->qual), 'trim_until(40): seq/qual lengths match');
}

{
    # threshold matches first base quality exactly: nothing trimmed
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_until(33);
    is($r->seq,  $SEQ,  'trim_until(33): first base Q=33 >= 33, full seq kept');
    is($r->qual, $QUAL, 'trim_until(33): qual unchanged');
}

{
    # threshold = 0: all qualities >= 0, so nothing is trimmed
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_until(0);
    is($r->seq,  $SEQ,  'trim_until(0): all bases meet threshold, full seq kept');
    is($r->qual, $QUAL, 'trim_until(0): qual unchanged');
}

{
    # threshold above all qualities: entire sequence trimmed
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    $r->trim_until(41);
    is($r->seq,  '', 'trim_until(41): no base reaches Q=41, result empty');
    is($r->qual, '', 'trim_until(41): qual empty after full trim');
    is(length($r->seq), length($r->qual), 'trim_until(41): seq/qual lengths match');
}

{
    # trim from front, check seq/qual sync
    my $r = FASTX::Seq->new('NNCGT', 'seq1', undef, '!!III'); # NN=Q0, CGT=Q40
    $r->trim_until(40);
    is($r->seq,  'CGT', 'trim_until(40) with leading Ns: trims to high-qual region');
    is($r->qual, 'III', 'trim_until(40) with leading Ns: qual matches');
    is(length($r->seq), length($r->qual), 'trim_until on leading-low-qual: seq/qual sync');
}

{
    # invalid (non-integer) argument raises error
    my $r = FASTX::Seq->new($SEQ, 'seq1', undef, $QUAL);
    eval { $r->trim_until(3.5) };
    ok($@ ne '', 'trim_until(3.5): non-integer argument raises error');
}


# -----------------------------------------------------------------------
# FASTA (no quality): trim_after and trim_until must confess
# -----------------------------------------------------------------------

{
    my $r = FASTX::Seq->new('ACGT', 'seq1');
    eval { $r->trim_after(20) };
    ok($@ ne '', 'trim_after on FASTA (no qual) confesses');
}

{
    my $r = FASTX::Seq->new('ACGT', 'seq1');
    eval { $r->trim_until(20) };
    ok($@ ne '', 'trim_until on FASTA (no qual) confesses');
}

# -----------------------------------------------------------------------
# Return value is $self (in-place, supports chaining)
# -----------------------------------------------------------------------

{
    my $r   = FASTX::Seq->new('ACGT', 'seq1', undef, 'IIII');
    my $ret = $r->trim_after(5);
    is(ref($ret), 'FASTX::Seq', 'trim_after: returns a FASTX::Seq object');
    is($ret, $r,                'trim_after: returns the same object (in-place)');
}

{
    my $r   = FASTX::Seq->new('ACGT', 'seq1', undef, 'IIII');
    my $ret = $r->trim_until(5);
    is(ref($ret), 'FASTX::Seq', 'trim_until: returns a FASTX::Seq object');
    is($ret, $r,                'trim_until: returns the same object (in-place)');
}

# -----------------------------------------------------------------------
# Single-base sequences
# -----------------------------------------------------------------------

{
    my $r = FASTX::Seq->new('A', 'seq1', undef, 'I');  # Q=40
    $r->trim_after(5);
    is($r->seq,  'A', 'trim_after(5) single base Q=40: nothing trimmed');
    is($r->qual, 'I', 'trim_after(5) single base Q=40: qual intact');
}

{
    my $r = FASTX::Seq->new('A', 'seq1', undef, '!');  # Q=0
    $r->trim_after(0);
    is($r->seq,  '', 'trim_after(0) single base Q=0: empty result');
    is($r->qual, '', 'trim_after(0) single base Q=0: qual empty');
}

{
    my $r = FASTX::Seq->new('A', 'seq1', undef, 'I');  # Q=40
    $r->trim_until(40);
    is($r->seq,  'A', 'trim_until(40) single base Q=40: seq intact');
    is($r->qual, 'I', 'trim_until(40) single base Q=40: qual intact');
}

{
    my $r = FASTX::Seq->new('A', 'seq1', undef, '!');  # Q=0
    $r->trim_until(1);
    is($r->seq,  '', 'trim_until(1) single base Q=0: empty result');
    is($r->qual, '', 'trim_until(1) single base Q=0: qual empty');
}

# -----------------------------------------------------------------------
# trim_until: only last base is high-quality
# -----------------------------------------------------------------------

{
    my $r = FASTX::Seq->new('NNNA', 'seq1', undef, '!!!I');  # Q=0,0,0,40
    $r->trim_until(40);
    is($r->seq,  'A',   'trim_until(40) with leading Ns only last base survives');
    is($r->qual, 'I',   'trim_until(40) with leading Ns qual matches');
    is(length($r->seq), length($r->qual), 'trim_until: seq/qual length match');
}

done_testing();
