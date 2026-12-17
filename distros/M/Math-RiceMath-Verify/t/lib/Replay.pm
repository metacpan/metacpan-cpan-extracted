package Replay;
use 5.020;
use strict;
use warnings;
use Carp                   qw(croak);
use Encode                 qw(decode FB_CROAK);
use Math::RiceMath::Verify ();
our $VERSION = 'v0.1.2';

# The function names; the index is the function number of the transcript.
my @NAMES = qw(class class_match abs_error rel_error ulp_distance ulp_size parse_f64
    ulp_error signed_ulp_error max_ulp_error parse_table read_file check first_passing
    min_abs min_rel growth_fit write_summary write_markdown l2_norm l1_norm rel_l2_error
    rel_max_error max_abs_error rel_l1_error max_ulp_distance list parse_expect parse_f32
    write_repr_f64 error_bin x_bin write_repr_f32 merge_histograms histogram_total
    error_quantile);

# Kinds of argument layout; the other functions take plain numbers.
my %LAYOUT = (
    ( map { $_ => 'text' } qw(parse_f64 parse_f32 parse_table read_file) ),
    (   map { $_ => 'pair' }
            qw(growth_fit max_ulp_error rel_l2_error rel_max_error max_abs_error
            rel_l1_error max_ulp_distance)
    ),
    ( map { $_ => 'rest' } qw(l2_norm l1_norm) ),
    check          => 'check',
    first_passing  => 'first',
    write_summary  => 'summary',
    write_markdown => 'markdown',
);

# Functions of the C library that the Perl dist does not bind yet.
my %UNBOUND = map { $_ => 1 } qw(list parse_expect write_repr_f64 write_repr_f32 x_bin
    error_bin merge_histograms histogram_total error_quantile);

# C parameter positions include lengths and aliases used by the export macros.
my %C_PARAMETERS = (
    check         => [ 'tolerance abs rel', 'expected',   'got' ],
    first_passing => [ 'tiers abs rel',     'len',        'expected', 'got' ],
    growth_fit    => [ 'sizes',             'sizes_len',  'errors',   'errors_len' ],
    max_ulp_error => [ 'oracle',            'oracle_len', 'got',      'got_len' ],
    (   map { $_ => [ 'expected', 'expected_len', 'got', 'got_len' ] }
            qw(rel_l2_error rel_max_error max_abs_error rel_l1_error max_ulp_distance)
    ),
    write_summary  => [ 'w', 'ctx', 'score tiers axis lo hi' ],
    write_markdown => [ 'w', 'ctx', 'title', 'title_len', 'score tiers axis lo hi' ],
);

sub c_status {
    my ( $name, $status, $field ) = @_;
    return $status if ( $status & 255 ) != 1 || !exists $C_PARAMETERS{$name};
    my $parameters = $C_PARAMETERS{$name};
    for my $i ( 0 .. $#{$parameters} ) {
        return ( ( $i + 1 ) << 8 ) | ( $status & 255 )
            if grep { $_ eq $field } split /\s+/msx, $parameters->[$i];
    }
    return $status & 255;
}

sub names { return @NAMES }

sub results_path {
    my ($env) = @_;
    my $path = $env->{RICEMATH_VERIFY_RESULTS};
    croak 'RICEMATH_VERIFY_RESULTS is not set; run the prove step of tools/gate.sh'
        if !defined $path || !length $path;
    return $path;
}

sub is_bound {
    my ($name) = @_;
    return !$UNBOUND{$name};
}

sub read_lines {
    my ($path) = @_;
    open my $handle, '<', $path or croak "cannot open $path: $!";
    my @lines = <$handle>;
    close $handle or croak "cannot close $path: $!";
    return @lines;
}

# Bit helpers: a slot is 16 hex digits of the 64 bits of a double.
sub slot_bits {
    my ($v) = @_;
    return unpack 'Q<', pack 'd<', $v;
}

sub slot_hex {
    my ($v) = @_;
    return sprintf '%016x', slot_bits($v);
}

sub bits_slot {
    my ($v) = @_;
    return unpack 'd<', pack 'Q<', $v;
}

sub hex_double {
    my ($hex) = @_;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $hex;
}

sub f32_bits {
    my ($v) = @_;
    return unpack 'L<', pack 'f<', $v;
}

sub parse_slots {
    my ($text) = @_;
    return [] if $text eq q{-};
    return [ map { hex_double($_) } split /,/msx, $text ];
}

sub join_slots {
    my (@values) = @_;
    return @values ? join( q{,}, map { slot_hex($_) } @values ) : q{-};
}

