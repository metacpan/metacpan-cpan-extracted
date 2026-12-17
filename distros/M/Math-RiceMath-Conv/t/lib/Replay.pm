package Replay;

use 5.020;
use strict;
use warnings;
use autodie;
use Carp                 qw(croak);
use Math::RiceMath::Conv ();

# Public subroutine and integer positions in the serialized argument slots.
my %FUNCTIONS = (
    output_len            => [ [ 0, 1, 2 ] ],
    fft_len               => [ [ 0, 1 ] ],
    fft_scratch_len       => [ [ 0, 1 ] ],
    oa_block_len          => [ [ 0, 1 ] ],
    oa_scratch_len        => [ [ 0, 1 ] ],
    stream_scratch_len    => [ [ 0, 1 ] ],
    wiener_scratch_len    => [ [0] ],
    method_cost           => [ [ 0, 1, 2, 3 ] ],
    choose_method         => [ [ 0, 1, 2, 3 ] ],
    circular_convolve     => [ [0] ],
    circular_correlate    => [ [0] ],
    circular_convolve_2d  => [ [ 0, 1, 2 ] ],
    circular_correlate_2d => [ [ 0, 1, 2 ] ],
    convolve              => [ [ 0, 1 ] ],
    correlate             => [ [ 0, 1 ] ],
    fftconvolve           => [ [ 0, 1 ] ],
    fftcorrelate          => [ [ 0, 1 ] ],
    oaconvolve            => [ [ 0, 1 ] ],
    oacorrelate           => [ [ 0, 1 ] ],
    convolve_auto         => [ [ 0, 1 ] ],
    correlate_auto        => [ [ 0, 1 ] ],
    convolve_batch        => [ [ 0, 1, 2 ] ],
    correlate_batch       => [ [ 0, 1, 2 ] ],
    convolve_axis         => [ [ 0, 1, 2, 3, 4 ] ],
    correlate_axis        => [ [ 0, 1, 2, 3, 4 ] ],
    overlap_save          => [ [ 0, 1 ] ],
    direct_fir            => [ [0] ],
    wiener_deconvolve     => [ [1] ],
    wiener_deconvolve_nsr => [ [ 0, 1 ] ],
    tikhonov_gcv          => [ [1] ],
    richardson_lucy       => [ [ 0, 1 ] ],
);
for my $name ( keys %FUNCTIONS ) {
    push @{ $FUNCTIONS{$name} }, Math::RiceMath::Conv->can($name),
        Math::RiceMath::Conv->can( $name . '_f32' );
}

sub function_names { my @names = sort keys %FUNCTIONS; return @names; }

sub words {
    my ($text) = @_;
    return $text eq q{-} ? () : split /,/x, $text;
}

sub from_bits {
    my ($word) = @_;
    croak 'invalid replay hex word' if $word !~ /\A[0-9a-f]{16}\z/x;

    # Reverse bytes before Q< decoding; avoid hex() portability warnings on 64 bits.
    my $integer = unpack 'Q<', reverse pack 'H16', $word;
    return unpack 'd<', pack 'Q<', $integer;
}

