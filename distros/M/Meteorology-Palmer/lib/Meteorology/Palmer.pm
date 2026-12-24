package Meteorology::Palmer;

use 5.008001;
use strict;
use warnings;

use Array::Compare;
use Carp qw(carp croak);
use Scalar::Util qw(blessed looks_like_number reftype);

our $VERSION = "0.01";

=pod

=head1 NAME

Meteorology::Palmer - Calculate Palmer Drought Severity Indices

=head1 SYNOPSIS

    use Meteorology::Palmer;

    my $palmer = Meteorology::Palmer->new({
        AWC       => $awc,        # Scalar value or a PDL ndarray (in inches)
        TIMESCALE => 'week',      # 'pentad', 'week', or 'month'
    });

Operational workflow for a single time step (assuming climatologies and coefficients were already 
calculated and available):

    # 1. Advance the two-layer soil water balance model (all inputs in inches)
    
    my $wb = $palmer->water_balance({
        PET      => $pet,
        PRECIP   => $precip,
        SM_UPPER => $prev_sm_upper,
        SM_LOWER => $prev_sm_lower,
    });

    # 2. Compute the moisture departure from the observed and CAFEC precipitation
    my $dep = $palmer->moisture_departure({
        PRECIP => $precip,
        PET    => $pet,
        PR     => $wb->{PR},
        PRO    => $wb->{PRO},
        PL     => $wb->{PL},
        ALPHA  => $cafec->{ALPHA},
        BETA   => $cafec->{BETA},
        GAMMA  => $cafec->{GAMMA},
        DELTA  => $cafec->{DELTA},
    });

    # 3. Compute the Palmer Z-index
    my $z = $palmer->z_index({
        MOISTURE_DEPARTURE => $dep->{MOISTURE_DEPARTURE},
        K                  => $K_period,
    });

    # 4. Update real-time Palmer drought accountings (PMDI, PHDI, preliminary PDSI)
    my $idx = $palmer->accountings({
        Z_INDEX     => $z,
        PREV_X1     => $prev_x1,
        PREV_X2     => $prev_x2,
        PREV_X3     => $prev_x3,
        PREV_UACCUM => $prev_uaccum,
    });

Multi-pass workflow building historical records for climatology and coefficient computations 
used in the Palmer algorithm:

    # Initialize soil moisture layers at full capacity
    my $caps     = $palmer->soil_layer_capacities();
    my $sm_upper = $caps->{SM_UPPER_CAPACITY};
    my $sm_lower = $caps->{SM_LOWER_CAPACITY};

    # Pass 1: Run the water balance across the historical record and accumulate
    # period sums/means (e.g., 12 months, 52/53 weeks, or 73 pentads)
    my @wb_history;
    foreach my $step (@historical_inputs) {
        my $wb = $palmer->water_balance({
            PET      => $step->{PET},
            PRECIP   => $step->{PRECIP},
            SM_UPPER => $sm_upper,
            SM_LOWER => $sm_lower,
        });
        $sm_upper = $wb->{SM_UPPER};
        $sm_lower = $wb->{SM_LOWER};
        push(@wb_history, $wb);
    }
    # ... average PRECIP, ET, PET, R, PR, RO, PRO, L, PL by calendar period ...

    # Pass 2: Compute CAFEC coefficients per period and moisture departures (d)
    my @cafec_by_period;
    foreach my $p (0 .. $#period_climos) {
        $cafec_by_period[$p] = $palmer->cafec_coefficients($period_climos[$p]);
    }

    my @d_history;
    for my $i (0 .. $#historical_inputs) {
        my $p   = $historical_inputs[$i]{PERIOD_IDX};
        my $wb  = $wb_history[$i];
        my $dep = $palmer->moisture_departure({
            PRECIP => $historical_inputs[$i]{PRECIP},
            PET    => $historical_inputs[$i]{PET},
            PR     => $wb->{PR},
            PRO    => $wb->{PRO},
            PL     => $wb->{PL},
            %{ $cafec_by_period[$p] },
        });
        push(@d_history, $dep->{MOISTURE_DEPARTURE});
    }
    # ... compute mean of abs(d) by calendar period as ABS_MOISTURE_DEPARTURE ...

    # Pass 3: Compute K' per period, then scale K across the annual cycle
    foreach my $p (0 .. $#period_climos) {
        $period_climos[$p]{K_PRIME} = $palmer->climatic_characteristic_unscaled(
            $period_climos[$p]
        );
    }
    my $K_list = $palmer->climatic_characteristic(\@period_climos);

    # Pass 4 (Optional): Compute historical Z-index, accountings, and backtracked PDSI
    my ($x1, $x2, $x3, $uaccum) = (0, 0, 0, 0); # (or zero PDL grids in PDL mode)
    my @acct_history;
    foreach my $i (0 .. $#d_history) {
        my $p = $historical_inputs[$i]{PERIOD_IDX};
        my $z = $palmer->z_index({
            MOISTURE_DEPARTURE => $d_history[$i],
            K                  => $K_list->[$p],
        });
        my $idx = $palmer->accountings({
            Z_INDEX     => $z,
            PREV_X1     => $x1,
            PREV_X2     => $x2,
            PREV_X3     => $x3,
            PREV_UACCUM => $uaccum,
        });
        ($x1, $x2, $x3, $uaccum) = @{$idx}{qw(X1 X2 X3 UACCUM)};
        push(@acct_history, $idx);
    }

Backtracking the historical accountings record to finalize PDSI values (original Palmer 1965 methodology):

    my $backtracked_pdsi = $palmer->backtrack(\@acct_history);

=head1 DESCRIPTION

C<Meteorology::Palmer> provides a full Perl implementation of the Palmer Drought Severity Index (PDSI), 
including several common modifications to the original algorithm used in various applications. Originally 
developed by Wayne Palmer (1965), the PDSI is a standardized index based on a simple 2-layer soil moisture 
model intended to identify and track periods of protracted dryness or wetness. Methods in this module allow 
users to step through each component of the algorithm individually, which can be useful for computing the 
water balance and scaling climatologies required by the various equations.

The following Palmer indices are supported:

=over 4

=item * Z-Index - the Palmer Moisture Anomaly Index, which is the standardized moisture departure from 
climatological expectations in a given time period and the foundation of other Palmer indices

=item * PDSI - the original algorithm that uses temporal backtracking to identify the beginning of a spell 
once it has become established

=item * PMDI - the modified Palmer Drought Index deployed in NWS operations that uses a weighted average of 
competing spells instead of backtracking when a new spell has not yet been established

=item * PHDI - the hydrological Palmer Drought Index, which tracks the established spell exclusively with no 
backtracking, or the dominant incipient index if no established spell is active

=item * SC-PDSI - the "self-calibrating" Palmer Index (Wells et al. 2004), which replaces empirically 
derived constants in the scaling factor and duration factor components with dynamically calculated and 
location-specific values, is available in the separate package L<Meteorology::Palmer::SelfCalibrating>

=back

The original Palmer Index was designed to work with monthly temperature and precipitation data. By adjusting 
the duration factors and scaling coefficients in the Palmer equations, PDSI calculations on pentad (5-day) 
and weekly (7-day) time scales are also supported. See (Heddinghaus and Sabol 1991) and (Rhee and Carbone 2007) 
for more information.

This module can work with two data types:

=over 4

=item * Scalar values to calculate the Palmer Index at a single location

=item * L<PDL> ndarray objects to calculate the Palmer Index at multiple locations

=back

The object constructor automatically detects which input type the caller is using by analyzing the C<AWC> (available 
soil water capacity) argument. All PDL arguments used in each method must have the exact same spatial dimensions 
as the C<AWC> input parameter. The PDL module is not required to be installed on your system if you are only using the 
scalar mode.

All dimensional quantities (C<AWC>, soil moisture capacities and contents, potential evapotranspiration, 
precipitation, water balance fluxes, and moisture departures) must be provided in units of B<inches>, and 
all dimensional outputs are returned in B<inches>.

=head1 INCLUDED MODULES

The following modules are included with this distribution.

=over 4

=item * L<Meteorology::Palmer>

