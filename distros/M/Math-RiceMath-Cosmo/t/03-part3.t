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

my @models = (
    { h0 => 70, om0 => 0.3, t_cmb0 => 2.725, n_eff => 3.046 },
    {   h0          => 70,
        om0         => 0.4,
        ode0        => 0.5,
        kind        => 1,
        t_cmb0      => 2.725,
        n_eff       => 3.046,
        dark_energy => 2,
        w0          => -0.9,
        wa          => 0.2
    },
);

# The inputs after the model: two valid sets for each function.
my %inputs = (
    (   map { ( $_ => [ [0.5], [2] ] ) }
            qw(distance_modulus proper_kpc_per_arcmin
            comoving_kpc_per_arcmin lookback_time age transverse_comoving_distance
            particle_horizon comoving_volume differential_comoving_volume)
    ),
    ( map { ( $_ => [ [], [] ] ) } qw(hubble_time hubble_distance) ),
    redshift_at_lookback_time         => [ [3],             [8] ],
    redshift_at_age                   => [ [5],             [10] ],
    comoving_distance_between         => [ [ 0.1, 0.5 ],    [ 0.5, 2 ] ],
    angular_diameter_distance_between => [ [ 0.1, 0.5 ],    [ 0.5, 2 ] ],
    comoving_volume_between           => [ [ 0.1, 0.5 ],    [ 0.5, 2 ] ],
    sound_horizon                     => [ [ 0.049, 1100 ], [ 0.049, 1060 ] ],
);

# Given two models, when each precision runs, then match the bits of the Rust core.
# The bits come from one run of the Rust core functions directly (not the binding);
# f32 results are packed with 'f'.
my @reference = split /\s+/x, do { local $/ = undef; <DATA> };
my %seen;
while (@reference) {
    my ( $name, @bits ) = splice @reference, 0, 5;
    $seen{$name} = 1;
    for my $single ( 0, 1 ) {
        my $public = $name . ( $single ? '_f32' : q{} );
        for my $i ( 0, 1 ) {
            my $v = Math::RiceMath::Cosmo->can($public)->( $models[$i], @{ $inputs{$name}[$i] } );
            my $expected = pack 'H*', $bits[ 2 * $single + $i ];
            is( pack( $single ? 'f>' : 'd>', $v ), $expected, "$public input $i Rust bits" );
        }
    }
}
is( [ sort keys %seen ], [ sort keys %inputs ], 'every function of part 3 has a reference' );

# Given an invalid input in each module, when called, then preserve the C detail.
my %bad = (
    distance_modulus => [-1],
    lookback_time    => [-1],
    redshift_at_age  => [-1],
    particle_horizon => [-1],
    comoving_volume  => [-1],
);
for my $name ( sort keys %bad ) {
    for my $single ( 0, 1 ) {
        my $suffix       = $single ? '_f32' : q{};
        my $params_class = 'Math::RiceMath::Cosmo::FFI::Params' . ( $single ? '32' : q{} );
        my $detail       = 'Math::RiceMath::Cosmo::FFI::Detail';
        my $number       = $single ? 'float' : 'double';
        my $c            = $models[0];
        my $d            = $detail->new;
        my $out          = 0;
        my $fn = Math::RiceMath::Cosmo::FFI::library()->function( 'rm_cosmo_' . $name . $suffix,
            [ "record($params_class)*", $number, "$number*", "record($detail)*" ], 'sint32' );
        my $code = $fn->call( $params_class->new( %{$c} ), @{ $bad{$name} }, \$out, $d );
        my ( $field, $reason ) = map {s/\0.*\z//srx} ( $d->field, $d->reason );
        my $e = dies { Math::RiceMath::Cosmo->can( $name . $suffix )->( $c, @{ $bad{$name} } ) };
        isa_ok( $e, ['Math::RiceMath::Cosmo::Error::InvalidInput'] );
        is( [ $e->status, $e->kind, $e->kind_name,   $e->position, $e->field, $e->reason ],
            [ $code,      1,        'invalid_input', 1,            $field,    $reason ],
            "$name$suffix detail"
        );
    }
}

# Given equal endpoints, when a between function runs, then its interval is zero.
for my $single ( 0, 1 ) {
    my $suffix = $single ? '_f32' : q{};
    for my $name (
        qw(comoving_distance_between angular_diameter_distance_between
        comoving_volume_between)
        )
    {
        is( Math::RiceMath::Cosmo->can( $name . $suffix )->( $models[0], 0.5, 0.5 ),
            0, "$name$suffix equal endpoints" );
    }

    # Given no photons, when sound horizon runs, then it has no value.
    my $no_photons = dies {
        Math::RiceMath::Cosmo->can( 'sound_horizon' . $suffix )
            ->( { h0 => 70, om0 => 0.3 }, 0.049, 1100 );
    };
    isa_ok( $no_photons, ['Math::RiceMath::Cosmo::Error::NoValue'] );

    # Given excess baryons, when sound horizon runs, then name argument one.
    my $baryons = dies {
        Math::RiceMath::Cosmo->can( 'sound_horizon' . $suffix )->( $models[0], 0.4, 1100 );
    };
    isa_ok( $baryons, ['Math::RiceMath::Cosmo::Error::InvalidInput'] );
    is( [ $baryons->position, $baryons->field ], [ 1, 'ob0' ], 'baryon argument detail' );
}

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
distance_modulus 4045216b384db050 4046dd55ddfb67fc 42290b5a 4236eaae
proper_kpc_per_arcmin 4076e3c4e1181420 407c4307055ace0e 43b71e26 43e21837
comoving_kpc_per_arcmin 40812ad3a8d20f19 4095324544041a8a 4409569d 44a9922a
lookback_time 401429641f3f0ade 402263ec6ff0a51a 40a14b20 41131f63
age 4020d7b18071d959 4005c69680e977fe 4106bd8f 402e34ba
transverse_comoving_distance 409d82269b8b0d1d 40b23789395d86ab 44ec1133 4591bc49
particle_horizon 40c772d30e1fb3f6 40bd2ae87355824b 463b9698 45e95746
comoving_volume 421a46c191be7659 4257e70234f90dd9 50d23608 52bf380e
differential_comoving_volume 4205bd40852d141b 42186e6cb10668b9 502dea01 50c37364
hubble_time 402befda079b7d9a 402befda079b7d9a 415f7ed0 415f7ed0
hubble_distance 40b0babfd8adab9f 40b0babfd8adab9f 4585d5ff 4585d5ff
redshift_at_lookback_time 3fd0615b590eb772 3ff53996b713a2a5 3e830ada 3fa9ccb7
redshift_at_age 3ff35c5258d39f41 3fc4103e28be698c 3f9ae29d 3e20820b
comoving_distance_between 4096f858f9c00879 40a5e59b40d24672 44b7c2c8 452f2cda
angular_diameter_distance_between 408ea076a25560a1 408d6790008a8aec 447503b5 446b3c81
comoving_volume_between 4219fd94cd8ea4b2 425689ca237cb5c4 50cfeca3 52b44e52
sound_horizon 4061aef53b0d9ff3 4060c8cc24ba2627 430d77aa 43064662
