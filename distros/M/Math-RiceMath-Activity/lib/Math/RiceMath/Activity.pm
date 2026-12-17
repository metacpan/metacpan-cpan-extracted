package Math::RiceMath::Activity;

use strict;
use warnings;

use Exporter 'import';

our $VERSION = 'v0.1.2';
our @EXPORT_OK;
use Math::RiceMath::Activity::FFI;
my @functions = (
    [qw(unifac_work_len rm_activity_unifac_work_len n g)],
    [qw(unifac_ln_gamma rm_activity_unifac_ln_gamma groups psi t x work out)],
    [qw(unifac_gibbs_excess rm_activity_unifac_gibbs_excess groups psi t x work)],
    [qw(unifac_dortmund_ln_gamma rm_activity_unifac_dortmund_ln_gamma groups psi t x work out)],
    [qw(unifac_dortmund_gibbs_excess rm_activity_unifac_dortmund_gibbs_excess groups psi t x work)],
    [qw(uniquac_ln_gamma rm_activity_uniquac_ln_gamma r q tau t x work out)],
    [qw(uniquac_ln_gamma_dn rm_activity_uniquac_ln_gamma_dn r q tau t x work out)],
    [qw(uniquac_gibbs_excess rm_activity_uniquac_gibbs_excess r q tau t x)],
    [qw(bubble_pressure rm_activity_bubble_pressure psat x ln_gamma y)],
    [qw(dew_pressure rm_activity_dew_pressure psat y ln_gamma work x)],
    [qw(wilson_ln_gamma rm_activity_wilson_ln_gamma lambda t x work out)],
    [qw(wilson_gibbs_excess rm_activity_wilson_gibbs_excess lambda t x)],
    [qw(margules_ln_gamma rm_activity_margules_ln_gamma a12 a21 x1)],
    [qw(margules_gibbs_excess rm_activity_margules_gibbs_excess a12 a21 x1)],
    [qw(van_laar_ln_gamma rm_activity_van_laar_ln_gamma a12 a21 x1)],
    [qw(van_laar_gibbs_excess rm_activity_van_laar_gibbs_excess a12 a21 x1)],
    [qw(margules_ln_gamma_dx rm_activity_margules_ln_gamma_dx a12 a21 x1)],
    [qw(margules_stability rm_activity_margules_stability a12 a21 x1)],
    [qw(van_laar_ln_gamma_dx rm_activity_van_laar_ln_gamma_dx a12 a21 x1)],
    [qw(van_laar_stability rm_activity_van_laar_stability a12 a21 x1)],
    [qw(nrtl_ln_gamma_dn rm_activity_nrtl_ln_gamma_dn tau alpha t x work out)],
    [qw(nrtl_ln_gamma rm_activity_nrtl_ln_gamma tau alpha t x work out)],
    [qw(nrtl_gibbs_excess rm_activity_nrtl_gibbs_excess tau alpha t x)],
    [qw(regular_ln_gamma rm_activity_regular_ln_gamma v delta t x out)],
    [qw(regular_gibbs_excess rm_activity_regular_gibbs_excess v delta t x)],
    [qw(regular_flory_huggins_ln_gamma rm_activity_regular_flory_huggins_ln_gamma v delta t x out)],
    [   qw(regular_flory_huggins_gibbs_excess rm_activity_regular_flory_huggins_gibbs_excess v delta t x)
    ],
    [qw(regular_ln_gamma_dn rm_activity_regular_ln_gamma_dn v delta t x out)],
    [   qw(regular_flory_huggins_ln_gamma_dn rm_activity_regular_flory_huggins_ln_gamma_dn v delta t x out)
    ],
);

