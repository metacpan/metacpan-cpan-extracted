use strict;
use warnings;
use Test::More;

use Meteorology::Palmer;
use Meteorology::Palmer::SelfCalibrating;
use Meteorology::CMI;

my $HAVE_PDL = eval { require PDL; PDL->import; 1 };
plan skip_all => 'PDL not installed' unless $HAVE_PDL;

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

my $NAN = 0 + 'NaN';

# 4x3 grid: simulate (lon, lat) with a NaN ocean cell at (2, 1)
my ($nx, $ny) = (4, 3);
my @awc_2d = (
    [ 4.0,  6.0,  8.0,  5.0 ],   # j = 0
    [ 3.0,  7.0, $NAN,  6.0 ],   # j = 1 (ocean mask at i=2, j=1)
    [ 5.0,  4.0,  9.0,  2.0 ],   # j = 2
);
# Build PDL of dims (nx, ny) = (4, 3)
my $awc_pdl = PDL->pdl(\@awc_2d);
is_deeply([ $awc_pdl->dims ], [ $nx, $ny ], 'AWC grid has expected 2D dims (4, 3)');

# -------------------------------------------------------------------------
# 1. Meteorology::Palmer 2D parity + NaN isolation
# -------------------------------------------------------------------------
{
    my $p_pdl = Meteorology::Palmer->new({ AWC => $awc_pdl, TIMESCALE => 'month' });

    my $pet_pdl    = $awc_pdl->zeros + 2.5;
    my $precip_pdl = PDL->pdl([
        [ 1.0, 4.0, 0.5, 3.0 ],
        [ 2.5, 5.0, 1.0, 0.2 ],
        [ 6.0, 1.5, 4.5, 3.5 ],
    ]);
    my $sm_u_pdl = $awc_pdl->zeros + 0.5;
    my $sm_l_pdl = ($awc_pdl - 1.5)->lclip(0.0);

    my $wb_pdl = $p_pdl->water_balance({
        PET      => $pet_pdl,
        PRECIP   => $precip_pdl,
        SM_UPPER => $sm_u_pdl,
        SM_LOWER => $sm_l_pdl,
    });

    for my $j (0 .. $ny - 1) {
        for my $i (0 .. $nx - 1) {
            if ($i == 2 && $j == 1) {
                is_nan($wb_pdl->{ET}->at($i, $j), "Palmer 2D WB ocean cell ($i,$j) ET");
                is_nan($wb_pdl->{RO}->at($i, $j), "Palmer 2D WB ocean cell ($i,$j) RO");
                next;
            }
            my $p_s = Meteorology::Palmer->new({ AWC => $awc_2d[$j][$i], TIMESCALE => 'month' });
            my $wb_s = $p_s->water_balance({
                PET      => $pet_pdl->at($i, $j),
                PRECIP   => $precip_pdl->at($i, $j),
                SM_UPPER => $sm_u_pdl->at($i, $j),
                SM_LOWER => $sm_l_pdl->at($i, $j),
            });
            is_close($wb_pdl->{ET}->at($i, $j),       $wb_s->{ET},       "Palmer 2D WB ($i,$j) ET");
            is_close($wb_pdl->{RO}->at($i, $j),       $wb_s->{RO},       "Palmer 2D WB ($i,$j) RO");
            is_close($wb_pdl->{SM_LOWER}->at($i, $j), $wb_s->{SM_LOWER}, "Palmer 2D WB ($i,$j) SM_LOWER");
        }
    }
}

