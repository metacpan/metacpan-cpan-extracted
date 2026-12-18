package Native;
use strict;
use warnings;

# Given a test that needs FFI::Platypus and the C library, when either is absent, then the test skips with the reason.
# Given RICEMATH_PERL_REQUIRE_NATIVE is set, when a needed part is absent, then the test dies instead of skipping.

sub _strict_or_skip {
    my ($why) = @_;
    die "$why (RICEMATH_PERL_REQUIRE_NATIVE is set: skipping is not allowed)\n"
        if $ENV{RICEMATH_PERL_REQUIRE_NATIVE};
    require Test2::Tools::Basic;
    Test2::Tools::Basic::skip_all($why);
    return;
}

sub reason {
    return 'FFI::Platypus is not installed' if !eval { require FFI::Platypus; 1 };
    my $ok = eval {
        require Math::RiceMath::EnergyBasic;
        Math::RiceMath::EnergyBasic::FFI::instance();
        1;
    };
    return if $ok;
    return 'the C library is not found: set RICEMATH_ENERGYBASIC_LIB';
}

sub skip_all_without_library {
    my $why = reason();
    _strict_or_skip($why) if defined $why;
    return;
}

sub skip_all_without_results {
    my ($in_clone) = @_;
    return if $in_clone || $ENV{RICEMATH_ENERGY_BASIC_RESULTS};
    _strict_or_skip('repository checkout required: RICEMATH_ENERGY_BASIC_RESULTS is not set');
    return;
}

1;
