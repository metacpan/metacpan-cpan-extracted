
# NAME

Meteorology::Palmer - Calculate Palmer Drought Severity Indices

# SYNOPSIS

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

# DESCRIPTION

`Meteorology::Palmer` provides a full Perl implementation of the Palmer Drought Severity Index (PDSI), 
including several common modifications to the original algorithm used in various applications. Originally 
developed by Wayne Palmer (1965), the PDSI is a standardized index based on a simple 2-layer soil moisture 
model intended to identify and track periods of protracted dryness or wetness. Methods in this module allow 
users to step through each component of the algorithm individually, which can be useful for computing the 
water balance and scaling climatologies required by the various equations.

The following Palmer indices are supported:

- Z-Index - the Palmer Moisture Anomaly Index, which is the standardized moisture departure from 
climatological expectations in a given time period and the foundation of other Palmer indices
- PDSI - the original algorithm that uses temporal backtracking to identify the beginning of a spell 
once it has become established
- PMDI - the modified Palmer Drought Index deployed in NWS operations that uses a weighted average of 
competing spells instead of backtracking when a new spell has not yet been established
- PHDI - the hydrological Palmer Drought Index, which tracks the established spell exclusively with no 
backtracking, or the dominant incipient index if no established spell is active
- SC-PDSI - the "self-calibrating" Palmer Index (Wells et al. 2004), which replaces empirically 
derived constants in the scaling factor and duration factor components with dynamically calculated and 
location-specific values, is available in the separate package [Meteorology::Palmer::SelfCalibrating](https://metacpan.org/pod/Meteorology%3A%3APalmer%3A%3ASelfCalibrating)

The original Palmer Index was designed to work with monthly temperature and precipitation data. By adjusting 
the duration factors and scaling coefficients in the Palmer equations, PDSI calculations on pentad (5-day) 
and weekly (7-day) time scales are also supported. See (Heddinghaus and Sabol 1991) and (Rhee and Carbone 2007) 
for more information.

This module can work with two data types:

- Scalar values to calculate the Palmer Index at a single location
- [PDL](https://metacpan.org/pod/PDL) ndarray objects to calculate the Palmer Index at multiple locations

The object constructor automatically detects which input type the caller is using by analyzing the `AWC` (available 
soil water capacity) argument. All PDL arguments used in each method must have the exact same spatial dimensions 
as the `AWC` input parameter. The PDL module is not required to be installed on your system if you are only using the 
scalar mode.

All dimensional quantities (`AWC`, soil moisture capacities and contents, potential evapotranspiration, 
precipitation, water balance fluxes, and moisture departures) must be provided in units of **inches**, and 
all dimensional outputs are returned in **inches**.

# INCLUDED MODULES

The following modules are included with this distribution.

- [Meteorology::Palmer](https://metacpan.org/pod/Meteorology%3A%3APalmer)

    Computes the Palmer two-layer soil water balance model, CAFEC coefficients, unscaled climatic coefficient (K'), the 
    original scaling equation for the climatic coefficient (K), moisture departure, Z-index, spell accountings, retroactive 
    backtracking for the PDSI, and the PMDI and PHDI variant indices.

- [Meteorology::Palmer::SelfCalibrating](https://metacpan.org/pod/Meteorology%3A%3APalmer%3A%3ASelfCalibrating)

    Sets up the self-calibrating Palmer (scPDSI) coefficients and parameters based on Wells et al. 2004.

- [Meteorology::CMI](https://metacpan.org/pod/Meteorology%3A%3ACMI)

    Computes the weekly Crop Moisture Index (CMI) based on Palmer 1968.

# METHODS

## new

    my $palmer = Meteorology::Palmer->new({
        AWC       => $awc,
        TIMESCALE => 'week',
    });

Returns a `Meteorology::Palmer` object to the calling program, with the total soil available water capacity at 
the location(s) to be used in Palmer calculations and the time scale for Palmer calculations set via supplied 
arguments. The constructor accepts a [hash ref](https://perldoc.perl.org/perlref) argument with two required 
parameters:

- `AWC` - the total available water capacity of the soil column in **inches**. Can be a positive numeric 
scalar for a single location, or a [PDL](https://metacpan.org/pod/PDL) ndarray object of positive numeric scalars (missing or `NaN` values 
are preserved) for multiple locations. This argument determines whether the object operates in scalar or PDL mode.
- `TIMESCALE` - time step of the Palmer calculation, which affects the duration factors: `month`, `week`, 
or `pentad` are supported.

## soil\_layer\_capacities

    my $sm_capacities = $palmer->soil_layer_capacities();

Returns a hash ref containing:

- `SM_UPPER_CAPACITY` - The total water holding capacity of the topsoil layer (in inches)
- `SM_LOWER_CAPACITY` - The total water holding capacity of the underlying soil layer (in inches)

The returned values in the hash ref are scalars or PDL objects depending on the type of `AWC` passed 
to `new`.

## water\_balance

    my $wb = $palmer->water_balance({
        PET      => $pet,
        PRECIP   => $precip,
        SM_UPPER => $prev_sm_upper,
        SM_LOWER => $prev_sm_lower,
    });

Advances the Palmer two-layer soil moisture water balance model for one time step. Accepts a hash ref 
containing the following variables in **inches** (either scalars or PDL depending on the mode):

- `PET` - potential evapotranspiration
- `PRECIP` - accumulated precipitation during the time period
- `SM_UPPER` - the initial soil moisture content of the topsoil layer
- `SM_LOWER` - the initial soil moisture content of the underlying soil layer

The method returns a new hash ref containing these variables:

- `ET` - Evapotranspiration
- `PL` - Potential loss
- `L` - Loss
- `PR` - Potential recharge
- `R` - Recharge
- `PRO` - Potential runoff
- `RO` - Runoff
- `SM_UPPER` - The resulting topsoil moisture content
- `SM_LOWER` - The resulting underlying soil moisture content

## cafec\_coefficients

    my $cafec = $palmer->cafec_coefficients({
        ET  => $et_climo,  PET => $pet_climo,
        R   => $r_climo,   PR  => $pr_climo,
        RO  => $ro_climo,  PRO => $pro_climo,
        L   => $l_climo,   PL  => $pl_climo,
    });

Calculates and returns the four CAFEC (climatically appropriate for existing conditions) water balance 
coefficients used to compute the CAFEC precipitation amount for a given time step. The coefficients are 
the ratios of the climatology of each water balance parameter and its corresponding potential climatology 
at a given time step. Accepts a hash ref containing the following _climatological_ parameters in **inches**
(either scalars or PDL objects depending on the mode): `ET`, `PET`, `R`, `PR`, `RO`, `PRO`, `L`, and `PL`. 

The method returns the four coefficients in a new hash ref:

- `ALPHA` - the coefficient of evapotranspiration
- `BETA` - the coefficient of recharge
- `GAMMA` - the coefficient of runoff
- `DELTA` - the coefficient of loss

## climatic\_characteristic\_unscaled

    my $k_prime = $palmer->climatic_characteristic_unscaled({
        PET                    => $pet_climo,
        R                      => $r_climo,
        RO                     => $ro_climo,
        PRECIP                 => $precip_climo,
        L                      => $l_climo,
        ABS_MOISTURE_DEPARTURE => $abs_d_climo,
    });

Calculates and returns the unscaled portion of the climatic characteristic (`K'`) parameter for a 
single time period (e.g., a specific month, week, or pentad) from climatological period means 
(similar to the climatology based `cafec_coefficients`). The climatic characteristic (K) is used 
to scale the moisture departure term to fit the PDSI \[-4, 4\] severity scale - which is the Z-index. 
This `K'` parameter is a component of `K` that doesn't rely on other time periods of the year.

Accepts a hash ref containing the following _climatological_ parameters in **inches** 
(either scalars or PDL objects depending on the mode):

- `PET` - mean potential evapotranspiration
- `R` - mean soil moisture recharge
- `RO` - mean runoff
- `PRECIP` - mean precipitation
- `L` - mean soil moisture loss
- `ABS_MOISTURE_DEPARTURE` - mean absolute moisture departure (mean of `abs(d)`)

Returns `K'` as a scalar or PDL object (matching the type of `AWC` passed to `new`), calibrated 
for moisture departures in inches. This unscaled quantity is used directly in self-calibrating PDSI 
calculations or passed across all periods of an annual cycle to ["climatic\_characteristic"](#climatic_characteristic) to obtain 
the original empirically derived Palmer weighting factor `K`.

## climatic\_characteristic

    my $K_list = $palmer->climatic_characteristic(\@period_climos);

Calculates and returns the original Palmer climatic characteristic weighting factor (`K`), 
normalized across a complete annual cycle of periods (typically 12 months, 52/53 weeks, or 
73 pentads) using Palmer's empirically derived `17.67` scaling constant.

Accepts an array ref of hash refs, one per period in the annual cycle, where each hash ref 
contains the following parameters (scalars or PDL objects matching the mode):

- `K_PRIME` - the unscaled climatic characteristic for the period, as returned by 
["climatic\_characteristic\_unscaled"](#climatic_characteristic_unscaled)
- `ABS_MOISTURE_DEPARTURE` - the climatological mean absolute moisture departure 
(mean of `abs(d)`) for the period, in **inches**

Returns an array ref of scaled `K` values (scalars or PDL objects) corresponding to each 
element of the input array ref, ready for use with ["z\_index"](#z_index) to compute the scaled moisture 
departure.

## moisture\_departure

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

Computes Climatically Appropriate For Existing Conditions precipitation (`CAFEC_PRECIP`) for a given time 
period, and the moisture departure `MOISTURE_DEPARTURE = PRECIP - CAFEC_PRECIP` based on precipitation and 
PET values during that period. All moisture flux inputs are assumed to be provided in **inches**.

Accepts a hash ref with the following parameters:

- `PRECIP` - accumulated precipitation during the period
- `PET` - the potential evapotranspiration during the period
- `PR` - potential recharge (from `water_balance`)
- `PRO` - potential runoff (from `water_balance`)
- `PL` - potential loss (from `water_balance`)
- `ALPHA` - the coefficient of evapotranspiration (climatological parameter, calculated from `cafec_coefficients`)
- `BETA` - the coefficient of recharge (climatological parameter, calculated from `cafec_coefficients`)
- `GAMMA` - the coefficient of runoff (climatological parameter, calculated from `cafec_coefficients`)
- `DELTA` - the coefficient of loss (climatological parameter, calculated from `cafec_coefficients`)

Returns a hash ref containing the `CAFEC_PRECIP` and `MOISTURE_DEPARTURE` parameters in units of inches, in the mode 
(PDL or scalar) defined by `AWC` in the constructor.

## z\_index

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

Computes the dimensionless Palmer Moisture Anomaly Index (`Z = MOISTURE_DEPARTURE * K`), where 
`MOISTURE_DEPARTURE` is in **inches**. Accepts a hash ref argument with the following parameters:

- `MOISTURE_DEPARTURE` - the moisture departure term (in inches), calculated from ["moisture\_departure"](#moisture_departure)
- `K` - the climatic characteristic coefficient. For the original Palmer formulation, this 
parameter can be calculated from ["climatic\_characteristic\_unscaled"](#climatic_characteristic_unscaled) and ["climatic\_characteristic"](#climatic_characteristic). 
Required unless both `K_WET` and `K_DRY` are provided.
- `K_WET` - optional climatic characteristic coefficient applied where `MOISTURE_DEPARTURE >= 0` 
(e.g., from [Meteorology::Palmer::SelfCalibrating](https://metacpan.org/pod/Meteorology%3A%3APalmer%3A%3ASelfCalibrating)). Must be paired with `K_DRY`; overrides `K` if supplied.
- `K_DRY` - optional climatic characteristic coefficient applied where `MOISTURE_DEPARTURE < 0` 
(e.g., from [Meteorology::Palmer::SelfCalibrating](https://metacpan.org/pod/Meteorology%3A%3APalmer%3A%3ASelfCalibrating)). Must be paired with `K_WET`; overrides `K` if supplied.

Returns the Z-Index as either a scalar or PDL object, depending on the mode (`AWC` input in the 
constructor).

## accountings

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

- `Z_INDEX` - The Palmer Moisture Anomaly Index for the current time step
- `PREV_X1` - The severity index for an incipient wet spell calculated at the prior time step
- `PREV_X2` - The severity index for an incipient dry spell calculated at the prior time step
- `PREV_X3` - The severity index for an established spell calculated at the prior time step
- `PREV_UACCUM` - The accumulated effective moisture anomaly needed to end an established spell 
calculated through the prior time step

When using the self-calibrating methodology (Wells et al. 2004, see [Meteorology::Palmer::SelfCalibrating](https://metacpan.org/pod/Meteorology%3A%3APalmer%3A%3ASelfCalibrating)) 
up to an additional four parameters are needed:

- `DURATION_FACTOR` - Overrides the original Palmer timescale duration factor (`p`) for both wet and dry 
spells. Automatically derives the spell-ending threshold factor `ZEWT = -3.0 * DURATION_FACTOR`. Can 
be a scalar or a PDL object.
- `DURATION_FACTOR_WET` - Overrides the original Palmer duration factor for wet spells only (`X1` and `X3 > 0`). 
When supplied it takes precedence over `DURATION_FACTOR`, but `DURATION_FACTOR_DRY` must also be supplied.
- `DURATION_FACTOR_DRY` - Overrides the original Palmer duration factor for dry spells only (`X2` and `X3 < 0`). 
When supplied it takes precedence over `DURATION_FACTOR`, but `DURATION_FACTOR_WET` must also be supplied.
- `Z_WEIGHT` - Overrides the original Palmer Z-index scaling factor (`q`, default `1/3`) for both wet 
and dry spells. Can be a scalar or a PDL object.
- `Z_WEIGHT_WET` - Overrides the original Palmer Z-index scaling factor for wet spells only. When 
supplied it takes precedence over `Z_WEIGHT`, but `Z_WEIGHT_DRY` must also be supplied.
- `Z_WEIGHT_DRY` - Overrides the original Palmer Z-index scaling factor for dry spells only. When
supplied it takes precedence over `Z_WEIGHT`, but `Z_WEIGHT_WET` must also be supplied.

The method returns a hash ref containing the following parameters:

- `X1` - Severity index for an incipient wet spell (`>= 0`)
- `X2` - Severity index for an incipient dry spell (`<= 0`)
- `X3` - Severity index for an established wet or dry spell (`0` if no spell is active)
- `UACCUM` - Accumulated effective moisture anomaly toward ending an established spell
- `PROB_SPELL_END` - Probability (0 to 1) that an established spell has ended
- `PMDI` - Modified Palmer Drought Index (probability-weighted index used operationally at [EPD](https://www.cpc.ncep.noaa.gov) 
that does not require any backtracking, see Heddinghaus and Sabol 1991)
- `PHDI` - Palmer Hydrological Drought Index (`X3` when active, otherwise the dominant `X1`/`X2`)
- `PDSI` - Real-time Palmer Drought Severity Index. Considered preliminary unless a spell is clearly established. 
Without any backtracking performed, this value will be the same as `PHDI`. See ["backtrack"](#backtrack) for more information on 
PDSI backtracking.

## backtrack

    my $pdsi_series = $palmer->backtrack(\@steps);

Performs the original Palmer (1965) retroactive backtracking pass across a time series of Palmer 
accounting results returned by ["accountings"](#accountings).

In real-time operation, when a spell is potentially becoming established while no current spell 
is active, the PDSI value is set to the dominant incipient index (`X1` or `X2`). When a spell 
is potentially ending (e.g., `0 < PROB_SPELL_END < 1`), the PDSI value is set to `X3`. 
These values are considered preliminary, and can be changed retroactively at a future time when 
the established state becomes clear:

- When a new spell becomes established (`|X3| >= 1.0` following an unestablished state or
spell termination), provisional `PDSI` values are replaced backward to the onset of that spell
with the corresponding incipient series (`X1` for wet spells, `X2` for dry spells).
- When a previously established spell definitively ends (`PROB_SPELL_END == 1`) without 
an immediate new spell reaching `1.0`, any preceding transition steps (where `0 < PROB_SPELL_END < 1`) 
are retroactively assigned to the dominant incipient index from that transition period.

Accepts an array ref of hash refs (one per chronological time step), where each hash ref contains
the keys returned by ["accountings"](#accountings): `X1`, `X2`, `X3`, and `PROB_SPELL_END` (either scalars or
PDL objects matching the mode configured in `new`).

Returns an array ref of backtracked `PDSI` values (scalars or newly allocated PDL objects)
corresponding to each input time step, without mutating the input array or its PDL ndarrays.

# SEE ALSO

- [Meteorology::CMI](https://metacpan.org/pod/Meteorology%3A%3ACMI)
- [Meteorology::Palmer::SelfCalibrating](https://metacpan.org/pod/Meteorology%3A%3APalmer%3A%3ASelfCalibrating)
- [Meteorology::PET](https://metacpan.org/pod/Meteorology%3A%3APET)
- [PDL](https://metacpan.org/pod/PDL)

# REFERENCES

- Alley, W. M., 1984: The Palmer Drought Severity Index: limitations and assumptions. _J. Climate Appl. Meteor._, 23, 1100-1109.
- Heddinghaus, T. R., and P. Sabol, 1991: A review of the Palmer Drought Severity Index and where do we go from here? _Proc. 7th Conf. on Applied Climatology_, Amer. Meteor. Soc., 242-246.
- Palmer, Wayne C., 1965: Meteorological Drought. U.S. Weather Bureau, Research Paper No. 45.
- Palmer, Wayne C., 1968: Keeping track of crop moisture conditions, nationwide: The new Crop Moisture Index. _Weatherwise_, 21, 156-161.
- Rhee, J., and G. J. Carbone, 2007: A comparison of weekly monitoring methods of the Palmer Drought Index. _J. Climate_, 20(24), 6033-6044.
- Wells, N., S. Goddard, and M. J. Hayes, 2004: A Self-Calibrating Palmer Drought Severity Index. _J. Climate_, 17, 2335-2351.

# AUTHOR

Adam Allgood, NOAA/NWS/NCEP/Weather Prediction Center

# LICENSE

As a work of the United States Government, this project is in the
public domain within the United States.

Additionally, we waive copyright and related rights in the work
worldwide through the CC0 1.0 Universal public domain dedication.

## CC0 1.0 Universal Summary

This is a human-readable summary of the [Legal Code (read the full text)](https://creativecommons.org/publicdomain/zero/1.0/legalcode).

### No Copyright

The person who associated a work with this deed has dedicated the work to
the public domain by waiving all of his or her rights to the work worldwide
under copyright law, including all related and neighboring rights, to the
extent allowed by law.

You can copy, modify, distribute and perform the work, even for commercial
purposes, all without asking permission.

### Other Information

In no way are the patent or trademark rights of any person affected by CC0,
nor are the rights that other persons may have in the work or in how the
work is used, such as publicity or privacy rights.

Unless expressly stated otherwise, the person who associated a work with
this deed makes no warranties about the work, and disclaims liability for
all uses of the work, to the fullest extent permitted by applicable law.
When using or citing the work, you should not imply endorsement by the
author or the affirmer.