sub _tier {
    my ($s) = @_;
    my ( $kind, $abs, $rel, $ulps ) = splice @{$s}, 0, 4;
    return { kind => int $kind, abs => $abs, rel => $rel, ulps => slot_bits($ulps) };
}

sub _score {
    my ($s)    = @_;
    my @tiers  = map { _tier($s) } 1 .. 3;
    my %score  = ( tiers => \@tiers );
    my @header = splice @{$s}, 0, 3;
    @score{qw(axis lo hi)} = ( int $header[0], @header[ 1, 2 ] );
    $score{cases} = [];
    while ( @{$s} ) {
        my %case;
        @case{qw(index input expected got)} = splice @{$s}, 0, 4;
        $case{index} = int $case{index};
        push @{ $score{cases} }, \%case;
    }
    return \%score;
}

sub _bytes {
    my (@codes) = @_;
    return join q{}, map { chr int $_ } @codes;
}

sub _text {
    my (@codes) = @_;
    return decode( 'UTF-8', _bytes(@codes), FB_CROAK );
}

# The Perl arguments of a call from the slots of the transcript.
sub perl_args {
    my ( $name, @slot ) = @_;
    my $layout = $LAYOUT{$name} // 'plain';
    return _text(@slot) if $layout eq 'text';
    return [@slot]      if $layout eq 'rest';
    if ( $layout eq 'pair' ) {
        my $n = int shift @slot;
        return [ splice @slot, 0, $n ], [@slot];
    }
    if ( $layout eq 'check' ) {
        my $tier = _tier( \@slot );
        return $tier, @slot;
    }
    if ( $layout eq 'first' ) {
        my @value = splice @slot, 0, 2;
        my @tiers;
        push @tiers, _tier( \@slot ) while @slot;
        return \@tiers, @value;
    }
    return ( _writer(), _score( \@slot ) ) if $layout eq 'summary';
    if ( $layout eq 'markdown' ) {
        my $n     = int shift @slot;
        my $title = _text( splice @slot, 0, $n );
        return _writer(), $title, _score( \@slot );
    }
    return @slot;
}

# A writer that collects the bytes it is given.
my $collected;

sub _writer {
    $collected = q{};
    return sub { my ($chunk) = @_; $collected .= $chunk; return };
}

# The result slots of a successful call.
sub result_slots {
    my ( $name, $result ) = @_;
    return _bytes_slots($result)    if $name eq 'read_file';
    return _bytes_slots($collected) if $name eq 'write_summary' || $name eq 'write_markdown';
    return map { $result->{$_} } qw(columns header records) if $name eq 'parse_table';
    return map { $result->{$_} } qw(exponent intercept)     if $name eq 'growth_fit';
    return ( $result->{value}, $result->{index} )
        if $name eq 'max_ulp_error' || $name eq 'max_abs_error';
    return ( bits_slot( $result->{value} ), $result->{index} ) if $name eq 'max_ulp_distance';
    return defined $result ? ( bits_slot($result), 1 ) : ( 0, 0 ) if $name eq 'ulp_distance';
    return defined $result ? ( $result, 1 ) : ( 0, 0 ) if $name eq 'first_passing';
    return ($result);
}

sub _bytes_slots {
    my ($text) = @_;
    return map {ord} split //msx, $text;
}

# Run one transcript line; returns the status, the result slots and the detail field.
sub run_line {
    my ( $type, $number, $input ) = @_;
    my $name = $NAMES[$number];
    my $sub  = _public( $name, $type );
    my @slot = @{ parse_slots($input) };
    my @args = perl_args( $name, @slot );
    my @out;
    my $ok = eval { push @out, scalar $sub->(@args); 1 };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !ref $error || !$error->can('status');
        my $field = $error->field;
        return ( $error->status, q{-}, defined $field && length $field ? $field : q{-} );
    }
    return ( 0, join_slots( result_slots( $name, $out[0] ) ), q{-} );
}

sub _public {
    my ( $name, $type ) = @_;
    my $want = $type eq 'f32' && $name !~ /\Aparse_f(?:32|64)\z/msx ? "${name}_f32" : $name;
    my $sub  = Math::RiceMath::Verify->can($want) // croak "no public sub $want";
    return $sub;
}

1;
__END__

=head1 NAME

Replay - helpers of the fixture replay test of Math::RiceMath::Verify

=head1 DESCRIPTION

Decodes the slots of a C<fixture_results.tsv> line, calls the public sub of the
Perl dist and encodes the result as slots with the bits of the Rust core.

=cut
