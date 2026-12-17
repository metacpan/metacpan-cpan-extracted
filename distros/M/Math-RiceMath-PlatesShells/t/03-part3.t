#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout or RICEMATH_PLATES_SHELLS_RESULTS required' )
    if !-e File::Spec->catdir( $Bin, '..', '..', '.git' )
    && !defined $ENV{RICEMATH_PLATES_SHELLS_RESULTS};
require Math::RiceMath::PlatesShells;
require Math::RiceMath::PlatesShells::FFI;

my @names = qw(levy_simply_supported levy_clamped sphere_pressure cylinder_pressure
    cone_pressure ellipsoid_pressure torus_pressure navier_uniform navier_patch navier_point);
my %wanted = map { $_ => 1 } @names;
my %seen;
my %errors;

# Given native inputs, when called through Perl, then bits equal one Rust core run
# from wasm/examples/fixture_results.rs (the gate supplies its output, including f32).
my $results = $ENV{RICEMATH_PLATES_SHELLS_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
open my $rows, '<', $results or croak "Cannot open $results: $OS_ERROR";
my @rows = <$rows>;
close $rows or croak "Cannot close results: $OS_ERROR";

sub native_args {
    my ( $name, @args ) = @_;
    return @args if $name =~ /pressure\z/xms;
    my @plate = splice @args, 0, 3;
    my @size  = splice @args, 0, 2;
    unshift @args, { e => $plate[0], h => $plate[1], nu => $plate[2] }, \@size;
    if ( $name eq 'navier_patch' || $name eq 'navier_point' ) {
        my $length = $name eq 'navier_patch' ? 4 : 2;
        my @load   = splice @args, 3, $length;
        splice @args, 3, 0, \@load;
    }
    my @at = splice @args, -3, 2;
    splice @args, -1, 0, \@at;
    return @args;
}

sub replay {
    my ($line) = @_;
    chomp $line;
    my ( $tag, $precision, $number, $label, $input, $output, $status, $field ) = split /\t/xms,
        $line;
    return if $tag ne 'R';
    my ($name) = split m{/}xms, $label;
    return if !$wanted{$name};
    my $key = "$precision/$name";
    return if $status  && $errors{$key};
    return if !$status && keys %{ $seen{$key} // {} } >= 2;
    return if !$status && $seen{$key}{$input}++;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;

    @args = native_args( $name, @args );
    my $sub = Math::RiceMath::PlatesShells->can( $name . ( $precision eq 'f32' ? '_f32' : q{} ) );
    ok( $sub, "$key is available" );
    return if !$sub;
    if ($status) {
        my $error = dies( sub { $sub->(@args) } );
        isa_ok( $error, ['Math::RiceMath::PlatesShells::Error::InvalidInput'] );
        is( [ $error->status, $error->kind, $error->kind_name, $error->field, $error->position ],
            [ $status,        1,            'invalid_input',   $field, int( $status / 256 ) - 1 ],
            "$key detail"
        );
        my $reason = $field eq 'p' ? 'must be finite' : 'must be finite and greater than 0';
        is( $error->reason, $reason, "$key C reason" );
        like( "$error", qr/\Q$field\E/xms, "$key message" );
        is( $error->expected, undef, "$key unset numeric detail" );
        $errors{$key}++;
        return;
    }
    my $out    = $sub->(@args);
    my @fields = $name =~ /pressure\z/xms ? qw(n_meridian n_hoop) : qw(w mx my mxy);
    is( [ sort keys %{$out} ], [ sort @fields ], "$key fields" );
    my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $output;
    my $format   = $precision eq 'f32' ? 'f' : 'd';
    is( [ map { unpack 'H*', pack $format, $out->{$_} } @fields ],
        [ map { unpack 'H*', pack $format, $_ } @expected ],
        "$key Rust bits"
    );
    return;
}
replay($_) for @rows;
for my $name (@names) {
    for my $precision (qw(f64 f32)) {
        is( scalar keys %{ $seen{"$precision/$name"} }, 2, "$precision/$name two distinct inputs" );
        ok( $errors{"$precision/$name"}, "$precision/$name invalid input covered" );
    }
}

# Given a supported edge, when rectangular functions run, then w, mx and my vanish.
# Given zero terms, when the same calls run, then C reports the final input argument.
for my $suffix ( q{}, '_f32' ) {
    for my $name (qw(levy_simply_supported levy_clamped navier_uniform navier_patch navier_point)) {
        my @args = ( { e => 2e11, h => 0.02, nu => 0.3 }, [ 2, 3 ], 1000 );
        push @args, [ 1, 1.5, 0.5, 0.75 ] if $name eq 'navier_patch';
        push @args, [ 1, 1.5 ] if $name eq 'navier_point';
        push @args, [ 0, 0.5 ], 7;
        my $sub = Math::RiceMath::PlatesShells->can( $name . $suffix );
        next if !$sub;
        my $out = $sub->(@args);
        is( [ @{$out}{qw(w mx my)} ], [ 0, 0, 0 ], "$name$suffix supported edge" );
        $args[-1] = 0;
        my $error = dies( sub { $sub->(@args) } );
        isa_ok( $error, ['Math::RiceMath::PlatesShells::Error::InvalidInput'] );
        my $reason = $name =~ /\Alevy_/xms ? 'must be at least 1' : 'must be greater than 0';
        is( [ $error->field, $error->position,  $error->reason ],
            [ 'terms',       scalar(@args) - 1, $reason ],
            "$name$suffix zero terms detail"
        );
    }

    # Given equal ellipsoid axes, when pressure is applied, then the result is spherical.
    my $sphere    = Math::RiceMath::PlatesShells->can( 'sphere_pressure' . $suffix );
    my $ellipsoid = Math::RiceMath::PlatesShells->can( 'ellipsoid_pressure' . $suffix );
    next if !$sphere || !$ellipsoid;
    is( $ellipsoid->( 4, 2, 2, 0 ), $sphere->( 4, 2 ), "Ellipsoid sphere limit$suffix" );
    is( $sphere->( 0, 2 ),          { n_meridian => 0, n_hoop => 0 }, "Zero pressure$suffix" );
}

open my $pod, '<', "$Bin/../lib/Math/RiceMath/PlatesShells.pm" or croak $OS_ERROR;
local $INPUT_RECORD_SEPARATOR = undef;
my $text = <$pod>;
close $pod or croak $OS_ERROR;
is( scalar @Math::RiceMath::PlatesShells::EXPORT_OK, 38, 'All precision variants exported' );
for my $name (@Math::RiceMath::PlatesShells::EXPORT_OK) {
    like( $text, qr/^=head2 [^\n]* \b\Q$name\E\b/xms, "$name has POD" );
}
done_testing();