Computes the Palmer two-layer soil water balance model, CAFEC coefficients, unscaled climatic coefficient (K'), the 
original scaling equation for the climatic coefficient (K), moisture departure, Z-index, spell accountings, retroactive 
backtracking for the PDSI, and the PMDI and PHDI variant indices.

=item * L<Meteorology::Palmer::SelfCalibrating>

Sets up the self-calibrating Palmer (scPDSI) coefficients and parameters based on Wells et al. 2004.

=item * L<Meteorology::CMI>

Computes the weekly Crop Moisture Index (CMI) based on Palmer 1968.

=back

=head1 METHODS

=head2 new

    my $palmer = Meteorology::Palmer->new({
        AWC       => $awc,
        TIMESCALE => 'week',
    });

Returns a C<Meteorology::Palmer> object to the calling program, with the total soil available water capacity at 
the location(s) to be used in Palmer calculations and the time scale for Palmer calculations set via supplied 
arguments. The constructor accepts a L<hash ref|https://perldoc.perl.org/perlref> argument with two required 
parameters:

=over 4

=item * C<AWC> - the total available water capacity of the soil column in B<inches>. Can be a positive numeric 
scalar for a single location, or a L<PDL> ndarray object of positive numeric scalars (missing or C<NaN> values 
are preserved) for multiple locations. This argument determines whether the object operates in scalar or PDL mode.

=item * C<TIMESCALE> - time step of the Palmer calculation, which affects the duration factors: C<month>, C<week>, 
or C<pentad> are supported.

=back

=cut

sub new {
    my $class  = shift;
    my $method = "${class} (new)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless (ref($args) && reftype($args) eq 'HASH');

    # Validate that all of the required parameters are defined
    croak("$method - AWC parameter is undefined")       unless (defined($args->{AWC}));
    croak("$method - TIMESCALE parameter is undefined") unless (defined($args->{TIMESCALE}));

    # Validate TIMESCALE parameter
    croak("$method - TIMESCALE parameter is invalid")   unless ($args->{TIMESCALE} =~ /^(week|month|pentad)$/);

    # Set duration factor and spell ending threshold coefficient based on TIMESCALE
    my ($df, $zewt) = 
        $args->{TIMESCALE} eq 'month' ? (0.897, -2.691)
      : $args->{TIMESCALE} eq 'week'  ? (0.975, -2.925)
      :                                 (0.982, -2.946);  # Pentad

    # Build the constructor object and determine scalar or PDL mode
    my $self = {
        TIMESCALE => $args->{TIMESCALE},
        DF        => $df,
        ZEWT      => $zewt,
        PDL_MODE  => 0,
    };

    # --- PDL Mode ---

    if (blessed($args->{AWC}) && $args->{AWC}->isa('PDL')) {
        $self->{PDL_MODE} = 1;

        eval {
            require PDL;
            1;
        } or croak("$method - In PDL mode, but the PDL module cannot be loaded");

        my $awc = $args->{AWC}->copy;

        # Make sure AWC values are positive
        my $awc_good = $awc->where($awc->isfinite);
        croak("$method - No good AWC values were found")   unless($awc_good->nelem > 0);
        croak("$method - AWC values must all be positive") unless($awc_good->min > 0);

        # Split AWC into upper (max 1.0 in) and lower (remainder, min 0.1 in) soil layers
        my $upper = $awc->hclip(1.0)->lclip(0.1);
        my $lower = ($awc - 1.0)->lclip(0.1);

        # Preserve NaN or missing values from input AWC so all subsequent calculations are also NaN
        my $bad_mask = !$awc->isfinite;
        if ($bad_mask->any) {
            my $nan = PDL->pdl('nan');
            $upper->where($bad_mask) .= $nan;
            $lower->where($bad_mask) .= $nan;
        }

        $self->{AWC}               = $awc;
        $self->{SM_UPPER_CAPACITY} = $upper;
        $self->{SM_LOWER_CAPACITY} = $lower;
        $self->{DIMS}              = [ $awc->dims ];
    }

    # --- Scalar Mode ---

    else {
        my $awc = $args->{AWC};
        croak("$method - AWC value must be numeric and positive") unless(looks_like_number($awc) && $awc > 0);
        my ($upper, $lower);

        if ($awc >= 1.0) {
            $upper = 1.0;
            $lower = $awc - 1.0;
            if($lower < 0.1) { $lower = 0.1; }
        }
        elsif ($awc > 0.1) {
            $upper = $awc;
            $lower = 0.1;
        }
        else {
            $upper = 0.1;
            $lower = 0.1;
        }

        $self->{AWC}               = $awc;
        $self->{SM_UPPER_CAPACITY} = $upper;
        $self->{SM_LOWER_CAPACITY} = $lower;
    }

    bless($self, $class);
    return $self;
}

=head2 soil_layer_capacities

    my $sm_capacities = $palmer->soil_layer_capacities();

Returns a hash ref containing:

=over 4

=item * C<SM_UPPER_CAPACITY> - The total water holding capacity of the topsoil layer (in inches)

=item * C<SM_LOWER_CAPACITY> - The total water holding capacity of the underlying soil layer (in inches)

=back

The returned values in the hash ref are scalars or PDL objects depending on the type of C<AWC> passed 
to C<new>.

=cut

sub soil_layer_capacities {
    my $self       = shift;
    my $capacities = {
        SM_UPPER_CAPACITY => $self->{PDL_MODE} ? $self->{SM_UPPER_CAPACITY}->copy : $self->{SM_UPPER_CAPACITY},
        SM_LOWER_CAPACITY => $self->{PDL_MODE} ? $self->{SM_LOWER_CAPACITY}->copy : $self->{SM_LOWER_CAPACITY},
    };        

    return $capacities;
}

=head2 water_balance

    my $wb = $palmer->water_balance({
        PET      => $pet,
        PRECIP   => $precip,
        SM_UPPER => $prev_sm_upper,
        SM_LOWER => $prev_sm_lower,
    });

Advances the Palmer two-layer soil moisture water balance model for one time step. Accepts a hash ref 
containing the following variables in B<inches> (either scalars or PDL depending on the mode):

=over 4

=item * C<PET> - potential evapotranspiration

=item * C<PRECIP> - accumulated precipitation during the time period

=item * C<SM_UPPER> - the initial soil moisture content of the topsoil layer

=item * C<SM_LOWER> - the initial soil moisture content of the underlying soil layer

=back

The method returns a new hash ref containing these variables:

=over 4

=item * C<ET> - Evapotranspiration

=item * C<PL> - Potential loss

=item * C<L> - Loss

=item * C<PR> - Potential recharge

=item * C<R> - Recharge

=item * C<PRO> - Potential runoff

=item * C<RO> - Runoff

=item * C<SM_UPPER> - The resulting topsoil moisture content

=item * C<SM_LOWER> - The resulting underlying soil moisture content

=back

=cut

sub water_balance {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (water_balance)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');

    foreach my $key (qw(PET PRECIP SM_UPPER SM_LOWER)) {
        croak("$method - $key parameter is undefined") unless(defined($args->{$key}));
    }

    my $cap_u   = $self->{SM_UPPER_CAPACITY};
    my $cap_l   = $self->{SM_LOWER_CAPACITY};
    my $cap_tot = $cap_u + $cap_l;

    if ($self->{PDL_MODE}) {

        # --- Validate parameters ---

        my $ac = Array::Compare->new();

        foreach my $key (qw(PET PRECIP SM_UPPER SM_LOWER)) {
            croak("$method - In PDL mode, but $key is not a PDL object") unless(blessed($args->{$key}) && $args->{$key}->isa('PDL'));
            my @dims = $args->{$key}->dims;
            croak("$method - $key dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
        }

        # --- Make sure soil moisture and moisture fluxes are in bounds ---

        my $pet    = $args->{PET}->lclip(0);
        my $precip = $args->{PRECIP}->lclip(0);
        my $sm_u   = $args->{SM_UPPER}->hclip($cap_u)->lclip(0);
        my $sm_l   = $args->{SM_LOWER}->hclip($cap_l)->lclip(0);

        # --- Calculate the potential quantities ---

        my $pr       = $cap_tot - ($sm_u + $sm_l);
        my $pro      = $cap_tot - $pr;
        my $pl_upper = $pet->copy;
        my $m_plu    = $pl_upper > $sm_u;
        $pl_upper->where($m_plu) .= $sm_u->where($m_plu);
        my $pl_lower = $sm_l * ($pet - $pl_upper) / $cap_tot;
        my $m_pll    = $pl_lower > $sm_l;
        $pl_lower->where($m_pll) .= $sm_l->where($m_pll);
        my $pl       = $pl_upper + $pl_lower;

        my $surplus = $precip - $pet;
        my $is_surp = $surplus >= 0.0;
        my $is_def  = !$is_surp;

        # --- Calculate the "actual" quantities ---

        my $et       = $pet->zeros;
        my $l        = $pet->zeros;
        my $r        = $pet->zeros;
        my $ro       = $pet->zeros;
        my $sm_u_fin = $sm_u->copy;
        my $sm_l_fin = $sm_l->copy;

        # Surplus conditions (precip >= pet)
        if ($is_surp->any) {
            my $avail_u = $cap_u - $sm_u;
            my $r_upper = $surplus->copy;
            my $m_ru    = $r_upper > $avail_u;
            $r_upper->where($m_ru) .= $avail_u->where($m_ru);

            my $avail_l = $cap_l - $sm_l;
            my $r_lower = $surplus - $r_upper;
            my $m_rl    = $r_lower > $avail_l;
            $r_lower->where($m_rl) .= $avail_l->where($m_rl);

            my $r_tot  = $r_upper + $r_lower;
            my $ro_tot = ($surplus - $r_tot)->lclip(0.0);

            $et->where($is_surp)       .= $pet->where($is_surp);
            $r->where($is_surp)        .= $r_tot->where($is_surp);
            $ro->where($is_surp)       .= $ro_tot->where($is_surp);
            $sm_u_fin->where($is_surp) .= ($sm_u + $r_upper)->hclip($cap_u)->where($is_surp);
            $sm_l_fin->where($is_surp) .= ($sm_l + $r_lower)->hclip($cap_l)->where($is_surp);
        }

        # Deficit conditions (precip < pet)
        if ($is_def->any) {
            my $deficit = abs($surplus);
            my $l_upper = $deficit->copy;
            my $m_lu    = $l_upper > $sm_u;
            $l_upper->where($m_lu) .= $sm_u->where($m_lu);

            my $l_lower = $sm_l * ($deficit - $l_upper) / $cap_tot;
            my $m_ll    = $l_lower > $sm_l;
            $l_lower->where($m_ll) .= $sm_l->where($m_ll);

            my $l_tot = $l_upper + $l_lower;

            $l->where($is_def)        .= $l_tot->where($is_def);
            $et->where($is_def)       .= ($precip + $l_tot)->where($is_def);
            $sm_u_fin->where($is_def) .= ($sm_u - $l_upper)->lclip(0.0)->where($is_def);
            $sm_l_fin->where($is_def) .= ($sm_l - $l_lower)->lclip(0.0)->where($is_def);
        }

        # Propagate bad/missing inputs cleanly
        my $bad = !($pet->isfinite & $precip->isfinite & $sm_u->isfinite & $sm_l->isfinite & $cap_tot->isfinite);
        if ($bad->any) {
            my $nan = PDL->pdl('nan');
            for my $arr ($et, $pl, $l, $pr, $r, $pro, $ro, $sm_u_fin, $sm_l_fin) {
                $arr->where($bad) .= $nan;
            }
        }

        my $results = {
            ET       => $et,
            PL       => $pl,
            L        => $l,
            PR       => $pr,
            R        => $r,
            PRO      => $pro,
            RO       => $ro,
            SM_UPPER => $sm_u_fin,
            SM_LOWER => $sm_l_fin,
        };

        return $results;
    }
    else {

        # --- Validate parameters ---

        my $is_nan = 0;

        foreach my $key (qw(PET PRECIP SM_UPPER SM_LOWER)) {
            croak("$method - $key parameter must be numeric") unless(looks_like_number($args->{$key}));
            if($args->{$key} != $args->{$key} || abs($args->{$key}) == 9**9**9) { $is_nan = 1; }
        }

        if($is_nan) {
            my $NAN    = 0 + 'NaN';
            my $result = { map{ $_ => $NAN } qw(ET PL L PR R PRO RO SM_UPPER SM_LOWER) };
            return $result;
        }

        # --- Make sure soil moisture and moisture fluxes are in bounds ---

        my $pet    = $args->{PET};
        my $precip = $args->{PRECIP};
        my $sm_u   = $args->{SM_UPPER};
        my $sm_l   = $args->{SM_LOWER};
        if($pet < 0)       { $pet    = 0;      }
        if($precip < 0)    { $precip = 0;      }
        if($sm_u > $cap_u) { $sm_u   = $cap_u; }
        if($sm_u < 0)      { $sm_u   = 0;      }
        if($sm_l > $cap_l) { $sm_l   = $cap_l; }
        if($sm_l < 0)      { $sm_l   = 0;      }

        # --- Calculate the potential quantities ---

        my $pr       = $cap_tot - ($sm_u + $sm_l);
        my $pro      = $cap_tot - $pr;
        my $pl_upper = $pet <= $sm_u ? $pet : $sm_u;
        my $pl_lower = $sm_l * ($pet - $pl_upper) / $cap_tot;
        if($pl_lower > $sm_l) { $pl_lower    = $sm_l; }
        my $pl       = $pl_upper + $pl_lower;

        # --- Calculate the "actual" quantities ---

        my ($et, $l, $r, $ro, $sm_u_fin, $sm_l_fin);
        my $surplus = $precip - $pet;

        # Surplus conditions (precip >= pet)
        if ($surplus >= 0.0) {
            $et       = $pet;
            $l        = 0.0;
            my $r_u   = $surplus <= ($cap_u - $sm_u) ? $surplus : ($cap_u - $sm_u);
            my $r_l   = ($surplus - $r_u) <= ($cap_l - $sm_l) ? ($surplus - $r_u) : ($cap_l - $sm_l);
            $r        = $r_u + $r_l;
            $ro       = ($surplus - $r) > 0.0 ? ($surplus - $r) : 0.0;
            $sm_u_fin = $sm_u + $r_u;
            $sm_l_fin = $sm_l + $r_l;
            if($sm_u_fin > $cap_u)  { $sm_u_fin = $cap_u; }
            if($sm_l_fin > $cap_l)  { $sm_l_fin = $cap_l; }
        }
        # Deficit conditions (precip < pet)
        else {
            my $deficit = abs($surplus);
            $r          = 0.0;
            $ro         = 0.0;
            my $l_u     = $deficit <= $sm_u ? $deficit : $sm_u;
            my $l_l     = $sm_l * ($deficit - $l_u) / $cap_tot;
            if ($l_l > $sm_l) { $l_l = $sm_l; }
            $l          = $l_u + $l_l;
            $et         = $precip + $l;
            $sm_u_fin   = ($sm_u - $l_u) < 0 ? 0 : ($sm_u - $l_u);
            $sm_l_fin   = ($sm_l - $l_l) < 0 ? 0 : ($sm_l - $l_l);
        }

        my $results =  {
            ET       => $et,
            PL       => $pl,
            L        => $l,
            PR       => $pr,
            R        => $r,
            PRO      => $pro,
            RO       => $ro,
            SM_UPPER => $sm_u_fin,
            SM_LOWER => $sm_l_fin,
        };

        return $results;
    }
}

=head2 cafec_coefficients

    my $cafec = $palmer->cafec_coefficients({
        ET  => $et_climo,  PET => $pet_climo,
        R   => $r_climo,   PR  => $pr_climo,
        RO  => $ro_climo,  PRO => $pro_climo,
        L   => $l_climo,   PL  => $pl_climo,
    });

Calculates and returns the four CAFEC (climatically appropriate for existing conditions) water balance 
coefficients used to compute the CAFEC precipitation amount for a given time step. The coefficients are 
the ratios of the climatology of each water balance parameter and its corresponding potential climatology 
at a given time step. Accepts a hash ref containing the following I<climatological> parameters in B<inches>
(either scalars or PDL objects depending on the mode): C<ET>, C<PET>, C<R>, C<PR>, C<RO>, C<PRO>, C<L>, and C<PL>. 

The method returns the four coefficients in a new hash ref:

=over 4

=item * C<ALPHA> - the coefficient of evapotranspiration

=item * C<BETA> - the coefficient of recharge

=item * C<GAMMA> - the coefficient of runoff

=item * C<DELTA> - the coefficient of loss

=back

=cut

sub cafec_coefficients {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (cafec_coefficients)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless (ref($args) && reftype($args) eq 'HASH');

    my @keys = qw(ET PET R PR RO PRO L PL);
    foreach my $k (@keys) {
        croak("$method - $k parameter is undefined") unless (defined($args->{$k}));
    }

    my @pairs = (
        [ ALPHA => 'ET', 'PET' ],
        [ BETA  => 'R',  'PR'  ],
        [ GAMMA => 'RO', 'PRO' ],
        [ DELTA => 'L',  'PL'  ],
    );

    my %out;
    
    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        foreach my $k (@keys) {
            croak("$method - In PDL mode, but $k is not a PDL object") unless(blessed($args->{$k}) && $args->{$k}->isa('PDL'));
            my @dims = $args->{$k}->dims;
            croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
        }

        foreach my $pair (@pairs) {
            my ($name, $num_k, $den_k) = @$pair;
            my $num     = $args->{$num_k};
            my $den     = $args->{$den_k};
            my $coeff   = $den->zeros;
            my $valid   = ($den != 0) & $den->isfinite & $num->isfinite;
            if ($valid->any) {
                $coeff->where($valid) .= ($num->where($valid) / $den->where($valid))->lclip(0)->hclip(1);
            }
            my $bad     = !($den->isfinite & $num->isfinite);
            $coeff->where($bad) .= PDL->pdl('nan') if ($bad->any);
            $out{$name} = $coeff;
        }
    }
    else {

        foreach my $k (@keys) {
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));
        }

        for my $pair (@pairs) {
            my ($name, $num_k, $den_k) = @$pair;
            my ($num, $den) = ($args->{$num_k}, $args->{$den_k});

            if ($num != $num || $den != $den || abs($num) == 9**9**9 || abs($den) == 9**9**9) {
                $out{$name} = 0 + 'NaN';
                next;
            }

            my $c = ($den == 0) ? 0.0 : ($num / $den);
            $c = 0.0 if ($c < 0.0);
            $c = 1.0 if ($c > 1.0);
            $out{$name} = $c;
        }
    }

    return \%out;
}

