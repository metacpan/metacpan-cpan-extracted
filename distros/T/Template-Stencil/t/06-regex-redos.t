#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Time::HiRes ();
use Template::Stencil;

# ReDoS: the patterns that send a backtracking engine exponential must cost
# this engine time linear in the subject. Measured scale-free, as in
# t/11-bytecode-shape.t: a pattern at n and 10n characters must take about
# 10x, so the 40x bound holds on any machine, fast or slow.
#
# The timing runs in a forked child under alarm(), so a regression fails
# this test instead of hanging the run: SIGALRM's default action kills the
# child even while it is stuck inside C.

my @EVIL = (
    # name / pattern,          subject maker,            expected
    [ '(a+)+$',               sub { 'a' x $_[0] . '!' },   0 ],
    [ '(x+x+)+y',             sub { 'x' x $_[0] },         0 ],
    [ '(a|aa)+$',             sub { 'a' x $_[0] . '!' },   0 ],
    [ '^(a|a)*$',             sub { 'a' x $_[0] . '!' },   0 ],
    [ '(.*a){12}$',           sub { 'a' x $_[0] . '!' },   0 ],
    [ '\s*\s*\s*x',           sub { ' ' x $_[0] },         0 ],
    [ '(a*)*b',               sub { 'a' x $_[0] },         0 ],
    [ '^(\w+\s?)*$',          sub { 'a ' x $_[0] . '!' },  0 ],
    [ '(?:.*,){12}x',         sub { ',' x $_[0] },         0 ],
    # Thompson's pathological a?^n a^n, near the 256-state cap, with a 'b'
    # that never comes: every state stays live at every position, which is
    # the worst per-character cost this engine can have
    [ '(?:a?){80}a{80}b',     sub { 'a' x $_[0] },         0 ],
);

my ($N_SMALL, $N_BIG) = (4_000, 40_000);
my $DEADLINE = 120;   # seconds for the whole child; linear needs well under 5

# Time one (pattern, subject): seconds per match, best of 3 rounds, each
# round repeated until it is long enough to measure.
sub time_match {
    my ($p, $s, $reps) = @_;
    my $best;
    for (1 .. 3) {
        my $t0 = Time::HiRes::time();
        Template::Stencil::_rx_match($p, '', $s) for 1 .. $reps;
        my $e = Time::HiRes::time() - $t0;
        $best = $e if !defined $best || $e < $best;
    }
    return $best / $reps;
}

sub measure_all {
    my @out;
    for my $e (@EVIL) {
        my ($p, $mk, $want) = @$e;
        my ($small, $big) = ($mk->($N_SMALL), $mk->($N_BIG));
        my $got_small = Template::Stencil::_rx_match($p, '', $small);
        my $got_big   = Template::Stencil::_rx_match($p, '', $big);
        # size the repeat count on the small subject so a round spans
        # at least ~5ms, then use the same count for both sizes
        my $reps = 1;
        while (1) {
            my $t0 = Time::HiRes::time();
            Template::Stencil::_rx_match($p, '', $small) for 1 .. $reps;
            last if Time::HiRes::time() - $t0 >= 0.005 || $reps >= 4096;
            $reps *= 2;
        }
        my $t_small = time_match($p, $small, $reps);
        my $t_big = time_match($p, $big,   $reps);
        push @out, join "\t", $p, $got_small, $got_big, $t_small, $t_big;
    }
    return @out;
}

my @rows;
if ($Config{d_fork} && $^O ne 'MSWin32') {
    pipe(my $reader, my $writer) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $reader;
        alarm $DEADLINE;
        print {$writer} "$_\n" for measure_all();
        close $writer;
        POSIX::_exit(0) if eval { require POSIX; 1 };
        exit 0;
    }
    close $writer;
    @rows = map { chomp; $_ } <$reader>;
    close $reader;
    waitpid $pid, 0;
    my $sig = $? & 127;
    ok(!$sig, "engine finished inside ${DEADLINE}s (no hang)")
        or diag("child killed by signal $sig - a pattern went super-linear");
    is(scalar @rows, scalar @EVIL, 'every pattern measured');
} else {
    # no real fork (Windows): measure in-process, without the hang guard
    @rows = measure_all();
}

for my $row (@rows) {
    my ($p, $got_small, $got_big, $t_small, $t_big) = split /\t/, $row;
    my ($evil) = grep { $_->[0] eq $p } @EVIL;
    is($got_small, $evil->[2], "/$p/ on $N_SMALL chars: correct answer");
    is($got_big,   $evil->[2], "/$p/ on $N_BIG chars: correct answer");
    my $ratio = $t_big / ($t_small || 1e-9);
    cmp_ok($ratio, '<', 40,
        sprintf '/%s/ scales linearly: 10x input took %.1fx (%.2f ms -> %.2f ms)',
                $p, $ratio, $t_small * 1e3, $t_big * 1e3);
}

done_testing;
