package Meteorology::Palmer::SelfCalibrating;

use 5.008001;
use strict;
use warnings;

use Array::Compare;
use Carp qw(carp croak);
use Meteorology::Palmer;
use Scalar::Util qw(blessed looks_like_number reftype);

our $VERSION = "0.01";

=pod

=head1 NAME

Meteorology::Palmer::SelfCalibrating - Set up the self-calibrating Palmer (scPDSI) coefficients and parameters

=head1 SYNOPSIS

    use Meteorology::Palmer;
    use Meteorology::Palmer::SelfCalibrating;

    my $palmer = Meteorology::Palmer->new({
        AWC       => $awc,
        TIMESCALE => 'month',
    });

    my $sc = Meteorology::Palmer::SelfCalibrating->new({
        TIMESCALE => 'month',
    });

    # Calibrate location-specific duration factors, Z-weights, and wet/dry K factors
    # from historical moisture departures (in inches) and unscaled K' by period
    my $cal = $sc->calibrate({
        MOISTURE_DEPARTURE => \@d_history,
        PERIOD_INDICES     => \@period_idx_history,
        K_PRIME            => \@k_prime_by_period,
        INDEX              => 'PMDI',
    });

    # Apply calibrated parameters in Meteorology::Palmer operational or historical runs
    my $z = $palmer->z_index({
        MOISTURE_DEPARTURE => $d,
        K_WET              => $cal->{K_WET}[$period_idx],
        K_DRY              => $cal->{K_DRY}[$period_idx],
    });

    my $idx = $palmer->accountings({
        Z_INDEX             => $z,
        PREV_X1             => $prev_x1,
        PREV_X2             => $prev_x2,
        PREV_X3             => $prev_x3,
        PREV_UACCUM         => $prev_uaccum,
        DURATION_FACTOR_WET => $cal->{DURATION_FACTOR_WET},
        DURATION_FACTOR_DRY => $cal->{DURATION_FACTOR_DRY},
        Z_WEIGHT_WET        => $cal->{Z_WEIGHT_WET},
        Z_WEIGHT_DRY        => $cal->{Z_WEIGHT_DRY},
    });

=head1 DESCRIPTION

