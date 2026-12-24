use strict;
use warnings;
use Test::More;

use Meteorology::Palmer::SelfCalibrating;

my $HAVE_PDL = eval { require PDL; PDL->import; 1 };

# Build a synthetic deterministic historical departure series (120 months)
my @d_hist;
my @p_idx;
for my $t (0 .. 119) {
    my $val = 2.2 * sin($t * 0.27) + 0.8 * cos($t * 0.11);
    push @d_hist, $val;
    push @p_idx,  $t % 12;
}
my @k_prime = (1.5) x 12;

# -------------------------------------------------------------------------
# 1. Constructor validation
# -------------------------------------------------------------------------
{
    my $sc = Meteorology::Palmer::SelfCalibrating->new({ TIMESCALE => 'month' });
    ok($sc, 'new() succeeds with TIMESCALE=month');

    eval { Meteorology::Palmer::SelfCalibrating->new({ TIMESCALE => 'year' }) };
    ok($@, 'new() croaks on invalid TIMESCALE');

    eval { Meteorology::Palmer::SelfCalibrating->new({ TIMESCALE => 'month', MAX_WINDOW_LENGTH => 1 }) };
    ok($@, 'new() croaks on MAX_WINDOW_LENGTH < 2');
}

# -------------------------------------------------------------------------
# 2. calibrate() across PDSI, PMDI, PHDI (scalar)
# -------------------------------------------------------------------------
{
    my $sc = Meteorology::Palmer::SelfCalibrating->new({
        TIMESCALE         => 'month',
        MAX_WINDOW_LENGTH => 24,
    });

    for my $idx_type (qw(PDSI PMDI PHDI)) {
        my $cal = $sc->calibrate({
            MOISTURE_DEPARTURE => \@d_hist,
            PERIOD_INDICES     => \@p_idx,
            K_PRIME            => \@k_prime,
            INDEX              => $idx_type,
        });
        ok($cal->{DURATION_FACTOR_WET} >= 0 && $cal->{DURATION_FACTOR_WET} < 1, "$idx_type df_wet in [0,1)");
        ok($cal->{DURATION_FACTOR_DRY} >= 0 && $cal->{DURATION_FACTOR_DRY} < 1, "$idx_type df_dry in [0,1)");
        ok($cal->{Z_WEIGHT_WET} > 0, "$idx_type q_wet > 0");
        ok($cal->{Z_WEIGHT_DRY} > 0, "$idx_type q_dry > 0");
        is(scalar(@{ $cal->{K_WET} }), 12, "$idx_type K_WET length == 12");
        is(scalar(@{ $cal->{K_DRY} }), 12, "$idx_type K_DRY length == 12");
    }

    eval {
        $sc->calibrate({
            MOISTURE_DEPARTURE => \@d_hist,
            PERIOD_INDICES     => \@p_idx,
            K_PRIME            => \@k_prime,
            INDEX              => 'BAD',
        });
    };
    ok($@, 'calibrate() croaks on invalid INDEX');
}

# -------------------------------------------------------------------------
# 3. PDL parity (2-point grid with identical series)
# -------------------------------------------------------------------------
SKIP: {
    skip 'PDL not installed', 4 unless $HAVE_PDL;

    my $sc = Meteorology::Palmer::SelfCalibrating->new({
        TIMESCALE         => 'month',
        MAX_WINDOW_LENGTH => 12,
    });

    my @d_pdl = map { PDL->pdl([$_, $_]) } @d_hist;
    my @k_pdl = map { PDL->pdl([$_, $_]) } @k_prime;

    my $cal_s = $sc->calibrate({
        MOISTURE_DEPARTURE => \@d_hist,
        PERIOD_INDICES     => \@p_idx,
        K_PRIME            => \@k_prime,
        INDEX              => 'PDSI',
    });
    my $cal_p = $sc->calibrate({
        MOISTURE_DEPARTURE => \@d_pdl,
        PERIOD_INDICES     => \@p_idx,
        K_PRIME            => \@k_pdl,
        INDEX              => 'PDSI',
    });

    ok(abs($cal_p->{DURATION_FACTOR_WET}->at(0) - $cal_s->{DURATION_FACTOR_WET}) < 1e-6,
       "PDL df_wet matches scalar (pdl=" . $cal_p->{DURATION_FACTOR_WET}->at(0) . ", scalar=$cal_s->{DURATION_FACTOR_WET})");
    ok(abs($cal_p->{DURATION_FACTOR_DRY}->at(0) - $cal_s->{DURATION_FACTOR_DRY}) < 1e-6,
       "PDL df_dry matches scalar (pdl=" . $cal_p->{DURATION_FACTOR_DRY}->at(0) . ", scalar=$cal_s->{DURATION_FACTOR_DRY})");
    ok(abs($cal_p->{K_WET}[0]->at(0) - $cal_s->{K_WET}[0]) < 1e-6,
       "PDL K_WET matches scalar (pdl=" . $cal_p->{K_WET}[0]->at(0) . ", scalar=$cal_s->{K_WET}[0])");
    ok(abs($cal_p->{K_DRY}[0]->at(0) - $cal_s->{K_DRY}[0]) < 1e-6,
       "PDL K_DRY matches scalar (pdl=" . $cal_p->{K_DRY}[0]->at(0) . ", scalar=$cal_s->{K_DRY}[0])");
}

done_testing;
