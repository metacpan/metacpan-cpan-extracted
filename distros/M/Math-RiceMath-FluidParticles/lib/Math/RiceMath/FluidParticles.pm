package Math::RiceMath::FluidParticles;

use strict;
use warnings;

use Carp qw(croak);
use Exporter 'import';
use Math::RiceMath::FluidParticles::Error ();
use Math::RiceMath::FluidParticles::FFI   ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

# One line for each public function: name, then the argument names. The C name is
# rm_fluidparticles_<name>, and <name>_f32 is the single precision twin.
my @TABLE = (
    [ 'stokes_drag_coefficient',                 're' ],
    [ 'oseen_drag_coefficient',                  're' ],
    [ 'schiller_naumann_drag_coefficient',       're' ],
    [ 'clift_gauvin_drag_coefficient',           're' ],
    [ 'haider_levenspiel_drag_coefficient',      're' ],
    [ 'morrison_drag_coefficient',               're' ],
    [ 'cheng_drag_coefficient',                  're' ],
    [ 'khan_richardson_drag_coefficient',        're' ],
    [ 'swamee_ojha_drag_coefficient',            're' ],
    [ 'rouse_drag_coefficient',                  're' ],
    [ 'ergun_minimum_fluidization_reynolds',     'ar', 'voidage', 'sphericity' ],
    [ 'wen_yu_minimum_fluidization_reynolds',    'ar' ],
    [ 'chitester_minimum_fluidization_reynolds', 'ar' ],
    [ 'grace_minimum_fluidization_reynolds',     'ar' ],
    [ 'richardson_zaki_exponent',                're', 'wall_ratio' ],
    [ 'garside_al_dibouni_exponent',             're' ],
    [ 'rowe_exponent',                           're' ],
    [ 'hindered_settling_velocity',              'v_terminal', 'voidage',    'n' ],
    [ 'expanded_bed_voidage',                    'velocity',   'v_terminal', 'n' ],
    [ 'francis_wall_factor',                     'wall_ratio' ],
    [ 'haberman_sayre_wall_factor',              'wall_ratio' ],
    [ 'munroe_wall_factor',                      'wall_ratio' ],
    [ 'di_felice_wall_factor',                   're',       'wall_ratio' ],
    [ 'particle_reynolds_number',                'velocity', 'diameter', 'rho_fluid', 'mu' ],
    [ 'packed_bed_reynolds_number', 'velocity', 'diameter',     'rho_fluid',    'mu', 'voidage' ],
    [ 'archimedes_number',          'diameter', 'rho_particle', 'rho_fluid',    'mu', 'g' ],
    [ 'dimensionless_diameter',     'diameter', 'rho_particle', 'rho_fluid',    'mu', 'g' ],
    [ 'dimensionless_velocity',     'velocity', 'rho_particle', 'rho_fluid',    'mu', 'g' ],
    [ 'stokes_number',              'velocity', 'diameter',     'rho_particle', 'mu', 'length' ],
    [ 'ferguson_church_dimensionless_velocity', 'd_star', 'c1', 'c2' ],
    [ 'ergun_pressure_gradient',         'diameter', 'voidage', 'velocity', 'rho_fluid', 'mu' ],
    [ 'kta_pressure_gradient',           'diameter', 'voidage', 'velocity', 'rho_fluid', 'mu' ],
    [ 'kozeny_carman_pressure_gradient', 'diameter', 'voidage', 'velocity', 'rho_fluid', 'mu' ],
    [ 'ergun_superficial_velocity',      'diameter', 'voidage', 'gradient', 'rho_fluid', 'mu' ],
    [ 'stokes_terminal_velocity',        'diameter', 'rho_particle', 'rho_fluid', 'mu',  'g' ],
    [ 'hadamard_rybczynski_factor',      'viscosity_ratio' ],
    [ 'hadamard_rybczynski_drag_coefficient', 're', 'viscosity_ratio' ],
    [   'hadamard_rybczynski_terminal_velocity',
        'diameter', 'rho_particle', 'rho_fluid', 'mu', 'mu_particle', 'g'
    ],
    [ 'haider_levenspiel_shape_drag_coefficient', 're', 'sphericity' ],
    [ 'ganser_drag_coefficient',                  're', 'sphericity' ],
    [ 'holzer_sommerfeld_drag_coefficient', 're',       'sphericity',     'crosswise_sphericity' ],
    [ 'tran_cong_drag_coefficient',         're',       'diameter_ratio', 'circularity' ],
    [ 'stokes_relaxation_time',             'diameter', 'rho_particle',   'mu' ],
    [ 'stokes_transient_velocity',          'time',     'tau',            'v0', 'v_terminal' ],
    [ 'stokes_transient_distance',          'time',     'tau',            'v0', 'v_terminal' ],
);

# Functions that take a drag law first: the law is a name, a code, or [ name, sphericity ].
my @LAW_NAME = qw(stokes oseen schiller_naumann clift_gauvin haider_levenspiel morrison cheng
    khan_richardson swamee_ojha rouse haider_levenspiel_shape ganser);
