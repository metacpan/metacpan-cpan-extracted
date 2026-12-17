package main;

use strict;
use warnings;
use Test2::V0;
use Carp                  qw(croak);
use Math::RiceMath::Steam ();

plan( skip_all => 'Rust fixture results are not available outside the repository' )
    if !defined $ENV{RICEMATH_STEAM_RESULTS} && !-f 'target/perl/fixture_results.tsv';

my @names = qw(region5 region5_thermal_coefficients region5_ph region5_ps region_of
    state_pt saturated_liquid saturated_vapor state_ph state_ps thermal_coefficients_pt
    quality_ph quality_ps wet_properties_px surface_tension viscosity);
my @fields  = qw(p t rho v u h s cp cv w);
my @exports = map { ( $_, "${_}_f32" ) } @names;
ok( Math::RiceMath::Steam->can($_), "$_ exists" ) for @exports;

# Given Rust results from one run of cargo run -p ricemath-steam-wasm
# --example fixture_results, when Perl calls part 3, then all result bits agree.
my $results = $ENV{RICEMATH_STEAM_RESULTS} // 'target/perl/fixture_results.tsv';
## no critic (InputOutput::RequireBriefOpen) -- Stream the Rust replay without buffering.
open my $fh, '<', $results or croak "Rust results $results: $!";
my $seen = replay($fh);
close $fh or croak "Rust results: $!";
ok( scalar keys %{ $seen->{$_} // {} } >= 2, "$_ has two distinct valid inputs" ) for @exports;

sub replay {
    my ($stream) = @_;
    my %seen;
    while ( my $line = <$stream> ) {
        chomp $line;
        my ( $tag, $type, $id, $case, $args, $bits, $status, $field ) = split /\t/xms, $line;
        next if $tag ne 'R' || $id < 14 || $id > 29;
        my $name = $names[ $id - 14 ] . ( $type eq 'f32' ? '_f32' : q{} );
        my $call = Math::RiceMath::Steam->can($name);
        next if !$call;
        my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
        if ($status) {
            my $error = dies { $call->(@args) };
            my $class = ( $status % 256 ) == 1 ? 'InvalidInput' : 'OutOfRange';
            isa_ok( $error, ["Math::RiceMath::Steam::Error::$class"] );
            is( $error->status, $status, "$name status" );
            is( $error->field,  $field,  "$name field" );
            next;
        }
        my $value = $call->(@args);
        my @got
            = ref $value eq 'HASH'  ? @{$value}{@fields}
            : ref $value eq 'ARRAY' ? @{$value}
            :                         ($value);
        my @want   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $bits;
        my $format = $type eq 'f32' ? 'f' : 'd';
        is( [ map { unpack 'H*', pack $format, $_ } @got ],
            [ map { unpack 'H*', pack $format, $_ } @want ],
            "$name Rust bits $case"
        );
        $seen{$name}{$args} = 1;
    }
    return \%seen;
}

# Given an invalid input in each module, when called, then all C detail fields survive.
for my $case (
    [ region5         => [ 0, 1500 ], 'p',   'must be finite and greater than 0' ],
    [ state_pt        => [ 3, 0 ],    't',   'must be finite and greater than 0' ],
    [ surface_tension => [0],         't',   'must be finite and greater than 0' ],
    [ viscosity       => [ -1, 300 ], 'rho', 'must be finite and at least 0' ]
    )
{
    my ( $base, $args, $field, $reason ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $name = $base . $suffix;
        my $call = Math::RiceMath::Steam->can($name);
        next if !$call;
        my $error = dies { $call->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Steam::Error::InvalidInput'] );
        my $position = $base eq 'state_pt' ? 1 : 0;
        is( [ map { $error->$_ } qw(status kind kind_name position field reason) ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $position, $field, $reason ],
            "$name complete named detail"
        );
        is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            "$name absent numeric detail"
        );
        like( dies { $call->() }, qr/expects/xms, "$name checks arity" );
    }
}

# Given every public name, when reading POD, then each has a function entry.
## no critic (InputOutput::RequireBriefOpen) -- Read the module POD as one text.
open my $pod, '<', 'perl/lib/Math/RiceMath/Steam.pm' or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "POD: $!";
$text = ( split /__END__/xms, $text, 2 )[1];
like( $text, qr/^=head2[ ]+\Q$_\E[ ]*$/xms, "$_ POD" )
    for @Math::RiceMath::Steam::EXPORT_OK, @exports;
done_testing;

1;