=head2 climatic_characteristic_unscaled

    my $k_prime = $palmer->climatic_characteristic_unscaled({
        PET                    => $pet_climo,
        R                      => $r_climo,
        RO                     => $ro_climo,
        PRECIP                 => $precip_climo,
        L                      => $l_climo,
        ABS_MOISTURE_DEPARTURE => $abs_d_climo,
    });

Calculates and returns the unscaled portion of the climatic characteristic (C<K'>) parameter for a 
single time period (e.g., a specific month, week, or pentad) from climatological period means 
(similar to the climatology based C<cafec_coefficients>). The climatic characteristic (K) is used 
to scale the moisture departure term to fit the PDSI [-4, 4] severity scale - which is the Z-index. 
This C<K'> parameter is a component of C<K> that doesn't rely on other time periods of the year.

Accepts a hash ref containing the following I<climatological> parameters in B<inches> 
(either scalars or PDL objects depending on the mode):

=over 4

=item * C<PET> - mean potential evapotranspiration

=item * C<R> - mean soil moisture recharge

=item * C<RO> - mean runoff

=item * C<PRECIP> - mean precipitation

=item * C<L> - mean soil moisture loss

=item * C<ABS_MOISTURE_DEPARTURE> - mean absolute moisture departure (mean of C<abs(d)>)

=back

Returns C<K'> as a scalar or PDL object (matching the type of C<AWC> passed to C<new>), calibrated 
for moisture departures in inches. This unscaled quantity is used directly in self-calibrating PDSI 
calculations or passed across all periods of an annual cycle to L</climatic_characteristic> to obtain 
the original empirically derived Palmer weighting factor C<K>.

=cut

sub climatic_characteristic_unscaled {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (climatic_characteristic_unscaled)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');

    my @keys = qw(PET R RO PRECIP L ABS_MOISTURE_DEPARTURE);

    foreach my $k (@keys) {
        croak("$method - $k parameter is undefined") unless(defined($args->{$k}));
    }

    my $eps = 1e-6;

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        foreach my $k (@keys) {
            croak("$method - In PDL mode, but $k is not a PDL object") unless(blessed($args->{$k}) && $args->{$k}->isa('PDL'));
            my @dims = $args->{$k}->dims;
            croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
        }

        my $pet    = $args->{PET};
        my $r      = $args->{R};
        my $ro     = $args->{RO};
        my $precip = $args->{PRECIP};
        my $l      = $args->{L};
        my $abs_d  = $args->{ABS_MOISTURE_DEPARTURE};

        my $ratio   = ($pet + $r + $ro) / ($precip + $l + $eps);
        my $arg     = (2.8 + $ratio) / ($abs_d + $eps);
        my $k_prime = 0.5 + 1.5 * ($arg->lclip($eps)->log10);

        my $bad = !($pet->isfinite & $r->isfinite & $ro->isfinite & $precip->isfinite & $l->isfinite & $abs_d->isfinite);
        if($bad->any) { $k_prime->where($bad) .= PDL->pdl('nan'); }

        return $k_prime;
    }
    else {
        my $is_nan = 0;

        foreach my $k (@keys) {
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));
            if($args->{$k} != $args->{$k} || abs($args->{$k}) == 9**9**9) { $is_nan = 1; }
        }

        if ($is_nan) {
            my $NAN = 0 + 'NaN';
            return $NAN;
        }

        my $abs_d   = $args->{ABS_MOISTURE_DEPARTURE};
        my $ratio   = ($args->{PET} + $args->{R} + $args->{RO}) / ($args->{PRECIP} + $args->{L} + $eps);
        my $arg     = (2.8 + $ratio) / ($abs_d + $eps);
        if ($arg < $eps) { $arg = $eps; }
        my $k_prime = 0.5 + 1.5 * (log($arg) / log(10));

        return $k_prime;
    }
}

