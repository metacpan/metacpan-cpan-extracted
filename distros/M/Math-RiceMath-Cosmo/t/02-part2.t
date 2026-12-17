package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::Cosmo ();
use File::Spec            ();
use FindBin               ();

# Given no installed C library, when a standalone tester runs, then skip native checks.
my $library = eval { Math::RiceMath::Cosmo::FFI::library_path() };
plan( skip_all => "native C library required: $@" ) if !defined $library;

# Given no library at the override, when loading, then report both lookup places.
{
    local $ENV{RICEMATH_COSMO_LIB} = '/missing/ricemath-cosmo.so';
    my $e = dies { Math::RiceMath::Cosmo::FFI::library() };
    isa_ok( $e, ['Math::RiceMath::Cosmo::Error::LibraryNotFound'] );
    like( "$e", qr{RICEMATH_COSMO_LIB.*missing.*ricemath-cosmo/releases}x, 'lookup places' );
}

# Given two models, when each precision runs, then match bits captured from one
# Rust core run (Cosmology plus the corresponding free functions, without C/Perl).
my @reference = split /\s+/x, do { local $/ = undef; <DATA> };
while (@reference) {
    my ( $name, @bits ) = splice @reference, 0, 5;
    for my $single ( 0, 1 ) {
        my $public = $name . ( $single ? '_f32' : q{} );
        for my $i ( 0, 1 ) {
            my $c = { h0 => 70, om0 => 0.3 };
            $c = {
                h0          => 70,
                om0         => 0.4,
                ode0        => 0.5,
                kind        => 1,
                t_cmb0      => 2.725,
                n_eff       => 3.046,
                dark_energy => 2,
                w0          => -0.9,
                wa          => 0.2
                }
                if $i && $name !~ /^growth/x;
            my $x
                = $name =~ /^redshift/x
                ? ( $name =~ /modulus$/x ? ( 35, 40 )[$i] : ( 100, 1000 )[$i] )
                : ( 0.5, 2 )[$i];
            my $v = Math::RiceMath::Cosmo->can($public)->( $c, $x );
            my $expected = pack 'H*', $bits[ 2 * $single + $i ];
            is( pack( $single ? 'f>' : 'd>', $v ), $expected, "$public input $i Rust bits" );
        }
    }
}

# Given invalid inputs in all four modules, when called, then preserve the C detail.
for my $name (qw(omega_matter comoving_distance e_function redshift_at_comoving_distance)) {
    for my $single ( 0, 1 ) {
        my $suffix       = $single ? '_f32' : q{};
        my $params_class = 'Math::RiceMath::Cosmo::FFI::Params' . ( $single ? '32' : q{} );
        my $detail       = 'Math::RiceMath::Cosmo::FFI::Detail';
        my $number       = $single ? 'float' : 'double';
        my $c            = { h0 => 70, om0 => 0.3 };
        my $d            = $detail->new;
        my $out          = 0;
        my $fn = Math::RiceMath::Cosmo::FFI::library()->function( 'rm_cosmo_' . $name . $suffix,
            [ "record($params_class)*", $number, "$number*", "record($detail)*" ], 'sint32' );
        my $code = $fn->call( $params_class->new( %{$c} ), -1, \$out, $d );
        my ( $field, $reason ) = map {s/\0.*\z//srx} ( $d->field, $d->reason );
        my $e = dies { Math::RiceMath::Cosmo->can( $name . $suffix )->( $c, -1 ) };
        isa_ok( $e, ['Math::RiceMath::Cosmo::Error::InvalidInput'] );
        is( [ $e->status, $e->kind, $e->kind_name,   $e->position, $e->field, $e->reason ],
            [ $code,      1,        'invalid_input', 1,            $field,    $reason ],
            "$name$suffix detail"
        );
        is( $e->expected, undef, 'unset payload absent' );
        like( "$e", qr/\Q$reason\E/x, 'message contains reason' );
    }
}
for my $kind ( 1 .. 6 ) {
    my $d = Math::RiceMath::Cosmo::FFI::Detail->new(
        code           => $kind,
        set            => 31,
        expected       => 2,
        found          => 3,
        index          => 4,
        expected_value => 0.5,
        found_value    => 0.25
    );
    my $e = Math::RiceMath::Cosmo::Error->from_detail($d);
    my $class
        = (qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError))[ $kind - 1 ];
    isa_ok( $e, [ 'Math::RiceMath::Cosmo::Error::' . $class ] );
    is( [ $e->position, $e->expected, $e->found, $e->index, $e->expected_value, $e->found_value ],
        [ undef,        2,            3,         4,         0.5,                0.25 ],
        'kind and set payload'
    );
}
my $model = Math::RiceMath::Cosmo::model( { h0 => 70, om0 => 0.3 } );
is( [ @{$model}{qw(h0 om0 flat)} ], [ 70, 0.3, 1 ],                       'model result hash' );
is( Math::RiceMath::Cosmo::model_f32( { h0 => 70, om0 => 1 } )->{om0}, 1, 'f32 result hash' );
my $held = dies { Math::RiceMath::Cosmo::omega_matter( { h0 => -1 }, 0 ) };
Math::RiceMath::Cosmo::omega_matter( { h0 => 70, om0 => 1 }, 0 );
is( [ $held->position, $held->field ], [ 0, 'h0' ], 'model alias and per-call error lifetime' );
my $pod_path
    = File::Spec->catfile( $FindBin::Bin, File::Spec->updir, qw(lib Math RiceMath Cosmo.pm) );
