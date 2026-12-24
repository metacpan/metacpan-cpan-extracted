package Meteorology::CMI;

use 5.008001;
use strict;
use warnings;

use Array::Compare;
use Carp qw(croak);
use Scalar::Util qw(blessed looks_like_number reftype);

our $VERSION = "0.01";

=pod

=head1 NAME

Meteorology::CMI - Calculate the Palmer Crop Moisture Index (CMI)

=head1 SYNOPSIS

    use Meteorology::CMI;

    my $cmi_calc = Meteorology::CMI->new({
        AWC => $awc,        # Scalar value or a PDL ndarray (in inches)
    });

    my $cmi = $cmi_calc->cmi({
        PREV_ETAI     => $prev_etai,
        PREV_GWAI     => $prev_gwai,
        SM_UPPER      => $sm_upper,
        SM_LOWER      => $sm_lower,
        PREV_SM_UPPER => $prev_sm_upper,   # Optional; averages prev & current SM if provided
        PREV_SM_LOWER => $prev_sm_lower,   # Optional; must be paired with PREV_SM_UPPER
        ET            => $et,
        ET_CLIMO      => $et_climo,
        PET           => $pet,
        PET_CLIMO     => $pet_climo,
        RECHARGE      => $recharge,
        RUNOFF        => $runoff,
    });

=head1 DESCRIPTION

C<Meteorology::CMI> calculates the weekly Palmer Crop Moisture Index (CMI; Palmer 1968), comprising a 
weighted average of the Evapotranspiration Anomaly Index (C<ETAI>) and the Gravitational Water Anomaly 
Index (C<GWAI>) for the current week and the previous week. Like L<Meteorology::Palmer>, it automatically 
operates in scalar or L<PDL> ndarray mode depending on the type of the C<AWC> parameter passed to C<new>.

All dimensional quantities (C<AWC>, soil moisture contents, evapotranspiration, potential
evapotranspiration, recharge, and runoff) must be provided in units of B<inches>.

=head1 METHODS

=head2 new

    my $cmi_calc = Meteorology::CMI->new({
        AWC => $awc,
    });

Constructs a C<Meteorology::CMI> object. Accepts a hash ref with C<AWC> (required; positive numeric scalar
or L<PDL> ndarray in B<inches>).

=cut

sub new {
    my $class  = shift;
    my $method = "${class} (new)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless (ref($args) && reftype($args) eq 'HASH');
    croak("$method - AWC parameter is undefined")               unless (defined($args->{AWC}));

    my $self = {
        PDL_MODE => 0,
    };

    if (blessed($args->{AWC}) && $args->{AWC}->isa('PDL')) {
        $self->{PDL_MODE} = 1;

        eval {
            require PDL;
            1;
        } or croak("$method - In PDL mode, but the PDL module cannot be loaded");

        my $awc      = $args->{AWC}->copy;
        my $awc_good = $awc->where($awc->isfinite);
        croak("$method - No good AWC values were found")   unless ($awc_good->nelem > 0);
        croak("$method - AWC values must all be positive") unless ($awc_good->min > 0);

        $self->{AWC}  = $awc;
        $self->{DIMS} = [ $awc->dims ];
    }
    else {
        my $awc = $args->{AWC};
        croak("$method - AWC value must be numeric and positive") unless(looks_like_number($awc) && $awc > 0 && abs($awc) != 9**9**9);
        $self->{AWC} = $awc;
    }

    bless($self, $class);
    return $self;
}

=head2 cmi

    my $res = $cmi_calc->cmi({ ... });

Calculates the Crop Moisture Index (CMI) for a given week. Accepts a hash ref argument with the following 
parameters:

=over 4

=item * C<PREV_ETAI> - the ETAI value(s) valid for the prior week

=item * C<PREV_GWAI> - the GWAI value(s) valid for the prior week

=item * C<SM_UPPER> - soil moisture contained in the topsoil layer of the Palmer 2-layer soil model

=item * C<SM_LOWER> - soil moisture contained in the undersoil layer of the Palmer 2-layer soil model