=head2 climatic_characteristic

    my $K_list = $palmer->climatic_characteristic(\@period_climos);

Calculates and returns the original Palmer climatic characteristic weighting factor (C<K>), 
normalized across a complete annual cycle of periods (typically 12 months, 52/53 weeks, or 
73 pentads) using Palmer's empirically derived C<17.67> scaling constant.

Accepts an array ref of hash refs, one per period in the annual cycle, where each hash ref 
contains the following parameters (scalars or PDL objects matching the mode):

=over 4

=item * C<K_PRIME> - the unscaled climatic characteristic for the period, as returned by 
L</climatic_characteristic_unscaled>

=item * C<ABS_MOISTURE_DEPARTURE> - the climatological mean absolute moisture departure 
(mean of C<abs(d)>) for the period, in B<inches>

=back

Returns an array ref of scaled C<K> values (scalars or PDL objects) corresponding to each 
element of the input array ref, ready for use with L</z_index> to compute the scaled moisture 
departure.

=cut

sub climatic_characteristic {
    my $self    = shift;
    my $class   = ref($self);
    my $method  = "${class} (climatic_characteristic)";
    my $periods = shift;
    croak("$method - Argument must be a non-empty array ref of period climatology hash refs") unless(ref($periods) eq 'ARRAY' && @$periods > 0);

    my @req = qw(K_PRIME ABS_MOISTURE_DEPARTURE);
    my $eps = 1e-6;
    my @k_prime;
    my @abs_d;

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        for my $i (0 .. $#$periods) {
            my $p = $periods->[$i];
            croak("$method - Period $i arg must be a hash ref") unless(ref($p) && reftype($p) eq 'HASH');
            foreach my $k (@req) {
                croak("$method - Period $i is missing param $k") unless(defined($p->{$k}));
                croak("$method - Period $i param $k must be a PDL object") unless(blessed($p->{$k}) && $p->{$k}->isa('PDL'));
                my @dims = $p->{$k}->dims;
                croak("$method - Period $i param $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
            }
            push @k_prime, $p->{K_PRIME};
            push @abs_d,   $p->{ABS_MOISTURE_DEPARTURE};
        }

        my $denom = $k_prime[0]->zeros;
        my $bad   = !$k_prime[0]->isfinite;

        for my $i (0 .. $#k_prime) {
            $denom += $abs_d[$i] * $k_prime[$i];
            $bad   |= !($k_prime[$i]->isfinite & $abs_d[$i]->isfinite);
        }

        my $nan = PDL->pdl('nan');
        my @K_list;

        for my $kp (@k_prime) {
            my $K = (17.67 * $kp) / ($denom + $eps);
            if($bad->any) { $K->where($bad) .= $nan; }
            push @K_list, $K;
        }

        return \@K_list;
    }
    else {
        my $is_nan = 0;

        for my $i (0 .. $#$periods) {
            my $p = $periods->[$i];
            croak("$method - Period $i arg must be a hash ref") unless(ref($p) && reftype($p) eq 'HASH');
            foreach my $k (@req) {
                croak("$method - Period $i is missing param $k") unless(defined($p->{$k}));
                croak("$method - Period $i param $k must be numeric") unless(looks_like_number($p->{$k}));
                if($p->{$k} != $p->{$k} || abs($p->{$k}) == 9**9**9) { $is_nan = 1; }
            }
            push @k_prime, $p->{K_PRIME};
            push @abs_d,   $p->{ABS_MOISTURE_DEPARTURE};
        }

        if ($is_nan) {
            my $NAN = 0 + 'NaN';
            return [ map { $NAN } @k_prime ];
        }

        my $denom = 0.0;
        for my $i (0 .. $#k_prime) {
            $denom += $abs_d[$i] * $k_prime[$i];
        }

        return [ map { (17.67 * $_) / ($denom + $eps) } @k_prime ];
    }
}

=head2 moisture_departure

    my $dep = $palmer->moisture_departure({
        PRECIP => $precip,
        PET    => $pet,
        PR     => $wb->{PR},
        PRO    => $wb->{PRO},
        PL     => $wb->{PL},
        ALPHA  => $cafec->{ALPHA},
        BETA   => $cafec->{BETA},
        GAMMA  => $cafec->{GAMMA},
        DELTA  => $cafec->{DELTA},
    });

Computes Climatically Appropriate For Existing Conditions precipitation (C<CAFEC_PRECIP>) for a given time 
period, and the moisture departure C<MOISTURE_DEPARTURE = PRECIP - CAFEC_PRECIP> based on precipitation and 
PET values during that period. All moisture flux inputs are assumed to be provided in B<inches>.

Accepts a hash ref with the following parameters:

=over 4

=item * C<PRECIP> - accumulated precipitation during the period

=item * C<PET> - the potential evapotranspiration during the period

=item * C<PR> - potential recharge (from C<water_balance>)

=item * C<PRO> - potential runoff (from C<water_balance>)

=item * C<PL> - potential loss (from C<water_balance>)

=item * C<ALPHA> - the coefficient of evapotranspiration (climatological parameter, calculated from C<cafec_coefficients>)

=item * C<BETA> - the coefficient of recharge (climatological parameter, calculated from C<cafec_coefficients>)

=item * C<GAMMA> - the coefficient of runoff (climatological parameter, calculated from C<cafec_coefficients>)

=item * C<DELTA> - the coefficient of loss (climatological parameter, calculated from C<cafec_coefficients>)

=back

Returns a hash ref containing the C<CAFEC_PRECIP> and C<MOISTURE_DEPARTURE> parameters in units of inches, in the mode 
(PDL or scalar) defined by C<AWC> in the constructor.

=cut

sub moisture_departure {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (moisture_departure)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');

    my @keys = qw(PRECIP PET PR PRO PL ALPHA BETA GAMMA DELTA);

    foreach my $k (@keys) {
        croak("$method - $k parameter is undefined") unless(defined($args->{$k}));
    }

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        foreach my $k (@keys) {
            croak("$method - In PDL mode, but $k is not a PDL object") unless(blessed($args->{$k}) && $args->{$k}->isa('PDL'));
            my @dims = $args->{$k}->dims;
            croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
        }

    }
    else {

        foreach my $k (@keys) {
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));
        }
    }

    my $cafec_precip = $args->{ALPHA} * $args->{PET}
                     + $args->{BETA}  * $args->{PR}
                     + $args->{GAMMA} * $args->{PRO}
                     - $args->{DELTA} * $args->{PL};
    my $d = $args->{PRECIP} - $cafec_precip;

    return {
        CAFEC_PRECIP       => $cafec_precip,
        MOISTURE_DEPARTURE => $d,
    };

}