C<Meteorology::Palmer::SelfCalibrating> provides functionality to implement the self-calibrating 
Palmer Drought Severity Index (scPDSI) algorithm (Wells et al., 2004) in L<Meteorology::Palmer>, 
specifically by calculating the calibrated climatic coefficients (K), Z-index weighting factors, 
and duration factors that Palmer (1965) originally derived empirically from multiple locations in 
the central United States. The calibrated coefficients reflect location-specific climatological 
data and fit the index to a dynamically calculated historical PDSI distribution. In order to 
calibrate the index, this package requires historical moisture departures and unscaled climatic 
characteristics (C<K'>). Methods to compute these parameters can be found in L<Meteorology::Palmer>.

The resulting scPDSI parameters (C<DURATION_FACTOR_WET>, C<DURATION_FACTOR_DRY>, C<Z_WEIGHT_WET>, 
C<Z_WEIGHT_DRY>, C<K_WET>, and C<K_DRY>) plug directly into L<Meteorology::Palmer/z_index> and 
L<Meteorology::Palmer/accountings> to compute the C<scPDSI> indices.

All methods automatically detect scalar vs. L<PDL> ndarray mode from the input data, matching 
L<Meteorology::Palmer> conventions. All moisture departure inputs must be in B<inches>.

=head1 METHODS

=head2 new

    my $sc = Meteorology::Palmer::SelfCalibrating->new({
        TIMESCALE         => 'month',
        MAX_WINDOW_LENGTH => 48,        # Optional
    });

Constructs a C<Meteorology::Palmer::SelfCalibrating> object. Accepts a hash ref with the following 
parameters:

=over 4

=item * C<TIMESCALE> (required) - Time step of the Palmer calculation: C<month>, C<week>, or C<pentad>.

=item * C<MAX_WINDOW_LENGTH> (optional) - Maximum accumulation window length (in time steps) used when 
fitting the 98th and 2nd percentile linear envelopes of cumulative moisture anomalies (Wells et al. 2004). 
Defaults to approximately 4 years: C<48> for C<month>, C<208> for C<week>, and C<292> for C<pentad>.

=back

=cut

sub new {
    my $class  = shift;
    my $method = "${class} (new)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');
    croak("$method - TIMESCALE parameter is undefined")         unless(defined($args->{TIMESCALE}));
    croak("$method - TIMESCALE parameter is invalid")           unless($args->{TIMESCALE} =~ /^(week|month|pentad)$/);

    my $default_win =
        $args->{TIMESCALE} eq 'month' ? 48
      : $args->{TIMESCALE} eq 'week'  ? 208
      :                                 292;  # Pentad

    my $max_win = defined($args->{MAX_WINDOW_LENGTH}) ? $args->{MAX_WINDOW_LENGTH} : $default_win;
    croak("$method - MAX_WINDOW_LENGTH must be an integer >= 2") unless(looks_like_number($max_win) && $max_win >= 2 && int($max_win) == $max_win);

    my $self = {
        TIMESCALE         => $args->{TIMESCALE},
        MAX_WINDOW_LENGTH => $max_win,
    };

    bless($self, $class);
    return $self;
}

=head2 duration_factors

    my $df = $sc->duration_factors({
        Z_SERIES => \@z_prime_history,
    });

Computes location-specific wet and dry duration factors (C<p>) and Z-index weights (C<q>) from a 
historical record of unscaled moisture anomalies (C<Z' = d * K'>) using the 98th and 2nd 
percentile cumulative sum linear regressions described in Wells et al. (2004, Eqs. 12-13).

Accepts a hash ref containing:

=over 4

=item * C<Z_SERIES> - Array ref of historical unscaled Z-index values (scalars or matching-dimension PDL objects). 
The length of the historical record should exceed C<MAX_WINDOW_LENGTH> for stable percentile regression calculations.

=back

Returns a hash ref containing:

=over 4

=item * C<DURATION_FACTOR_WET> - Calibrated duration factor (C<p_wet>) for wet spells

=item * C<DURATION_FACTOR_DRY> - Calibrated duration factor (C<p_dry>) for dry spells

=item * C<Z_WEIGHT_WET> - Calibrated Z-index weight (C<q_wet>) for wet spells

=item * C<Z_WEIGHT_DRY> - Calibrated Z-index weight (C<q_dry>) for dry spells

=back

=cut

sub duration_factors {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (duration_factors)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');
    croak("$method - Z_SERIES parameter must be a non-empty array ref") unless(ref($args->{Z_SERIES}) eq 'ARRAY' && @{ $args->{Z_SERIES} } >= 2);

    my $z_series = $args->{Z_SERIES};
    my $nt       = scalar(@$z_series);
    my $max_len  = $self->{MAX_WINDOW_LENGTH} < $nt ? $self->{MAX_WINDOW_LENGTH} : $nt;
    croak("$method - Time series too short for window regression (need at least 2 steps)") if($max_len < 2);

    my $pdl_mode = (blessed($z_series->[0]) && $z_series->[0]->isa('PDL')) ? 1 : 0;
    my $eps      = 1e-6;

    if ($pdl_mode) {

        eval {
            require PDL;
            1;
        } or croak("$method - In PDL mode, but the PDL module cannot be loaded");

        my $ac   = Array::Compare->new();
        my @dims = $z_series->[0]->dims;

        foreach my $t (0 .. $nt - 1) {
            croak("$method - Z_SERIES element $t is not a PDL object") unless(blessed($z_series->[$t]) && $z_series->[$t]->isa('PDL'));
            my @d = $z_series->[$t]->dims;
            croak("$method - Z_SERIES element $t dimensions do not match element 0") unless($ac->compare(\@dims, \@d));
        }

        my $z_cube = PDL::cat(@$z_series)->double;
        my $t_axis = scalar(@dims);

        my $finite = $z_cube->isfinite;
        my $z_zero = $z_cube->copy;
        $z_zero->where(!$finite) .= 0.0;

        my $z_t  = $z_zero->mv($t_axis, 0);
        my $cs_t = PDL->zeros($nt + 1, @dims);
        $cs_t->slice([1, $nt]) .= $z_t->cumusumover;
        my $cf_t = PDL->zeros(PDL::long(), $nt + 1, @dims);
        $cf_t->slice([1, $nt]) .= $finite->mv($t_axis, 0)->long->cumusumover;

        my (@z98_list, @z02_list);

        foreach my $L (1 .. $max_len) {
            my $wsum = $cs_t->slice([$L, $nt]) - $cs_t->slice([0, $nt - $L]);
            my $wcnt = $cf_t->slice([$L, $nt]) - $cf_t->slice([0, $nt - $L]);
            my $bad_win = ($wcnt < $L);
            $wsum->where($bad_win) .= PDL->pdl('nan');

            my ($p02, $p98) = _pdl_percentiles_dim0($wsum, [0.02, 0.98]);
            push(@z02_list,$p02);
            push(@z98_list,$p98);
        }

        my $z98_cube = PDL::cat(@z98_list)->mv($t_axis, 0); # (max_len, dims...)
        my $z02_cube = PDL::cat(@z02_list)->mv($t_axis, 0); # (max_len, dims...)

        # Inline OLS along dim 0 (x = 1 .. max_len) for wet (98th) and dry (2nd) envelopes
        my $x    = PDL->sequence($max_len)->double + 1.0;
        my $ols  = sub {
            my ($yc)  = @_;
            my $fin   = $yc->isfinite;
            my $y0    = $yc->copy;
            $y0->where(!$fin) .= 0.0;
            my $n     = $fin->double->sumover;
            my $sx    = ($x * $fin->double)->sumover;
            my $sy    = $y0->sumover;
            my $sxx   = (($x * $x) * $fin->double)->sumover;
            my $sxy   = ($x * $y0)->sumover;
            my $denom = $n * $sxx - $sx * $sx;
            my $m     = ($n * $sxy - $sx * $sy) / ($denom + 1e-12);
            my $b     = ($sy - $m * $sx) / ($n + 1e-12);
            my $bad   = ($n < 2) | (abs($denom) <= 1e-12);

            if ($bad->any) {
                my $nan = PDL->pdl('nan');
                $m->where($bad) .= $nan;
                $b->where($bad) .= $nan;
            }

            return ($m, $b);
        };

        my ($m_wet, $b_wet) = $ols->($z98_cube);
        my ($m_dry, $b_dry) = $ols->($z02_cube);
        $m_dry = abs($m_dry);
        $b_dry = abs($b_dry);

        my $den_w  = $m_wet + $b_wet;
        my $den_d  = $m_dry + $b_dry;
        my $df_wet = (1.0 - $m_wet / ($den_w + $eps))->lclip(0.0)->hclip(0.999);
        my $df_dry = (1.0 - $m_dry / ($den_d + $eps))->lclip(0.0)->hclip(0.999);
        my $q_wet  = (4.0 / ($den_w + $eps))->lclip(0.0);
        my $q_dry  = (4.0 / ($den_d + $eps))->lclip(0.0);
        my $bad    = !($m_wet->isfinite & $b_wet->isfinite & $m_dry->isfinite & $b_dry->isfinite & ($den_w > $eps) & ($den_d > $eps));

        if ($bad->any) {
            my $nan = PDL->pdl('nan');
            for my $arr ($df_wet, $df_dry, $q_wet, $q_dry) {
                $arr->where($bad) .= $nan;
            }

        }

        return {
            DURATION_FACTOR_WET => $df_wet,
            DURATION_FACTOR_DRY => $df_dry,
            Z_WEIGHT_WET        => $q_wet,
            Z_WEIGHT_DRY        => $q_dry,
        };
    }
    else {  # SCALAR MODE

        foreach my $t (0 .. $nt - 1) {
            croak("$method - Z_SERIES element $t must be numeric") unless(defined($z_series->[$t]) && looks_like_number($z_series->[$t]));
        }

        my (@csum, @ccnt);
        my ($acc_s, $acc_c) = (0.0, 0);

        foreach my $t (0 .. $nt - 1) {
            my $v = $z_series->[$t];

            if ($v == $v && abs($v) != 9**9**9) {
                $acc_s += $v;
                $acc_c += 1;
            }

            push(@csum,$acc_s);
            push(@ccnt,$acc_c);
        }

        my ($n, $sx, $sxx, $sy_w, $sxy_w, $sy_d, $sxy_d) = (0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);

        foreach my $L (1 .. $max_len) {
            my @wvals;

            foreach my $end ($L - 1 .. $nt - 1) {
                my $s = $csum[$end] - ($end >= $L ? $csum[$end - $L] : 0.0);
                my $c = $ccnt[$end] - ($end >= $L ? $ccnt[$end - $L] : 0);
                if($c == $L) { push(@wvals,$s); }
            }

            unless(@wvals >= 2) { next; }
            my @sorted = sort { $a <=> $b } @wvals;
            my $p02    = _scalar_percentile(\@sorted, 0.02);
            my $p98    = _scalar_percentile(\@sorted, 0.98);

            $n     += 1;
            $sx    += $L;
            $sxx   += $L * $L;
            $sy_w  += $p98;
            $sxy_w += $L * $p98;
            $sy_d  += $p02;
            $sxy_d += $L * $p02;
        }

        my $denom = $n * $sxx - $sx * $sx;

        if($n < 2 || abs($denom) < 1e-12) {
            my $NAN = 0 + 'NaN';

            return {
                DURATION_FACTOR_WET => $NAN,
                DURATION_FACTOR_DRY => $NAN,
                Z_WEIGHT_WET        => $NAN,
                Z_WEIGHT_DRY        => $NAN,
            };

        }

        my $m_wet = ($n * $sxy_w - $sx * $sy_w) / $denom;
        my $b_wet = ($sy_w - $m_wet * $sx) / $n;
        my $m_dry_raw = ($n * $sxy_d - $sx * $sy_d) / $denom;
        my $b_dry_raw = ($sy_d - $m_dry_raw * $sx) / $n;
        my $m_dry     = abs($m_dry_raw);
        my $b_dry     = abs($b_dry_raw);

        my $den_w = $m_wet + $b_wet;
        my $den_d = $m_dry + $b_dry;

        if($den_w <= $eps || $den_d <= $eps) {
            my $NAN = 0 + 'NaN';

            return {
                DURATION_FACTOR_WET => $NAN,
                DURATION_FACTOR_DRY => $NAN,
                Z_WEIGHT_WET        => $NAN,
                Z_WEIGHT_DRY        => $NAN,
            };

        }

        my $df_wet = 1.0 - $m_wet / $den_w;
        if($df_wet < 0.0)   { $df_wet = 0.0; }
        if($df_wet > 0.999) { $df_wet = 0.999; }

        my $df_dry = 1.0 - $m_dry / $den_d;
        if($df_dry < 0.0)   { $df_dry = 0.0; }
        if($df_dry > 0.999) { $df_dry = 0.999; }

        return {
            DURATION_FACTOR_WET => $df_wet,
            DURATION_FACTOR_DRY => $df_dry,
            Z_WEIGHT_WET        => 4.0 / $den_w,
            Z_WEIGHT_DRY        => 4.0 / $den_d,
        };

    }

}

=head2 climatic_characteristics

    my $k_cal = $sc->climatic_characteristics({
        K_PRIME     => \@k_prime_by_period,
        PDSI_SERIES => \@preliminary_pdsi,
    });

Scales each period's unscaled climatic characteristic (C<K'>) into separate wet (C<K_WET>) and dry 
(C<K_DRY>) scaling factors so that the 98th and 2nd percentiles of the resulting self-calibrating 
PDSI series correspond to C<+4.0> and C<-4.0> (Wells et al. 2004, Eq. 15).