=item * C<ET> - evapotranspiration calculated for the target week

=item * C<ET_CLIMO> - climatological evapotranspiration for the target week

=item * C<PET> - potential evapotranspiration calculated for the target week

=item * C<PET_CLIMO> - climatological potential evapotranspiration for the target week

=item * C<RECHARGE> - recharge for the target week (e.g., calculated from C<water_balance> in L<Meteorology::Palmer>)

=item * C<RUNOFF> - runoff for the target week (e.g., calculated from C<water_balance> in L<Meteorology::Palmer>)

=back

All input units must be in B<inches>. Optionally also accepts C<PREV_SM_UPPER> and C<PREV_SM_LOWER> parameters 
(must be supplied together) to compute the mean period field-capacity fraction.

Returns a hash ref containing C<CMI>, C<ETAI>, and C<GWAI>.

=cut

sub cmi {
    my $self   = shift;
    my $class  = ref($self);
    my $method = "${class} (cmi)";
    my $args   = shift;
    croak("$method - Argument required and must be a hash ref") unless (ref($args) && reftype($args) eq 'HASH');

    my @req = qw(PREV_ETAI PREV_GWAI SM_UPPER SM_LOWER ET ET_CLIMO PET PET_CLIMO RECHARGE RUNOFF);

    foreach my $k (@req) {
        croak("$method - $k parameter is undefined") unless(defined($args->{$k}));
    }

    croak("$method - Both PREV_SM_UPPER and PREV_SM_LOWER must be defined when either is supplied") if(defined($args->{PREV_SM_UPPER}) xor defined($args->{PREV_SM_LOWER}));

    my $has_prev_sm = defined($args->{PREV_SM_UPPER}) && defined($args->{PREV_SM_LOWER});
    my @all_keys    = $has_prev_sm ? (@req, qw(PREV_SM_UPPER PREV_SM_LOWER)) : @req;

    if ($self->{PDL_MODE}) {
        my $ac = Array::Compare->new();

        foreach my $k (@all_keys) {
            croak("$method - In PDL mode, but $k is not a PDL object")   unless(blessed($args->{$k}) && $args->{$k}->isa('PDL'));
            my @dims = $args->{$k}->dims;
            croak("$method - $k dimensions do not match AWC dimensions") unless($ac->compare($self->{DIMS}, \@dims));
        }

        my $awc     = $self->{AWC};
        my $sm_tot  = $args->{SM_UPPER} + $args->{SM_LOWER};
        my $pct_fc  = $awc->zeros;
        my $pos_awc = $awc > 0;

        if ($has_prev_sm) {
            my $prev_tot = $args->{PREV_SM_UPPER} + $args->{PREV_SM_LOWER};
            $pct_fc->where($pos_awc) .= (0.5 * ($prev_tot + $sm_tot) / $awc)->where($pos_awc);
        }
        else {
            $pct_fc->where($pos_awc) .= ($sm_tot / $awc)->where($pos_awc);
        }
        $pct_fc = $pct_fc->lclip(0.0)->hclip(1.0);

        my $et       = $args->{ET};
        my $et_clim  = $args->{ET_CLIMO};
        my $pet      = $args->{PET};
        my $pet_clim = $args->{PET_CLIMO};
        my $recharge = $args->{RECHARGE}->lclip(0.0);
        my $runoff   = $args->{RUNOFF}->lclip(0.0);

        my $alpha  = $pet_clim->zeros;
        my $m_petc = ($pet_clim != 0) & $pet_clim->isfinite;
        $alpha->where($m_petc) .= ($et_clim / $pet_clim)->where($m_petc);

        my $eta     = $pet_clim->zeros;
        my $m_alpha = $alpha > 0;
        $eta->where($m_alpha) .= (1.8 * ($et - $alpha * $pet) / sqrt($alpha))->where($m_alpha);

        my $etai    = 0.67 * $args->{PREV_ETAI} + $eta;
        my $m_pos_e = $etai > 0;
        $etai->where($m_pos_e) .= ($pct_fc * $etai)->where($m_pos_e);

        my $pgwai = $args->{PREV_GWAI};
        my $H     = $pgwai->zeros;
        my $m_gt1 = $pgwai > 1.0;
        my $m_mid = ($pgwai > 0.5) & !$m_gt1;
        my $m_low = ($pgwai > 0.0) & ($pgwai <= 0.5);
        $H->where($m_gt1) .= (0.5 * $pgwai)->where($m_gt1);
        $H->where($m_mid) .= 0.5;
        $H->where($m_low) .= $pgwai->where($m_low);

        my $gwai = ($pgwai - $H) + $runoff + $pct_fc * $recharge;
        my $cmi  = $etai + $gwai;

        # Propagate non-finite inputs cleanly across all outputs
        my $bad = !$awc->isfinite;

        foreach my $k (@all_keys) {
            $bad |= !$args->{$k}->isfinite;
        }

        if ($bad->any) {
            my $nan = PDL->pdl('nan');

            foreach my $arr ($cmi, $etai, $gwai) {
                $arr->where($bad) .= $nan;
            }

        }

        return {
            CMI  => $cmi,
            ETAI => $etai,
            GWAI => $gwai,
        };

    }
    else {  # SCALAR MODE
        my $is_nan = 0;

        foreach my $k (@all_keys) {
            croak("$method - $k parameter must be numeric") unless(looks_like_number($args->{$k}));

            if ($args->{$k} != $args->{$k} || abs($args->{$k}) == 9**9**9) {
                $is_nan = 1;
            }

        }

        if ($is_nan) {
            my $NAN = 0 + 'NaN';

            return {
                CMI  => $NAN,
                ETAI => $NAN,
                GWAI => $NAN,
            };

        }

        my $awc    = $self->{AWC};
        my $sm_tot = $args->{SM_UPPER} + $args->{SM_LOWER};
        my $pct_fc = 0.0;

        if ($awc > 0) {
            $pct_fc = $has_prev_sm
                ? 0.5 * (($args->{PREV_SM_UPPER} + $args->{PREV_SM_LOWER}) + $sm_tot) / $awc
                : $sm_tot / $awc;
        }

        if($pct_fc < 0.0) { $pct_fc = 0.0; }
        if($pct_fc > 1.0) { $pct_fc = 1.0; }

        my $et       = $args->{ET};
        my $et_clim  = $args->{ET_CLIMO};
        my $pet      = $args->{PET};
        my $pet_clim = $args->{PET_CLIMO};
        my $recharge = $args->{RECHARGE} < 0 ? 0 : $args->{RECHARGE};
        my $runoff   = $args->{RUNOFF}   < 0 ? 0 : $args->{RUNOFF};

        my $alpha = $pet_clim != 0 ? ($et_clim / $pet_clim) : 0.0;
        my $eta   = $alpha > 0 ? (1.8 * ($et - $alpha * $pet) / sqrt($alpha)) : 0.0;
        my $etai  = 0.67 * $args->{PREV_ETAI} + $eta;
        $etai     = $pct_fc * $etai if ($etai > 0);

        my $pgwai = $args->{PREV_GWAI};
        my $H     = 0.0;
        if ($pgwai > 1.0)    { $H = 0.5 * $pgwai; }
        elsif ($pgwai > 0.5) { $H = 0.5;          }
        elsif ($pgwai > 0.0) { $H = $pgwai;       }

        my $gwai = ($pgwai - $H) + $runoff + $pct_fc * $recharge;
        my $cmi  = $etai + $gwai;

        return {
            CMI  => $cmi,
            ETAI => $etai,
            GWAI => $gwai,
        };

    }

}

=head1 SEE ALSO

=over 4

=item * L<Meteorology::Palmer>

=item * L<Meteorology::PET>

=item * L<PDL>

=back

=head1 REFERENCES

=over 4

=item * Palmer, Wayne C., 1968: Keeping track of crop moisture conditions, nationwide: The new Crop Moisture Index. I<Weatherwise>, 21, 156-161.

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
