use strict;
use warnings;
use Test::More;

use Meteorology::Palmer;

my $HAVE_PDL = eval { require PDL; PDL->import; 1 };
my $TOL = 1e-6;

sub is_close {
    my ($got, $exp, $label, $tol) = @_;
    $tol = $TOL unless defined $tol;
    ok(abs($got - $exp) <= $tol, "$label (got=$got, exp=$exp)");
}

sub is_nan {
    my ($val, $label) = @_;
    ok($val != $val, "$label is NaN");
}

# -------------------------------------------------------------------------
# 1. Constructor & soil_layer_capacities (scalar)
# -------------------------------------------------------------------------
{
    my $p = Meteorology::Palmer->new({ AWC => 6.0, TIMESCALE => 'month' });
    my $caps = $p->soil_layer_capacities();
    is_close($caps->{SM_UPPER_CAPACITY}, 1.0, 'AWC=6 upper capacity');
    is_close($caps->{SM_LOWER_CAPACITY}, 5.0, 'AWC=6 lower capacity');

    my $p_small = Meteorology::Palmer->new({ AWC => 0.5, TIMESCALE => 'week' });
    my $cs = $p_small->soil_layer_capacities();
    is_close($cs->{SM_UPPER_CAPACITY}, 0.5, 'AWC=0.5 upper capacity');
    is_close($cs->{SM_LOWER_CAPACITY}, 0.1, 'AWC=0.5 lower capacity min 0.1');

    my $p_tiny = Meteorology::Palmer->new({ AWC => 0.05, TIMESCALE => 'pentad' });
    my $ct = $p_tiny->soil_layer_capacities();
    is_close($ct->{SM_UPPER_CAPACITY}, 0.1, 'AWC=0.05 upper capacity min 0.1');
    is_close($ct->{SM_LOWER_CAPACITY}, 0.1, 'AWC=0.05 lower capacity min 0.1');

    eval { Meteorology::Palmer->new() };
    ok($@, 'new croaks without args');

    eval { Meteorology::Palmer->new({ AWC => -1.0, TIMESCALE => 'month' }) };
    ok($@, 'new croaks on negative AWC');

    eval { Meteorology::Palmer->new({ AWC => 6.0, TIMESCALE => 'decade' }) };
    ok($@, 'new croaks on invalid TIMESCALE');
}

# -------------------------------------------------------------------------
# 2. water_balance (surplus, deficit, NaN propagation)
# -------------------------------------------------------------------------
{
    my $p = Meteorology::Palmer->new({ AWC => 6.0, TIMESCALE => 'month' });

    # Surplus case: soil partially dry, precip > pet
    my $wb_s = $p->water_balance({
        PET      => 2.0,
        PRECIP   => 5.0,
        SM_UPPER => 0.5,
        SM_LOWER => 3.5,
    });
    is_close($wb_s->{ET},       2.0, 'surplus ET == PET');
    is_close($wb_s->{L},        0.0, 'surplus L == 0');
    is_close($wb_s->{PR},       2.0, 'surplus PR = 6 - 4');
    is_close($wb_s->{R},        2.0, 'surplus R fills both layers');
    is_close($wb_s->{RO},       1.0, 'surplus RO = surplus - R');
    is_close($wb_s->{SM_UPPER}, 1.0, 'surplus SM_UPPER full');
    is_close($wb_s->{SM_LOWER}, 5.0, 'surplus SM_LOWER full');

    # Deficit case: precip < pet
    my $wb_d = $p->water_balance({
        PET      => 3.0,
        PRECIP   => 1.0,
        SM_UPPER => 0.8,
        SM_LOWER => 4.2,
    });
    # deficit = 2.0; l_u = 0.8; l_l = 4.2 * (2.0 - 0.8) / 6.0 = 0.84
    is_close($wb_d->{R},        0.0,   'deficit R == 0');
    is_close($wb_d->{RO},       0.0,   'deficit RO == 0');
    is_close($wb_d->{L},        1.64,  'deficit total loss');
    is_close($wb_d->{ET},       2.64,  'deficit ET = P + L');
    is_close($wb_d->{SM_UPPER}, 0.0,   'deficit SM_UPPER depleted');
    is_close($wb_d->{SM_LOWER}, 3.36,  'deficit SM_LOWER reduced');

    # NaN propagation
    my $nan = 0 + 'NaN';
    my $wb_nan = $p->water_balance({
        PET => $nan, PRECIP => 1.0, SM_UPPER => 1.0, SM_LOWER => 5.0,
    });
    is_nan($wb_nan->{ET}, 'water_balance NaN propagates to ET');
    is_nan($wb_nan->{SM_LOWER}, 'water_balance NaN propagates to SM_LOWER');
}

