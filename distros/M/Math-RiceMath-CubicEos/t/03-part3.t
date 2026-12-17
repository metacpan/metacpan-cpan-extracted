package main;

use strict;
use warnings;

use Test2::V0;
use Carp    qw( croak );
use Cwd     qw( abs_path );
use English qw( -no_match_vars );
use FindBin qw( $Bin );

use Math::RiceMath::CubicEos ();
use Math::RiceMath::CubicEos::Error;

my $root = abs_path "$Bin/../..";

# The expected bits are the results of the Rust core, written as hex by the
# fixture_results example of the gate in one run (function numbers 19 to 36 are
# the 18 functions of this row). No value is typed here.
my $results = $ENV{RICEMATH_CUBIC_EOS_RESULTS} // "$root/target/perl/fixture_results.tsv";
if ( !-f $results && !-e "$Bin/../../.git" ) {
    plan skip_all => 'repository checkout required';
}
my @NAMES = qw(
    wilson_k wilson_ln_k wilson_pressure wilson_bubble_pressure wilson_dew_pressure
    wilson_bubble_temperature wilson_dew_temperature wilson_vapor_fraction wilson_flash
    ln_phi tangent_plane_distance stability_test saturation_pressure saturation_z
    saturation_temperature bubble_pressure dew_pressure pt_flash
);

sub unhex {
    my ($text) = @_;
    return if $text eq q{-};
    return map { unpack 'd>', pack 'H16', $_ } split /,/xms, $text;
}

sub comp { my ( $tc, $pc, $omega ) = @_; return { tc => $tc, pc => $pc, omega => $omega } }

sub arguments {
    my ( $name, @v )    = @_;
    my ( $n,    @args ) = (0);
    if ( $name =~ /\A(?:wilson_k|wilson_ln_k|wilson_pressure)\z/xms ) {
        @args = ( comp( splice @v, 0, 3 ) );
    }
    elsif ( $name =~ /\Asaturation_/xms ) {
        @args = ( shift @v, comp( splice @v, 0, 3 ) );
    }
    else {
        my $family = $name =~ /\Awilson_/xms ? undef : shift @v;
        $n = shift @v;
        my @comps = map { comp( splice @v, 0, 3 ) } 1 .. $n;
        my $first = \@comps;
        if ( defined $family ) {
            my @kij = splice @v, 0, shift @v;
            $first = { family => $family, comps => \@comps, kij => @kij ? \@kij : undef };
        }
        @args = ( $first, [ splice @v, 0, $n ] );
        push @args, [ splice @v, 0, $n ] if $name eq 'tangent_plane_distance';
    }
    push @args, @v;
    my %work = map { $_ => 1 }
        qw( ln_phi tangent_plane_distance stability_test bubble_pressure dew_pressure pt_flash );
    my %output = map { $_ => 1 }
        qw( ln_phi stability_test bubble_pressure dew_pressure wilson_vapor_fraction );
    push @args, [ (0) x ( 6 * $n ) ] if $work{$name};
    push @args, [ (0) x $n ]         if $output{$name};
    push @args, [ (0) x $n ], [ (0) x $n ] if $name eq 'pt_flash';
    push @args, [ (0) x $n ], [ (0) x $n ], [ (0) x $n ] if $name eq 'wilson_flash';
    return @args;
}

sub rows {
    open my $fh, '<', $results or croak "Cannot read $results: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $results: $OS_ERROR";
    my ( %seen, @rows );
    for my $line (@lines) {
        chomp $line;
        my ( $tag, $type, $number, $label, $args, $want, $status ) = split /\t/xms, $line;
        next if $tag ne 'R' || ( $number < 19 || $number > 36 ) || $status ne '0';
        my $key = "$type $number";
        next if $seen{$key}{$args} || keys %{ $seen{$key} } >= 2;
        $seen{$key}{$args} = 1;
        push @rows, [ $type, $NAMES[ $number - 19 ], $label, [ unhex $args ], [ unhex $want ] ];
    }
    return ( \@rows, \%seen );
}

sub got {
    my ( $name, $result, @args ) = @_;
    return @{$result} if $name eq 'ln_phi' || $name eq 'saturation_z';
    return ( @{$result}{qw( phase v z_liquid z_vapor iterations )}, @{ $args[-2] }, @{ $args[-1] } )
        if $name eq 'pt_flash';
    return ( $result, @{ $args[-2] }, @{ $args[-1] } ) if $name eq 'wilson_flash';
    return ( $result, @{ $args[-1] } )
        if $name =~ /\A(?:stability_test|bubble_pressure|dew_pressure)\z/xms;
    return $result;
}