sub to_bits {
    my ($value) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub single {
    my ($value) = @_;
    return unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value;
}

sub read_results {
    my $path = $ENV{RICEMATH_CONV_RESULTS};
    croak 'RICEMATH_CONV_RESULTS must name the native fixture_results.tsv'
        if !defined $path || !length $path;
    ## no critic (InputOutput::RequireBriefOpen) -- Stream the generated Rust replay once.
    open my $fh, '<', $path;
    my ( @rows, $end );
    while ( my $line = <$fh> ) {
        chomp $line;
        next                   if !length $line;
        croak 'data after END' if defined $end;
        if ( $line =~ /\AEND[\t ]([0-9]+)\z/x ) { $end = 0 + $1; next; }
        my @f = split /\t/x, $line, -1;
        croak 'bad replay line' if @f != 8 || $f[0] ne 'R';
        my ( undef, $type, $name, $case, $args, $results, $status, $detail ) = @f;
        croak 'bad replay precision'          if $type ne 'f32' && $type ne 'f64';
        croak "unknown replay function $name" if !exists $FUNCTIONS{$name};
        croak 'bad replay status'             if $status !~ /\A[0-9]+\z/x;
        push @rows,
            {
            type    => $type,
            name    => $name,
            case    => $case,
            args    => [ map { from_bits($_) } words($args) ],
            results => $results,
            status  => 0 + $status,
            detail  => $detail,
            };
    }
    close $fh;
    croak 'missing END count' if !defined $end;
    return ( \@rows, $end );
}

sub helper {
    my ( $name, @args ) = @_;
    return $FUNCTIONS{$name}[1]->(@args);
}

sub scratch_len {
    my ( $nx, $nk ) = @_;
    my $fft = helper( 'fft_scratch_len', $nx, $nk );
    my $oa  = helper( 'oa_scratch_len',  $nx, $nk );
    return $fft > $oa ? $fft : $oa;
}

sub batch {
    my ( $call, $args ) = @_;
    my ( $mode, $nx, $nl ) = splice @{$args}, 0, 3;
    my $x    = [ splice @{$args}, 0, $nx ];
    my @lens = map { int $_ } splice @{$args}, 0, $nl;
    my ( $n, $size ) = ( 0, 0 );
    for my $len (@lens) {
        $n += helper( 'output_len', $len, scalar @{$args}, $mode );
        my $s = scratch_len( $len, scalar @{$args} );
        $size = $s if $s > $size;
    }
    my $out = [ (0) x $n ];
    $call->( $x, \@lens, $args, $mode, $out, [ (0) x $size ] );
    return $out;
}

sub axis {
    my ( $call, $args ) = @_;
    my ( $rows, $cols, $axis, $mode, $nx ) = splice @{$args}, 0, 5;
    my $x    = [ splice @{$args}, 0, $nx ];
    my $len  = $axis < 2 ? ( $rows, $cols )[$axis] : 0;
    my $m    = helper( 'output_len', $len, scalar @{$args}, $mode );
    my $out  = [ (0) x ( $axis == 0 ? $m * $cols : $rows * $m ) ];
    my $size = scratch_len( $len, scalar @{$args} );
    $call->(
        $x,    [ $rows, $cols ],
        $axis, $args, $mode, $out,
        [ (0) x $size ],
        [ (0) x ( $rows + $m ) ]
    );
    return $out;
}

sub circular {
    my ( $name, $call, $args ) = @_;
    my @shape = $name =~ /_2d\z/x ? splice @{$args}, 0, 2 : ();
    my $nx    = shift @{$args};
    my $x     = [ splice @{$args}, 0, $nx ];
    my $out   = [ (0) x $nx ];
    my @call  = @shape ? ( $x, $shape[0], $args, $shape[1], $out ) : ( $x, $args, $out );
    $call->(@call);
    return $out;
}

sub stream {
    my ( $name, $call, $args ) = @_;
    my $block   = $name eq 'overlap_save' ? shift @{$args} : undef;
    my $nx      = shift @{$args};
    my $x       = [ splice @{$args}, 0, $nx ];
    my $nk      = scalar @{$args};
    my $out     = [ (0) x ( $nx + $nk ? $nx + $nk - 1 : 0 ) ];
    my $history = [ (0) x ( $nk       ? $nk - 1       : 0 ) ];
    if ( defined $block ) {
        my $size = helper( 'stream_scratch_len', $nk, $block );
        $call->( $x, $args, $block, $out, [ (0) x $size ], $history );
    }
    else { $call->( $x, $args, $out, $history ); }
    return $out;
}

sub wiener {
    my ( $name, $call, $args, $is_single ) = @_;
    my $nsr    = $name eq 'wiener_deconvolve_nsr';
    my $scalar = $nsr ? undef : shift @{$args};
    $scalar = single($scalar) if !$nsr && $is_single;
    my $ny = shift @{$args};
    my $nk = $nsr ? shift @{$args} : 0;
    my $y  = [ splice @{$args}, 0, $ny ];
    my $k  = $nsr ? [ splice @{$args}, 0, $nk ] : $args;
    $scalar = $args if $nsr;
    my $size = helper( 'wiener_scratch_len', $ny );
    return [ $call->( $y, $k, $scalar, [ (0) x $size ] ) ] if $name eq 'tikhonov_gcv';
    $size = 4 * $ny if $name eq 'richardson_lucy';
    my $out = [ (0) x $ny ];
    $call->( $y, $k, $scalar, $out, [ (0) x $size ] );
    return $out;
}

sub linear {
    my ( $name, $call, $args ) = @_;
    my ( $mode, $nx ) = splice @{$args}, 0, 2;
    my $x   = [ splice @{$args}, 0, $nx ];
    my $nk  = scalar @{$args};
    my $n   = helper( 'output_len', $nx, $nk, $mode );
    my $out = [ (0) x $n ];
    if ( $name eq 'convolve' || $name eq 'correlate' ) { $call->( $x, $args, $mode, $out ); }
    else {
        my $size
            = $name =~ /\Afft/x ? helper( 'fft_scratch_len', $nx, $nk )
            : $name =~ /\Aoa/x  ? helper( 'oa_scratch_len', $nx, $nk )
            :                     scratch_len( $nx, $nk );
        $call->( $x, $args, $mode, $out, [ (0) x $size ] );
    }
    return $out;
}

sub call_row {
    my ($row) = @_;
    my $name = $row->{name};
    my ( $positions, $double, $float ) = @{ $FUNCTIONS{$name} };
    my $single = $row->{type} eq 'f32';
    my $call   = $single ? $float : $double;
    my @args   = @{ $row->{args} };
    for my $i ( @{$positions} ) {
        croak "invalid integer slot $i" if $args[$i] < 0 || int $args[$i] != $args[$i];
        $args[$i] = int $args[$i];
    }
    return [ 0.0 + $call->(@args) ]
        if $name =~ /_len\z/x || $name eq 'method_cost' || $name eq 'choose_method';
    return batch( $call, \@args )           if $name =~ /_batch\z/x;
    return axis( $call, \@args )            if $name =~ /_axis\z/x;
    return circular( $name, $call, \@args ) if $name =~ /\Acircular_/x;
    return stream( $name, $call, \@args )   if $name eq 'overlap_save' || $name eq 'direct_fir';
    return wiener( $name, $call, \@args, $single )
        if $name =~ /\A(?:wiener|tikhonov|richardson)/x;
    return linear( $name, $call, \@args );
}

sub compare_call {
    my ($row) = @_;
    my ( $status, $detail, $bits ) = ( 0, q{-}, q{-} );
    my $ok = eval {
        my $got = call_row($row);
        $bits = @{$got} ? join q{,}, map { to_bits($_) } @{$got} : q{-};
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        return "$row->{type} $row->{name} $row->{case}: unexpected error: $error"
            if !ref $error || !$error->isa('Math::RiceMath::Conv::Error');

        # Native WASM replay records the core kind; C adds argument position above it.
        $status = $error->status & 0xFF;
        $detail = $error->field || q{-};
    }
    return if $status == $row->{status} && $detail eq $row->{detail} && $bits eq $row->{results};
    return "$row->{type} $row->{name} $row->{case}: "
        . "got $status/$detail/$bits; native $row->{status}/$row->{detail}/$row->{results}";
}

1;

__END__

=head1 NAME

Replay - Replay native fixture results through the public Perl bindings

=head1 DESCRIPTION

C<read_results()> reads the file named by C<RICEMATH_CONV_RESULTS> and returns
its rows and END count. C<function_names()> lists supported native functions.
C<compare_call($row)> returns a diagnostic on a status, result-bit or detail-field
mismatch, and undef on an exact match. Only the first ten diagnostics are retained
by the calling test. Native core status excludes the C argument-position byte.

=cut