# -------------------------------------------------------------------------
# 2. Meteorology::Palmer::SelfCalibrating 2D parity + NaN isolation
# -------------------------------------------------------------------------
{
    my $nt = 72;
    my $sc = Meteorology::Palmer::SelfCalibrating->new({
        TIMESCALE         => 'month',
        MAX_WINDOW_LENGTH => 12,
    });

    my (@d_pdl, @p_idx);
    my @k_prime_pdl = map { $awc_pdl->zeros + 1.5 } (0 .. 11);

    for my $t (0 .. $nt - 1) {
        my @slice;
        for my $j (0 .. $ny - 1) {
            my @row;
            for my $i (0 .. $nx - 1) {
                if ($i == 2 && $j == 1) {
                    push @row, $NAN;
                } else {
                    # Spatially varying amplitude and phase per grid cell
                    my $amp = 1.5 + 0.3 * $i + 0.2 * $j;
                    my $ph  = 0.4 * $i - 0.3 * $j;
                    push @row, $amp * sin($t * 0.25 + $ph) + 0.6 * cos($t * 0.13);
                }
            }
            push @slice, \@row;
        }
        push @d_pdl, PDL->pdl(\@slice);
        push @p_idx, $t % 12;
    }

    my $cal_pdl = $sc->calibrate({
        MOISTURE_DEPARTURE => \@d_pdl,
        PERIOD_INDICES     => \@p_idx,
        K_PRIME            => \@k_prime_pdl,
        INDEX              => 'PDSI',
    });

    is_deeply([ $cal_pdl->{DURATION_FACTOR_WET}->dims ], [ $nx, $ny ], 'scPDSI 2D df_wet dims');
    is_deeply([ $cal_pdl->{K_WET}[0]->dims ],            [ $nx, $ny ], 'scPDSI 2D K_WET[0] dims');

    # Spot-check every cell against independent scalar calibration
    my @k_prime_s = (1.5) x 12;
    for my $j (0 .. $ny - 1) {
        for my $i (0 .. $nx - 1) {
            if ($i == 2 && $j == 1) {
                is_nan($cal_pdl->{DURATION_FACTOR_WET}->at($i, $j), "scPDSI 2D ocean cell ($i,$j) df_wet");
                is_nan($cal_pdl->{K_DRY}[0]->at($i, $j),            "scPDSI 2D ocean cell ($i,$j) K_DRY[0]");
                next;
            }
            my @d_s = map { $_->at($i, $j) } @d_pdl;
            my $cal_s = $sc->calibrate({
                MOISTURE_DEPARTURE => \@d_s,
                PERIOD_INDICES     => \@p_idx,
                K_PRIME            => \@k_prime_s,
                INDEX              => 'PDSI',
            });
            is_close($cal_pdl->{DURATION_FACTOR_WET}->at($i, $j), $cal_s->{DURATION_FACTOR_WET}, "scPDSI 2D ($i,$j) df_wet");
            is_close($cal_pdl->{DURATION_FACTOR_DRY}->at($i, $j), $cal_s->{DURATION_FACTOR_DRY}, "scPDSI 2D ($i,$j) df_dry");
            is_close($cal_pdl->{K_WET}[0]->at($i, $j),            $cal_s->{K_WET}[0],            "scPDSI 2D ($i,$j) K_WET[0]");
            is_close($cal_pdl->{K_DRY}[0]->at($i, $j),            $cal_s->{K_DRY}[0],            "scPDSI 2D ($i,$j) K_DRY[0]");
        }
    }
}

# -------------------------------------------------------------------------
# 3. Meteorology::CMI 2D parity + NaN isolation
# -------------------------------------------------------------------------
{
    my $cmi_pdl = Meteorology::CMI->new({ AWC => $awc_pdl });

    my $prev_etai = $awc_pdl->zeros;
    my $prev_gwai = PDL->pdl([
        [ 0.2, 0.8, 1.4, 0.0 ],
        [ 0.5, 1.1, 0.3, 0.7 ],
        [ 2.0, 0.4, 0.9, 1.6 ],
    ]);
    my $sm_u = $awc_pdl->zeros + 0.8;
    my $sm_l = ($awc_pdl * 0.5)->lclip(0.0);
    my $et   = $awc_pdl->zeros + 1.5;
    my $etc  = $awc_pdl->zeros + 1.0;
    my $pet  = $awc_pdl->zeros + 2.0;
    my $petc = $awc_pdl->zeros + 4.0;
    my $rech = $awc_pdl->zeros + 0.3;
    my $ro   = $awc_pdl->zeros + 0.1;

    my $res_pdl = $cmi_pdl->cmi({
        PREV_ETAI => $prev_etai,
        PREV_GWAI => $prev_gwai,
        SM_UPPER  => $sm_u,
        SM_LOWER  => $sm_l,
        ET        => $et,
        ET_CLIMO  => $etc,
        PET       => $pet,
        PET_CLIMO => $petc,
        RECHARGE  => $rech,
        RUNOFF    => $ro,
    });

    for my $j (0 .. $ny - 1) {
        for my $i (0 .. $nx - 1) {
            if ($i == 2 && $j == 1) {
                is_nan($res_pdl->{CMI}->at($i, $j), "CMI 2D ocean cell ($i,$j) CMI");
                next;
            }
            my $cmi_s = Meteorology::CMI->new({ AWC => $awc_2d[$j][$i] });
            my $res_s = $cmi_s->cmi({
                PREV_ETAI => 0.0,
                PREV_GWAI => $prev_gwai->at($i, $j),
                SM_UPPER  => $sm_u->at($i, $j),
                SM_LOWER  => $sm_l->at($i, $j),
                ET        => 1.5,
                ET_CLIMO  => 1.0,
                PET       => 2.0,
                PET_CLIMO => 4.0,
                RECHARGE  => 0.3,
                RUNOFF    => 0.1,
            });
            is_close($res_pdl->{ETAI}->at($i, $j), $res_s->{ETAI}, "CMI 2D ($i,$j) ETAI");
            is_close($res_pdl->{GWAI}->at($i, $j), $res_s->{GWAI}, "CMI 2D ($i,$j) GWAI");
            is_close($res_pdl->{CMI}->at($i, $j),  $res_s->{CMI},  "CMI 2D ($i,$j) CMI");
        }
    }
}

done_testing;