Accepts a hash ref containing:

=over 4

=item * C<K_PRIME> - Array ref of unscaled climatic characteristics per calendar period (from 
L<Meteorology::Palmer/climatic_characteristic_unscaled>).

=item * C<PDSI_SERIES> - Array ref of preliminary unscaled scPDSI values computed using C<K'> and the 
calibrated duration factors / Z-weights.

=back

Returns a hash ref containing:

=over 4

=item * C<K_WET> - Array ref of scaled climatic characteristics for wet moisture departures (C<< d >= 0 >>)

=item * C<K_DRY> - Array ref of scaled climatic characteristics for dry moisture departures (C<< d < 0 >>)

=back

=cut

sub climatic_characteristics {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (climatic_characteristics)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');
    croak("$method - K_PRIME must be an array ref")             unless(ref($args->{K_PRIME}) eq 'ARRAY' && @{ $args->{K_PRIME} } > 0);
    croak("$method - PDSI_SERIES must be an array ref")         unless (ref($args->{PDSI_SERIES}) eq 'ARRAY' && @{ $args->{PDSI_SERIES} } >= 2);

    my $k_prime  = $args->{K_PRIME};
    my $series   = $args->{PDSI_SERIES};
    my $pdl_mode = (blessed($k_prime->[0]) && $k_prime->[0]->isa('PDL')) ? 1 : 0;
    my $eps      = 1e-6;

    if ($pdl_mode) {

        eval {
            require PDL;
            1;
        } or croak("$method - In PDL mode, but the PDL module cannot be loaded");

        my $ac   = Array::Compare->new();
        my @dims = $k_prime->[0]->dims;

        foreach my $p (0 .. $#$k_prime) {
            croak("$method - K_PRIME element $p is not a PDL object")     unless(blessed($k_prime->[$p]) && $k_prime->[$p]->isa('PDL'));
            my @d = $k_prime->[$p]->dims;
            croak("$method - K_PRIME element $p dimensions do not match") unless($ac->compare(\@dims, \@d));
        }

        foreach my $t (0 .. $#$series) {
            croak("$method - PDSI_SERIES element $t is not a PDL object")             unless(blessed($series->[$t]) && $series->[$t]->isa('PDL'));
            my @d = $series->[$t]->dims;
            croak("$method - PDSI_SERIES element $t dimensions do not match K_PRIME") unless($ac->compare(\@dims, \@d));
        }

        my $cube = PDL::cat(@$series)->mv(scalar(@dims), 0); # (nt, dims...)
        my ($p02, $p98) = _pdl_percentiles_dim0($cube, [0.02, 0.98]);

        my $wet_s = 4.0 / ($p98->lclip($eps));
        my $dry_s = -4.0 / ($p02->hclip(-$eps));

        my $bad = !($p98->isfinite & $p02->isfinite & ($p98 > $eps) & ($p02 < -$eps));
        my $nan = PDL->pdl('nan');

        my (@k_wet, @k_dry);

        foreach my $kp (@$k_prime) {
            my $kw = $kp * $wet_s;
            my $kd = $kp * $dry_s;
            my $b  = $bad | !$kp->isfinite;

            if ($b->any) {
                $kw->where($b) .= $nan;
                $kd->where($b) .= $nan;
            }

            push(@k_wet,$kw);
            push(@k_dry,$kd);
        }

        return {
            K_WET => \@k_wet,
            K_DRY => \@k_dry,
        };

    }
    else {  # SCALAR MODE

        foreach my $p (0 .. $#$k_prime) {
            croak("$method - K_PRIME element $p must be numeric") unless(defined($k_prime->[$p]) && looks_like_number($k_prime->[$p]));
        }

        my @valid;

        foreach my $t (0 .. $#$series) {
            my $v = $series->[$t];
            croak("$method - PDSI_SERIES element $t must be numeric") unless(defined($v) && looks_like_number($v));
            if($v == $v && abs($v) != 9**9**9) { push(@valid,$v); }
        }

        if (@valid < 2) {
            my $NAN = 0 + 'NaN';

            return {
                K_WET => [ map { $NAN } @$k_prime ],
                K_DRY => [ map { $NAN } @$k_prime ],
            };

        }

        my @sorted = sort { $a <=> $b } @valid;
        my $p02    = _scalar_percentile(\@sorted, 0.02);
        my $p98    = _scalar_percentile(\@sorted, 0.98);

        if ($p98 <= $eps || $p02 >= -$eps) {
            my $NAN = 0 + 'NaN';

            return {
                K_WET => [ map { $NAN } @$k_prime ],
                K_DRY => [ map { $NAN } @$k_prime ],
            };

        }

        my $wet_s = 4.0 / $p98;
        my $dry_s = -4.0 / $p02;

        return {
            K_WET => [ map { $_ * $wet_s } @$k_prime ],
            K_DRY => [ map { $_ * $dry_s } @$k_prime ],
        };

    }

}

