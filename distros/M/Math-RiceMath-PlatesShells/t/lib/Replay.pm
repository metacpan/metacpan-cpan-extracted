package Replay;
use 5.020;
use strict;
use warnings;
use Carp         qw(croak);
use English      qw(-no_match_vars);
use Scalar::Util qw(blessed);
use Math::RiceMath::PlatesShells;

# Native function order: name, integer scalar positions, public argument widths, result fields.
my @functions = (
    [ circular_uniform      => [3],  [ 3, 1, 1, 1, 1 ],    [qw(w slope mr mt shear)] ],
    [ annular_uniform       => [3],  [ 3, 1, 1, 1, 1, 1 ], [qw(w slope mr mt shear)] ],
    [ annular_inner_load    => [3],  [ 3, 1, 1, 1, 1, 1 ], [qw(w slope mr mt shear)] ],
    [ circular_point        => [3],  [ 3, 1, 1, 1, 1 ],    [qw(w slope mr mt shear)] ],
    [ circular_patch        => [3],  [ 3, 1, 1, 1, 1, 1 ], [qw(w slope mr mt shear)] ],
    [ cylinder_edge         => [],   [ 3, 1, 2, 1 ],       [qw(w slope mx qx)] ],
    [ spherical_dome_weight => [],   [ 1, 1, 1 ],          [qw(n_meridian n_hoop)] ],
    [ spherical_dome_snow   => [],   [ 1, 1, 1 ],          [qw(n_meridian n_hoop)] ],
    [ conical_roof_weight   => [],   [ 1, 1, 1 ],          [qw(n_meridian n_hoop)] ],
    [ levy_simply_supported => [8],  [ 3, 2, 1, 2, 1 ],    [qw(w mx my mxy)] ],
    [ levy_clamped          => [8],  [ 3, 2, 1, 2, 1 ],    [qw(w mx my mxy)] ],
    [ sphere_pressure       => [],   [ 1, 1 ],             [qw(n_meridian n_hoop)] ],
    [ cylinder_pressure     => [],   [ 1, 1 ],             [qw(n_meridian n_hoop)] ],
    [ cone_pressure         => [],   [ 1, 1, 1 ],          [qw(n_meridian n_hoop)] ],
    [ ellipsoid_pressure    => [],   [ 1, 1, 1, 1 ],       [qw(n_meridian n_hoop)] ],
    [ torus_pressure        => [],   [ 1, 1, 1, 1 ],       [qw(n_meridian n_hoop)] ],
    [ navier_uniform        => [8],  [ 3, 2, 1, 2, 1 ],    [qw(w mx my mxy)] ],
    [ navier_patch          => [12], [ 3, 2, 1, 4, 2, 1 ], [qw(w mx my mxy)] ],
    [ navier_point          => [10], [ 3, 2, 1, 2, 2, 1 ], [qw(w mx my mxy)] ],
);

sub function_names {
    return map { $_->[0] } @functions;
}

sub number {
    my ($hex) = @_;
    croak 'Invalid hexadecimal f64 word' if $hex !~ /\A[0-9a-f]{16}\z/xms;
    my $word = unpack 'Q>', pack 'H*', $hex;
    return unpack 'd<', pack 'Q<', $word;
}

sub bits {
    my ( $value, $precision ) = @_;
    if ( $precision eq 'f32' ) {

        # Compare the native stream's exact f64 widening of each f32 result.
        my $word = unpack 'L<', pack 'f<', $value;
        $value = unpack 'f<', pack 'L<', $word;
    }
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub decode_line {
    my ($line)  = @_;
    my @columns = split /\t/xms, $line, -1;
    croak 'R column count' if @columns != 8;
    my ( $tag, $precision, $id, $label, $input, $output, $status, $field ) = @columns;
    croak 'Expected R record'       if $tag ne 'R';
    croak 'Unknown precision'       if $precision ne 'f64' && $precision ne 'f32';
    croak 'Unknown function number' if $id     !~ /\A\d+\z/xms || $id >= @functions;
    croak 'Invalid status'          if $status !~ /\A\d+\z/xms;
    my $row      = $functions[$id];
    my ($source) = split m{/}xms, $label;
    croak 'Function number/name mismatch'
        if $source ne $row->[0] && !( $source eq 'plate' && $id == 0 );
    my @arguments = map { number($_) } split /,/xms, $input;
    my @expected  = $output eq '-' ? () : split /,/xms, $output;
    number($_) for @expected;
    return {
        precision => $precision,
        name      => $row->[0],
        row       => $row,
        label     => $label,
        arguments => \@arguments,
        expected  => \@expected,
        status    => $status,
        field     => $field,
    };
}

sub read_results {
    my ($visit) = @_;
    my $path = $ENV{RICEMATH_PLATES_SHELLS_RESULTS};
    croak 'RICEMATH_PLATES_SHELLS_RESULTS must name the native fixture_results.tsv'
        if !defined $path || !length $path;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    my @counts = replay_stream( $handle, $visit );
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return @counts;
}

sub replay_stream {
    my ( $handle, $visit ) = @_;
    my $count = 0;
    my $end;
    while ( my $line = <$handle> ) {
        chomp $line;
        croak 'Data after END' if defined $end;
        if ( $line =~ /\AEND[ ](\d+)\z/xms ) {
            $end = $1;
            next;
        }
        $visit->( decode_line($line) );
        $count++;
    }
    croak 'Missing END' if !defined $end;
    return ( $count, $end );
}

sub call_arguments {
    my ($case) = @_;
    my @scalars = @{ $case->{arguments} };
    my ( $name, $integers, $widths ) = @{ $case->{row} };
    $scalars[$_] = int $scalars[$_] for @{$integers};
    my @arguments;
    for my $width ( @{$widths} ) {
        croak "$name: not enough arguments" if @scalars < $width;
        my @values = splice @scalars, 0, $width;
        my $value
            = $width == 3 ? { e => $values[0], h => $values[1], nu => $values[2] }
            : $width == 1 ? $values[0]
            :               \@values;
        push @arguments, $value;
    }
    croak "$name: extra arguments" if @scalars;
    return @arguments;
}

sub compare_call {
    my ($case) = @_;
    my $name   = $case->{name} . ( $case->{precision} eq 'f32' ? '_f32' : q{} );
    my $call   = Math::RiceMath::PlatesShells->can($name);
    croak "Missing public sub $name" if !$call;
    my ( $status, $field ) = ( 0, '-' );
    my @actual;
    my $success = eval {
        my $result = $call->( call_arguments($case) );
        @actual = map { bits( $result->{$_}, $case->{precision} ) } @{ $case->{row}[3] };
        1;
    };
    if ( !$success ) {
        my $error = $EVAL_ERROR;
        return "$name $case->{label}: unexpected exception $error"
            if !blessed($error) || !$error->isa('Math::RiceMath::PlatesShells::Error');
        ( $status, $field ) = ( $error->status, $error->field );
    }
    my $got      = join q{,}, @actual;
    my $expected = join q{,}, @{ $case->{expected} };
    return if $status == $case->{status} && $field eq $case->{field} && $got eq $expected;
    return "$name $case->{label}: status $status/$case->{status}, "
        . "field $field/$case->{field}, bits $got/$expected";
}

1;
__END__
=head1 NAME

Replay - Compare native fixture records with public Perl calls

=head1 DESCRIPTION

Reads the required RICEMATH_PLATES_SHELLS_RESULTS stream. Each R record is
replayed through the public precision variant with exact result bits and error
fields. The caller checks the terminal END count and function coverage.

=cut
