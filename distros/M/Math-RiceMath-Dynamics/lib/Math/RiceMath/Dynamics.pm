package Math::RiceMath::Dynamics;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Dynamics::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @functions = map { [ split /;/xms, $_, -1 ] } split /\n/xms, <<'FUNCTIONS';
free_response;sys u0 v0 t;sys u0 v0 t +result:result;u v a
central_difference;sys dt p init out;sys dt p:p #p init:pair +out:p3;
rayleigh_coefficients;omega_i omega_j zeta_i zeta_j;omega_i omega_j zeta_i zeta_j +result:result;a0 a1
rayleigh_ratio;a0 a1 omega;a0 a1 omega +result:result;value
zeta_from_decay;u_first u_last cycles;u_first u_last cycles +result:result;value
zeta_from_half_power;f1 f2;f1 f2 +result:result;value
rayleigh_damping_matrix;a0 a1 m k n c;a0 a1 m:nn k:nn n +c:nn;
modal_damping_matrix;m phi omega2 zeta n work c;m:nn phi:nn omega2:n zeta:n n +work:nn +c:nn;
modal_damping_ratios;c phi omega2 n zeta;c:nn phi:nn omega2:n n +zeta:n;
harmonic_response;zeta r;zeta r +result:result;rd phase rv ra tr
resonance_peak;zeta;zeta +result:result;r_peak rd_peak
modes_work_len;n;n;value
modes;k m n omega2 phi work;k:nn m:nn n +omega2:n +phi:nn +work:modes;
newmark;sys gamma beta dt p init out;sys gamma beta dt p:p #p init:pair +out:p3;
newmark_bilinear;sys yield_force hardening dt p out;sys yield_force hardening dt p:p #p +out:p4;
newmark_mdof_work_len;n;n;value
newmark_mdof;matrices n dt p init work out;m:nn c:nn k:nn n dt p:p #p u0:n v0:n +work:mdof +out:p3;
piecewise_exact;sys dt p init out;sys dt p:p #p init:pair +out:p3;
piecewise_peak;sys dt p;sys dt p:p #p +result:result;value
energy_history;sys dt ag out;sys dt ag:ag #ag +out:ag4;
input_energy_spectrum;ag dt zeta periods out;ag:ag #ag dt zeta periods:periods #periods +out:periods2;
participation;m n phi iota;m:nn n phi:n iota:n +result:result;gamma effective_mass
srss;r;r:r #r +result:result;value
cqc_correlation;beta zeta;beta zeta +result:result;value
cqc;r omega zeta;r:r #r omega:omega #omega zeta +result:result;value
modal_time_history;basis zeta ag dt dof work out;omega2:n phi:nn n gamma:n zeta ag:ag #ag dt dof +work:ag3 +out:ag;
modal_force_frf;omega2 phi n zeta force w out;omega2:n phi:nn n zeta force:n w +out:n2;
modal_ground_frf;basis zeta w out;omega2:n phi:nn n gamma:n zeta w +out:n2;
step_response;sys t;sys t +result:result;u v
rectangular_pulse_response;sys td t;sys td t +result:result;u v
ramp_step_response;sys tr t;sys tr t +result:result;u v
half_sine_pulse_response;sys td t;sys td t +result:result;u v
triangular_pulse_response;sys td t;sys td t +result:result;u v
response_spectrum;ag dt zeta periods out;ag:ag #ag dt zeta periods:periods #periods +out:periods3;
response_spectrum_total;ag dt zeta periods work out;ag:ag #ag dt zeta periods:periods #periods +work:ag3 +out:periods2;
ductility_demand;sys yield_force hardening dt ag work;sys yield_force hardening dt ag:ag #ag +work:ag4 +result:result;value
yield_strength_for_ductility;sys mu hardening dt ag work;sys mu hardening dt ag:ag #ag +work:ag4 +result:result;value
constant_ductility_spectrum;ag dt zeta mu hardening periods work out;ag:ag #ag dt zeta mu hardening periods:periods #periods +work:ag4 +out:periods3;
FUNCTIONS