# -------------------------------------------------------------------------
# 3. CAFEC, K', K, moisture_departure, z_index
# -------------------------------------------------------------------------
{
    my $p = Meteorology::Palmer->new({ AWC => 6.0, TIMESCALE => 'month' });

    my $cafec = $p->cafec_coefficients({
        ET => 2.0, PET => 4.0,
        R  => 1.0, PR  => 2.0,
        RO => 0.0, PRO => 0.0,
        L  => 3.0, PL  => 2.0,
    });
    is_close($cafec->{ALPHA}, 0.5, 'ALPHA = 2/4');
    is_close($cafec->{BETA},  0.5, 'BETA = 1/2');
    is_close($cafec->{GAMMA}, 0.0, 'GAMMA = 0 when PRO=0');
    is_close($cafec->{DELTA}, 1.0, 'DELTA clipped to 1.0');

    my $dep = $p->moisture_departure({
        PRECIP => 3.5,
        PET    => 4.0,
        PR     => 2.0,
        PRO    => 1.0,
        PL     => 1.0,
        %$cafec,
    });
    # cafec_precip = 0.5*4 + 0.5*2 + 0*1 - 1*1 = 2.0; d = 3.5 - 2.0 = 1.5
    is_close($dep->{CAFEC_PRECIP},       2.0, 'CAFEC_PRECIP');
    is_close($dep->{MOISTURE_DEPARTURE}, 1.5, 'MOISTURE_DEPARTURE');

    my $kp = $p->climatic_characteristic_unscaled({
        PET => 3.0, R => 1.0, RO => 0.5,
        PRECIP => 2.5, L => 1.0, ABS_MOISTURE_DEPARTURE => 1.2,
    });
    ok($kp > 0, "unscaled K' is positive ($kp)");

    my $K_list = $p->climatic_characteristic([
        { K_PRIME => $kp, ABS_MOISTURE_DEPARTURE => 1.2 },
        { K_PRIME => $kp, ABS_MOISTURE_DEPARTURE => 0.8 },
    ]);
    is(scalar(@$K_list), 2, 'climatic_characteristic returns 2 periods');
    is_close($K_list->[0], $K_list->[1], 'equal K_PRIME gives equal scaled K');

    # Original z_index
    my $z = $p->z_index({ MOISTURE_DEPARTURE => 2.0, K => 1.5 });
    is_close($z, 3.0, 'z_index original K');

    # Self-calibrating K_WET / K_DRY
    my $z_w = $p->z_index({ MOISTURE_DEPARTURE => 2.0, K_WET => 1.2, K_DRY => 2.5 });
    my $z_d = $p->z_index({ MOISTURE_DEPARTURE => -2.0, K_WET => 1.2, K_DRY => 2.5 });
    is_close($z_w, 2.4,  'z_index uses K_WET for d >= 0');
    is_close($z_d, -5.0, 'z_index uses K_DRY for d < 0');

    eval { $p->z_index({ MOISTURE_DEPARTURE => 1.0, K_WET => 1.2 }) };
    ok($@, 'z_index croaks when K_WET supplied without K_DRY');
}