my %LAW_CODE = map { $LAW_NAME[$_] => $_ } 0 .. $#LAW_NAME;
my @LAW      = (
    [ 'drag_coefficient',  're' ],
    [ 'settling_velocity', 'diameter', 'rho_particle', 'rho_fluid', 'mu', 'g' ],
);

# Functions that take a Perl code ref last, as the drag coefficient of the Reynolds number.
my @CALLBACK = (
    [ 'terminal_reynolds_number', 'ar', 're_max' ],
    [ 'terminal_velocity', 'diameter', 'rho_particle', 'rho_fluid', 'mu', 'g', 're_max' ],
);

sub law_args {
    my ($law) = @_;
    my ( $name, $sphericity ) = ref $law eq 'ARRAY' ? @{$law} : ($law);
    croak 'the law is missing' if !defined $name;
    my $code = $name =~ /^\d+$/xms ? $name : $LAW_CODE{$name};
    croak "unknown drag law $name" if !defined $code || $code > $#LAW_NAME;
    return ( $code, $sphericity // 'NaN' + 0 );
}

sub define {
    my ( $name, $sub ) = @_;
    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the public subs are made from tables
    no strict 'refs';
    *{$name} = $sub;
    push @EXPORT_OK, $name;
    return;
}

for my $row (@LAW) {
    my ( $name, @arg ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my ( $type, $cname ) = ( $suffix ? 'float' : 'double', "rm_fluidparticles_$name$suffix" );
        define(
            $name . $suffix,
            sub {
                my ( $law, @rest ) = @_;
                croak "$name$suffix needs the law and " . scalar(@arg) . " arguments (@arg)"
                    if @rest != @arg;
                my ( $code, $sphericity ) = law_args($law);
                return Math::RiceMath::FluidParticles::FFI::call_with(
                    $cname, $type,
                    [ 'sint32', $type ],
                    [ $code,    $sphericity ], @rest
                );
            }
        );
    }
}

for my $row (@CALLBACK) {
    my ( $name, @arg ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my ( $type, $cname ) = ( $suffix ? 'float' : 'double', "rm_fluidparticles_$name$suffix" );
        define(
            $name . $suffix,
            sub {
                my $drag = pop;
                croak "$name$suffix needs (@arg, drag) and drag a code ref"
                    if @_ != @arg || ref $drag ne 'CODE';
                return Math::RiceMath::FluidParticles::FFI::call_drag( $cname, $type, $drag, @_ );
            }
        );
    }
}

for my $row (@TABLE) {
    my ( $name, @arg ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my $type  = $suffix ? 'float' : 'double';
        my $cname = "rm_fluidparticles_$name$suffix";
        my $count = scalar @arg;
        my $sub   = sub {
            croak "$name$suffix needs $count arguments (@arg)" if @_ != $count;
            return Math::RiceMath::FluidParticles::FFI::call( $cname, $type, @_ );
        };
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the public subs are made from the table
        no strict 'refs';
        *{ $name . $suffix } = $sub;
        push @EXPORT_OK, $name . $suffix;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::FluidParticles - Perl binding of the ricemath fluid particles C library

=head1 DESCRIPTION

This module binds the C library of the ricemath fluid particles crate with
L<FFI::Platypus>. Each function takes plain numbers in SI units and returns the result; the
C<_f32> twin computes in single precision. The library is found through the environment
variable C<RICEMATH_FLUID_PARTICLES_LIB> (a path), else under C<target/release/> of the
repository. Functions that the C library does not export yet are not bound.

=head1 FUNCTIONS

=head2 stokes_drag_coefficient, stokes_drag_coefficient_f32
oseen_drag_coefficient, oseen_drag_coefficient_f32
schiller_naumann_drag_coefficient, schiller_naumann_drag_coefficient_f32
clift_gauvin_drag_coefficient, clift_gauvin_drag_coefficient_f32
haider_levenspiel_drag_coefficient, haider_levenspiel_drag_coefficient_f32
morrison_drag_coefficient, morrison_drag_coefficient_f32
cheng_drag_coefficient, cheng_drag_coefficient_f32
khan_richardson_drag_coefficient, khan_richardson_drag_coefficient_f32
swamee_ojha_drag_coefficient, swamee_ojha_drag_coefficient_f32
rouse_drag_coefficient, rouse_drag_coefficient_f32

Each takes C<(re)> and returns the named sphere drag coefficient.

=head2 ergun_minimum_fluidization_reynolds, ergun_minimum_fluidization_reynolds_f32

C<(ar, voidage, sphericity)>: the Reynolds number at minimum fluidization from the Ergun equation.

=head2 wen_yu_minimum_fluidization_reynolds, wen_yu_minimum_fluidization_reynolds_f32

C<(ar)>: the Wen-Yu correlation of the Reynolds number at minimum fluidization.

=head2 chitester_minimum_fluidization_reynolds, chitester_minimum_fluidization_reynolds_f32

C<(ar)>: the Chitester correlation of the Reynolds number at minimum fluidization.

=head2 grace_minimum_fluidization_reynolds, grace_minimum_fluidization_reynolds_f32

C<(ar)>: the Grace correlation of the Reynolds number at minimum fluidization.

=head2 richardson_zaki_exponent, richardson_zaki_exponent_f32
garside_al_dibouni_exponent, garside_al_dibouni_exponent_f32
rowe_exponent, rowe_exponent_f32
hindered_settling_velocity, hindered_settling_velocity_f32
expanded_bed_voidage, expanded_bed_voidage_f32
francis_wall_factor, francis_wall_factor_f32
haberman_sayre_wall_factor, haberman_sayre_wall_factor_f32
munroe_wall_factor, munroe_wall_factor_f32
di_felice_wall_factor, di_felice_wall_factor_f32

Hindered settling: C<(re, wall_ratio)>, C<(re)>, C<(re)>, C<(v_terminal, voidage, n)>,
C<(velocity, v_terminal, n)>, then the wall factors C<(wall_ratio)> and, for Di Felice,
C<(re, wall_ratio)>.

=head2 particle_reynolds_number, particle_reynolds_number_f32
packed_bed_reynolds_number, packed_bed_reynolds_number_f32
archimedes_number, archimedes_number_f32
dimensionless_diameter, dimensionless_diameter_f32
dimensionless_velocity, dimensionless_velocity_f32
stokes_number, stokes_number_f32
ferguson_church_dimensionless_velocity, ferguson_church_dimensionless_velocity_f32

Dimensionless numbers. The arguments are the names of the Rust functions, in the same order,
for example C<particle_reynolds_number(velocity, diameter, rho_fluid, mu)>.

=head2 ergun_pressure_gradient, ergun_pressure_gradient_f32
kta_pressure_gradient, kta_pressure_gradient_f32
kozeny_carman_pressure_gradient, kozeny_carman_pressure_gradient_f32
ergun_superficial_velocity, ergun_superficial_velocity_f32

Packed bed: C<(diameter, voidage, velocity, rho_fluid, mu)>; the last one takes C<gradient> in
the place of C<velocity>.

=head2 stokes_terminal_velocity, stokes_terminal_velocity_f32

C<(diameter, rho_particle, rho_fluid, mu, g)>: the terminal velocity in the Stokes regime.

=head2 terminal_reynolds_number, terminal_reynolds_number_f32
terminal_velocity, terminal_velocity_f32

C<terminal_reynolds_number(ar, re_max, drag)> and
C<terminal_velocity(diameter, rho_particle, rho_fluid, mu, g, re_max, drag)>. The last argument
is a code ref that takes the Reynolds number and returns the drag coefficient. A C<die> in it
is caught, the library gets NaN, and the same exception is thrown again after the C call.

=head2 hadamard_rybczynski_factor, hadamard_rybczynski_factor_f32
hadamard_rybczynski_drag_coefficient, hadamard_rybczynski_drag_coefficient_f32
hadamard_rybczynski_terminal_velocity, hadamard_rybczynski_terminal_velocity_f32
haider_levenspiel_shape_drag_coefficient, haider_levenspiel_shape_drag_coefficient_f32
ganser_drag_coefficient, ganser_drag_coefficient_f32
holzer_sommerfeld_drag_coefficient, holzer_sommerfeld_drag_coefficient_f32
tran_cong_drag_coefficient, tran_cong_drag_coefficient_f32

Drag of drops and of shaped particles; the arguments are the names of the Rust functions.

=head2 drag_coefficient, drag_coefficient_f32
settling_velocity, settling_velocity_f32

C<drag_coefficient(law, re)> and
C<settling_velocity(law, diameter, rho_particle, rho_fluid, mu, g)>. The C<law> is a name
(C<stokes>, C<oseen>, C<schiller_naumann>, C<clift_gauvin>, C<haider_levenspiel>, C<morrison>,
C<cheng>, C<khan_richardson>, C<swamee_ojha>, C<rouse>, C<haider_levenspiel_shape>, C<ganser>),
a code, or C<[name, sphericity]> for the two shape laws.

=head2 stokes_relaxation_time, stokes_relaxation_time_f32
stokes_transient_velocity, stokes_transient_velocity_f32
stokes_transient_distance, stokes_transient_distance_f32

C<(diameter, rho_particle, mu)>, C<(time, tau, v0, v_terminal)> and C<(time, tau, v0, v_terminal)>.

=head1 ERRORS

A non-zero C status throws an object of a class below
L<Math::RiceMath::FluidParticles::Error>: C<InvalidInput>, C<OutOfRange>, C<NoValue>,
C<NoConvergence>, C<NullPointer>, C<Panic> or C<UnknownError>. A missing library throws
C<LibraryNotFound>. The object has the fields C<status>, C<kind>, C<kind_name>, C<field>,
C<reason> and C<position>, and the number fields that the C detail marks.

=head1 LICENSE

MIT OR Apache-2.0

=cut
