package Math::RiceMath::Conv;

use 5.020;
use strict;
use warnings;
use Carp                        qw(croak);
use Exporter                    qw(import);
use Symbol                      qw(qualify_to_ref);
use Math::RiceMath::Conv::Error ();
use Math::RiceMath::Conv::FFI   ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

# Row: name, argument names, C argument order if different.
my @TABLE = (
    [ 'output_len',            [qw(nx nk mode)] ],
    [ 'fft_len',               [qw(nx nk)] ],
    [ 'fft_scratch_len',       [qw(nx nk)] ],
    [ 'oa_block_len',          [qw(nx nk)] ],
    [ 'oa_scratch_len',        [qw(nx nk)] ],
    [ 'stream_scratch_len',    [qw(nk block)] ],
    [ 'wiener_scratch_len',    [qw(ny)] ],
    [ 'circular_convolve',     [qw(x k out)] ],
    [ 'circular_correlate',    [qw(x k out)] ],
    [ 'circular_convolve_2d',  [qw(x rows k k_rows out)] ],
    [ 'circular_correlate_2d', [qw(x rows k k_rows out)] ],
    [ 'convolve',              [qw(x k mode out)] ],
    [ 'correlate',             [qw(x k mode out)] ],
    [ 'fftconvolve',           [qw(x k mode out scratch)], [qw(x k mode scratch out)] ],
    [ 'fftcorrelate',          [qw(x k mode out scratch)], [qw(x k mode scratch out)] ],
    [ 'method_cost',           [qw(method nx nk complex)] ],
    [ 'choose_method',         [qw(nx nk complex finite)] ],
    [ 'oaconvolve',            [qw(x k mode out scratch)],      [qw(x k mode scratch out)] ],
    [ 'oacorrelate',           [qw(x k mode out scratch)],      [qw(x k mode scratch out)] ],
    [ 'convolve_auto',         [qw(x k mode out scratch)],      [qw(x k mode scratch out)] ],
    [ 'correlate_auto',        [qw(x k mode out scratch)],      [qw(x k mode scratch out)] ],
    [ 'convolve_batch',        [qw(x lens k mode out scratch)], [qw(x lens k mode scratch out)] ],
    [ 'correlate_batch',       [qw(x lens k mode out scratch)], [qw(x lens k mode scratch out)] ],
    [   'convolve_axis', [qw(x shape axis k mode out scratch lane)],
        [qw(x shape axis k mode scratch lane out)]
    ],
    [   'correlate_axis', [qw(x shape axis k mode out scratch lane)],
        [qw(x shape axis k mode scratch lane out)]
    ],
    [ 'overlap_save', [qw(x k block out scratch history)], [qw(x k block scratch history out)] ],
    [ 'direct_fir',   [qw(x k out history)],               [qw(x k history out)] ],
    [ 'wiener_deconvolve',     [qw(y k snr out scratch)],  [qw(y k snr scratch out)] ],
    [ 'wiener_deconvolve_nsr', [qw(y k nsr out scratch)],  [qw(y k nsr scratch out)] ],
    [ 'tikhonov_gcv',          [qw(y k lambda scratch)] ],
    [ 'richardson_lucy',       [qw(y k iterations out scratch)], [qw(y k iterations scratch out)] ],
);
my %ARRAY = map { $_ => 1 } qw(x y k nsr out scratch history lens shape lane);
my %SIZE  = ( f64 => [ 'd', 8 ], f32 => [ 'f', 4 ] );
my %BITS  = ( expected => 1, found => 2, index => 4, expected_value => 8, found_value => 16 );

sub _buffer {
    my ( $name, $value, $type, $keep, $real_scratch ) = @_;
    my ( $fmt, $size ) = @{ $SIZE{$type} };
    ( $fmt, $size ) = ( 'J', length pack 'J', 0 ) if $name =~ /\A(?:lens|shape)\z/x;
    my $count = scalar @{$value};
    croak 'shape must contain two dimensions' if $name eq 'shape' && $count != 2;
    my $cells = $name eq 'scratch' && !$real_scratch ? 2 * $count : $count;
    $keep->{$name} = (
        $name =~ /\A(?:x|y|k|nsr|history|lens|shape)\z/x
        ? pack( "${fmt}*", @{$value} )
        : "\0" x ( $cells * $size )
    ) . ( "\0" x 16 );
    require FFI::Platypus::Buffer;
    my ($pointer) = FFI::Platypus::Buffer::scalar_to_buffer( $keep->{$name} );
    return $name eq 'shape' ? ($pointer) : ( $pointer, $count );
}