=head2 z_index

    # Original Palmer formulation
    my $z = $palmer->z_index({
        MOISTURE_DEPARTURE => $d,
        K                  => $K,
    });

    # Self-calibrating Palmer formulation (separate wet and dry K factors)
    my $z = $palmer->z_index({
        MOISTURE_DEPARTURE => $d,
        K_WET              => $K_wet,
        K_DRY              => $K_dry,
    });

Computes the dimensionless Palmer Moisture Anomaly Index (C<Z = MOISTURE_DEPARTURE * K>), where 
C<MOISTURE_DEPARTURE> is in B<inches>. Accepts a hash ref argument with the following parameters:

=over 4

=item * C<MOISTURE_DEPARTURE> - the moisture departure term (in inches), calculated from L</moisture_departure>

=item * C<K> - the climatic characteristic coefficient. For the original Palmer formulation, this 
parameter can be calculated from L</climatic_characteristic_unscaled> and L</climatic_characteristic>. 
Required unless both C<K_WET> and C<K_DRY> are provided.

=item * C<K_WET> - optional climatic characteristic coefficient applied where C<MOISTURE_DEPARTURE E<gt>= 0> 
(e.g., from L<Meteorology::Palmer::SelfCalibrating>). Must be paired with C<K_DRY>; overrides C<K> if supplied.

=item * C<K_DRY> - optional climatic characteristic coefficient applied where C<MOISTURE_DEPARTURE E<lt> 0> 
(e.g., from L<Meteorology::Palmer::SelfCalibrating>). Must be paired with C<K_WET>; overrides C<K> if supplied.

=back

Returns the Z-Index as either a scalar or PDL object, depending on the mode (C<AWC> input in the 
constructor).

=cut

sub z_index {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (z_index)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref")  unless(ref($args) && reftype($args) eq 'HASH');
    croak("$method - MOISTURE_DEPARTURE parameter is undefined") unless(defined($args->{MOISTURE_DEPARTURE}));

    # --- Determine whether we are using the original Palmer formulation or the self calibrating Palmer ---

    my $has_wet_dry = defined($args->{K_WET}) || defined($args->{K_DRY});

    if ($has_wet_dry) {
        croak("$method - Both K_WET and K_DRY must be defined when either is supplied") unless(defined($args->{K_WET}) && defined($args->{K_DRY}));
    }
    else {
        croak("$method - K parameter (or both K_WET and K_DRY) must be defined") unless (defined($args->{K}));
    }

    my @k_keys = $has_wet_dry ? qw(K_WET K_DRY) : qw(K);

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        croak("$method - In PDL mode, but MOISTURE_DEPARTURE is not a PDL object")   unless(blessed($args->{MOISTURE_DEPARTURE}) && $args->{MOISTURE_DEPARTURE}->isa('PDL'));
        my @d_dims = $args->{MOISTURE_DEPARTURE}->dims;
        croak("$method - MOISTURE_DEPARTURE dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@d_dims));

        my %k_val;

        foreach my $k (@k_keys) {
            if (blessed($args->{$k}) && $args->{$k}->isa('PDL')) {
                my @dims   = $args->{$k}->dims;
                croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
                $k_val{$k} = $args->{$k};
            }
            elsif (looks_like_number($args->{$k})) {
                carp("$method - Scalar $k passed in PDL mode; applying constant value across grid");
                $k_val{$k} = $args->{$k};
            }
            else {
                croak("$method - In PDL mode, $k must be a PDL object or numeric scalar");
            }
        }

        my $d = $args->{MOISTURE_DEPARTURE};
        my $z;

        if ($has_wet_dry) {
            my $is_wet = $d >= 0.0;
            $z = $d * $k_val{K_DRY};
            $z->where($is_wet) .= ($d * $k_val{K_WET})->where($is_wet);

            my $bad = !$d->isfinite;

            for my $k (qw(K_WET K_DRY)) {
                if (blessed($k_val{$k})) {
                    $bad |= !$k_val{$k}->isfinite;
                }
                elsif ($k_val{$k} != $k_val{$k} || abs($k_val{$k}) == 9**9**9) {
                    $bad = $d->ones->byte;
                }
            }

            $z->where($bad) .= PDL->pdl('nan') if ($bad->any);
        }
        else {
            $z = $d * $k_val{K};
        }

        return $z;
    }
    else {
        for my $k ('MOISTURE_DEPARTURE', @k_keys) {
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));
        }

        my $d = $args->{MOISTURE_DEPARTURE};
        if ($has_wet_dry) {
            if ($d != $d || abs($d) == 9**9**9
                || $args->{K_WET} != $args->{K_WET} || abs($args->{K_WET}) == 9**9**9
                || $args->{K_DRY} != $args->{K_DRY} || abs($args->{K_DRY}) == 9**9**9) {
                return 0 + 'NaN';
            }
            return $d >= 0.0 ? ($d * $args->{K_WET}) : ($d * $args->{K_DRY});
        }

        return $d * $args->{K};
    }
}

=head2 accountings

    # Traditional Palmer spell accounting
    my $res = $palmer->accountings({
        Z_INDEX     => $z,
        PREV_X1     => $prev_x1,
        PREV_X2     => $prev_x2,
        PREV_X3     => $prev_x3,
        PREV_UACCUM => $prev_uaccum,
    });

    # Self-calibrating Palmer spell accounting (custom wet/dry persistence & Z weights)
    my $res = $palmer->accountings({
        Z_INDEX             => $z,
        PREV_X1             => $prev_x1,
        PREV_X2             => $prev_x2,
        PREV_X3             => $prev_x3,
        PREV_UACCUM         => $prev_uaccum,
        DURATION_FACTOR_WET => $df_wet,
        DURATION_FACTOR_DRY => $df_dry,
        Z_WEIGHT_WET        => $q_wet,
        Z_WEIGHT_DRY        => $q_dry,
    });

Computes the Palmer spell accounting parameters (X1, X2, and X3), the accumulated effective 
moisture to end an established wet or dry spell, the modified Palmer Drought Index (PMDI), the 
hydrological Palmer Drought Index (PHDI), and the preliminary real-time Palmer Drought Index 
(PDSI) for a given time step. These calculations rely on the current time step's Z-index and 
the Palmer state for the immediately prior time step. Accepts a hash ref containing the 
following parameters for any Palmer methodology:

=over 4

=item * C<Z_INDEX> - The Palmer Moisture Anomaly Index for the current time step

=item * C<PREV_X1> - The severity index for an incipient wet spell calculated at the prior time step

=item * C<PREV_X2> - The severity index for an incipient dry spell calculated at the prior time step

=item * C<PREV_X3> - The severity index for an established spell calculated at the prior time step

=item * C<PREV_UACCUM> - The accumulated effective moisture anomaly needed to end an established spell 
calculated through the prior time step

=back

When using the self-calibrating methodology (Wells et al. 2004, see L<Meteorology::Palmer::SelfCalibrating>) 
up to an additional four parameters are needed:

=over 4

=item * C<DURATION_FACTOR> - Overrides the original Palmer timescale duration factor (C<p>) for both wet and dry 
spells. Automatically derives the spell-ending threshold factor C<ZEWT = -3.0 * DURATION_FACTOR>. Can 
be a scalar or a PDL object.

=item * C<DURATION_FACTOR_WET> - Overrides the original Palmer duration factor for wet spells only (C<X1> and C<X3 E<gt> 0>). 
When supplied it takes precedence over C<DURATION_FACTOR>, but C<DURATION_FACTOR_DRY> must also be supplied.

=item * C<DURATION_FACTOR_DRY> - Overrides the original Palmer duration factor for dry spells only (C<X2> and C<X3 E<lt> 0>). 
When supplied it takes precedence over C<DURATION_FACTOR>, but C<DURATION_FACTOR_WET> must also be supplied.

=item * C<Z_WEIGHT> - Overrides the original Palmer Z-index scaling factor (C<q>, default C<1/3>) for both wet 
and dry spells. Can be a scalar or a PDL object.

=item * C<Z_WEIGHT_WET> - Overrides the original Palmer Z-index scaling factor for wet spells only. When 
supplied it takes precedence over C<Z_WEIGHT>, but C<Z_WEIGHT_DRY> must also be supplied.

=item * C<Z_WEIGHT_DRY> - Overrides the original Palmer Z-index scaling factor for dry spells only. When
supplied it takes precedence over C<Z_WEIGHT>, but C<Z_WEIGHT_WET> must also be supplied.

=back

The method returns a hash ref containing the following parameters:

=over 4

=item * C<X1> - Severity index for an incipient wet spell (C<< >= 0 >>)

=item * C<X2> - Severity index for an incipient dry spell (C<< <= 0 >>)

=item * C<X3> - Severity index for an established wet or dry spell (C<0> if no spell is active)

=item * C<UACCUM> - Accumulated effective moisture anomaly toward ending an established spell

=item * C<PROB_SPELL_END> - Probability (0 to 1) that an established spell has ended

=item * C<PMDI> - Modified Palmer Drought Index (probability-weighted index used operationally at L<EPD|https://www.cpc.ncep.noaa.gov> 
that does not require any backtracking, see Heddinghaus and Sabol 1991)