=head2 calibrate

    my $cal = $sc->calibrate({
        MOISTURE_DEPARTURE => \@d_history,
        PERIOD_INDICES     => \@period_idx_history,
        K_PRIME            => \@k_prime_by_period,
    });

Runs the entire Wells et al. (2004) self-calibration parameter generation workflow in one call:

=over 4

=item 1. Forms the unscaled anomaly series C<Z'[t] = d[t] * K'[period(t)]>.

=item 2. Calls L</duration_factors> to obtain C<DURATION_FACTOR_WET>, C<DURATION_FACTOR_DRY>, 
C<Z_WEIGHT_WET>, and C<Z_WEIGHT_DRY>.

=item 3. Runs a preliminary unscaled scPDSI historical series using L<Meteorology::Palmer/accountings> and 
L<Meteorology::Palmer/backtrack> with C<K'> and the calibrated duration factors/Z-weights.

=item 4. Calls L</climatic_characteristics> to scale C<K'> into C<K_WET> and C<K_DRY>.

=back

Accepts a hash ref containing:

=over 4

=item * C<MOISTURE_DEPARTURE> - Array ref of historical moisture departures in B<inches> (scalars or PDL objects).

=item * C<PERIOD_INDICES> - Array ref of zero-based calendar period indices corresponding to each step in 
C<MOISTURE_DEPARTURE> (e.g., period 0 is Week-1, or January, or the first pentad of a calendar year).

