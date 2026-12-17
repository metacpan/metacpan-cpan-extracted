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
# fixture_results example of the gate in one run (function numbers 0 to 18 are
# the 19 functions of this row). No value is typed here.
my $results = $ENV{RICEMATH_CUBIC_EOS_RESULTS} // "$root/target/perl/fixture_results.tsv";
if ( !-f $results && !-e "$Bin/../../.git" ) {
    plan skip_all => 'repository checkout required';
}
my @NAMES = qw(
    omega_a omega_b m_factor alpha pure_a pure_da_dt pure_b mixture_params mixture_d2a_dt2
    rachford_rice phase_compositions residual_enthalpy residual_entropy residual_gibbs
    z_roots z_phase pressure translated_volume ln_phi_shift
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
    if ( $name =~ /\Apure_/xms ) {
        my $family = shift @v;
        @args = ( $family, comp( splice @v, 0, 3 ) );
    }
    elsif ( $name =~ /\A(?:mixture_|residual_|pressure\z)/xms ) {
        my ( $family, $count ) = splice @v, 0, 2;
        my @comps = map { comp( splice @v, 0, 3 ) } 1 .. $count;
        my @kij   = splice @v, 0, shift @v;
        my @x     = splice @v, 0, $count;
        @args = ( { family => $family, comps => \@comps, kij => @kij ? \@kij : undef }, \@x );
        $n    = $count;
    }
    elsif ( $name =~ /\A(?:rachford_rice|phase_compositions|translated_volume)\z/xms ) {
        $n    = shift @v;
        @args = ( [ splice @v, 0, $n ], [ splice @v, 0, $n ] );
    }
    push @args, @v;
    push @args, [ (0) x ( 3 * $n ) ] if $name =~ /\A(?:mixture_|residual_|pressure\z)/xms;
    push @args, [ (0) x $n ], [ (0) x $n ] if $name eq 'phase_compositions';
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
        next if $tag ne 'R' || $number > 18 || $status ne '0';
        my $key = "$type $number";
        next if $seen{$key}{$args} || keys %{ $seen{$key} } >= 2;
        $seen{$key}{$args} = 1;
        push @rows, [ $type, $NAMES[$number], $label, [ unhex $args ], [ unhex $want ] ];
    }
    return ( \@rows, \%seen );
}

sub got {
    my ( $name, $result, @args ) = @_;
    return @{ $args[-2] }, @{ $args[-1] } if $name eq 'phase_compositions';
    return @{$result}{qw( a b da_dt )} if $name eq 'mixture_params';
    return ( $result->{count}, @{ $result->{z} }, (0) x ( 3 - $result->{count} ) )
        if $name eq 'z_roots';
    return $result;
}

my ( $rows, $seen ) = rows();
is scalar( keys %{$seen} ), 38, 'two precisions of each of the 19 functions have rows';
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
}

# One error case per module: eos, mixing, rachford_rice, residual, roots, volume.
my $mix   = { family => 2, comps => [ comp( 190.0, 4e6, 0.1 ) ], kij => undef };
my @cases = (
    [ alpha          => [ 2, 0.1, -1.0 ],                             'tr', 2 ],
    [ mixture_params => [ $mix, [1.0], -1.0, [ 0, 0, 0 ] ],           't',  3 ],
    [ rachford_rice  => [ [1.0], [-1.0] ],                            'k',  2 ],
    [ residual_gibbs => [ $mix, [1.0], -1.0, 1e5, 1.0, [ 0, 0, 0 ] ], 't',  3 ],
    [ z_roots        => [ 2, -1.0, 0.01 ],                            'a',  1 ],
    [ ln_phi_shift   => [ 0.0, -1.0, 1e5 ],                           't',  1 ],
);
for my $suffix ( q{}, '_f32' ) {
    for my $case (@cases) {
        my ( $name, $args, $field, $position ) = @{$case};
        my $error = dies { Math::RiceMath::CubicEos->can("$name$suffix")->( @{$args} ) };
        isa_ok $error, ['Math::RiceMath::CubicEos::Error::InvalidInput'], "$name$suffix class";
        is $error->status,    1 + 256 * ( $position + 1 ), "$name$suffix status";
        is $error->kind,      1,                           "$name$suffix kind";
        is $error->kind_name, 'invalid_input',             "$name$suffix kind name";
        is $error->field,     $field,                      "$name$suffix field";
        is $error->position,  $position,                   "$name$suffix position";
        ok length $error->reason, "$name$suffix reason";
        unlike $error->reason, qr/\0/xms, "$name$suffix reason has no trailing NUL";
        is $error->set, 0, "$name$suffix number mask";
        is [ map { $error->$_ } qw( expected found index expected_value found_value ) ],
            [ (undef) x 5 ], "$name$suffix unmarked number fields are undefined";
        is "$error", $error->message, "$name$suffix stringifies";
    }
}

my $base = 'Math::RiceMath::CubicEos::Error';
is [ map { $base->class_for_kind($_) } 1 .. 7 ],
    [ map {"${base}::$_"}
        qw( InvalidInput NoValue NoConvergence NullPointer Panic UnknownError UnknownError ) ],
    'one class per C kind';
like dies { Math::RiceMath::CubicEos::Error::LibraryNotFound->throw( reason => 'gone' ) },
    qr/gone/xms, 'LibraryNotFound stringifies to the message';

open my $pm, '<', "$root/perl/lib/Math/RiceMath/CubicEos.pm"
    or croak "Cannot read module: $OS_ERROR";
my $source = do { local $INPUT_RECORD_SEPARATOR = undef; <$pm> };
close $pm or croak "Cannot close module: $OS_ERROR";
is scalar(@Math::RiceMath::CubicEos::EXPORT_OK), 74, 'EXPORT_OK has 74 names';
for my $name (@Math::RiceMath::CubicEos::EXPORT_OK) {
    like $source, qr/^=head2\s[^\n]*\b\Q$name\E\b/xms, "POD for $name";
}

done_testing;

1;
