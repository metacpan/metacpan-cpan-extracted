#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use Carp    qw(croak);
use Test2::V0;
use Math::RiceMath::ArchGeom ();

plan( skip_all => 'repository Rust fixture results required' )
    if !-e "$RealBin/../../.git" && !defined $ENV{RICEMATH_ARCH_GEOM_RESULTS};

# Given native Rust results, when both precisions run, then every result preserves bits.
my @names = qw(shadow_angles overhang_shade overhang_projection fin_shade finite_overhang_shade
    stair_layout stair_check spiral_stair_layout prismoidal_volume average_end_area_volume
    frustum_volume cone_frustum_volume spherical_cap_volume grid_volume truncated_prism_volume);

# Expected values come from one native Rust fixture_results run, never from the binding.
sub points {
    my @flat = @_;
    return [ map { [ splice @flat, 0, 2 ] } 1 .. @flat / 2 ];
}

sub decode_args {
    my ( $id, $input ) = @_;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
    return (
        {   projection => $args[0],
            gap        => $args[1],
            left       => $args[2],
            right      => $args[3]
        },
        @args[ 4 .. 7 ]
    ) if $id == 28;
    return ( [ @args[ 4 .. $#args ] ],  @args[ 0 .. 3 ] )     if $id == 30;
    return ( points( @args[ 0 .. 5 ] ), [ @args[ 6 .. 8 ] ] ) if $id == 31;
    if ( $id == 15 ) {
        my @fields = qw(riser_min riser_max tread_min tread_max step_sum_min step_sum_max);
        my %limits;
        @limits{@fields} = @args[ 2 .. 7 ];
        return ( @args[ 0 .. 1 ], \%limits );
    }
    return @args;
}

# Given invalid geometry, when called, then the exception retains C detail fields.
sub check_error {
    my ( $name, $status, $field, $error ) = @_;
    my $kind = ( $status & 255 ) == 1 ? 'InvalidInput' : 'NotFinite';
    isa_ok( $error, [ 'Math::RiceMath::ArchGeom::Error::' . $kind ] );
    is( [ $error->status, $error->kind, $error->field, $error->position, $error->expected ],
        [   0 + $status,
            $status & 255,
            $field eq '-' ? q{} : $field,
            $status >= 256 ? int( $status / 256 ) - 1 : undef, undef
        ],
        "$name C details"
    );
    ok( length $error->reason || ( $status & 255 ) == 2, "$name reason" );
    return;
}

sub replay {
    my @ids = ( 20, 21, 22, 23, 28, 14, 15, 29, 7, 8, 9, 10, 11, 30, 31 );
    my %names;
    @names{@ids} = @names;
    my %fields = (
        14 => [qw(risers riser treads total_run angle nosing_line step_sum)],
        15 => [qw(riser_ok tread_ok step_sum_ok all_ok)],
        20 => [qw(horizontal vertical facing)],
        29 => [qw(risers riser treads tread_angle walkline_tread walkline_angle rise_per_turn)]
    );
    my $path = $ENV{RICEMATH_ARCH_GEOM_RESULTS} // 'target/perl/fixture_results.tsv';
    open my $fh, '<', $path or croak "Cannot read Rust results: $!";
    my %seen;
    my @lines = <$fh>;
    close $fh or croak "Cannot close Rust results: $!";

    for my $line (@lines) {
        chomp $line;
        my ( $tag, $precision, $id, $case, $input, $expected, $status, $field ) = split /\t/xms,
            $line;
        next if $tag ne 'R' || !exists $names{$id};
        my @args = decode_args( $id, $input );
        $status += 256 if $id == 30 && $status >= 512;
        my $name = $names{$id} . ( $precision eq 'f32' ? '_f32' : q{} );
        my $call = Math::RiceMath::ArchGeom->can($name);
        my ( $result, $error );
        {
            local $@ = undef;
            $result = eval { $call->(@args) };
            $error  = $@;
        }
        if ($status) {
            check_error( $name, $status, $field, $error );
        }
        else {
            is( $error, q{}, "$name $case success" );
            my @values = $fields{$id} ? @{$result}{ @{ $fields{$id} } } : ($result);
            my @wanted = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $expected;
            push @wanted, $wanted[0] && $wanted[1] && $wanted[2] if $id == 15;
            my $format = $precision eq 'f32' ? 'f*' : 'd*';
            is( unpack( 'H*', pack( $format, @values ) ),
                unpack( 'H*', pack( $format, @wanted ) ),
                "$name $case Rust bits"
            );
            $seen{$name}{$input} = 1;
        }
    }
    for my $name ( map { ( $_, $_ . '_f32' ) } @names ) {
        cmp_ok( scalar keys %{ $seen{$name} }, '>=', 2, "$name two distinct valid inputs" );
    }
    return;
}
replay();

# Given one invalid input per module, when called, then exact C reasons survive.
for my $case (
    [ 'overhang_shade', [ 0, 0, 1, 0 ],  'projection', 'must be finite and greater than 0' ],
    [ 'stair_layout',   [ 0, 1, 1 ],     'total_rise', 'must be finite and greater than 0' ],
    [ 'grid_volume', [ [], 2, 1, 1, 0 ], 'heights', 'must be at least 2 rows of `columns` values' ]
    )
{
    for my $suffix ( q{}, '_f32' ) {
        my ( $name, $args, $field, $reason ) = @{$case};
        my $call = Math::RiceMath::ArchGeom->can( $name . $suffix );
        local $@ = undef;
        my $ignored = eval { $call->( @{$args} ) };
        my $error   = $@;
        is( [   $error->kind_name, $error->field, $error->reason,
                $error->found,     $error->index, $error->expected_value,
                $error->found_value
            ],
            [ 'invalid_input', $field, $reason, undef, undef, undef, undef ],
            "$name exact detail"
        );
    }
}
open my $pod_fh, '<', 'perl/lib/Math/RiceMath/ArchGeom.pm' or croak "Cannot read POD: $!";
my $pod = do { local $/ = undef; <$pod_fh> };
close $pod_fh or croak "Cannot close POD: $!";
($pod) = $pod =~ /
__END__(.*)/xms;
for my $name (@Math::RiceMath::ArchGeom::EXPORT_OK) {
    like( $pod, qr/\b\Q$name\E\b/xms, "$name documented" );
}
done_testing();