=item * C<PHDI> - Palmer Hydrological Drought Index (C<X3> when active, otherwise the dominant C<X1>/C<X2>)

=item * C<PDSI> - Real-time Palmer Drought Severity Index. Considered preliminary unless a spell is clearly established. 
Without any backtracking performed, this value will be the same as C<PHDI>. See L</backtrack> for more information on 
PDSI backtracking.

=back

=cut

sub accountings {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (accountings)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless(ref($args) && reftype($args) eq 'HASH');

    my @keys = qw(Z_INDEX PREV_X1 PREV_X2 PREV_X3 PREV_UACCUM);

    foreach my $k (@keys) {
        croak("$method - $k parameter is undefined") unless(defined($args->{$k}));
    }

    my @optional_keys = qw(DURATION_FACTOR DURATION_FACTOR_WET DURATION_FACTOR_DRY Z_WEIGHT Z_WEIGHT_WET Z_WEIGHT_DRY);
    croak("$method - Both DURATION_FACTOR_WET and DURATION_FACTOR_DRY must be defined when either is supplied") if(defined($args->{DURATION_FACTOR_WET}) xor defined($args->{DURATION_FACTOR_DRY}));
    croak("$method - Both Z_WEIGHT_WET and Z_WEIGHT_DRY must be defined when either is supplied") if(defined($args->{Z_WEIGHT_WET}) xor defined($args->{Z_WEIGHT_DRY}));

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        foreach my $k (@keys) {
            croak("$method - In PDL mode, but $k is not a PDL object")   unless(blessed($args->{$k}) && $args->{$k}->isa('PDL'));
            my @dims = $args->{$k}->dims;
            croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
        }

        my %opt;

        foreach my $k (@optional_keys) {
            next unless(defined($args->{$k}));

            if (blessed($args->{$k}) && $args->{$k}->isa('PDL')) {
                my @dims = $args->{$k}->dims;
                croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
                $opt{$k} = $args->{$k};
            }
            elsif (looks_like_number($args->{$k})) {
                carp("$method - Scalar $k passed in PDL mode; applying constant value across grid");
                $opt{$k} = $args->{$k};
            }
            else {
                croak("$method - In PDL mode, $k must be a PDL object or numeric scalar");
            }

        }

        my $df_wet   = defined($opt{DURATION_FACTOR_WET}) ? $opt{DURATION_FACTOR_WET}
                     : defined($opt{DURATION_FACTOR})     ? $opt{DURATION_FACTOR}
                     :                                      $self->{DF};
        my $df_dry   = defined($opt{DURATION_FACTOR_DRY}) ? $opt{DURATION_FACTOR_DRY}
                     : defined($opt{DURATION_FACTOR})     ? $opt{DURATION_FACTOR}
                     :                                      $self->{DF};
        my $zewt_wet = -3.0 * $df_wet;
        my $zewt_dry = -3.0 * $df_dry;

        my $q_wet    = defined($opt{Z_WEIGHT_WET}) ? $opt{Z_WEIGHT_WET}
                     : defined($opt{Z_WEIGHT})     ? $opt{Z_WEIGHT}
                     :                               (1.0 / 3.0);
        my $q_dry    = defined($opt{Z_WEIGHT_DRY}) ? $opt{Z_WEIGHT_DRY}
                     : defined($opt{Z_WEIGHT})     ? $opt{Z_WEIGHT}
                     :                               (1.0 / 3.0);

        my $z       = $args->{Z_INDEX}->copy;
        my $prev_x1 = $args->{PREV_X1}->lclip(0);
        my $prev_x2 = $args->{PREV_X2}->hclip(0);
        my $prev_x3 = $args->{PREV_X3}->copy;
        my $prev_u  = $args->{PREV_UACCUM}->copy;

        # QC previous state
        my $m_no_prev = abs($prev_x3) < 0.5;
        $prev_x3->where($m_no_prev) .= 0;
        $prev_u->where($m_no_prev)  .= 0;
        $prev_u->where(($prev_x3 > 0) & ($prev_u > 0)) .= 0;
        $prev_u->where(($prev_x3 < 0) & ($prev_u < 0)) .= 0;

        # Candidate incipient values and new-spell helper expression
        my $cand_x1 = ($df_wet * $prev_x1 + $q_wet * $z)->lclip(0);
        my $cand_x2 = ($df_dry * $prev_x2 + $q_dry * $z)->hclip(0);

        my $new_x3  = $cand_x1->zeros;
        my $w_start = abs($cand_x1) >= 1.0;
        my $d_start = abs($cand_x2) >= 1.0;
        $new_x3->where($w_start) .= $cand_x1->where($w_start);
        $new_x3->where($d_start & !$w_start) .= $cand_x2->where($d_start & !$w_start);
        my $both = $w_start & $d_start;

        if ($both->any) {
            my $prefer_d = abs($cand_x2) > abs($cand_x1);
            $new_x3->where($both & $prefer_d) .= $cand_x2->where($both & $prefer_d);
        }

        my $x1     = $cand_x1->copy;
        my $x2     = $cand_x2->copy;
        my $x3     = $new_x3->copy;
        my $uaccum = $z->zeros;
        my $pe     = $z->zeros;

        # Established spell mask
        my $active = abs($prev_x3) > 0.5;

        if ($active->any) {
            my $prev_wet = $active & ($prev_x3 > 0);
            my $act_x3   = $df_dry * $prev_x3 + $q_dry * $z;
            $act_x3->where($prev_wet) .= ($df_wet * $prev_x3 + $q_wet * $z)->where($prev_wet);

            my $def_end = $active & (abs($act_x3) <= 0.5);

            # Definitively ended by magnitude <= 0.5
            $pe->where($def_end) .= 1.0;

            my $still = $active & !$def_end;

            if ($still->any) {
                my $is_wet = $still & ($act_x3 > 0);
                my $is_dry = $still & !($act_x3 > 0);

                my $z_eff = $z->zeros;
                $z_eff->where($is_wet) .= ($zewt_wet * $prev_x3 + 1.5)->where($is_wet);
                $z_eff->where($is_dry) .= ($zewt_dry * $prev_x3 - 1.5)->where($is_dry);

                my $u = $z->zeros;
                $u->where($is_wet) .= ($z - 0.15)->where($is_wet);
                $u->where($is_dry) .= ($z + 0.15)->where($is_dry);

                my $thresh_end = ($is_wet & ($z <= $z_eff)) | ($is_dry & ($z >= $z_eff));
                $pe->where($thresh_end) .= 1.0;

                my $cont = $still & !$thresh_end;
                if ($cont->any) {
                    my $had_u  = $cont & ($prev_u != 0);
                    my $no_u   = $cont & !$had_u;

                    my $cur_u  = $z->zeros;
                    my $cur_pe = $z->zeros;

                    if ($had_u->any) {
                        my $den = $z_eff + $prev_u;
                        $den->where($den == 0) .= 0.00001;
                        my $u_tmp  = $prev_u + $u;
                        my $pe_tmp = $u_tmp / $den;
                        $cur_u->where($had_u)  .= $u_tmp->where($had_u);
                        $cur_pe->where($had_u) .= $pe_tmp->where($had_u);
                    }
                    if ($no_u->any) {
                        my $u_tmp = $z->zeros;
                        my $w_adj = $no_u & $is_wet & ($z < 0.15);
                        my $d_adj = $no_u & $is_dry & ($z > -0.15);
                        $u_tmp->where($w_adj) .= ($z - 0.15)->where($w_adj);
                        $u_tmp->where($d_adj) .= ($z + 0.15)->where($d_adj);

                        my $den = $z_eff->copy;
                        $den->where($den == 0) .= 0.00001;
                        my $pe_tmp = $u_tmp / $den;
                        $cur_u->where($no_u)  .= $u_tmp->where($no_u);
                        $cur_pe->where($no_u) .= $pe_tmp->where($no_u);
                    }

                    $cur_pe->where($cur_pe > 0.999) .= 1.0;
                    $cur_pe->where($cur_pe < 0.001) .= 0.0;

                    my $pe_end   = $cont & ($cur_pe == 1.0);
                    my $pe_reest = $cont & ($cur_pe == 0.0);
                    my $pe_mid   = $cont & !$pe_end & !$pe_reest;

                    $pe->where($pe_end) .= 1.0;

                    $x1->where($pe_reest)     .= 0.0;
                    $x2->where($pe_reest)     .= 0.0;
                    $x3->where($pe_reest)     .= $act_x3->where($pe_reest);
                    $uaccum->where($pe_reest) .= 0.0;
                    $pe->where($pe_reest)     .= 0.0;

                    $x3->where($pe_mid)     .= $act_x3->where($pe_mid);
                    $uaccum->where($pe_mid) .= $cur_u->where($pe_mid);
                    $pe->where($pe_mid)     .= $cur_pe->where($pe_mid);
                }
            }
        }

        # Derive PMDI, PHDI, and real-time PDSI
        my $dom_inc = $x1->copy;
        my $m_d2    = abs($x2) > abs($x1);
        $dom_inc->where($m_d2) .= $x2->where($m_d2);

        my $no_spell = abs($x3) <= 0.5;
        my $wet_sp   = !$no_spell & ($x3 > 0);
        my $dry_sp   = !$no_spell & !($x3 > 0);

        my $pmdi = $dom_inc->copy;
        $pmdi->where($wet_sp) .= ((1.0 - $pe) * $x3 + $pe * $x2)->where($wet_sp);
        $pmdi->where($dry_sp) .= ((1.0 - $pe) * $x3 + $pe * $x1)->where($dry_sp);

        my $phdi = $dom_inc->copy;
        $phdi->where(!$no_spell) .= $x3->where(!$no_spell);

        my $pdsi = $phdi->copy;

        my $bad = !($z->isfinite & $prev_x1->isfinite & $prev_x2->isfinite & $prev_x3->isfinite & $prev_u->isfinite);

        foreach my $param ($df_wet, $df_dry, $q_wet, $q_dry) {

            if (blessed($param)) {
                $bad |= !$param->isfinite;
            }
            elsif ($param != $param || abs($param) == 9**9**9) {
                $bad = $z->ones->byte;
            }

        }

        if ($bad->any) {
            my $nan = PDL->pdl('nan');

            foreach my $arr ($x1, $x2, $x3, $uaccum, $pe, $pmdi, $phdi, $pdsi) {
                $arr->where($bad) .= $nan;
            }

        }

        return {
            X1             => $x1,
            X2             => $x2,
            X3             => $x3,
            UACCUM         => $uaccum,
            PROB_SPELL_END => $pe,
            PMDI           => $pmdi,
            PHDI           => $phdi,
            PDSI           => $pdsi,
        };
    }
    else {  # SCALAR MODE

        foreach my $k (@keys) {
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));
        }

        foreach my $k (@optional_keys) {
            next unless defined($args->{$k});
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));
        }

        my $df_wet   = defined($args->{DURATION_FACTOR_WET}) ? $args->{DURATION_FACTOR_WET}
                     : defined($args->{DURATION_FACTOR})     ? $args->{DURATION_FACTOR}
                     :                                         $self->{DF};
        my $df_dry   = defined($args->{DURATION_FACTOR_DRY}) ? $args->{DURATION_FACTOR_DRY}
                     : defined($args->{DURATION_FACTOR})     ? $args->{DURATION_FACTOR}
                     :                                         $self->{DF};
        my $zewt_wet = -3.0 * $df_wet;
        my $zewt_dry = -3.0 * $df_dry;

        my $q_wet    = defined($args->{Z_WEIGHT_WET}) ? $args->{Z_WEIGHT_WET}
                     : defined($args->{Z_WEIGHT})     ? $args->{Z_WEIGHT}
                     :                                  (1.0 / 3.0);
        my $q_dry    = defined($args->{Z_WEIGHT_DRY}) ? $args->{Z_WEIGHT_DRY}
                     : defined($args->{Z_WEIGHT})     ? $args->{Z_WEIGHT}
                     :                                  (1.0 / 3.0);

        my $z_index     = $args->{Z_INDEX};
        my $prev_x1     = $args->{PREV_X1};
        my $prev_x2     = $args->{PREV_X2};
        my $prev_x3     = $args->{PREV_X3};
        my $prev_uaccum = $args->{PREV_UACCUM};

        # Missing/bad value check
        foreach my $v ($z_index, $prev_x1, $prev_x2, $prev_x3, $prev_uaccum, $df_wet, $df_dry, $q_wet, $q_dry) {

            if ($v != $v || abs($v) == 9**9**9) {
                my $NAN = 0 + 'NaN';
                return { map { $_ => $NAN } qw(X1 X2 X3 UACCUM PROB_SPELL_END PMDI PHDI PDSI) };
            }

        }

        # QC previous state
        $prev_x1 = 0 if ($prev_x1 < 0);
        $prev_x2 = 0 if ($prev_x2 > 0);
        if (abs($prev_x3) < 0.5) { $prev_x3 = 0; $prev_uaccum = 0; }
        $prev_uaccum = 0 if ($prev_x3 > 0 && $prev_uaccum > 0);
        $prev_uaccum = 0 if ($prev_x3 < 0 && $prev_uaccum < 0);

        my ($x1, $x2, $x3, $uaccum, $prob_spell_end);

        my $reset_spell = sub {
            my ($pe_val) = @_;
            $x1 = $df_wet * $prev_x1 + $q_wet * $z_index;
            $x1 = 0 if ($x1 < 0);
            $x2 = $df_dry * $prev_x2 + $q_dry * $z_index;
            $x2 = 0 if ($x2 > 0);
            $uaccum         = 0;
            $prob_spell_end = $pe_val;
            if (abs($x1) >= 1 && abs($x2) >= 1) {
                $x3 = abs($x1) >= abs($x2) ? $x1 : $x2;
            }
            elsif (abs($x1) >= 1) {
                $x3 = $x1;
            }
            elsif (abs($x2) >= 1) {
                $x3 = $x2;
            }
            else {
                $x3 = 0;
            }
        };

        if (abs($prev_x3) <= 0.5) {
            $reset_spell->(0);
        }
        else {
            my ($df_act, $q_act) = $prev_x3 > 0 ? ($df_wet, $q_wet) : ($df_dry, $q_dry);
            $x3 = $df_act * $prev_x3 + $q_act * $z_index;

            if (abs($x3) <= 0.5) {
                $reset_spell->(1);
            }
            else {
                my ($u, $z_effective);

                if ($x3 > 0) {
                    $z_effective = $zewt_wet * $prev_x3 + 1.5;
                
                    if ($z_index <= $z_effective) {
                        $reset_spell->(1);
                    }
                    else {
                        $u = $z_index - 0.15;
                    }
                
                }
                else {
                    $z_effective = $zewt_dry * $prev_x3 - 1.5;
                
                    if ($z_index >= $z_effective) {
                        $reset_spell->(1);
                    }
                    else {
                        $u = $z_index + 0.15;
                    }
                
                }

                if (!defined($prob_spell_end)) {
                
                    if ($prev_uaccum != 0) {
                        $uaccum = $prev_uaccum + $u;
                        $prev_uaccum += 0.00001 if (($z_effective + $prev_uaccum) == 0);
                        $prob_spell_end = $uaccum / ($z_effective + $prev_uaccum);
                    }
                    else {
                
                        if ($x3 > 0) {
                            $uaccum = $z_index < 0.15 ? ($z_index - 0.15) : 0;
                        }
                        else {
                            $uaccum = $z_index > -0.15 ? ($z_index + 0.15) : 0;
                        }
                
                        $z_effective += 0.00001 if ($z_effective == 0);
                        $prob_spell_end = $uaccum / $z_effective;
                    }

                    $prob_spell_end = 1 if ($prob_spell_end > 0.999);
                    $prob_spell_end = 0 if ($prob_spell_end < 0.001);

                    if ($prob_spell_end == 1) {
                        $reset_spell->(1);
                    }
                    elsif ($prob_spell_end == 0) {
                        $x1     = 0;
                        $x2     = 0;
                        $uaccum = 0;
                    }
                    else {
                        $x1 = $df_wet * $prev_x1 + $q_wet * $z_index;
                        $x1 = 0 if ($x1 < 0);
                        $x2 = $df_dry * $prev_x2 + $q_dry * $z_index;
                        $x2 = 0 if ($x2 > 0);
                    }
                
                }
            
            }

        }

        my $dom_inc = abs($x1) >= abs($x2) ? $x1 : $x2;
        my ($pmdi, $phdi);
        if (abs($x3) <= 0.5) {
            $pmdi = $dom_inc;
            $phdi = $dom_inc;
        }
        elsif ($x3 > 0) {
            $pmdi = (1.0 - $prob_spell_end) * $x3 + $prob_spell_end * $x2;
            $phdi = $x3;
        }
        else {
            $pmdi = (1.0 - $prob_spell_end) * $x3 + $prob_spell_end * $x1;
            $phdi = $x3;
        }

        return {
            X1             => $x1,
            X2             => $x2,
            X3             => $x3,
            UACCUM         => $uaccum,
            PROB_SPELL_END => $prob_spell_end,
            PMDI           => $pmdi,
            PHDI           => $phdi,
            PDSI           => $phdi,
        };

    }

}