sub _types {
    my ( $name, $real ) = @_;
    return ('opaque')             if $name eq 'shape';
    return ( 'opaque', 'size_t' ) if $ARRAY{$name};
    return 'sint32'               if $name =~ /\A(?:mode|method|complex|finite)\z/x;
    return $real                  if $name =~ /\A(?:snr|lambda)\z/x;
    return 'size_t';
}

sub _throw {
    my ( $detail, $code ) = @_;
    my %args = (
        status => $code,
        kind   => $code & 0xFF,
        field  => $detail->field,
        reason => $detail->reason
    );
    $args{$_} =~ s/\0.*\z//sx for qw(field reason);
    $args{position} = ( $code >> 8 ) - 1 if $code >= 256;
    for my $name ( keys %BITS ) {
        $args{$name} = $detail->$name if $detail->set & $BITS{$name};
    }
    return Math::RiceMath::Conv::Error->throw(%args);
}

sub _make {
    my ( $name, $names, $order, $type ) = @_;
    my $c_name = "rm_conv_$name" . ( $type eq 'f32' ? '_f32' : q{} );
    my $real   = $type eq 'f32' ? 'float' : 'double';
    my @types  = map { _types( $_, $real ) } @{$order};
    my %result = ( choose_method => 'sint32*', tikhonov_gcv => "$real*" );
    my $result = $result{$name} // 'size_t*';
    my $call;
    return sub {
        croak "$name takes " . scalar @{$names} . ' arguments' if @_ != @{$names};
        my %arg;
        @arg{ @{$names} } = @_;
        $call //= Math::RiceMath::Conv::FFI::function( $c_name, [ @types, $result, 'detail_t' ] );
        my ( %keep, $written );
        my @call = map {
            $ARRAY{$_}
                ? _buffer( $_, $arg{$_}, $type, \%keep, $name eq 'richardson_lucy' )
                : $arg{$_}
        } @{$order};
        my $detail = Math::RiceMath::Conv::FFI::Detail->new;
        my $code   = $call->call( @call, \$written, $detail );
        _throw( $detail, $code ) if $code != 0;
        @{ $arg{out} } = unpack "$SIZE{$type}[0]$written", $keep{out} if $arg{out};
        if ( $arg{history} ) {
            my $n = scalar @{ $arg{history} };
            @{ $arg{history} } = unpack "$SIZE{$type}[0]$n", $keep{history};
        }
        return $written;
    };
}
for my $row (@TABLE) {
    my ( $name, $names, $order ) = @{$row};
    for my $type (qw(f64 f32)) {
        my $public = $name . ( $type eq 'f32' ? '_f32' : q{} );
        *{ qualify_to_ref( $public, __PACKAGE__ ) }
            = _make( $name, $names, $order // $names, $type );
        push @EXPORT_OK, $public;
    }
}

1;

__END__

=encoding UTF-8

=head1 NAME

Math::RiceMath::Conv - Discrete convolution, correlation and signal recovery

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Conv qw(output_len convolve correlate);

    my @x = (1, 2, 3); my @k = (0, 1, 0.5);
    my @out = (0) x output_len(scalar @x, scalar @k, 0);
    my $n = convolve(\@x, \@k, 0, \@out);
    print "convolve ($n): @out\n";
    $n = correlate(\@x, \@k, 0, \@out);
    print "correlate ($n): @out\n";

This prints C<convolve (5): 0 1 2.5 4 1.5> and C<correlate (5): 0.5 2 3.5 3 0> on separate lines.

=head1 DESCRIPTION

This module filters lists of real measurements with discrete convolution. It finds pattern matches with correlation. It estimates signals before filtering with regularized deconvolution. It supports repeating signals, grids, batches and one-shot stream filters. The functions call the verified Rust core through the C shared library C<ricemath-conv-capi> via L<FFI::Platypus>. Get prebuilt libraries from L<https://github.com/ricemath/ricemath-conv/releases>. Set C<RICEMATH_CONV_LIB> to select a library file.

=head1 INSTALLATION

Use Perl 5.20 or newer and FFI::Platypus 2.00 or newer. Install a prebuilt C<ricemath-conv-capi> shared library from L<https://github.com/ricemath/ricemath-conv/releases>. Make it available to the system library loader. Alternatively, set C<RICEMATH_CONV_LIB> to its file path. Then install the Perl module:

    cpanm Math::RiceMath::Conv

=head1 EXPORTS

Nothing is exported by default. Select names from C<@Math::RiceMath::Conv::EXPORT_OK>, for example C<use Math::RiceMath::Conv qw(convolve output_len)>; see the SYNOPSIS.

=head1 FUNCTIONS

=over 4

=item output_len(nx, nk, mode), fft_len(nx, nk), fft_scratch_len(nx, nk), oa_block_len(nx, nk), oa_scratch_len(nx, nk), stream_scratch_len(nk, block), wiener_scratch_len(ny), circular_convolve(x, k, out), circular_correlate(x, k, out), circular_convolve_2d(x, rows, k, k_rows, out), circular_correlate_2d(x, rows, k, k_rows, out), convolve(x, k, mode, out), correlate(x, k, mode, out), fftconvolve(x, k, mode, out, scratch), fftcorrelate(x, k, mode, out, scratch), method_cost(method, nx, nk, complex), choose_method(nx, nk, complex, finite), oaconvolve(x, k, mode, out, scratch), oacorrelate(x, k, mode, out, scratch), convolve_auto(x, k, mode, out, scratch), correlate_auto(x, k, mode, out, scratch), convolve_batch(x, lens, k, mode, out, scratch), correlate_batch(x, lens, k, mode, out, scratch), convolve_axis(x, shape, axis, k, mode, out, scratch, lane), correlate_axis(x, shape, axis, k, mode, out, scratch, lane), overlap_save(x, k, block, out, scratch, history), direct_fir(x, k, out, history), wiener_deconvolve(y, k, snr, out, scratch), wiener_deconvolve_nsr(y, k, nsr, out, scratch), tikhonov_gcv(y, k, lambda, scratch), richardson_lucy(y, k, iterations, out, scratch)

Call forms use Perl argument order. Domains and examples follow.

=back

C<x> is the signal. C<y> is the observed signal. C<k> is the kernel. C<nx>, C<nk> and C<ny> are their sample counts. C<lens> lists consecutive record lengths within C<x>. C<snr> is a signal-to-noise power ratio. C<nsr> lists noise-to-signal ratios by frequency. C<lambda> is the Tikhonov smoothing strength. C<rows> and C<k_rows> are row counts for flattened row-major grids. C<U> is the signal unit. C<V> is the kernel unit.

List arguments are array references. Lengths and counts are native unsigned C<size_t> whole numbers. Modes are C<0> (full), C<1> (same), and C<2> (valid). Full returns all samples. Same keeps the signal length, starting at C<int((nk - 1) / 2)> in the full result. Valid requires the kernel to fit. Allocate C<out>, C<scratch>, C<history> and C<lane> before the call. On success, C<out> is replaced with exactly the written samples. Scratch and lane contents have no specified meaning after a call. Scratch lengths count complex cells, except for C<richardson_lucy>. The Perl sample arrays contain real numbers only. C<U> is the sample unit. C<V> is the kernel unit.

Each function below throws C<Math::RiceMath::Conv::Error::InvalidInput> for a violated domain or a short buffer. A required length beyond C<size_t> throws C<Math::RiceMath::Conv::Error::NoValue>. These rules apply to the C<_f32> variants too. See L</ERRORS> for loader errors, other C failures and Perl argument errors. Each C<_f32> section inherits the named base function's domains and errors. The base examples use the imports they name. Examples use the arrays below unless a section gives its own setup. Import each function used in an example with C<use Math::RiceMath::Conv qw(...)>. Each C<_f32> example uses its base function's setup and return type. The suffix changes samples and real parameters to C<float>; integer answers stay integers.

    my @x = (1, 2, 3); my @k = (0, 1, 0.5); my @out = (0) x 5; my @scratch = (0) x Math::RiceMath::Conv::fft_scratch_len(3, 3);

=head2 convolve

Combines nearby measurements with your chosen weights. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. Example: C<< my $n = convolve(\@x, \@k, 0, \@out); >>.

=head2 convolve_f32

Same operation, inputs, limits, return type and errors as L</convolve>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::convolve_f32(\@x, \@k, 0, \@out); >>.

=head2 correlate

Shows where a known pattern matches your measurements. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. Example: C<< my $n = correlate(\@x, \@k, 0, \@out); >>.

=head2 correlate_f32

Same operation, inputs, limits, return type and errors as L</correlate>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::correlate_f32(\@x, \@k, 0, \@out); >>.

=head2 fftconvolve

Applies your filter to a whole signal with a fast transform. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. C<scratch>: at least C<fft_scratch_len(scalar @x, scalar @k)>. Example: C<< my $n = fftconvolve(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 fftconvolve_f32

Same operation, inputs, limits, return type and errors as L</fftconvolve>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::fftconvolve_f32(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 fftcorrelate

Compares a pattern with a whole signal with a fast transform. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. C<scratch>: at least C<fft_scratch_len(scalar @x, scalar @k)>. Example: C<< my $n = fftcorrelate(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 fftcorrelate_f32

Same operation, inputs, limits, return type and errors as L</fftcorrelate>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::fftcorrelate_f32(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 oaconvolve

Filters a long record in smaller pieces. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. C<scratch>: at least C<oa_scratch_len(scalar @x, scalar @k)>. Example: C<< my @scratch = (0) x Math::RiceMath::Conv::oa_scratch_len(3, 3); my $n = oaconvolve(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 oaconvolve_f32

Same operation, inputs, limits, return type and errors as L</oaconvolve>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::oaconvolve_f32(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 oacorrelate

Searches a long record for a short pattern in smaller pieces. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. C<scratch>: at least C<oa_scratch_len(scalar @x, scalar @k)>. Example: C<< my @scratch = (0) x Math::RiceMath::Conv::oa_scratch_len(3, 3); my $n = oacorrelate(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 oacorrelate_f32

Same operation, inputs, limits, return type and errors as L</oacorrelate>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::oacorrelate_f32(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 convolve_auto

Applies your filter and chooses how to do the work. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. C<scratch>: at least C<fft_scratch_len(scalar @x, scalar @k)>; required even for a direct choice. Example: C<< my $n = convolve_auto(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 convolve_auto_f32

Same operation, inputs, limits, return type and errors as L</convolve_auto>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::convolve_auto_f32(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 correlate_auto

Finds pattern matches and chooses how to do the work. Returns the number of samples written to C<out>, for the chosen mode. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs C<scalar @k <= scalar @x>. C<out>: at least C<output_len(scalar @x, scalar @k, mode)> samples. C<scratch>: at least C<fft_scratch_len(scalar @x, scalar @k)>; required even for a direct choice. Example: C<< my $n = correlate_auto(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 correlate_auto_f32

Same operation, inputs, limits, return type and errors as L</correlate_auto>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::correlate_auto_f32(\@x, \@k, 0, \@out, \@scratch); >>.

=head2 circular_convolve

Filters a repeating record. Writes and returns C<scalar @x> samples in C<U·V>. C<x>: at least one sample; sample values are not restricted. C<k>: nonempty and no longer than C<x>. C<out>: at least C<scalar @x> samples. Example: C<< my @x = (1, 2, 3, 4); my @k = (1, 1, 0, 0); my @out = (0) x 4; my $n = circular_convolve(\@x, \@k, \@out); >>.

=head2 circular_convolve_f32

Same operation, inputs, limits, return type and errors as L</circular_convolve>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::circular_convolve_f32(\@x, \@k, \@out); >>.

=head2 circular_correlate

Finds pattern matches in a repeating record. It also compares positions that cross the end of the record. Writes and returns C<scalar @x> samples in C<U·V>. C<x>: at least one sample; sample values are not restricted. C<k>: nonempty and no longer than C<x>. C<out>: at least C<scalar @x> samples. Example: C<< my @x = (1, 2, 3, 4); my @k = (1, 1, 0, 0); my @out = (0) x 4; my $n = circular_correlate(\@x, \@k, \@out); >>.

=head2 circular_correlate_f32

Same operation, inputs, limits, return type and errors as L</circular_correlate>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::circular_correlate_f32(\@x, \@k, \@out); >>.

=head2 circular_convolve_2d

Filters a grid whose opposite edges join. Writes and returns C<scalar @x> samples in C<U·V>. C<x>: a nonempty row-major grid; sample values are not restricted. C<k>: a nonempty row-major grid; each grid dimension must fit inside the corresponding signal dimension. C<out>: at least C<scalar @x> samples. C<rows>: positive and divides C<scalar @x> exactly. C<k_rows>: positive and divides C<scalar @k> exactly. Example: C<< my @x = (1, 2, 3, 4); my @k = (1, 1, 0, 0); my @out = (0) x 4; my $n = circular_convolve_2d(\@x, 2, \@k, 2, \@out); >>.

=head2 circular_convolve_2d_f32

Same operation, inputs, limits, return type and errors as L</circular_convolve_2d>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::circular_convolve_2d_f32(\@x, 2, \@k, 2, \@out); >>.

=head2 circular_correlate_2d

Finds where a small pattern matches a repeating grid. Matches can cross either pair of opposite edges. Writes and returns C<scalar @x> samples in C<U·V>. C<x>: a nonempty row-major grid; sample values are not restricted. C<k>: a nonempty row-major grid; each grid dimension must fit inside the corresponding signal dimension. C<out>: at least C<scalar @x> samples. C<rows>: positive and divides C<scalar @x> exactly. C<k_rows>: positive and divides C<scalar @k> exactly. Example: C<< my @x = (1, 2, 3, 4); my @k = (1, 1, 0, 0); my @out = (0) x 4; my $n = circular_correlate_2d(\@x, 2, \@k, 2, \@out); >>.

=head2 circular_correlate_2d_f32

Same operation, inputs, limits, return type and errors as L</circular_correlate_2d>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::circular_correlate_2d_f32(\@x, 2, \@k, 2, \@out); >>.

=head2 convolve_batch

Filters several separate records with one set of weights. Writes each record result in record order and returns their total sample count. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs the kernel to fit every record. C<out>: space for the sum of C<output_len> over all records. C<lens>: nonempty, all positive, with a checked sum equal to C<scalar @x>. C<scratch>: at least C<fft_scratch_len(max(lens), scalar @k)>. Example: C<< my @x = (1, 2, 3, 4, 5); my @k = (0, 1, 0.5); my @out = (0) x 9; my @scratch = (0) x fft_scratch_len(3, 3); my $n = convolve_batch(\@x, [3, 2], \@k, 0, \@out, \@scratch); >>.

=head2 convolve_batch_f32

Same operation, inputs, limits, return type and errors as L</convolve_batch>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::convolve_batch_f32(\@x, [3, 2], \@k, 0, \@out, \@scratch); >>.

=head2 correlate_batch

Finds pattern matches in several separate records with one set of weights. Writes each record result in record order and returns their total sample count. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs the kernel to fit every record. C<out>: space for the sum of C<output_len> over all records. C<lens>: nonempty, all positive, with a checked sum equal to C<scalar @x>. C<scratch>: at least C<fft_scratch_len(max(lens), scalar @k)>. Example: C<< my @x = (1, 2, 3, 4, 5); my @k = (0, 1, 0.5); my @out = (0) x 9; my @scratch = (0) x fft_scratch_len(3, 3); my $n = correlate_batch(\@x, [3, 2], \@k, 0, \@out, \@scratch); >>.

=head2 correlate_batch_f32

Same operation, inputs, limits, return type and errors as L</correlate_batch>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::correlate_batch_f32(\@x, [3, 2], \@k, 0, \@out, \@scratch); >>.

=head2 convolve_axis

Filters each row or column of a grid separately. Writes a row-major grid with the selected dimension replaced by its output length; returns the total sample count. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs the kernel to fit the selected axis. C<out>: at least the product of the unchanged dimension and C<output_len(shape[axis], scalar @k, mode)>. C<shape>: exactly C<[rows, cols]>, both positive; their checked product equals C<scalar @x>. C<axis>: C<0> for columns or C<1> for rows. C<scratch>: at least C<fft_scratch_len(shape[axis], scalar @k)>. C<lane>: for axis 0, at least C<shape[0] + m>, where C<m = output_len(shape[0], scalar @k, mode)>; axis 1 accepts an empty buffer. Example: C<< my @x = (1, 2, 3, 4, 5, 6); my @k = (1, 1); my @out = (0) x 6; my @scratch = (0) x fft_scratch_len(3, 2); my @lane = (0) x 3; my $n = convolve_axis(\@x, [2, 3], 1, \@k, 1, \@out, \@scratch, \@lane); >>.

=head2 convolve_axis_f32

Same operation, inputs, limits, return type and errors as L</convolve_axis>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::convolve_axis_f32(\@x, [2, 3], 1, \@k, 1, \@out, \@scratch, \@lane); >>.

=head2 correlate_axis

Finds pattern matches in each row or column of a grid separately. Writes a row-major grid with the selected dimension replaced by its output length; returns the total sample count. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<mode>: C<Valid> needs the kernel to fit the selected axis. C<out>: at least the product of the unchanged dimension and C<output_len(shape[axis], scalar @k, mode)>. C<shape>: exactly C<[rows, cols]>, both positive; their checked product equals C<scalar @x>. C<axis>: C<0> for columns or C<1> for rows. C<scratch>: at least C<fft_scratch_len(shape[axis], scalar @k)>. C<lane>: for axis 0, at least C<shape[0] + m>, where C<m = output_len(shape[0], scalar @k, mode)>; axis 1 accepts an empty buffer. Example: C<< my @x = (1, 2, 3, 4, 5, 6); my @k = (1, 1); my @out = (0) x 6; my @scratch = (0) x fft_scratch_len(3, 2); my @lane = (0) x 3; my $n = correlate_axis(\@x, [2, 3], 1, \@k, 1, \@out, \@scratch, \@lane); >>.

=head2 correlate_axis_f32

Same operation, inputs, limits, return type and errors as L</correlate_axis>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::correlate_axis_f32(\@x, [2, 3], 1, \@k, 1, \@out, \@scratch, \@lane); >>.

=head2 overlap_save

Filters a complete record with the stream filter. Writes and returns C<scalar @x + scalar @k - 1> samples and resets history. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<out>: at least C<scalar @x + scalar @k - 1> samples. C<history>: exactly C<scalar @k - 1> elements. C<block>: at least 1. C<scratch>: at least C<stream_scratch_len(scalar @k, block)>. Example: C<< my @x = (1, 2, 3, 4, 5); my @k = (0, 1, 0.5); my @out = (0) x 7; my @scratch = (0) x stream_scratch_len(3, 4); my @history = (0, 0); my $n = overlap_save(\@x, \@k, 4, \@out, \@scratch, \@history); >>.

=head2 overlap_save_f32

Same operation, inputs, limits, return type and errors as L</overlap_save>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::overlap_save_f32(\@x, \@k, 4, \@out, \@scratch, \@history); >>.

=head2 direct_fir

Filters a complete record with the stream filter. Writes and returns C<scalar @x + scalar @k - 1> samples and resets history. C<x>: at least one sample; sample values are not restricted. C<k>: at least one weight; sample values are not restricted. C<out>: at least C<scalar @x + scalar @k - 1> samples. C<history>: exactly C<scalar @k - 1> elements. Example: C<< my @x = (1, 2, 3, 4, 5); my @k = (0, 1, 0.5); my @out = (0) x 7; my @history = (0, 0); my $n = direct_fir(\@x, \@k, \@out, \@history); >>.

=head2 direct_fir_f32

Same operation, inputs, limits, return type and errors as L</direct_fir>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::direct_fir_f32(\@x, \@k, \@out, \@history); >>.

=head2 wiener_deconvolve

Estimates a record before a known filter changed it. Writes and returns C<scalar @y> estimated samples in C<U>; the model joins the end to the start. C<y>: length is a nonzero power of two; sample values are not restricted. C<k>: between 1 and C<scalar @y> elements; sample values are not restricted. C<snr>: no unit; finite and greater than zero. C<out>: at least C<scalar @y> samples. C<scratch>: at least C<wiener_scratch_len(scalar @y)>. Example: C<< my @y = (1, 2, 3, 4); my @k = (1, 0.5, 0, 0); my @out = (0) x 4; my @scratch = (0) x wiener_scratch_len(4); my $n = wiener_deconvolve(\@y, \@k, 100, \@out, \@scratch); >>.

=head2 wiener_deconvolve_f32

Same operation, inputs, limits, return type and errors as L</wiener_deconvolve>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::wiener_deconvolve_f32(\@y, \@k, 100, \@out, \@scratch); >>.

=head2 wiener_deconvolve_nsr

Estimates a record before filtering with a different noise level for each frequency. Writes and returns C<scalar @y> estimated samples in C<U>; the model joins the end to the start. C<y>: length is a nonzero power of two; sample values are not restricted. C<k>: between 1 and C<scalar @y> elements; sample values are not restricted. C<nsr>: no unit; exactly C<scalar @y> finite positive values in FFT bin order. C<out>: at least C<scalar @y> samples. C<scratch>: at least C<wiener_scratch_len(scalar @y)>. Example: C<< my @y = (1, 2, 3, 4); my @k = (1, 0.5, 0, 0); my @out = (0) x 4; my @scratch = (0) x wiener_scratch_len(4); my @nsr = (0.01, 0.01, 0.01, 0.01); my $n = wiener_deconvolve_nsr(\@y, \@k, \@nsr, \@out, \@scratch); >>.

=head2 wiener_deconvolve_nsr_f32

Same operation, inputs, limits, return type and errors as L</wiener_deconvolve_nsr>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::wiener_deconvolve_nsr_f32(\@y, \@k, \@nsr, \@out, \@scratch); >>.

=head2 tikhonov_gcv

Scores a smoothing setting for a blurred record. Compare scores for several settings when you need help choosing a strength. Returns one GCV score in squared observation units (C<U²>); smaller scores indicate a better setting by this rule. C<y>: length is a nonzero power of two; sample values are not restricted. C<k>: between 1 and C<scalar @y> elements; sample values are not restricted. C<lambda>: no unit; finite and greater than zero. C<scratch>: at least C<wiener_scratch_len(scalar @y)>. Example: C<< my @y = (1, 2, 3, 4); my @k = (1, 0.5, 0, 0); my @scratch = (0) x wiener_scratch_len(4); printf "%.6g\n", tikhonov_gcv(\@y, \@k, 0.1, \@scratch); >>.

=head2 tikhonov_gcv_f32

Same operation, inputs, limits, return type and errors as L</tikhonov_gcv>. Uses C<float> for real values. Example: C<< printf "%.6g\n", Math::RiceMath::Conv::tikhonov_gcv_f32(\@y, \@k, 0.1, \@scratch); >>.

=head2 richardson_lucy

Estimates a nonnegative record before a known filter spread it out. Writes and returns C<scalar @y> estimated samples in C<U> for a circular filter model. C<y>: nonempty, finite, and nonnegative. C<k>: nonempty, finite, nonnegative, no longer than C<y>, and with sum greater than zero. C<iterations>: at least 1; no unit. C<out>: at least C<scalar @y> samples. C<scratch>: at least C<2 * scalar @y> samples. Example: C<< my @y = (1, 2, 3, 2, 1); my @k = (0.25, 0.5, 0.25); my @out = (0) x 5; my @scratch = (0) x 15; my $n = richardson_lucy(\@y, \@k, 5, \@out, \@scratch); >>.

=head2 richardson_lucy_f32

Same operation, inputs, limits, return type and errors as L</richardson_lucy>. Uses C<float> for real values. Example: C<< my $n = Math::RiceMath::Conv::richardson_lucy_f32(\@y, \@k, 5, \@out, \@scratch); >>.

=head2 method_cost

Estimates how much arithmetic a filter method will need. Returns an estimated real-operation count, capped at C<size_t maximum>; it is not a time in seconds. Direct counts saturate without failure. C<method>: C<0> direct, C<1> FFT, or C<2> overlap-add. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. C<complex>: C<0> for real samples or C<1> for complex samples. Example: C<< print method_cost(0, 3, 3, 0); >>.

=head2 method_cost_f32

Same operation, inputs, limits, return type and errors as L</method_cost>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::method_cost_f32(0, 3, 3, 0); >>.

=head2 choose_method

Suggests a filter method from the record and filter sizes. Returns integer code C<0> (direct), C<1> (FFT), or C<2> (overlap-add); ties prefer them in that order. A false C<finite> selects C<0>. Unavailable transform sizes are skipped. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. C<complex>: C<0> for real samples or C<1> for complex samples. C<finite>: C<0> if any sample is not finite, otherwise C<1>. Example: C<< print choose_method(3, 3, 0, 1); >>.

=head2 choose_method_f32

Same operation, inputs, limits, return type and errors as L</choose_method>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::choose_method_f32(3, 3, 0, 1); >>.

=head2 output_len

Tells you how much output space your chosen part of the result needs. Returns a sample count: C<nx + nk - 1> for Full, C<nx> for Same, or C<nx - nk + 1> for Valid. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. C<mode>: C<Valid> requires C<nk <= nx>. Example: C<< print output_len(3, 3, 0); >>.

=head2 output_len_f32

Same operation, inputs, limits, return type and errors as L</output_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::output_len_f32(3, 3, 0); >>.

=head2 fft_len

Tells you how long a transform must be to filter the whole record. Returns the smallest power of two at least C<nx + nk - 1>, in samples. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. Example: C<< print fft_len(3, 3); >>.

=head2 fft_len_f32

Same operation, inputs, limits, return type and errors as L</fft_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::fft_len_f32(3, 3); >>.

=head2 fft_scratch_len

Tells you how much work space a whole-record transform needs. Returns C<2 * L + L / 2> complex elements, where C<L = fft_len(nx, nk)>. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. Example: C<< print fft_scratch_len(3, 3); >>.

=head2 fft_scratch_len_f32

Same operation, inputs, limits, return type and errors as L</fft_scratch_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::fft_scratch_len_f32(3, 3); >>.

=head2 oa_block_len

Tells you the transform size for filtering in smaller pieces. Returns an FFT length C<N> in samples. It is the smaller of C<fft_len(nx, nk)> and the next power of two at least C<8 * nk>; if the latter cannot fit, it uses the full FFT length. Each block holds C<N - nk + 1> input samples. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. Example: C<< print oa_block_len(3, 3); >>.

=head2 oa_block_len_f32

Same operation, inputs, limits, return type and errors as L</oa_block_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::oa_block_len_f32(3, 3); >>.

=head2 oa_scratch_len

Tells you how much work space piece-by-piece filtering needs. Returns C<2 * N + N / 2> complex elements, where C<N = oa_block_len(nx, nk)>. C<nx>: 1 to C<size_t maximum>. C<nk>: 1 to C<size_t maximum>. Example: C<< print oa_scratch_len(3, 3); >>.

=head2 oa_scratch_len_f32

Same operation, inputs, limits, return type and errors as L</oa_scratch_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::oa_scratch_len_f32(3, 3); >>.

=head2 stream_scratch_len

Tells you how much work space a stream filter needs. Returns C<2 * N + N / 2> complex elements, where C<N> is the smallest power of two at least C<block + nk - 1>. C<nk>: at least 1. C<block>: at least 1. Example: C<< print stream_scratch_len(3, 4); >>.

=head2 stream_scratch_len_f32

Same operation, inputs, limits, return type and errors as L</stream_scratch_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::stream_scratch_len_f32(3, 4); >>.

=head2 wiener_scratch_len

Tells you how much work space transform-based signal recovery needs. Returns C<2 * ny + ny / 2> complex elements. C<ny>: a nonzero power of two. Example: C<< print wiener_scratch_len(4); >>.

=head2 wiener_scratch_len_f32

Same operation, inputs, limits, return type and errors as L</wiener_scratch_len>. Uses C<float> for real values. Example: C<< print Math::RiceMath::Conv::wiener_scratch_len_f32(4); >>.

=head1 ERRORS

Catch an exception with C<eval>. Test C<ref $@> and C<< $@->isa('Math::RiceMath::Conv::Error') >>. Each class below inherits from L<Math::RiceMath::Conv::Error>:

C<Math::RiceMath::Conv::Error::InvalidInput>: An argument violates a function's domain, mode rule or buffer length. The C error kind is C<1> (C<invalid_input>).

C<Math::RiceMath::Conv::Error::NoValue>: A required length cannot fit in C<size_t>. The C error kind is C<2> (C<no_value>).

C<Math::RiceMath::Conv::Error::NullPointer>: A required C pointer is null. The C error kind is C<3> (C<null_pointer>). The Perl binding normally supplies the pointers itself.

C<Math::RiceMath::Conv::Error::Panic>: The Rust call panicked. The C error kind is C<4> (C<panic>).

C<Math::RiceMath::Conv::Error::UnknownError>: The C library reports an unknown error. The kind is C<5> (C<unknown_error>).

C<Math::RiceMath::Conv::Error::LibraryNotFound>: The loader cannot find the shared library. An explicit C<RICEMATH_CONV_LIB> path must name an existing file. This error has a message, without C status or detail fields.

The C error objects provide C<status> (the full C code), C<kind> (the low byte), C<kind_name>, C<field> (argument name), and C<reason> (the C explanation). C<position> is the zero-based C argument position when the code includes one. It can differ from the Perl argument position. C<expected>, C<found> and C<index> hold integer detail values when present. C<expected_value> and C<found_value> hold real detail values when present. Absent numeric details are C<undef>. C<message> returns readable text. String use calls C<message>. C<throw(%fields)> constructs and throws an error object. A wrong argument count uses plain C<croak> text. A C<shape> array without exactly two elements also uses plain C<croak> text. FFI loading and conversion failures can also raise Perl errors.

=head1 NUMBER TYPES AND ACCURACY

Inputs are Perl numbers. Samples and real parameters pass as C<double>. Names ending in C<_f32> pass them as C<float>. Lengths, modes, methods, flags, block sizes and iteration counts are whole numbers. Lengths use native C<size_t>; mode, method and flag codes use signed 32-bit integers. The binding does not supply an exact integer convolution or a complex sample type. Numeric strings use Perl and FFI numeric conversion. They do not request exact decimal or arbitrary precision arithmetic. Floating conversion can round a value before the core sees it. Use whole numbers that fit the native integer type for lengths and counts.

Length and method answers are checked for exact equality. Sample results are checked against high-precision and independent reference values. The Rust validation covers 3395 cases, including expected errors. The largest observed error is C<4.050e+00> for C<convolve_auto> with C<f32>. Its unit is C<eps * scale + tiny>, not a percentage. Every reference case meets its stated tolerance. These observations are not a bound for every possible input. For the same converted inputs, the binding returns the Rust core's result bits. See L<https://github.com/ricemath/ricemath-conv/blob/HEAD/docs/perl.md> for accuracy details.

=head1 SEE ALSO

L<Math::RiceMath::Conv::Error>, L<Math::RiceMath::Conv::FFI>, L<Math::RiceMath>, L<https://github.com/ricemath/ricemath-conv/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-conv/issues>. Read the module reference at L<https://metacpan.org/pod/Math::RiceMath::Conv>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the LICENSE file in this distribution. The author's home page is L<https://justanyone.com>.

=cut
