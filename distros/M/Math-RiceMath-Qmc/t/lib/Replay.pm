package Replay;
use 5.020;
use strict;
use warnings;
use autodie;
use Carp qw(croak);
use Math::RiceMath::Qmc;

# Each row gives raw u64 slots, argument layout and output encoding.
my %calls;
my @rows = split /\n/xms, <<'CALLS';
radical_inverse|0|direct|float
van_der_corput|0|direct|float
unit_from_u64|0|direct|float
owen_van_der_corput|0,1|direct|float
nth_prime||direct|number
mix64|0|direct|integer
dimension_seed|0|direct|integer
owen_scramble_u64|0,1|direct|integer
halton_point|0|point|float
scrambled_radical_inverse|0,2|direct|float
scrambled_halton_point|0,1|point|float
leaped_halton_point|0,1|point|float
owen_sobol_point|0,1|point|float
hammersley_point|0,1|point|float
halton_points|0|point|float
korobov_generator|0,1|point|integer
lattice_point|0,1|generator|float
shifted_lattice_point|0,1|shifted|float
sobol_point|0|point|float
sobol_point_u64|0|point|integer
sobol_point_u64_with|1|table|integer
sobol_point_with|1|table|float
sobol_points_with|1|table|float
l2_star_discrepancy_squared||points|float
centered_discrepancy_squared||points|float
wrap_around_discrepancy_squared||points|float
mixture_discrepancy_squared||points|float
symmetric_discrepancy_squared||points|float
unanchored_discrepancy_squared||points|float
weighted_l2_star_discrepancy_squared||weighted|float
weighted_centered_discrepancy_squared||weighted|float
star_discrepancy_1d||work|float
star_discrepancy_2d||work|float
cbc_generator|0|cbc|cbc
lattice_criterion|0|criterion|float
embedded_lattice_point|0|generator|float
radical_inverse_exact|0|direct|fraction
embedded_lattice_point_u64|0|generator|integer
permuted_radical_inverse|0,2|direct|float
permuted_halton_point|0,1|point|float
digital_shift_sobol_point|0,1|point|float
lms_sobol_point_u64|0,1|point|integer
lms_sobol_point|0,1|point|float
interlaced_sobol_point_u64|0|point|integer
interlaced_sobol_point|0|point|float
CALLS
for my $line (@rows) {
    my ( $name, @rest ) = split /[|]/xms, $line;
    $calls{$name} = \@rest;
}

sub names {
    open my $source, '<', 'wasm/src/lib.rs';
    my $text = do { local $/ = undef; <$source> };
    close $source;
    my ($catalog) = $text =~ /names! \s* \{ ([^}]+) \}/xms;
    croak 'Missing wire catalog' if !defined $catalog;
    return [ $catalog =~ /c"([a-z0-9_]+)";/gxms ];
}

sub slots {
    my ($encoded) = @_;
    return [] if $encoded eq '-';
    my @hex = split /,/xms, $encoded;
    for my $hex (@hex) {
        croak "Invalid wire slot: $hex" if $hex !~ /\A [0-9a-f]{16} \z/xms;
    }
    return [ map { unpack 'Q>', pack 'H*', $_ } @hex ];
}

sub float_value  { my ($value) = @_; return unpack 'd<', pack 'Q<', $value; }
sub float_bits   { my ($value) = @_; return unpack 'Q<', pack 'd<', $value; }
sub single_value { my ($bits)  = @_; return unpack 'f<', pack 'L<', $bits; }
sub single_bits  { my ($value) = @_; return unpack 'L<', pack 'f<', $value; }
sub hex_bits     { my ($value) = @_; return unpack 'H*', pack 'Q>', $value; }

sub decode {
    my ( $line, $names ) = @_;
    chomp $line;
    my @fields = split /\t/xms, $line, -1;
    croak 'Malformed R record' if @fields != 8;
    my ( $marker, $type, $id, $label, $args, $result, $status, $field ) = @fields;
    croak 'Invalid R record'
        if $marker ne 'R'
        || $type !~ /\A f(?:32|64) \z/xms
        || $id   !~ /\A [0-9]+ \z/xms
        || $id >= @{$names}
        || $status !~ /\A [0-9]+ \z/xms;
    croak 'Invalid result slots'
        if $result ne '-' && $result !~ /\A [0-9a-f]{16} (?:,[0-9a-f]{16})* \z/xms;
    return {
        type   => $type,
        name   => $names->[$id],
        label  => $label,
        args   => slots($args),
        result => $result,
        status => 0 + $status,
        field  => $field
    };
}

my %tables;

