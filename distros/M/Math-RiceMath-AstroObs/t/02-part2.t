package main;
use strict;
use warnings;
use Test2::V0;
use FindBin                  ();
use Carp                     qw(croak);
use Math::RiceMath::AstroObs qw(airmass_plane_parallel);

sub repository_results_unavailable {
    return !-e "$FindBin::Bin/../../.git" && !$ENV{RICEMATH_ASTRO_OBS_RESULTS};
}
plan skip_all => 'repository checkout required' if repository_results_unavailable();

{
    local $ENV{RICEMATH_ASTRO_OBS_LIB} = '/nonexistent/astroobs-library';
    my $missing = dies { airmass_plane_parallel(0) };
    isa_ok( $missing, ['Math::RiceMath::AstroObs::Error::LibraryNotFound'] );
    like(
        "$missing",
        qr{github.com/ricemath/ricemath-astro-obs/releases}xms,
        'missing library names archive URL'
    );
    like( "$missing", qr/RICEMATH_ASTRO_OBS_LIB=/xms, 'missing library names override' );
}
is( airmass_plane_parallel(0), 1, "zenith airmass" );
for my $case (
    [ airmass_spherical   => [ 0.5, 0 ],        "radius_ratio",  513 ],
    [ airmass_exponential => [ 0.5, 0 ],        "radius_ratio",  513 ],
    [ transmission        => [ -1, 2 ],         "optical_depth", 257 ],
    [ ab_magnitude        => [0],               "flux_density",  257 ],
    [ zenith_distance     => [ 0, 2, 0 ],       "declination",   513 ],
    [ langley_fit         => [ [], [] ],        'airmass',       257 ],
    [ langley_fit         => [ [ 1, 2 ], [3] ], 'magnitude',     769 ],
    )
{
    for my $suffix ( q{}, '_f32' ) {
        my ( $name, $args, $field, $status ) = @{$case};
        $name .= $suffix;
        my $error = dies { Math::RiceMath::AstroObs->can($name)->( @{$args} ) };
        isa_ok( $error, ["Math::RiceMath::AstroObs::Error::InvalidInput"] );
        is( $error->field,     $field,               "$name field" );
        is( $error->status,    $status,              "$name status" );
        is( $error->kind,      1,                    "$name kind" );
        is( $error->kind_name, "invalid_input",      "$name kind name" );
        is( $error->position,  ( $status >> 8 ) - 1, "$name position" );
        my %reasons = (
            radius_ratio  => 'must be finite and greater than 0',
            optical_depth => 'must be at least 0',
            flux_density  => 'must be finite and greater than 0',
            declination   => 'must be finite and in [-pi/2, pi/2]',
            airmass       => 'must contain at least two points',
            magnitude     => 'must have the same length as airmass'
        );
        is( $error->reason, $reasons{$field}, "$name C reason" );
        unlike( $error->reason, qr/\x00/xms, "$name reason has no padding" );
        is( $error->set,      0,     "$name numeric fields unset" );
        is( $error->expected, undef, "$name unset number" );
    }
}

my $saved = dies { Math::RiceMath::AstroObs::parallactic_angle( 0, 0, 0 ) };
isa_ok( $saved, ['Math::RiceMath::AstroObs::Error::NoValue'] );
is( $saved->position, undef, 'NoValue has no argument position' );
airmass_plane_parallel(0);
is( $saved->kind_name, 'no_value', 'later success does not overwrite saved error' );
for my $kind ( 1 .. 5 ) {
    my %numeric
        = ( expected => 7, found => 3, index => 2, expected_value => 1.5, found_value => 2.5 );
    my $detail = Math::RiceMath::AstroObs::FFI::Detail->new( code => $kind, set => 31, %numeric );
    my $error  = Math::RiceMath::AstroObs::Error->from_detail($detail);
    isa_ok(
        $error,
        [   'Math::RiceMath::AstroObs::Error::'
                . (qw(InvalidInput NoValue NullPointer Panic UnknownError))[ $kind - 1 ]
        ]
    );
    is( [ map { $error->$_() } qw(expected found index expected_value found_value) ],
        [ 7, 3, 2, 1.5, 2.5 ],
        'all set numeric fields retain their values'
    );
}

# Reference bits come from one native Rust core run, the gate fixture_results example.
my @numbers = qw(0 1 2 10 11 12 13 14 38 39 40 41 23 24 25 26 27 28 7 8 9 42 43);
my %names;
for my $i ( 0 .. $#numbers ) {
    $names{ $numbers[$i] } = $Math::RiceMath::AstroObs::EXPORT_OK[ 2 * $i ];
}
open my $results, '<', $ENV{RICEMATH_ASTRO_OBS_RESULTS}
    or croak 'Run tools/gate.sh for Rust results';
my @lines = <$results>;
close $results or croak 'Cannot close Rust results';
my %seen;
for my $line (@lines) {
    chomp $line;
    my ( $tag, $lane, $number, $case, $args, $values, $status ) = split /\t/xms, $line;
    next if $tag ne 'R' || !exists $names{$number} || $status;
    my $name = $names{$number} . ( $lane eq 'f32' ? '_f32' : q{} );
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    if ( $number == 38 ) {
        my $length = shift @args;
        @args = ( [ splice @args, 0, $length ], [@args] );
    }
    my $got    = Math::RiceMath::AstroObs->can($name)->(@args);
    my @got    = ref $got ? @{$got}{qw(slope intercept)} : ($got);
    my @want   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $values;
    my $format = $lane eq 'f32' ? 'f' : 'd';
    is( [ map { unpack 'H*', pack $format, $_ } @got ],
        [ map { unpack 'H*', pack $format, $_ } @want ],
        "$name $case Rust bits"
    );
    $seen{$name}{$args} = 1;
}
for my $name ( @Math::RiceMath::AstroObs::EXPORT_OK[ 0 .. 2 * @numbers - 1 ] ) {
    cmp_ok( scalar keys %{ $seen{$name} }, '>=', 2, "$name has two distinct valid inputs" );
}
open my $pod, '<', 'perl/lib/Math/RiceMath/AstroObs.pm' or croak 'Cannot read POD';
my $text = do { local $/ = undef; <$pod> };
close $pod or croak 'Cannot close POD';
for my $name (@Math::RiceMath::AstroObs::EXPORT_OK) {
    like( $text, qr/^=item [^\n]*\b\Q$name\E\b/mxs, "$name has POD" );
}
done_testing;
1;