my ( $rows, $seen ) = rows();
is scalar( keys %{$seen} ), 36, 'two precisions of each of the 18 functions have rows';
for my $key ( sort keys %{$seen} ) {
    is scalar( keys %{ $seen->{$key} } ), 2, "$key has two distinct valid inputs";
}
for my $row ( @{$rows} ) {
    my ( $type, $name, $label, $values, $want ) = @{$row};
    my @args = arguments( $name, @{$values} );
    my $result
        = Math::RiceMath::CubicEos->can( $name . ( $type eq 'f32' ? '_f32' : q{} ) )->(@args);
    my $fmt = $type eq 'f32' ? 'f*' : 'd*';
    is pack( $fmt, got( $name, $result, @args ) ), pack( $fmt, @{$want} ),
        "$type $name bits of $label";
    if ( $name eq 'wilson_flash' || $name eq 'wilson_vapor_fraction' ) {
        my $k = $name eq 'wilson_flash' ? $args[-3] : $args[-1];
        my $scalar
            = Math::RiceMath::CubicEos->can( 'wilson_k' . ( $type eq 'f32' ? '_f32' : q{} ) );
        is pack( $fmt, @{$k} ),
            pack( $fmt, map { $scalar->( $_, $args[2], $args[3] ) } @{ $args[0] } ),
            "$type $name writes K bits";
    }

}

# Given invalid temperatures, each module preserves the C error detail.
my $comp  = comp( 190.0, 4e6, 0.1 );
my $mix   = { family => 2, comps => [$comp], kij => undef };
my @cases = (
    [ wilson_k => [ $comp, -1, 1e5 ], 't', 1 ],
    [ ln_phi   => [ $mix, [1], -1, 1e5, 1,  [],  [0] ], 't', 3 ],
    [ pt_flash => [ $mix, [1], -1, 1e5, [], [0], [0] ], 't', 3 ],
);
for my $suffix ( q{}, '_f32' ) {
    for my $case (@cases) {
        my ( $name, $args, $field, $position ) = @{$case};
        my $error = dies { Math::RiceMath::CubicEos->can("$name$suffix")->( @{$args} ) };
        isa_ok $error, ['Math::RiceMath::CubicEos::Error::InvalidInput'], "$name$suffix class";
        is $error->status,    1 + 256 * ( $position + 1 ),         "$name$suffix status";
        is $error->kind,      1,                                   "$name$suffix kind";
        is $error->kind_name, 'invalid_input',                     "$name$suffix kind name";
        is $error->field,     $field,                              "$name$suffix field";
        is $error->position,  $position,                           "$name$suffix position";
        is $error->reason,    'must be finite and greater than 0', "$name$suffix reason";
        is $error->set,       0,                                   "$name$suffix number mask";
        is [ map { $error->$_ } qw( expected found index expected_value found_value ) ],
            [ (undef) x 5 ], "$name$suffix unmarked fields";
    }
}

# Given mismatched output buffers, reject before entering the C adapter.
for my $suffix ( q{}, '_f32' ) {
    like dies {
        Math::RiceMath::CubicEos->can("wilson_flash$suffix")
            ->( [$comp], [1], 150, 1e5, [0], [], [0] )
    }, qr/output\s lengths\s must\s match/xms, "wilson_flash$suffix rejects mismatched outputs";
    like dies {
        Math::RiceMath::CubicEos->can("pt_flash$suffix")->( $mix, [1], 150, 1e5, [], [], [0] )
    }, qr/output\s lengths\s must\s match/xms, "pt_flash$suffix rejects mismatched outputs";
    my $out   = [123];
    my $error = dies {
        Math::RiceMath::CubicEos->can("ln_phi$suffix")->( $mix, [1], 150, 1e5, 1, [], [] )
    };
    isa_ok $error, ['Math::RiceMath::CubicEos::Error::InvalidInput'], "ln_phi$suffix short output";
    ok dies { Math::RiceMath::CubicEos->can("ln_phi$suffix")->( $mix, [1], -1, 1e5, 1, [], $out ) };
    is $out, [123], "ln_phi$suffix failure preserves output";
}
open my $pm, '<', "$root/perl/lib/Math/RiceMath/CubicEos.pm"
    or croak "Cannot read module: $OS_ERROR";
my $source = do { local $INPUT_RECORD_SEPARATOR = undef; <$pm> };
close $pm or croak "Cannot close module: $OS_ERROR";
for my $name (@Math::RiceMath::CubicEos::EXPORT_OK) {
    like $source, qr/^=head2\s[^\n]*\b\Q$name\E\b/xms, "POD for $name";
}
done_testing;

1;