=head2 backtrack

    my $pdsi_series = $palmer->backtrack(\@steps);

Performs the original Palmer (1965) retroactive backtracking pass across a time series of Palmer 
accounting results returned by L</accountings>.

In real-time operation, when a spell is potentially becoming established while no current spell 
is active, the PDSI value is set to the dominant incipient index (C<X1> or C<X2>). When a spell 
is potentially ending (e.g., C<< 0 < PROB_SPELL_END < 1 >>), the PDSI value is set to C<X3>. 
These values are considered preliminary, and can be changed retroactively at a future time when 
the established state becomes clear:

=over 4

=item * When a new spell becomes established (C<< |X3| >= 1.0 >> following an unestablished state or
spell termination), provisional C<PDSI> values are replaced backward to the onset of that spell
with the corresponding incipient series (C<X1> for wet spells, C<X2> for dry spells).

=item * When a previously established spell definitively ends (C<< PROB_SPELL_END == 1 >>) without 
an immediate new spell reaching C<1.0>, any preceding transition steps (where C<< 0 < PROB_SPELL_END < 1 >>) 
are retroactively assigned to the dominant incipient index from that transition period.

=back

Accepts an array ref of hash refs (one per chronological time step), where each hash ref contains
the keys returned by L</accountings>: C<X1>, C<X2>, C<X3>, and C<PROB_SPELL_END> (either scalars or
PDL objects matching the mode configured in C<new>).