open my $pod, '<', $pod_path or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
$text =~ s/.*__END__//sx;
close $pod;

for my $name (@Math::RiceMath::Cosmo::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\(/x, "$name has POD" );
}
done_testing;

1;

__DATA__
omega_matter 3fe2eb71fc434524 3feb69cf26a7cde3 3f175b90 3f5b4e78 omega_dark_energy 3fda291c077975b9 3fb24b0db82ef326 3ed148e1 3d92586e
omega_photon 0000000000000000 3f353c3aaa3dfd92 00000000 39a9e1d2 omega_neutrino 0000000000000000 3f2d613a79b2338a 00000000 396b09d0
omega_curvature 0000000000000000 3fb2428c3aab86b0 00000000 3d921464 critical_density 3a93830facbf6a4e 3ac1f48de5197cfb 149c187f 160fa470
dark_energy_density_scale 3ff0000000000000 3ffcd3e9e9942a22 3f800000 3fe69f50 dark_energy_w bff0000000000000 bfe8888888888889 bf800000 bf444444
growth_factor 3fe8bde6653dc5df 3fdaf8f75f10de5c 3f45ef34 3ed7c7b9 growth_rate 3fe7f99daebc00b2 3fee957b472cb3bc 3f3fcce8 3f74abe4
comoving_distance 409d828067caa41e 40b1e00ab4f4f87a 44ec1403 458f0055 luminosity_distance 40a621e04dd7fb16 40cb534dd60c4a00 45310f02 465a9a6e
angular_diameter_distance 4093ac559a871814 40984a0c4c7cb38f 449d62ad 44c25061 e_function 3ff4f021031b9eca 400c67b380d2a897 3fa78109 40633d9d
inv_e_function 3fe874012e9b95f1 3fd20662ab91da97 3f43a008 3e903315 hubble_parameter 4056e6a41b6635ad 406f116c54e66865 42b73522 43788b64
redshift_at_comoving_distance 3f980996fc3185fd 3fd080ca9d18e1c6 3cc04cb8 3e840655 redshift_at_luminosity_distance 3f977ed63e8bda5e 3fcac752d27d7eff 3cbbf6b2 3e563a96
redshift_at_distance_modulus 3f977ed63e8bda5e 3fcac752d27d7eff 3cbbf6b2 3e563a96