=item * C<K_PRIME> - Array ref of unscaled climatic characteristics (one per calendar period).

=item * C<INDEX> - Optional target Palmer index series used in Step 3 (can be PDSI for the original backtracked 
Palmer index, PMDI for the probability weighted index (Heddinghaus and Sabol 1991), PHDI for the hydrological index). 
Default is PDSI.

=back

Returns a hash ref containing C<DURATION_FACTOR_WET>, C<DURATION_FACTOR_DRY>, C<Z_WEIGHT_WET>, 
C<Z_WEIGHT_DRY>, C<K_WET>, and C<K_DRY>.

=cut

sub calibrate {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (calibrate)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');

    foreach my $req (qw(MOISTURE_DEPARTURE PERIOD_INDICES K_PRIME)) {
        croak("$method - $req parameter must be a non-empty array ref") unless(ref($args->{$req}) eq 'ARRAY' && @{ $args->{$req} } > 0);
    }

    my $index_type = defined($args->{INDEX}) ? uc($args->{INDEX}) : 'PDSI';
    croak("$method - INDEX must be PDSI, PMDI, or PHDI") unless($index_type =~ /^(?:PDSI|PMDI|PHDI)\z/);

    my $d_hist   = $args->{MOISTURE_DEPARTURE};
    my $p_idx    = $args->{PERIOD_INDICES};
    my $k_prime  = $args->{K_PRIME};
    my $nt       = scalar(@$d_hist);
    my $n_period = scalar(@$k_prime);

    croak("$method - PERIOD_INDICES length must match MOISTURE_DEPARTURE length ($nt)") unless(scalar(@$p_idx) == $nt);
    my $pdl_mode = (blessed($d_hist->[0]) && $d_hist->[0]->isa('PDL')) ? 1 : 0;

    # --- Step 1: Unscaled Z' series ---

    my @z_prime;

    foreach my $t (0 .. $nt - 1) {
        my $p = $p_idx->[$t];
        croak("$method - Invalid period index '$p' at step $t") unless(defined($p) && looks_like_number($p) && $p >= 0 && $p < $n_period);
        push(@z_prime,$d_hist->[$t] * $k_prime->[$p]);
    }

    # --- Step 2: Calibrate duration factors and Z weights ---

    my $df_res = $self->duration_factors({ Z_SERIES => \@z_prime });

    # --- Step 3: Preliminary scPDSI series with K = K' and calibrated duration factors / Z weights ---

    my $dummy_awc = $pdl_mode ? ($d_hist->[0]->zeros + 4.0) : 4.0;

    my $palmer    = Meteorology::Palmer->new({
        AWC       => $dummy_awc,
        TIMESCALE => $self->{TIMESCALE},
    });

    my ($x1, $x2, $x3, $uaccum);

    if ($pdl_mode) {
        $x1     = $d_hist->[0]->zeros;
        $x2     = $d_hist->[0]->zeros;
        $x3     = $d_hist->[0]->zeros;
        $uaccum = $d_hist->[0]->zeros;
    }
    else {
        ($x1, $x2, $x3, $uaccum) = (0.0, 0.0, 0.0, 0.0);
    }

    my @steps;

    foreach my $t (0 .. $nt - 1) {

        my $idx = $palmer->accountings({
            Z_INDEX             => $z_prime[$t],
            PREV_X1             => $x1,
            PREV_X2             => $x2,
            PREV_X3             => $x3,
            PREV_UACCUM         => $uaccum,
            DURATION_FACTOR_WET => $df_res->{DURATION_FACTOR_WET},
            DURATION_FACTOR_DRY => $df_res->{DURATION_FACTOR_DRY},
            Z_WEIGHT_WET        => $df_res->{Z_WEIGHT_WET},
            Z_WEIGHT_DRY        => $df_res->{Z_WEIGHT_DRY},
        });

        ($x1, $x2, $x3, $uaccum) = @{$idx}{qw(X1 X2 X3 UACCUM)};
        push(@steps,$idx);
    }

    my $prelim_series =
        $index_type eq 'PDSI' ? $palmer->backtrack(\@steps)
      : $index_type eq 'PMDI' ? [ map { $_->{PMDI} } @steps ]
      :                         [ map { $_->{PHDI} } @steps ]; # PHDI

    # --- Step 4: Scale K_WET and K_DRY ---

    my $k_res = $self->climatic_characteristics({
        K_PRIME     => $k_prime,
        PDSI_SERIES => $prelim_series,
    });

    return {
        DURATION_FACTOR_WET => $df_res->{DURATION_FACTOR_WET},
        DURATION_FACTOR_DRY => $df_res->{DURATION_FACTOR_DRY},
        Z_WEIGHT_WET        => $df_res->{Z_WEIGHT_WET},
        Z_WEIGHT_DRY        => $df_res->{Z_WEIGHT_DRY},
        K_WET               => $k_res->{K_WET},
        K_DRY               => $k_res->{K_DRY},
    };

}