Returns an array ref of backtracked C<PDSI> values (scalars or newly allocated PDL objects)
corresponding to each input time step, without mutating the input array or its PDL ndarrays.

=cut

sub backtrack {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (backtrack)";
    my $steps  = shift;
    croak("$method - Argument must be a non-empty array ref of accountings step hash refs") unless(ref($steps) eq 'ARRAY' && @$steps > 0);

    my @req = qw(X1 X2 X3 PROB_SPELL_END);
    my $n   = scalar(@$steps);

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        foreach my $t (0 .. $n - 1) {
            my $s = $steps->[$t];
            croak("$method - Step $t must be a hash ref") unless(ref($s) && reftype($s) eq 'HASH');

            foreach my $k (@req) {
                croak("$method - Step $t is missing $k") unless(defined($s->{$k}));
                croak("$method - Step $t $k must be a PDL object") unless(blessed($s->{$k}) && $s->{$k}->isa('PDL'));
                my @dims = $s->{$k}->dims;
                croak("$method - Step $t $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
            }

        }

        my @pdsi;
        for my $t (0 .. $n - 1) {
            my $x1 = $steps->[$t]{X1};
            my $x2 = $steps->[$t]{X2};
            my $x3 = $steps->[$t]{X3};

            my $dom_inc = $x1->copy;
            my $m_d2    = abs($x2) > abs($x1);
            $dom_inc->where($m_d2) .= $x2->where($m_d2);

            my $cur = $dom_inc->copy;
            my $act = abs($x3) > 0.5;
            $cur->where($act) .= $x3->where($act);
            push(@pdsi,$cur);
        }

        my $nan = PDL->pdl('nan');

        STEP: for my $t (0 .. $n - 1) {
            my $x1 = $steps->[$t]{X1};
            my $x2 = $steps->[$t]{X2};
            my $x3 = $steps->[$t]{X3};
            my $pe = $steps->[$t]{PROB_SPELL_END};

            my $valid_t = $x1->isfinite & $x2->isfinite & $x3->isfinite & $pe->isfinite;

            if (!$valid_t->all) {
                $pdsi[$t]->where(!$valid_t) .= $nan;
            }

            if($t == 0) { next STEP; }

            my $prev_x3 = $steps->[$t - 1]{X3};
            my $prev_pe = $steps->[$t - 1]{PROB_SPELL_END};

            # Case 1: Established spell ended (pe == 1) without an immediate new spell (|x3| <= 0.5)
            # Backfill any preceding uncertain transition steps (0 < prev_pe < 1) with the dominant incipient series
            my $ended_none = $valid_t & ($pe == 1.0) & (abs($x3) <= 0.5) & ($prev_pe > 0.0) & ($prev_pe < 1.0);

            if ($ended_none->any) {
                my $use_wet = abs($x1) >= abs($x2);
                my $mask    = $ended_none->copy;

                for (my $k = $t - 1; $k >= 0; $k--) {
                    my $k_pe = $steps->[$k]{PROB_SPELL_END};
                    my $k_x1 = $steps->[$k]{X1};
                    my $k_x2 = $steps->[$k]{X2};
                    $mask &= ($k_pe > 0.0) & ($k_pe < 1.0) & $k_pe->isfinite & $k_x1->isfinite & $k_x2->isfinite;
                    unless($mask->any) { last; }

                    my $w_m = $mask & $use_wet;
                    my $d_m = $mask & !$use_wet;
                    $pdsi[$k]->where($w_m) .= $k_x1->where($w_m) if $w_m->any;
                    $pdsi[$k]->where($d_m) .= $k_x2->where($d_m) if $d_m->any;
                }

            }  # End Case 1

            # Case 2: New spell just became established (|x3| >= 1.0) from unestablished state or spell end
            my $new_spell = $valid_t & (abs($x3) >= 1.0) & ((abs($prev_x3) <= 0.5) | ($pe == 1.0));

            if ($new_spell->any) {
                my $wet_new = $new_spell & ($x3 > 0);
                my $dry_new = $new_spell & ($x3 < 0);

                if ($wet_new->any) {
                    my $mask = $wet_new->copy;

                    for (my $k = $t - 1; $k >= 0; $k--) {
                        my $k_x1 = $steps->[$k]{X1};
                        $mask &= ($k_x1 > 0.0) & $k_x1->isfinite;
                        unless($mask->any) { last; }
                        $pdsi[$k]->where($mask) .= $k_x1->where($mask);
                    }

                }

                if ($dry_new->any) {
                    my $mask = $dry_new->copy;

                    for (my $k = $t - 1; $k >= 0; $k--) {
                        my $k_x2 = $steps->[$k]{X2};
                        $mask &= ($k_x2 < 0.0) & $k_x2->isfinite;
                        unless($mask->any) { last; }
                        $pdsi[$k]->where($mask) .= $k_x2->where($mask);
                    }
                
                }
            
            }  # End Case 2
        
        }  # :STEP

        return \@pdsi;
    }
    else { # SCALAR MODE

        foreach my $t (0 .. $n - 1) {
            my $s = $steps->[$t];
            croak("$method - Step $t must be a hash ref") unless(ref($s) && reftype($s) eq 'HASH');

            foreach my $k (@req) {
                croak("$method - Step $t is missing $k") unless(defined($s->{$k}));
                croak("$method - Step $t $k must be numeric") unless(looks_like_number($s->{$k}));
            }

        }

        my $NAN = 0 + 'NaN';
        my @pdsi;

        STEP: foreach my $t (0 .. $n - 1) {
            my ($x1, $x2, $x3, $pe) = @{ $steps->[$t] }{@req};

            if ($x1 != $x1 || abs($x1) == 9**9**9
                || $x2 != $x2 || abs($x2) == 9**9**9
                || $x3 != $x3 || abs($x3) == 9**9**9
                || $pe != $pe || abs($pe) == 9**9**9) {
                push @pdsi, $NAN;
                next STEP;
            }

            my $dom_inc = abs($x1) >= abs($x2) ? $x1 : $x2;
            push @pdsi, (abs($x3) > 0.5 ? $x3 : $dom_inc);
        }

        STEP: for my $t (1 .. $n - 1) {
            if($pdsi[$t] != $pdsi[$t]) { next STEP; }
            my ($x1, $x2, $x3, $pe) = @{ $steps->[$t] }{@req};
            my $prev_x3 = $steps->[$t - 1]{X3};
            my $prev_pe = $steps->[$t - 1]{PROB_SPELL_END};

            # Case 1: Established spell ended (pe == 1) without an immediate new spell (|x3| <= 0.5)

            if($pe == 1.0 && abs($x3) <= 0.5 && $prev_pe > 0.0 && $prev_pe < 1.0) {
                my $use_wet = abs($x1) >= abs($x2) ? 1 : 0;

                for(my $k = $t - 1; $k >= 0; $k--) {
                    if($pdsi[$k] != $pdsi[$k]) { last; }
                    my $k_pe  = $steps->[$k]{PROB_SPELL_END};
                    unless($k_pe > 0.0 && $k_pe < 1.0) { last; }
                    $pdsi[$k] = $use_wet ? $steps->[$k]{X1} : $steps->[$k]{X2};
                }

            } # End Case 1

            # Case 2: New spell just became established (|x3| >= 1.0)
            
            if(abs($x3) >= 1.0 && (abs($prev_x3) <= 0.5 || $pe == 1.0)) {

                if ($x3 > 0) {

                    for(my $k = $t - 1; $k >= 0; $k--) {
                        if($pdsi[$k] != $pdsi[$k]) { last; }
                        my $k_x1  = $steps->[$k]{X1};
                        unless($k_x1 > 0.0) { last; }
                        $pdsi[$k] = $k_x1;
                    }

                }
                else {

                    for (my $k = $t - 1; $k >= 0; $k--) {
                        if($pdsi[$k] != $pdsi[$k]) { last; }
                        my $k_x2 = $steps->[$k]{X2};
                        unless($k_x2 < 0.0) { last; }
                        $pdsi[$k] = $k_x2;
                    }

                }

            }  # End Case 2

        }  # :STEP

        return \@pdsi;
    }
}

=head1 SEE ALSO

=over 4

=item * L<Meteorology::CMI>

=item * L<Meteorology::Palmer::SelfCalibrating>

=item * L<Meteorology::PET>

=item * L<PDL>

=back

=head1 REFERENCES

=over 4

=item * Alley, W. M., 1984: The Palmer Drought Severity Index: limitations and assumptions. I<J. Climate Appl. Meteor.>, 23, 1100-1109.

=item * Heddinghaus, T. R., and P. Sabol, 1991: A review of the Palmer Drought Severity Index and where do we go from here? I<Proc. 7th Conf. on Applied Climatology>, Amer. Meteor. Soc., 242-246.

=item * Palmer, Wayne C., 1965: Meteorological Drought. U.S. Weather Bureau, Research Paper No. 45.

=item * Palmer, Wayne C., 1968: Keeping track of crop moisture conditions, nationwide: The new Crop Moisture Index. I<Weatherwise>, 21, 156-161.

=item * Rhee, J., and G. J. Carbone, 2007: A comparison of weekly monitoring methods of the Palmer Drought Index. I<J. Climate>, 20(24), 6033-6044.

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
