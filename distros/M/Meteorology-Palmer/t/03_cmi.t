use strict;
use warnings;
use Test::More;

use Meteorology::CMI;

my $HAVE_PDL = eval { require PDL; PDL->import; 1 };
my $TOL = 1e-6;

sub is_close {
    my ($got, $exp, $label, $tol) = @_;
    $tol = $TOL unless defined $tol;
    ok(abs($got - $exp) <= $tol, "$label (got=$got, exp=$exp)");
}

# -------------------------------------------------------------------------
# 1. Constructor validation
# -------------------------------------------------------------------------
{
    my $cmi = Meteorology::CMI->new({ AWC => 6.0 });
    ok($cmi, 'CMI new() succeeds in scalar mode');

    eval { Meteorology::CMI->new({ AWC => 0 }) };
    ok($@, 'CMI new() croaks on zero AWC');

    eval { Meteorology::CMI->new({ AWC => -2.0 }) };
    ok($@, 'CMI new() croaks on negative AWC');
}

# -------------------------------------------------------------------------
# 2. cmi() calculation, paired PREV_SM validation, and NaN propagation
# -------------------------------------------------------------------------
{
    my $cmi = Meteorology::CMI->new({ AWC => 6.0 });

    my $res = $cmi->cmi({
        PREV_ETAI => 0.0,
        PREV_GWAI => 1.2,
        SM_UPPER  => 1.0,
        SM_LOWER  => 2.0,   # pct_fc = 3 / 6 = 0.5
        ET        => 2.0,
        ET_CLIMO  => 1.0,
        PET       => 2.0,
        PET_CLIMO => 4.0,   # alpha = 0.25, sqrt(alpha) = 0.5
        RECHARGE  => 0.4,
        RUNOFF    => 0.2,
    });
    # eta = 1.8 * (2.0 - 0.25 * 2.0) / 0.5 = 5.4; etai = 0.5 * 5.4 = 2.7
    # H = 0.5 * 1.2 = 0.6; gwai = (1.2 - 0.6) + 0.2 + 0.5 * 0.4 = 1.0
    is_close($res->{ETAI}, 2.7, 'scalar ETAI');
    is_close($res->{GWAI}, 1.0, 'scalar GWAI');
    is_close($res->{CMI},  3.7, 'scalar CMI');

    eval {
        $cmi->cmi({
            PREV_ETAI => 0.0, PREV_GWAI => 0.0, SM_UPPER => 1.0, SM_LOWER => 2.0,
            PREV_SM_UPPER => 1.0,
            ET => 1.0, ET_CLIMO => 1.0, PET => 2.0, PET_CLIMO => 2.0,
            RECHARGE => 0.0, RUNOFF => 0.0,
        });
    };
    ok($@, 'cmi() croaks when PREV_SM_UPPER supplied without PREV_SM_LOWER');

    my $nan = 0 + 'NaN';
    my $res_nan = $cmi->cmi({
        PREV_ETAI => $nan, PREV_GWAI => 0.0, SM_UPPER => 1.0, SM_LOWER => 2.0,
        ET => 1.0, ET_CLIMO => 1.0, PET => 2.0, PET_CLIMO => 2.0,
        RECHARGE => 0.0, RUNOFF => 0.0,
    });
    ok($res_nan->{CMI} != $res_nan->{CMI}, 'scalar NaN propagates to CMI');
}

# -------------------------------------------------------------------------
# 3. PDL parity
# -------------------------------------------------------------------------
SKIP: {
    skip 'PDL not installed', 3 unless $HAVE_PDL;

    my $cmi = Meteorology::CMI->new({ AWC => PDL->pdl([6.0, 6.0]) });
    my $res = $cmi->cmi({
        PREV_ETAI => PDL->pdl([0.0, 0.0]),
        PREV_GWAI => PDL->pdl([1.2, 0.4]),
        SM_UPPER  => PDL->pdl([1.0, 1.0]),
        SM_LOWER  => PDL->pdl([2.0, 2.0]),
        ET        => PDL->pdl([2.0, 2.0]),
        ET_CLIMO  => PDL->pdl([1.0, 1.0]),
        PET       => PDL->pdl([2.0, 2.0]),
        PET_CLIMO => PDL->pdl([4.0, 4.0]),
        RECHARGE  => PDL->pdl([0.4, 0.0]),
        RUNOFF    => PDL->pdl([0.2, 0.0]),
    });
    is_close($res->{ETAI}->at(0), 2.7, 'PDL ETAI');
    is_close($res->{GWAI}->at(0), 1.0, 'PDL GWAI');
    is_close($res->{CMI}->at(0),  3.7, 'PDL CMI');
}

done_testing;