for my $row (@functions) {
    my ( $base, $c_name, @arguments ) = @{$row};
    my $family = $base =~ /\A(nrtl|regular)_/xms ? $1 : 'binary';
    my $scalar = $base =~ /(?:gibbs_excess|stability)\z/xms;
    for my $f32 ( 0, 1 ) {
        my $name = $base . ( $f32 ? '_f32' : q{} );
        push @EXPORT_OK, $name;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the public binding table.
        *{$name}
            = $base =~ /\A(?:unifac|uniquac|wilson|bubble|dew)/xms
            ? Math::RiceMath::Activity::FFI::part3( $c_name, $f32 )
            : Math::RiceMath::Activity::FFI::binding( $c_name, $family, $scalar, $f32 );
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Activity - activity coefficient models over the ricemath C library

=head1 SYNOPSIS

    use Math::RiceMath::Activity;
    print $Math::RiceMath::Activity::VERSION, "\n";

=head1 DESCRIPTION

Bindings use L<FFI::Platypus>; imports use C<@EXPORT_OK>. C<tau> is a hash
with C<n> and optional array references C<a>, C<b>, C<e>, C<f>.
Arrays are references. C<work> holds at least C<2*n> doubles.
C<out> has exactly C<n> entries, or C<n*n> for derivatives. Array functions
write and return C<out>; binary pair functions return a two-element array reference.
Scalar functions return a number.
The C<_f32> forms round inputs and outputs to native float; work remains double.
Derivative matrices are row-major C<sum(x) * d(ln gamma_i)/dN_j>.

=head1 FUNCTIONS

C<unifac_work_len(n g)>, C<unifac_work_len_f32(n g)>
C<unifac_ln_gamma(groups psi t x work out)>, C<unifac_ln_gamma_f32(groups psi t x work out)>
C<unifac_gibbs_excess(groups psi t x work)>, C<unifac_gibbs_excess_f32(groups psi t x work)>
C<unifac_dortmund_ln_gamma(groups psi t x work out)>, C<unifac_dortmund_ln_gamma_f32(groups psi t x work out)>
C<unifac_dortmund_gibbs_excess(groups psi t x work)>, C<unifac_dortmund_gibbs_excess_f32(groups psi t x work)>
C<uniquac_ln_gamma(r q tau t x work out)>, C<uniquac_ln_gamma_f32(r q tau t x work out)>
C<uniquac_ln_gamma_dn(r q tau t x work out)>, C<uniquac_ln_gamma_dn_f32(r q tau t x work out)>
C<uniquac_gibbs_excess(r q tau t x)>, C<uniquac_gibbs_excess_f32(r q tau t x)>
C<bubble_pressure(psat x ln_gamma y)>, C<bubble_pressure_f32(psat x ln_gamma y)>
C<dew_pressure(psat y ln_gamma work x)>, C<dew_pressure_f32(psat y ln_gamma work x)>
C<wilson_ln_gamma(lambda t x work out)>, C<wilson_ln_gamma_f32(lambda t x work out)>
C<wilson_gibbs_excess(lambda t x)>, C<wilson_gibbs_excess_f32(lambda t x)>

C<margules_ln_gamma(a12 a21 x1)>, C<margules_ln_gamma_f32(a12 a21 x1)>
C<margules_gibbs_excess(a12 a21 x1)>, C<margules_gibbs_excess_f32(a12 a21 x1)>
C<van_laar_ln_gamma(a12 a21 x1)>, C<van_laar_ln_gamma_f32(a12 a21 x1)>
C<van_laar_gibbs_excess(a12 a21 x1)>, C<van_laar_gibbs_excess_f32(a12 a21 x1)>
C<margules_ln_gamma_dx(a12 a21 x1)>, C<margules_ln_gamma_dx_f32(a12 a21 x1)>
C<margules_stability(a12 a21 x1)>, C<margules_stability_f32(a12 a21 x1)>
C<van_laar_ln_gamma_dx(a12 a21 x1)>, C<van_laar_ln_gamma_dx_f32(a12 a21 x1)>
C<van_laar_stability(a12 a21 x1)>, C<van_laar_stability_f32(a12 a21 x1)>
C<nrtl_ln_gamma_dn(tau alpha t x work out)>, C<nrtl_ln_gamma_dn_f32(tau alpha t x work out)>
C<nrtl_ln_gamma(tau alpha t x work out)>, C<nrtl_ln_gamma_f32(tau alpha t x work out)>
C<nrtl_gibbs_excess(tau alpha t x)>, C<nrtl_gibbs_excess_f32(tau alpha t x)>
C<regular_ln_gamma(v delta t x out)>, C<regular_ln_gamma_f32(v delta t x out)>
C<regular_gibbs_excess(v delta t x)>, C<regular_gibbs_excess_f32(v delta t x)>
C<regular_flory_huggins_ln_gamma(v delta t x out)>, C<regular_flory_huggins_ln_gamma_f32(v delta t x out)>
C<regular_flory_huggins_gibbs_excess(v delta t x)>, C<regular_flory_huggins_gibbs_excess_f32(v delta t x)>
C<regular_ln_gamma_dn(v delta t x out)>, C<regular_ln_gamma_dn_f32(v delta t x out)>
C<regular_flory_huggins_ln_gamma_dn(v delta t x out)>, C<regular_flory_huggins_ln_gamma_dn_f32(v delta t x out)>

C<groups> is a hash with C<n>, C<m>, and array references C<r>, C<q>,
C<main> (zero-based main-group indices), and C<nu> (row-major counts).
C<psi> and C<lambda> have the same layout as C<tau>. UNIFAC scratch
length comes from C<unifac_work_len(n g)>; its C<_f32> alias returns the
same integer. Wilson and UNIQUAC scratch need C<n> doubles.
VLE functions return pressure and write the supplied phase array. Dew scratch
uses the result precision. C<ln_gamma> is a code reference called synchronously
with composition and output array references; it fills the output with logarithms.
A callback exception is caught inside the closure and rethrown unchanged after
C returns. Callbacks may call model bindings and must not retain native pointers.

=head1 ERRORS

Nonzero C status throws a L<Math::RiceMath::Activity::Error> subclass with the
C detail fields. Numeric fields absent from the set mask are undef. Every call
owns its detail record. Missing libraries throw C<Error::LibraryNotFound>.
Set C<RICEMATH_ACTIVITY_LIB> to the native library file. A missing explicit
file fails immediately. An empty value uses normal discovery.

Discovery checks optional C<Alien::RiceMath>, installed
C<auto/share/dist/Math-RiceMath-Activity> directories under C<@INC>, optional
C<FFI::CheckLib>, library search paths and standard library directories.
The repository C<target/release> directory is the final fallback.
Linux uses C<libricemath_activity_capi.so>. macOS uses
C<libricemath_activity_capi.dylib>. Windows uses C<ricemath_activity_capi.dll>
or C<libricemath_activity_capi.dll>.
Get prebuilt archives from
L<https://github.com/ricemath/ricemath-activity/releases>.

=head1 LICENSE

MIT OR Apache-2.0

=cut