# =========================================================================
# Shared Quantile Helpers
# =========================================================================

sub _scalar_percentile {
    my ($sorted_ref, $q) = @_;
    my $n = scalar(@$sorted_ref);
    return $sorted_ref->[0] if $n == 1;
    my $pos = $q * ($n - 1);
    my $lo  = int($pos);
    my $hi  = $lo + 1 < $n ? $lo + 1 : $n - 1;
    my $w   = $pos - $lo;
    return $sorted_ref->[$lo] * (1.0 - $w) + $sorted_ref->[$hi] * $w;
}

# Compute quantiles along dimension 0 of a PDL ndarray (n_samples, spatial_dims...), ignoring NaNs

sub _pdl_percentiles_dim0 {
    my ($cube, $probs) = @_;
    my @dims   = $cube->dims;
    my $n_samp = $dims[0];
    my @sp     = @dims[1 .. $#dims];
    my $n_pts  = 1;
    $n_pts *= $_ for @sp;

    # Flatten spatial dims to (n_samp, n_pts) so index1d works for 1D, 2D, and 3D+ grids
    my $flat   = $cube->reshape($n_samp, $n_pts);
    my $fin    = $flat->isfinite;
    my $cnt    = $fin->long->sumover;
    my $clean  = $flat->copy;
    $clean->where(!$fin) .= PDL->pdl('inf');

    my $sorted = $clean->qsort;
    my $nan    = PDL->pdl('nan');
    my $bad    = ($cnt < 2);

    my @out;
    for my $q (@$probs) {
        my $pos  = $q * ($cnt - 1)->double->lclip(0.0);
        my $lo   = $pos->floor->long;
        my $hi   = ($lo + 1)->hclip($n_samp - 1);
        my $w    = $pos - $lo->double;

        my $v_lo = $sorted->index1d($lo->dummy(0))->slice('(0)');
        my $v_hi = $sorted->index1d($hi->dummy(0))->slice('(0)');
        my $res  = $v_lo * (1.0 - $w) + $v_hi * $w;
        $res->where($bad) .= $nan if ($bad->any);
        push @out, (@sp ? $res->reshape(@sp) : $res);
    }

    return @out;
}

=head1 SEE ALSO

=over 4

=item * L<Meteorology::Palmer>

=item * L<PDL>

=back

=head1 REFERENCES

=over 4

=item * Heddinghaus, T. R., and P. Sabol, 1991: A review of the Palmer Drought Severity Index and where do we go from here? I<Proc. 7th Conf. on Applied Climatology>, Amer. Meteor. Soc., 242-246.

=item * Palmer, Wayne C., 1965: Meteorological Drought. U.S. Weather Bureau, Research Paper No. 45.

=item * Wells, N., S. Goddard, and M. J. Hayes, 2004: A Self-Calibrating Palmer Drought Severity Index. I<J. Climate>, 17, 2335-2351.

=back

=head1 AUTHOR

Adam Allgood, NOAA/NWS/NCEP/Weather Prediction Center

=head1 LICENSE

As a work of the United States Government, this project is in the
public domain within the United States.

Additionally, we waive copyright and related rights in the work
worldwide through the CC0 1.0 Universal public domain dedication.

=head2 CC0 1.0 Universal Summary

This is a human-readable summary of the L<Legal Code (read the full text)|https://creativecommons.org/publicdomain/zero/1.0/legalcode>.

=head3 No Copyright

The person who associated a work with this deed has dedicated the work to
the public domain by waiving all of his or her rights to the work worldwide
under copyright law, including all related and neighboring rights, to the
extent allowed by law.

You can copy, modify, distribute and perform the work, even for commercial
purposes, all without asking permission.

=head3 Other Information

In no way are the patent or trademark rights of any person affected by CC0,
nor are the rights that other persons may have in the work or in how the
work is used, such as publicity or privacy rights.

Unless expressly stated otherwise, the person who associated a work with
this deed makes no warranties about the work, and disclaims liability for
all uses of the work, to the fullest extent permitted by applicable law.
When using or citing the work, you should not imply endorsement by the
author or the affirmer.

=cut

1;

__END__