sub arguments {
    my ($row) = @_;
    my ( $raw, $layout ) = @{ $calls{ $row->{name} } };
    my %raw  = map { $_ => 1 } split /,/xms, $raw;
    my @bits = @{ $row->{args} };
    my @args = map { $raw{$_} ? $bits[$_] : float_value( $bits[$_] ) } 0 .. $#bits;
    ## no critic (ControlStructures::ProhibitCascadingIfElse) -- Each wire layout has its own public argument order.
    if ( $layout eq 'generator' ) {
        @args = ( @args[ 0, 1 ], [ @bits[ 3 .. $#bits ] ], $args[2] );
    }
    elsif ( $layout eq 'shifted' ) {
        my $stop = 4 + $args[3];
        @args = ( @args[ 0, 1 ], [ @bits[ 4 .. $stop - 1 ] ],
            [ @args[ $stop .. $#args ] ], $args[2] );
    }
    elsif ( $layout eq 'criterion' ) {
        my $stop = 2 + $args[1];
        @args = ( $args[0], [ @bits[ 2 .. $stop - 1 ] ], [ @args[ $stop .. $#args ] ] );
    }
    elsif ( $layout eq 'points' || $layout eq 'work' ) {
        @args = ( [ @args[ 1 .. $#args ] ], $layout eq 'work' ? [ (0) x $args[0] ] : $args[0] );
    }
    elsif ( $layout eq 'weighted' ) {
        my $stop = 2 + $args[1];
        @args = ( [ @args[ 2 .. $stop - 1 ] ], $args[0], [ @args[ $stop .. $#args ] ] );
    }
    elsif ( $layout eq 'cbc' ) {
        @args = ( $args[0], [ @args[ 3 .. $#args ] ], [ (0) x $args[1] ], [ (0) x $args[2] ] );
    }
    elsif ( $layout eq 'table' ) {
        $tables{ $args[0] } //= Math::RiceMath::Qmc::sobol_table_init( $args[0] );
        $args[0]  = $tables{ $args[0] };
        $args[-1] = [ (0) x $args[-1] ];
    }
    elsif ( $layout eq 'point' ) { $args[-1] = [ (0) x $args[-1] ]; }
    $args[-1] = [ (0) x $args[-1] ] if $layout eq 'generator' || $layout eq 'shifted';
    return \@args;
}

sub expected_status {
    my ($row) = @_;

    # Wire dispatch uses C argument lists, including slice lengths, rather than
    # wire slot positions. Table-construction errors use sobol_table_init(dim).
    # Keep that C position and the low-byte kind together when comparing.
    my $kind     = $row->{status} & 255;
    my $position = int( $row->{status} / 256 );
    return $kind + 256 * $position;
}

sub outcome {
    my ($row)    = @_;
    my $kind     = $calls{ $row->{name} }[2];
    my $suffix   = $row->{type} eq 'f32' && ( $kind eq 'float' || $kind eq 'cbc' ) ? '_f32' : q{};
    my $function = Math::RiceMath::Qmc->can( $row->{name} . $suffix );
    croak "Missing public function $row->{name}$suffix" if !$function;
    my ( $args, $value );
    my $ok = eval { $args = arguments($row); $value = $function->( @{$args} ); 1; };
    if ( !$ok ) {
        my $error = $@;
        return [ $error->status, '-', $error->field ]
            if ref $error && $error->isa('Math::RiceMath::Qmc::Error');
        croak $error;
    }
    my @values
        = ref $args->[-1] eq 'ARRAY'
        && $calls{ $row->{name} }[1] =~ /\A (?:point|table|generator|shifted) \z/xms
        ? @{ $args->[-1] }
        : ($value);
    @values = map { $value->$_() } qw(num_lo num_hi den_lo den_hi) if $kind eq 'fraction';
    if ( $kind eq 'float' || $kind eq 'number' ) {
        @values = map { float_bits($_) } @values;
    }
    if ( $kind eq 'cbc' ) { @values = ( @{ $args->[2] }, float_bits($value) ); }
    return [ 0, @values ? join( ',', map { hex_bits($_) } @values ) : '-', '-' ];
}

sub difference {
    my ( $row, $cache ) = @_;
    my $key    = join q{:}, $row->{type}, $row->{name}, @{ $row->{args} };
    my $actual = $cache && exists $cache->{$key} ? $cache->{$key} : outcome($row);
    $cache->{$key} = $actual if $cache && $actual->[0] == 0;
    my $expected = [ expected_status($row), $row->{result}, $row->{field} ];
    return if join( q{:}, @{$actual} ) eq join q{:}, @{$expected};
    return
          "$row->{label} $row->{type} $row->{name}: got "
        . join( q{:}, @{$actual} )
        . ' expected '
        . join q{:}, @{$expected};
}

sub catalog { return [ sort keys %calls ]; }
1;
__END__
=head1 NAME

Replay - helpers for Perl fixture replay

=head1 DESCRIPTION

Reads the wire function catalog and decodes Rust fixture records. Integer slots
retain their bits through pack and unpack. Calls the public Perl functions and
compares their status, result bits and error field with each expected record.
Successful identical calls can be cached within one fixture file.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.
=cut