# -------------------------------------------------------------------------
# 4. accountings & backtrack (scalar)
# -------------------------------------------------------------------------
{
    my $p = Meteorology::Palmer->new({ AWC => 6.0, TIMESCALE => 'month' });

    # Pairing validation
    eval {
        $p->accountings({
            Z_INDEX => 1.0, PREV_X1 => 0, PREV_X2 => 0, PREV_X3 => 0, PREV_UACCUM => 0,
            DURATION_FACTOR_WET => 0.9,
        });
    };
    ok($@, 'accountings croaks on unpaired DURATION_FACTOR_WET');

    eval {
        $p->accountings({
            Z_INDEX => 1.0, PREV_X1 => 0, PREV_X2 => 0, PREV_X3 => 0, PREV_UACCUM => 0,
            Z_WEIGHT_DRY => 0.3,
        });
    };
    ok($@, 'accountings croaks on unpaired Z_WEIGHT_DRY');

    # Drive a dry spell to establishment and verify backtrack() replaces onset steps
    my @z_seq = (-1.5, -1.5, -2.0, -1.0, 0.5, 1.5, 2.0);
    my ($x1, $x2, $x3, $u) = (0, 0, 0, 0);
    my @steps;
    for my $z (@z_seq) {
        my $r = $p->accountings({
            Z_INDEX => $z, PREV_X1 => $x1, PREV_X2 => $x2, PREV_X3 => $x3, PREV_UACCUM => $u,
        });
        ($x1, $x2, $x3, $u) = @{$r}{qw(X1 X2 X3 UACCUM)};
        push @steps, $r;
    }

    my $bt = $p->backtrack(\@steps);
    is(scalar(@$bt), scalar(@z_seq), 'backtrack returns matching series length');
    is_close($bt->[0], $steps[0]{X2}, 'backtrack keeps onset X2 for established dry spell');
    is_close($bt->[1], $steps[1]{X2}, 'backtrack keeps developing X2 for established dry spell');
    ok($steps[2]{X3} <= -1.0, 'dry spell established by step 2');
}

# -------------------------------------------------------------------------
# 5. PDL parity
# -------------------------------------------------------------------------
SKIP: {
    skip 'PDL not installed', 6 unless $HAVE_PDL;

    my $awc = PDL->pdl([6.0, 4.0]);
    my $p   = Meteorology::Palmer->new({ AWC => $awc, TIMESCALE => 'month' });

    my $pet    = PDL->pdl([2.0, 3.0]);
    my $precip = PDL->pdl([5.0, 1.0]);
    my $sm_u   = PDL->pdl([0.5, 0.8]);
    my $sm_l   = PDL->pdl([3.5, 2.2]);

    my $wb = $p->water_balance({
        PET => $pet, PRECIP => $precip, SM_UPPER => $sm_u, SM_LOWER => $sm_l,
    });
    is_close($wb->{ET}->at(0), 2.0, 'PDL water_balance surplus ET');
    is_close($wb->{RO}->at(0), 1.0, 'PDL water_balance surplus RO');
    is_close($wb->{R}->at(1),  0.0, 'PDL water_balance deficit R');

    my $z = $p->z_index({
        MOISTURE_DEPARTURE => PDL->pdl([2.0, -2.0]),
        K_WET              => PDL->pdl([1.2, 1.5]),
        K_DRY              => PDL->pdl([2.0, 2.5]),
    });
    is_close($z->at(0),  2.4, 'PDL z_index K_WET');
    is_close($z->at(1), -5.0, 'PDL z_index K_DRY');

    my $acct = $p->accountings({
        Z_INDEX     => PDL->pdl([2.0, -2.0]),
        PREV_X1     => PDL->pdl([0.0, 0.0]),
        PREV_X2     => PDL->pdl([0.0, 0.0]),
        PREV_X3     => PDL->pdl([0.0, 0.0]),
        PREV_UACCUM => PDL->pdl([0.0, 0.0]),
    });
    ok($acct->{X1}->at(0) > 0 && $acct->{X2}->at(1) < 0, 'PDL accountings incipient signs');
}

done_testing;