for my $row (@functions) {
    my ( $name, $args, $wire, $fields ) = @{$row};
    for my $single ( 0, 1 ) {
        my $public = $name . ( $single                              ? '_f32' : q{} );
        my $cname  = $name . ( $single && $name !~ /_work_len\z/xms ? '_f32' : q{} );
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the public function table.
        *{$public}
            = Math::RiceMath::Dynamics::FFI::binding( $cname, $args, $wire, $fields, $single );
        push @EXPORT_OK, $public;
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Dynamics - Structural dynamics through the RiceMath C library

=head1 SYNOPSIS

    use Math::RiceMath::Dynamics qw(free_response);
    my $response = free_response({ omega => 2, zeta => 0.05 }, 1, 0, 0.1);

=head1 FUNCTIONS

Each function has an C<_f32> twin. Systems are {omega,zeta}; buffers are caller-sized
flat arrays. Matrices are row-major and phi is mode-major. Histories contain u,v,a
(also plastic displacement for bilinear); energies contain kinetic,strain,damping,input.
MDOF matrices is {m,c,k}, init is [u0,v0] arrays, and rows contain n values each of u,v,a.
Buffer functions modify arrays and return undef. Fixed results are hashes:
free={u,v,a}, harmonic={rd,phase,rv,ra,tr}, resonance={r_peak,rd_peak}, coefficients={a0,a1}.
Others return scalars. Work lengths are precision-independent; buffers must not alias.

C<free_response(sys, u0, v0, t)> C<central_difference(sys, dt, p, init, out)> C<rayleigh_coefficients(omega_i, omega_j, zeta_i, zeta_j)>
C<rayleigh_ratio(a0, a1, omega)> C<zeta_from_decay(u_first, u_last, cycles)> C<zeta_from_half_power(f1, f2)>
C<rayleigh_damping_matrix(a0, a1, m, k, n, c)> C<modal_damping_matrix(m, phi, omega2, zeta, n, work, c)>
C<modal_damping_ratios(c, phi, omega2, n, zeta)> C<harmonic_response(zeta, r)> C<resonance_peak(zeta)> C<modes_work_len(n)>
C<modes(k, m, n, omega2, phi, work)> C<newmark(sys, gamma, beta, dt, p, init, out)>
C<newmark_bilinear(sys, yield_force, hardening, dt, p, out)> C<newmark_mdof_work_len(n)>
C<newmark_mdof(matrices, n, dt, p, init, work, out)> C<piecewise_exact(sys, dt, p, init, out)> C<piecewise_peak(sys, dt, p)>
C<energy_history(sys, dt, ag, out)> C<input_energy_spectrum(ag, dt, zeta, periods, out)>

Modal basis is {omega2,phi,n,gamma}. Participation returns {gamma,effective_mass};
pulses return {u,v}. Modal history work has three values per sample, output one.
FRF output has [real,imaginary] per DOF. Spectrum output has [SD,PSV,PSA] per
period; total spectra have [SD,total acceleration]; constant ductility spectra
have [yield force,SD,ductility]. Spectrum work has three values per sample for
response_spectrum_total and four for the ductility functions. Tails are preserved;
work and earlier spectrum rows may change on error.

C<participation(m, n, phi, iota)>
C<srss(r)>
C<cqc_correlation(beta, zeta)>
C<cqc(r, omega, zeta)>
C<modal_time_history(basis, zeta, ag, dt, dof, work, out)>
C<modal_force_frf(omega2, phi, n, zeta, force, w, out)>
C<modal_ground_frf(basis, zeta, w, out)>
C<step_response(sys, t)>
C<rectangular_pulse_response(sys, td, t)>
C<ramp_step_response(sys, tr, t)>
C<half_sine_pulse_response(sys, td, t)>
C<triangular_pulse_response(sys, td, t)>
C<response_spectrum(ag, dt, zeta, periods, out)>
C<response_spectrum_total(ag, dt, zeta, periods, work, out)>
C<ductility_demand(sys, yield_force, hardening, dt, ag, work)>
C<yield_strength_for_ductility(sys, mu, hardening, dt, ag, work)>
C<constant_ductility_spectrum(ag, dt, zeta, mu, hardening, periods, work, out)>

=head1 ERRORS

Failures throw L<Math::RiceMath::Dynamics::Error> subclasses with a fresh C
detail per call. Missing libraries throw LibraryNotFound naming both paths.
RICEMATH_DYNAMICS_LIB overrides the repository release library.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
