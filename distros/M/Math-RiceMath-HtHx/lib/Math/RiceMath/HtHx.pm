package Math::RiceMath::HtHx;
use 5.020;
use strict;
use warnings;
use Exporter       qw(import);
use Carp           qw(croak);
use File::Basename qw(dirname);
use Cwd            qw(abs_path);
use File::Spec;
use Math::RiceMath::HtHx::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my $ffi;
my $repository_root
    = dirname( dirname( dirname( dirname( dirname( abs_path(__FILE__) ) ) ) ) );
my @functions = map { [ $_->[0], 'rm_hx_' . $_->[0], @{$_}[ 1 .. $#{$_} ] ] } (
    [ 'crossflow_cmax_mixed_effectiveness',     qw(ntu cr) ],
    [ 'crossflow_cmin_mixed_effectiveness',     qw(ntu cr) ],
    [ 'crossflow_both_mixed_effectiveness',     qw(ntu cr) ],
    [ 'crossflow_cmax_mixed_ntu',               qw(effectiveness cr) ],
    [ 'crossflow_cmin_mixed_ntu',               qw(effectiveness cr) ],
    [ 'crossflow_both_mixed_peak',              qw(cr) ],
    [ 'crossflow_both_mixed_ntu',               qw(effectiveness cr) ],
    [ 'crossflow_unmixed_effectiveness',        qw(ntu cr) ],
    [ 'crossflow_unmixed_effectiveness_approx', qw(ntu cr) ],
    [ 'crossflow_unmixed_ntu',                  qw(effectiveness cr) ],
    [ 'counterflow_ntu',                        qw(effectiveness cr) ],
    [ 'parallel_flow_ntu',                      qw(effectiveness cr) ],
    [ 'phase_change_ntu',                       qw(effectiveness) ],
    [ 'shell_tube_correction_factor',           qw(p r shell_passes) ],
    [ 'shell_tube_max_p',                       qw(r shell_passes) ],
    [ 'correction_factor',                      qw(arrangement p r) ],
    [ 'log_mean_temperature_difference',        qw(dt_a dt_b) ],
    [ 'counterflow_lmtd',                       qw(t_hot_in t_hot_out t_cold_in t_cold_out) ],
    [ 'parallel_flow_lmtd',                     qw(t_hot_in t_hot_out t_cold_in t_cold_out) ],
    [ 'p_and_r',                                qw(t_in t_out t_other_in t_other_out) ],
    [ 'mean_temperature_difference',            qw(a t_hot_in t_hot_out t_cold_in t_cold_out) ],
    [ 'ua_from_temperatures',                  qw(a t_hot_in t_hot_out t_cold_in t_cold_out duty) ],
    [ 'shell_tube_effectiveness',              qw(ntu cr shell_passes) ],
    [ 'shell_tube_ntu',                        qw(effectiveness cr shell_passes) ],
    [ 'series_counterflow_effectiveness',      qw(unit_effectiveness cr units) ],
    [ 'series_counterflow_unit_effectiveness', qw(effectiveness cr units) ],
    [ 'series_parallel_effectiveness',         qw(unit_effectiveness cr units) ],
    [ 'series_parallel_unit_effectiveness',    qw(effectiveness cr units) ],
    [ 'counterflow_effectiveness',             qw(ntu cr) ],
    [ 'parallel_flow_effectiveness',           qw(ntu cr) ],
    [ 'phase_change_effectiveness',            qw(ntu) ],
    [ 'counterflow_temperatures_at',           qw(t_hot_in t_cold_in c_hot c_cold ua z) ],
    [ 'parallel_flow_temperatures_at',         qw(t_hot_in t_cold_in c_hot c_cold ua z) ],
    [ 'effectiveness',                         qw(arrangement ntu cr) ],
    [ 'rate',                                  qw(arrangement t_hot_in t_cold_in c_hot c_cold ua) ],
    [ 'ntu',                                   qw(arrangement effectiveness cr) ],
    [ 'size_ua', qw(arrangement t_hot_in t_cold_in c_hot c_cold duty) ],
);

# Discovery is independent of FFI initialization so installation can be checked first.
sub library_names {
    my ($os) = @_;
    return qw(ricemath_ht_hx_capi.dll libricemath_ht_hx_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_ht_hx_capi.dylib')                       if $os eq 'darwin';
    return ('libricemath_ht_hx_capi.so');
}

sub _alien_libraries {
    my @paths;
    my $available = eval { require Alien::RiceMath; @paths = Alien::RiceMath->dynamic_libs; 1; };
    return if !$available;
    return @paths;
}

sub _check_libraries {
    my @paths;
    my $available = eval {
        require FFI::CheckLib;
        @paths = FFI::CheckLib::find_lib( lib => 'ricemath_ht_hx_capi' );
        1;
    };
    return if !$available;
    return @paths;
}

sub _first_library {
    my ( $directories, $names ) = @_;
    for my $directory ( @{$directories} ) {
        next if ref $directory || !defined $directory || !length $directory;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $directory, $name );
            return File::Spec->rel2abs($path) if -f $path;
        }
    }
    return;
}

sub _library_missing {
    my ( $override, @names ) = @_;
    Math::RiceMath::HtHx::Error::LibraryNotFound->throw(
        {         message => 'Library not found: RICEMATH_HT_HX_LIB='
                . ( defined $override ? $override : '(unset)' )
                . '; platform library='
                . join( ', ', @names )
                . '; get native archives at https://github.com/ricemath/ricemath-ht-hx/releases',
        }
    );
    return;
}

sub find_library {
    my @names    = library_names($^O);
    my $override = $ENV{RICEMATH_HT_HX_LIB};
    if ( defined $override && length $override ) {
        return File::Spec->rel2abs($override) if -f $override;
        return _library_missing( $override, @names );
    }
    for my $path ( _alien_libraries() ) {
        return File::Spec->rel2abs($path) if defined $path && -f $path;
    }
    my @share = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-HtHx) ) }
        grep { !ref $_ } @INC;
    my $path = _first_library( \@share, \@names );
    return $path if defined $path;
    for my $found ( _check_libraries() ) {
        return File::Spec->rel2abs($found) if defined $found && -f $found;
    }
    my $variable
        = $^O eq 'MSWin32' ? 'PATH'
        : $^O eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
        :                    'LD_LIBRARY_PATH';
    my $separator   = $^O eq 'MSWin32' ? qr/;/x : qr/:/x;
    my @directories = (
        split( $separator, $ENV{$variable} // q{} ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
    $path = _first_library( \@directories, \@names );
    return $path if defined $path;
    $path
        = _first_library( [ File::Spec->catdir( $repository_root, qw(target release) ) ], \@names );
    return $path if defined $path;
    return _library_missing( $override, @names );
}

sub _argument_type {
    my ( $name, $scalar ) = @_;
    return 'uint32' if $name eq 'shell_passes' || $name eq 'units';
    return 'sint32' if $name eq 'arrangement'  || $name eq 'a';
    return $scalar;
}
my %record_kinds = (
    p_and_r                       => 'Pair',
    counterflow_temperatures_at   => 'Pair',
    parallel_flow_temperatures_at => 'Pair',
    rate                          => 'Rating',
    crossflow_both_mixed_peak     => 'Peak',
);

for my $row (@functions) {
    my ( $name, $c_name, @args ) = @{$row};
    for my $narrow ( 0, 1 ) {
        my $public       = $name . ( $narrow ? '_f32' : q{} );
        my $scalar       = $narrow ? 'float' : 'double';
        my $record_kind  = $record_kinds{$name} // q{};
        my $pair         = $record_kind eq 'Pair';
        my $rating       = $record_kind eq 'Rating';
        my $peak         = $record_kind eq 'Peak';
        my $structured   = length $record_kind;
        my $result_class = 'Math::RiceMath::HtHx::FFI::' . $record_kind . ( $narrow ? '32' : q{} );
        my $arranged     = $args[0] eq 'arrangement' || $args[0] eq 'a';
        my @types        = map { _argument_type( $_, $scalar ) } @args;
        splice @types, 1, 0, 'uint32' if $arranged;
        my $function;
        my $wrapper = sub {
            my @values = @_;
            if ( @values != @args ) { croak "$public expects " . scalar(@args) . " arguments\n"; }

            # An arrangement is a C code, or [code, shell_passes] for shell-and-tube.
            if ($arranged) {
                my $arrangement = shift @values;
                unshift @values,
                    ref $arrangement eq 'ARRAY' ? @{$arrangement} : ( $arrangement, 0 );
            }
            $ffi      //= Math::RiceMath::HtHx::FFI::load();
            $function //= $ffi->function(
                $c_name . ( $narrow ? '_f32' : q{} ),
                [   @types,
                    $structured ? "record($result_class)*" : "$scalar*",
                    'record(Math::RiceMath::HtHx::FFI::Detail)*'
                ],
                'sint32'
            );
            my $detail = Math::RiceMath::HtHx::FFI::Detail->new;
            my $out    = $structured ? $result_class->new : 0;
            my $status = $function->call( @values, $structured ? $out : \$out, $detail );
            if ($status) { Math::RiceMath::HtHx::Error->from_detail($detail)->throw; }
            return [ $out->first, $out->second ]                            if $pair;
            return { map { $_ => $out->$_ } qw(duty t_hot_out t_cold_out) } if $rating;
            return $peak ? { ntu => $out->ntu, effectiveness => $out->effectiveness } : $out;
        };
        {
            no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install only names from the fixed function table.
            *{$public} = $wrapper;
        }
        push @EXPORT_OK, $public;
    }
}
1;
__END__
=encoding UTF-8

=head1 NAME

Math::RiceMath::HtHx - Heat exchanger design and rating calculations (effectiveness, NTU, LMTD and more)

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::HtHx qw(counterflow_effectiveness counterflow_ntu counterflow_lmtd);

    printf "counterflow effectiveness: %.6f\n", counterflow_effectiveness( 2, 0.5 );
    printf "counterflow NTU: %.6f\n",           counterflow_ntu( 0.5, 0.5 );
    printf "counterflow LMTD: %.6f\n",          counterflow_lmtd( 100, 60, 20, 40 );

=head1 DESCRIPTION

This module helps you calculate how much heat moves between two flowing
liquids or gases. A heat exchanger is a device that moves heat from one flow
to another. The functions find the effectiveness, the NTU (size), the log mean
temperature difference, the correction factor, the heat duty and the outlet
temperatures of many exchanger arrangements.

The module does not calculate the formulas in Perl. It calls the verified Rust
core through the C<ricemath-ht-hx-capi> C shared library. It uses
L<FFI::Platypus> for the calls. Prebuilt binaries are at
L<https://github.com/ricemath/ricemath-ht-hx/releases>. You can also set the
environment variable C<RICEMATH_HT_HX_LIB> to the path of the library file.

Every function has an C<_f32> twin. It rounds the inputs to single precision,
calculates in single precision and gives the result as a Perl number.

=head1 INSTALLATION

First install the prebuilt C<ricemath-ht-hx-capi> shared library from
L<https://github.com/ricemath/ricemath-ht-hx/releases>. Or set
C<RICEMATH_HT_HX_LIB> to the path of the library file. Then run:

    cpanm Math::RiceMath::HtHx

The module needs Perl 5.20 or later and C<FFI::Platypus> 2.00 or later.

=head1 EXPORTS

The module exports nothing by default. Each function is in C<@EXPORT_OK>.
Import the names that you need:

    use Math::RiceMath::HtHx qw(counterflow_ntu rate);

=head1 FUNCTIONS

Arguments are positional, in the order of the inputs list. Use one temperature
unit for all temperatures. The examples use degrees C, W/K and W. An
arrangement argument is the code 0 to 6, or C<[2, shell_passes]> for shell and
tube. The codes are: 0 counterflow, 1 parallel flow, 2 shell and tube, 3
crossflow unmixed, 4 crossflow Cmax mixed, 5 crossflow Cmin mixed, 6 crossflow
both mixed. Each function below has an C<_f32> twin with the same arguments.

=head2 counterflow_effectiveness

Tells you what share of the possible heat a device moves when the streams travel in opposite directions. Use it when you know the device size and both flow capacities.

Call form: C<Math::RiceMath::HtHx::counterflow_effectiveness($ntu, $cr)>. For single precision, call C<counterflow_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<counterflow_effectiveness>

The double-precision call.

=item Single precision: C<counterflow_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the counterflow relation with a separate form for equal capacity rates.

Example:

    use Math::RiceMath::HtHx qw(counterflow_effectiveness);
    printf "%.6f\n", counterflow_effectiveness( 2, 0.5 );

Output:

    0.774600

=head2 parallel_flow_effectiveness

Tells you what share of the possible heat a device moves when both streams travel in the same direction. Use it to assess a device of known size.

Call form: C<Math::RiceMath::HtHx::parallel_flow_effectiveness($ntu, $cr)>. For single precision, call C<parallel_flow_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<parallel_flow_effectiveness>

The double-precision call.

=item Single precision: C<parallel_flow_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the parallel-flow exponential relation.

Example:

    use Math::RiceMath::HtHx qw(parallel_flow_effectiveness);
    printf "%.6f\n", parallel_flow_effectiveness( 2, 0.5 );

Output:

    0.633475

=head2 phase_change_effectiveness

Tells you what share of the possible heat moves when one stream stays at a fixed temperature as it boils or condenses. Use it when the capacity ratio is zero.

Call form: C<Math::RiceMath::HtHx::phase_change_effectiveness($ntu)>. For single precision, call C<phase_change_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<phase_change_effectiveness>

The double-precision call.

=item Single precision: C<phase_change_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the zero-capacity-ratio exponential relation.

Example:

    use Math::RiceMath::HtHx qw(phase_change_effectiveness);
    printf "%.6f\n", phase_change_effectiveness( 2 );

Output:

    0.864665

=head2 shell_tube_effectiveness

Tells you what share of the possible heat moves through equal shell-and-tube casings connected in turn. Use it when each casing has one shell pass and an even number of tube passes.

Call form: C<Math::RiceMath::HtHx::shell_tube_effectiveness($ntu, $cr, $shell_passes)>. For single precision, call C<shell_tube_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<shell_tube_effectiveness>

The double-precision call.

=item Single precision: C<shell_tube_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Input C<shell_passes> - Type: integer. Unit: count, no unit. Meaning: number of equal casings. Limits: integer in 1..=4294967295.

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Computes one shell and combines equal shells in counterflow series.

Example:

    use Math::RiceMath::HtHx qw(shell_tube_effectiveness);
    printf "%.6f\n", shell_tube_effectiveness( 2, 0.5, 2 );

Output:

    0.752227

=head2 crossflow_unmixed_effectiveness

Tells you what share of the possible heat moves when the streams cross and each stays in separate channels. Use it when neither stream can mix across its width.

Call form: C<Math::RiceMath::HtHx::crossflow_unmixed_effectiveness($ntu, $cr)>. For single precision, call C<crossflow_unmixed_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_unmixed_effectiveness>

The double-precision call.

=item Single precision: C<crossflow_unmixed_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite in [0, 1000000].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Sums the exact crossflow series with small end terms removed after they become negligible.

Example:

    use Math::RiceMath::HtHx qw(crossflow_unmixed_effectiveness);
    printf "%.6f\n", crossflow_unmixed_effectiveness( 2, 0.5 );

Output:

    0.732409

=head2 crossflow_unmixed_effectiveness_approx

Estimates what share of the possible heat moves when both crossing streams stay in separate channels. Use it when a quick estimate is sufficient.

Call form: C<Math::RiceMath::HtHx::crossflow_unmixed_effectiveness_approx($ntu, $cr)>. For single precision, call C<crossflow_unmixed_effectiveness_approx_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_unmixed_effectiveness_approx>

The double-precision call.

=item Single precision: C<crossflow_unmixed_effectiveness_approx_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the approximate crossflow relation with powers 0.22 and 0.78 in f64.

Example:

    use Math::RiceMath::HtHx qw(crossflow_unmixed_effectiveness_approx);
    printf "%.6f\n", crossflow_unmixed_effectiveness_approx( 2, 0.5 );

Output:

    0.738758

=head2 crossflow_cmax_mixed_effectiveness

Tells you what share of the possible heat moves when the crossing stream with the larger heat capacity rate can mix across its width. Use it when the other stream stays in separate channels.

Call form: C<Math::RiceMath::HtHx::crossflow_cmax_mixed_effectiveness($ntu, $cr)>. For single precision, call C<crossflow_cmax_mixed_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_cmax_mixed_effectiveness>

The double-precision call.

=item Single precision: C<crossflow_cmax_mixed_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the Cmax-mixed exponential relation.

Example:

    use Math::RiceMath::HtHx qw(crossflow_cmax_mixed_effectiveness);
    printf "%.6f\n", crossflow_cmax_mixed_effectiveness( 2, 0.5 );

Output:

    0.702013

=head2 crossflow_cmin_mixed_effectiveness

Tells you what share of the possible heat moves when the crossing stream with the smaller heat capacity rate can mix across its width. Use it when the other stream stays in separate channels.

Call form: C<Math::RiceMath::HtHx::crossflow_cmin_mixed_effectiveness($ntu, $cr)>. For single precision, call C<crossflow_cmin_mixed_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_cmin_mixed_effectiveness>

The double-precision call.

=item Single precision: C<crossflow_cmin_mixed_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the Cmin-mixed exponential relation.

Example:

    use Math::RiceMath::HtHx qw(crossflow_cmin_mixed_effectiveness);
    printf "%.6f\n", crossflow_cmin_mixed_effectiveness( 2, 0.5 );

Output:

    0.717546

=head2 crossflow_both_mixed_effectiveness

Tells you what share of the possible heat moves when both crossing streams can mix across their widths. A larger device can give a smaller share in this model.

Call form: C<Math::RiceMath::HtHx::crossflow_both_mixed_effectiveness($ntu, $cr)>. For single precision, call C<crossflow_both_mixed_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_both_mixed_effectiveness>

The double-precision call.

=item Single precision: C<crossflow_both_mixed_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses the both-mixed relation with a series for small NTU to retain accuracy.

Example:

    use Math::RiceMath::HtHx qw(crossflow_both_mixed_effectiveness);
    printf "%.6f\n", crossflow_both_mixed_effectiveness( 2, 0.5 );

Output:

    0.690843

=head2 counterflow_ntu

Finds the size needed for a requested heat share when streams travel in opposite directions. Use it before choosing conductance.

Call form: C<Math::RiceMath::HtHx::counterflow_ntu($effectiveness, $cr)>. For single precision, call C<counterflow_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<counterflow_ntu>

The double-precision call.

=item Single precision: C<counterflow_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is 1.

Method: Uses the inverse counterflow relation with a logarithm.

Example:

    use Math::RiceMath::HtHx qw(counterflow_ntu);
    printf "%.6f\n", counterflow_ntu( 0.5, 0.5 );

Output:

    0.810930

=head2 parallel_flow_ntu

Finds the size needed for a requested heat share when both streams travel in the same direction. Use it to check whether that share is possible.

Call form: C<Math::RiceMath::HtHx::parallel_flow_ntu($effectiveness, $cr)>. For single precision, call C<parallel_flow_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<parallel_flow_ntu>

The double-precision call.

=item Single precision: C<parallel_flow_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is at or above C<1 / (1 + cr)>.

Method: Uses the inverse parallel-flow logarithmic relation.

Example:

    use Math::RiceMath::HtHx qw(parallel_flow_ntu);
    printf "%.6f\n", parallel_flow_ntu( 0.5, 0.5 );

Output:

    0.924196

=head2 phase_change_ntu

Finds the size needed when one stream boils or condenses at a fixed temperature. Use it for a requested heat share at zero capacity ratio.

Call form: C<Math::RiceMath::HtHx::phase_change_ntu($effectiveness)>. For single precision, call C<phase_change_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<phase_change_ntu>

The double-precision call.

=item Single precision: C<phase_change_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is 1.

Method: Uses the inverse zero-capacity-ratio logarithmic relation.

Example:

    use Math::RiceMath::HtHx qw(phase_change_ntu);
    printf "%.6f\n", phase_change_ntu( 0.5 );

Output:

    0.693147

=head2 shell_tube_ntu

Finds the total size needed across equal shell-and-tube casings. Use it to reach a requested heat share with a known number of casings.

Call form: C<Math::RiceMath::HtHx::shell_tube_ntu($effectiveness, $cr, $shell_passes)>. For single precision, call C<shell_tube_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<shell_tube_ntu>

The double-precision call.

=item Single precision: C<shell_tube_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Input C<shell_passes> - Type: integer. Unit: count, no unit. Meaning: number of equal casings. Limits: integer in 1..=4294967295.

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is at or above the limit of those shells. That limit is C<shell_tube_effectiveness> as NTU grows without bound; it is 1 at C<cr = 0>.

Method: Undoes the shell combination and then the one-shell relation.

Example:

    use Math::RiceMath::HtHx qw(shell_tube_ntu);
    printf "%.6f\n", shell_tube_ntu( 0.5, 0.5, 2 );

Output:

    0.822347

=head2 crossflow_unmixed_ntu

Finds the size needed when both crossing streams stay in separate channels. Use it for a requested heat share with neither stream mixed.

Call form: C<Math::RiceMath::HtHx::crossflow_unmixed_ntu($effectiveness, $cr)>. For single precision, call C<crossflow_unmixed_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_unmixed_ntu>

The double-precision call.

=item Single precision: C<crossflow_unmixed_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is 1, or, for positive C<cr>, at or above the forward value at NTU 1000000. A solver can also reach its step limit.

Method: Solves the exact forward series for NTU within its input limit.

Example:

    use Math::RiceMath::HtHx qw(crossflow_unmixed_ntu);
    printf "%.6f\n", crossflow_unmixed_ntu( 0.5, 0.5 );

Output:

    0.845913

=head2 crossflow_cmax_mixed_ntu

Finds the size needed when the crossing stream with the larger heat capacity rate can mix. Use it to see whether a requested heat share can be reached.

Call form: C<Math::RiceMath::HtHx::crossflow_cmax_mixed_ntu($effectiveness, $cr)>. For single precision, call C<crossflow_cmax_mixed_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_cmax_mixed_ntu>

The double-precision call.

=item Single precision: C<crossflow_cmax_mixed_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is at or above C<(1 - exp(-cr)) / cr>, with limit 1 at C<cr = 0>.

Method: Uses the inverse Cmax-mixed logarithmic relation.

Example:

    use Math::RiceMath::HtHx qw(crossflow_cmax_mixed_ntu);
    printf "%.6f\n", crossflow_cmax_mixed_ntu( 0.5, 0.5 );

Output:

    0.856523

=head2 crossflow_cmin_mixed_ntu

Finds the size needed when the crossing stream with the smaller heat capacity rate can mix. Use it to see whether a requested heat share can be reached.

Call form: C<Math::RiceMath::HtHx::crossflow_cmin_mixed_ntu($effectiveness, $cr)>. For single precision, call C<crossflow_cmin_mixed_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_cmin_mixed_ntu>

The double-precision call.

=item Single precision: C<crossflow_cmin_mixed_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The requested effectiveness is at or above C<1 - exp(-1 / cr)>, with limit 1 at C<cr = 0>.

Method: Uses the inverse Cmin-mixed relation with extra precision near its limit.

Example:

    use Math::RiceMath::HtHx qw(crossflow_cmin_mixed_ntu);
    printf "%.6f\n", crossflow_cmin_mixed_ntu( 0.5, 0.5 );

Output:

    0.851051

=head2 crossflow_both_mixed_ntu

Finds the smaller size that gives a requested heat share when both crossing streams can mix. Use it for the part of the size range where heat share rises with size.

Call form: C<Math::RiceMath::HtHx::crossflow_both_mixed_ntu($effectiveness, $cr)>. For single precision, call C<crossflow_both_mixed_ntu_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_both_mixed_ntu>

The double-precision call.

=item Single precision: C<crossflow_both_mixed_ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit; multiply by Cmin to obtain conductance.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. For positive C<cr>, the requested effectiveness is at or above the peak; at C<cr = 0>, effectiveness 1 has no finite NTU. A solver can also reach its step limit.

Method: Solves the both-mixed forward relation below the peak, or uses the phase-change inverse at zero Cr.

Example:

    use Math::RiceMath::HtHx qw(crossflow_both_mixed_ntu);
    printf "%.6f\n", crossflow_both_mixed_ntu( 0.5, 0.5 );

Output:

    0.861161

=head2 crossflow_both_mixed_peak

Finds the size that moves the largest heat share when both crossing streams can mix. Use it to locate the point beyond which a larger device gives a smaller heat share.

Call form: C<Math::RiceMath::HtHx::crossflow_both_mixed_peak($cr)>. For single precision, call C<crossflow_both_mixed_peak_f32> with the same arguments.

=over 4

=item Double precision: C<crossflow_both_mixed_peak>

The double-precision call.

=item Single precision: C<crossflow_both_mixed_peak_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a hash reference with two keys, C<ntu> (NTU at the peak) and C<effectiveness> (effectiveness at the peak). Both have no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The capacity ratio is zero, or the solver reaches its step limit.

Method: Solves for zero slope of the both-mixed relation and evaluates effectiveness there.

Example:

    use Math::RiceMath::HtHx qw(crossflow_both_mixed_peak);
    my $value = crossflow_both_mixed_peak( 0.5 );
    printf "%.6f %.6f\n", $value->{ntu}, $value->{effectiveness};

Output:

    4.102765 0.742486

=head2 series_counterflow_effectiveness

Finds the heat share of a group from the heat share of one equal unit. Use it when the two streams pass through the units in opposite order.

Call form: C<Math::RiceMath::HtHx::series_counterflow_effectiveness($unit_effectiveness, $cr, $units)>. For single precision, call C<series_counterflow_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<series_counterflow_effectiveness>

The double-precision call.

=item Single precision: C<series_counterflow_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<unit_effectiveness> - Type: number. Unit: none. Meaning: one-unit effectiveness. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Input C<units> - Type: integer. Unit: count, no unit. Meaning: number of equal units. Limits: integer in 1..=4294967295.

Return value: a Perl number. Effectiveness of the group, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Zero and one are accepted as limits.

Method: Uses the counterflow series combination.

Example:

    use Math::RiceMath::HtHx qw(series_counterflow_effectiveness);
    printf "%.6f\n", series_counterflow_effectiveness( 0.5, 0.5, 2 );

Output:

    0.714286

=head2 series_counterflow_unit_effectiveness

Finds the heat share each equal unit must provide to reach the requested share for the whole group. Use it when the two streams pass through the units in opposite order.

Call form: C<Math::RiceMath::HtHx::series_counterflow_unit_effectiveness($effectiveness, $cr, $units)>. For single precision, call C<series_counterflow_unit_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<series_counterflow_unit_effectiveness>

The double-precision call.

=item Single precision: C<series_counterflow_unit_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: whole-group effectiveness. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Input C<units> - Type: integer. Unit: count, no unit. Meaning: number of equal units. Limits: integer in 1..=4294967295.

Return value: a Perl number. Effectiveness of one unit, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Zero and one are accepted as limits.

Method: Uses the counterflow series combination in reverse.

Example:

    use Math::RiceMath::HtHx qw(series_counterflow_unit_effectiveness);
    printf "%.6f\n", series_counterflow_unit_effectiveness( 0.6, 0.5, 2 );

Output:

    0.392375

=head2 series_parallel_effectiveness

Finds the heat share of a group from the heat share of one equal unit. Use it when the two streams pass through the units in the same order.

Call form: C<Math::RiceMath::HtHx::series_parallel_effectiveness($unit_effectiveness, $cr, $units)>. For single precision, call C<series_parallel_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<series_parallel_effectiveness>

The double-precision call.

=item Single precision: C<series_parallel_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<unit_effectiveness> - Type: number. Unit: none. Meaning: one-unit effectiveness. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Input C<units> - Type: integer. Unit: count, no unit. Meaning: number of equal units. Limits: integer in 1..=4294967295.

Return value: a Perl number. Effectiveness of the group, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Effectiveness must be below C<1 / (1 + cr)>.

Method: Uses the parallel series combination.

Example:

    use Math::RiceMath::HtHx qw(series_parallel_effectiveness);
    printf "%.6f\n", series_parallel_effectiveness( 0.5, 0.5, 2 );

Output:

    0.625000

=head2 series_parallel_unit_effectiveness

Finds the heat share each equal unit must provide to reach the requested share for the whole group. Use it when the two streams pass through the units in the same order.

Call form: C<Math::RiceMath::HtHx::series_parallel_unit_effectiveness($effectiveness, $cr, $units)>. For single precision, call C<series_parallel_unit_effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<series_parallel_unit_effectiveness>

The double-precision call.

=item Single precision: C<series_parallel_unit_effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<effectiveness> - Type: number. Unit: none. Meaning: whole-group effectiveness. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Input C<units> - Type: integer. Unit: count, no unit. Meaning: number of equal units. Limits: integer in 1..=4294967295.

Return value: a Perl number. Effectiveness of one unit, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Effectiveness must be below C<1 / (1 + cr)>.

Method: Uses the parallel series combination in reverse.

Example:

    use Math::RiceMath::HtHx qw(series_parallel_unit_effectiveness);
    printf "%.6f\n", series_parallel_unit_effectiveness( 0.5, 0.5, 2 );

Output:

    0.333333

=head2 counterflow_temperatures_at

Finds how warm both streams are at a chosen position inside the device. Use it to inspect temperatures between the inlet and outlet for opposite flow directions.

Call form: C<Math::RiceMath::HtHx::counterflow_temperatures_at($t_hot_in, $t_cold_in, $c_hot, $c_cold, $ua, $z)>. For single precision, call C<counterflow_temperatures_at_f32> with the same arguments.

=over 4

=item Double precision: C<counterflow_temperatures_at>

The double-precision call.

=item Single precision: C<counterflow_temperatures_at_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: finite and at most C<t_hot_in>.

Input C<c_hot> - Type: number. Unit: W/K. Meaning: hot heat capacity rate. Limits: finite and greater than 0.

Input C<c_cold> - Type: number. Unit: W/K. Meaning: cold heat capacity rate. Limits: finite and greater than 0.

Input C<ua> - Type: number. Unit: W/K. Meaning: exchanger conductance. Limits: finite and at least 0.

Input C<z> - Type: number. Unit: none. Meaning: position measured from the hot inlet. Limits: finite in [0, 1], from inlet to outlet.

Return value: an array reference. A pair C<[hot_temperature, cold_temperature]> in the input temperature unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The rating calculation can also fail; all its input rules apply.

Method: Uses the rating result and the temperature profile for counterflow.

Example:

    use Math::RiceMath::HtHx qw(counterflow_temperatures_at);
    my $value = counterflow_temperatures_at( 100, 20, 2, 3, 4, 0.5 );
    printf "%.6f %.6f\n", @{$value};

Output:

    65.521150 36.470117

=head2 parallel_flow_temperatures_at

Finds how warm both streams are at a chosen position inside the device. Use it to inspect temperatures between the inlet and outlet for the same flow direction.

Call form: C<Math::RiceMath::HtHx::parallel_flow_temperatures_at($t_hot_in, $t_cold_in, $c_hot, $c_cold, $ua, $z)>. For single precision, call C<parallel_flow_temperatures_at_f32> with the same arguments.

=over 4

=item Double precision: C<parallel_flow_temperatures_at>

The double-precision call.

=item Single precision: C<parallel_flow_temperatures_at_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: finite and at most C<t_hot_in>.

Input C<c_hot> - Type: number. Unit: W/K. Meaning: hot heat capacity rate. Limits: finite and greater than 0.

Input C<c_cold> - Type: number. Unit: W/K. Meaning: cold heat capacity rate. Limits: finite and greater than 0.

Input C<ua> - Type: number. Unit: W/K. Meaning: exchanger conductance. Limits: finite and at least 0.

Input C<z> - Type: number. Unit: none. Meaning: position measured from the hot inlet. Limits: finite in [0, 1], from inlet to outlet.

Return value: an array reference. A pair C<[hot_temperature, cold_temperature]> in the input temperature unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The rating calculation can also fail; all its input rules apply.

Method: Uses the rating result and the temperature profile for parallel flow.

Example:

    use Math::RiceMath::HtHx qw(parallel_flow_temperatures_at);
    my $value = parallel_flow_temperatures_at( 100, 20, 2, 3, 4, 0.5 );
    printf "%.6f %.6f\n", @{$value};

Output:

    61.066029 45.955981

=head2 log_mean_temperature_difference

Finds one mean temperature difference from the differences at the two ends. Use it when you know how much warmer one stream is at each end.

Call form: C<Math::RiceMath::HtHx::log_mean_temperature_difference($dt_a, $dt_b)>. For single precision, call C<log_mean_temperature_difference_f32> with the same arguments.

=over 4

=item Double precision: C<log_mean_temperature_difference>

The double-precision call.

=item Single precision: C<log_mean_temperature_difference_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<dt_a> - Type: number. Unit: K or °C difference. Meaning: first end difference. Limits: finite and greater than 0.

Input C<dt_b> - Type: number. Unit: same difference unit. Meaning: second end difference. Limits: finite and greater than 0.

Return value: a Perl number. The log mean temperature difference, in the input difference unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Uses a logarithmic mean with a separate form for equal differences.

Example:

    use Math::RiceMath::HtHx qw(log_mean_temperature_difference);
    printf "%.6f\n", log_mean_temperature_difference( 30, 10 );

Output:

    18.204785

=head2 counterflow_lmtd

Finds the mean temperature difference from the four temperatures at the ends. Use it when the streams move in opposite directions.

Call form: C<Math::RiceMath::HtHx::counterflow_lmtd($t_hot_in, $t_hot_out, $t_cold_in, $t_cold_out)>. For single precision, call C<counterflow_lmtd_f32> with the same arguments.

=over 4

=item Double precision: C<counterflow_lmtd>

The double-precision call.

=item Single precision: C<counterflow_lmtd_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_hot_out> - Type: number. Unit: same temperature unit. Meaning: hot outlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: any finite value.

Input C<t_cold_out> - Type: number. Unit: same temperature unit. Meaning: cold outlet temperature. Limits: any finite value.

Return value: a Perl number. LMTD in K or °C difference.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. C<t_hot_in - t_cold_out> and C<t_hot_out - t_cold_in> must each be finite and greater than 0.

Method: Pairs temperatures at the same end and computes their logarithmic mean.

Example:

    use Math::RiceMath::HtHx qw(counterflow_lmtd);
    printf "%.6f\n", counterflow_lmtd( 100, 60, 20, 40 );

Output:

    49.326069

=head2 parallel_flow_lmtd

Finds the mean temperature difference from the four temperatures at the ends. Use it when the streams move in the same direction.

Call form: C<Math::RiceMath::HtHx::parallel_flow_lmtd($t_hot_in, $t_hot_out, $t_cold_in, $t_cold_out)>. For single precision, call C<parallel_flow_lmtd_f32> with the same arguments.

=over 4

=item Double precision: C<parallel_flow_lmtd>

The double-precision call.

=item Single precision: C<parallel_flow_lmtd_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_hot_out> - Type: number. Unit: same temperature unit. Meaning: hot outlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: any finite value.

Input C<t_cold_out> - Type: number. Unit: same temperature unit. Meaning: cold outlet temperature. Limits: any finite value.

Return value: a Perl number. LMTD in K or °C difference.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. C<t_hot_in - t_cold_in> and C<t_hot_out - t_cold_out> must each be finite and greater than 0.

Method: Pairs temperatures at the same end and computes their logarithmic mean.

Example:

    use Math::RiceMath::HtHx qw(parallel_flow_lmtd);
    printf "%.6f\n", parallel_flow_lmtd( 100, 60, 20, 40 );

Output:

    43.280851

=head2 p_and_r

Turns four stream temperatures into the two ratios used to correct the mean temperature difference. Choose either stream as the reference and keep that choice for all four inputs.

Call form: C<Math::RiceMath::HtHx::p_and_r($t_in, $t_out, $t_other_in, $t_other_out)>. For single precision, call C<p_and_r_f32> with the same arguments.

=over 4

=item Double precision: C<p_and_r>

The double-precision call.

=item Single precision: C<p_and_r_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<t_in> - Type: number. Unit: °C or K. Meaning: chosen stream inlet. Limits: any finite value.

Input C<t_out> - Type: number. Unit: same temperature unit. Meaning: chosen stream outlet. Limits: any finite value.

Input C<t_other_in> - Type: number. Unit: same temperature unit. Meaning: other stream inlet. Limits: any finite value.

Input C<t_other_out> - Type: number. Unit: same temperature unit. Meaning: other stream outlet. Limits: any finite value.

Return value: an array reference. A pair C<[p, r]>, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. A temperature change or inlet difference makes a ratio undefined, P lies outside [0, 1], or R is negative.

Method: Forms P and R from the two stream temperature changes and the inlet difference.

Example:

    use Math::RiceMath::HtHx qw(p_and_r);
    my $value = p_and_r( 20, 40, 100, 60 );
    printf "%.6f %.6f\n", @{$value};

Output:

    0.250000 2.000000

=head2 mean_temperature_difference

Finds the mean temperature difference that drives heat through the selected device. Use it when you know all four end temperatures.

Call form: C<Math::RiceMath::HtHx::mean_temperature_difference($a, $t_hot_in, $t_hot_out, $t_cold_in, $t_cold_out)>. For single precision, call C<mean_temperature_difference_f32> with the same arguments.

=over 4

=item Double precision: C<mean_temperature_difference>

The double-precision call.

=item Single precision: C<mean_temperature_difference_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<a> - Type: number. Unit: none. Meaning: one of C<Counterflow>, C<ParallelFlow>, C<ShellTube { shell_passes }>, C<CrossflowUnmixed>, C<CrossflowCmaxMixed>, C<CrossflowCminMixed> or C<CrossflowBothMixed>. Limits: shell count must be at least 1 when used.

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_hot_out> - Type: number. Unit: same temperature unit. Meaning: hot outlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: any finite value.

Input C<t_cold_out> - Type: number. Unit: same temperature unit. Meaning: cold outlet temperature. Limits: any finite value.

Return value: a Perl number. The corrected mean temperature difference in K or °C difference.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Both-mixed crossflow is unsupported. The cold-stream P and R must be defined, with P in [0, 1] and R at least 0. The correction factor must exist. Both counterflow end differences must be finite and greater than 0. A solver can reach its step limit.

Method: Multiplies counterflow LMTD by the correction factor from the cold stream P and R.

Example:

    use Math::RiceMath::HtHx qw(mean_temperature_difference);
    printf "%.6f\n", mean_temperature_difference( 0, 100, 60, 20, 40 );

Output:

    49.326069

=head2 ua_from_temperatures

Finds the conductance needed to move a known heat duty between known end temperatures. Use it to assess a device from measured inlet and outlet temperatures.

Call form: C<Math::RiceMath::HtHx::ua_from_temperatures($a, $t_hot_in, $t_hot_out, $t_cold_in, $t_cold_out, $duty)>. For single precision, call C<ua_from_temperatures_f32> with the same arguments.

=over 4

=item Double precision: C<ua_from_temperatures>

The double-precision call.

=item Single precision: C<ua_from_temperatures_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<a> - Type: number. Unit: none. Meaning: one of C<Counterflow>, C<ParallelFlow>, C<ShellTube { shell_passes }>, C<CrossflowUnmixed>, C<CrossflowCmaxMixed>, C<CrossflowCminMixed> or C<CrossflowBothMixed>. Limits: shell count must be at least 1 when used.

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_hot_out> - Type: number. Unit: same temperature unit. Meaning: hot outlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: any finite value.

Input C<t_cold_out> - Type: number. Unit: same temperature unit. Meaning: cold outlet temperature. Limits: any finite value.

Input C<duty> - Type: number. Unit: W. Meaning: heat to move per second. Limits: finite and at least 0.

Return value: a Perl number. Conductance in W/K.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Both-mixed crossflow is unsupported. The cold-stream P and R must be defined, with P in [0, 1] and R at least 0. The correction factor must exist. Both counterflow end differences must be finite and greater than 0. A solver can reach its step limit.

Method: Divides duty by the corrected mean temperature difference.

Example:

    use Math::RiceMath::HtHx qw(ua_from_temperatures);
    printf "%.6f\n", ua_from_temperatures( 0, 100, 60, 20, 40, 80 );

Output:

    1.621860

=head2 shell_tube_correction_factor

Finds how much to adjust the counterflow mean temperature difference for shell-and-tube casings. Use it when the end temperatures and number of casings are known.

Call form: C<Math::RiceMath::HtHx::shell_tube_correction_factor($p, $r, $shell_passes)>. For single precision, call C<shell_tube_correction_factor_f32> with the same arguments.

=over 4

=item Double precision: C<shell_tube_correction_factor>

The double-precision call.

=item Single precision: C<shell_tube_correction_factor_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<p> - Type: number. Unit: none. Meaning: chosen stream temperature ratio P. Limits: finite in [0, 1].

Input C<r> - Type: number. Unit: none. Meaning: ratio R of the stream temperature changes. Limits: finite and at least 0.

Input C<shell_passes> - Type: integer. Unit: count, no unit. Meaning: number of equal casings. Limits: integer in 1..=4294967295.

Return value: a Perl number. Correction factor F, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Except when P or R is zero, P and P times R must each be below 1, and P must be below the shell limit.

Method: Converts P to one shell and uses the shell-and-tube logarithmic relation.

Example:

    use Math::RiceMath::HtHx qw(shell_tube_correction_factor);
    printf "%.6f\n", shell_tube_correction_factor( 0.4, 0.5, 2 );

Output:

    0.993058

=head2 shell_tube_max_p

Finds the upper limit of the chosen stream temperature ratio for a shell-and-tube device. Use it to check whether your target temperatures can be reached.

Call form: C<Math::RiceMath::HtHx::shell_tube_max_p($r, $shell_passes)>. For single precision, call C<shell_tube_max_p_f32> with the same arguments.

=over 4

=item Double precision: C<shell_tube_max_p>

The double-precision call.

=item Single precision: C<shell_tube_max_p_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<r> - Type: number. Unit: none. Meaning: ratio R of the stream temperature changes. Limits: finite and at least 0.

Input C<shell_passes> - Type: integer. Unit: count, no unit. Meaning: number of equal casings. Limits: integer in 1..=4294967295.

Return value: a Perl number. The limiting P, with no unit; use a smaller P when R is positive.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite.

Method: Finds the one-shell limit and combines the equal shells.

Example:

    use Math::RiceMath::HtHx qw(shell_tube_max_p);
    printf "%.6f\n", shell_tube_max_p( 0.5, 2 );

Output:

    0.921311

=head2 correction_factor

Finds how much to adjust the counterflow mean temperature difference for a selected flow arrangement. Use it when you want one function for several device types.

Call form: C<Math::RiceMath::HtHx::correction_factor($arrangement, $p, $r)>. For single precision, call C<correction_factor_f32> with the same arguments.

=over 4

=item Double precision: C<correction_factor>

The double-precision call.

=item Single precision: C<correction_factor_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<arrangement> - Type: integer or arrayref. Unit: none. Meaning: flow arrangement code: 0 counterflow, 1 parallel flow, 2 shell and tube, 3 crossflow unmixed, 4 crossflow Cmax mixed, 5 crossflow Cmin mixed, 6 crossflow both mixed. Limits: 0 to 6; for shell and tube write C<[2, shell_passes]> with at least 1 pass.

Input C<p> - Type: number. Unit: none. Meaning: chosen stream temperature ratio P. Limits: finite in [0, 1].

Input C<r> - Type: number. Unit: none. Meaning: ratio R of the stream temperature changes. Limits: finite and at least 0.

Return value: a Perl number. Correction factor F, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Both-mixed crossflow is unsupported. Shell-and-tube uses its shell limit. Counterflow returns 1 for all valid P and R. Other arrangements accept P = 0; otherwise their requested heat share must stay below their inverse limit. A solver can reach its step limit.

Method: Uses the shell relation or the ratio of counterflow NTU to the selected arrangement NTU.

Example:

    use Math::RiceMath::HtHx qw(correction_factor);
    printf "%.6f\n", correction_factor( [2, 2], 0.4, 0.5 );

Output:

    0.993058

=head2 effectiveness

Finds what share of the possible heat a device moves for the flow arrangement you select. Use it when your program chooses the device type while it runs.

Call form: C<Math::RiceMath::HtHx::effectiveness($arrangement, $ntu, $cr)>. For single precision, call C<effectiveness_f32> with the same arguments.

=over 4

=item Double precision: C<effectiveness>

The double-precision call.

=item Single precision: C<effectiveness_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<arrangement> - Type: integer or arrayref. Unit: none. Meaning: flow arrangement code: 0 counterflow, 1 parallel flow, 2 shell and tube, 3 crossflow unmixed, 4 crossflow Cmax mixed, 5 crossflow Cmin mixed, 6 crossflow both mixed. Limits: 0 to 6; for shell and tube write C<[2, shell_passes]> with at least 1 pass.

Input C<ntu> - Type: number. Unit: none. Meaning: exchanger size as NTU. Limits: finite and at least 0.

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. Effectiveness, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Both-unmixed crossflow needs NTU at most 1000000.

Method: Calls the effectiveness function for the selected arrangement.

Example:

    use Math::RiceMath::HtHx qw(effectiveness);
    printf "%.6f\n", effectiveness( 0, 2, 0.5 );

Output:

    0.774600

=head2 rate

Finds how much heat a device moves and how warm both streams will be when they leave. Use it when you know the inlet conditions and conductance.

Call form: C<Math::RiceMath::HtHx::rate($arrangement, $t_hot_in, $t_cold_in, $c_hot, $c_cold, $ua)>. For single precision, call C<rate_f32> with the same arguments.

=over 4

=item Double precision: C<rate>

The double-precision call.

=item Single precision: C<rate_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<arrangement> - Type: integer or arrayref. Unit: none. Meaning: flow arrangement code: 0 counterflow, 1 parallel flow, 2 shell and tube, 3 crossflow unmixed, 4 crossflow Cmax mixed, 5 crossflow Cmin mixed, 6 crossflow both mixed. Limits: 0 to 6; for shell and tube write C<[2, shell_passes]> with at least 1 pass.

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: finite and at most C<t_hot_in>.

Input C<c_hot> - Type: number. Unit: W/K. Meaning: hot heat capacity rate. Limits: finite and greater than 0.

Input C<c_cold> - Type: number. Unit: W/K. Meaning: cold heat capacity rate. Limits: finite and greater than 0.

Input C<ua> - Type: number. Unit: W/K. Meaning: exchanger conductance. Limits: finite and at least 0.

Return value: a hash reference with keys C<duty>, C<t_hot_out> and C<t_cold_out>. A C<Rating> with C<duty> in W and C<t_hot_out> and C<t_cold_out> in the input temperature unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. The derived NTU must be finite; both-unmixed crossflow needs it at most 1000000.

Method: Computes effectiveness and applies the heat balance to both streams.

Example:

    use Math::RiceMath::HtHx qw(rate);
    my $value = rate( 0, 100, 20, 2, 3, 4 );
    printf "%.6f %.6f %.6f\n", @{$value}{qw(duty t_hot_out t_cold_out)};

Output:

    118.368050 40.815975 59.456017

=head2 ntu

Finds the size needed for a requested heat share with the flow arrangement you select. Use it when the device type can change while your program runs.

Call form: C<Math::RiceMath::HtHx::ntu($arrangement, $effectiveness, $cr)>. For single precision, call C<ntu_f32> with the same arguments.

=over 4

=item Double precision: C<ntu>

The double-precision call.

=item Single precision: C<ntu_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<arrangement> - Type: integer or arrayref. Unit: none. Meaning: flow arrangement code: 0 counterflow, 1 parallel flow, 2 shell and tube, 3 crossflow unmixed, 4 crossflow Cmax mixed, 5 crossflow Cmin mixed, 6 crossflow both mixed. Limits: 0 to 6; for shell and tube write C<[2, shell_passes]> with at least 1 pass.

Input C<effectiveness> - Type: number. Unit: none. Meaning: requested share of the largest possible duty. Limits: finite in [0, 1].

Input C<cr> - Type: number. Unit: none. Meaning: smaller divided by larger heat capacity rate. Limits: finite in [0, 1].

Return value: a Perl number. NTU, with no unit.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Both-mixed crossflow is unsupported. The target must be below the selected inverse limit, including the NTU 1000000 limit for both-unmixed crossflow with positive Cr. A solver can reach its step limit.

Method: Calls the inverse function for the selected arrangement.

Example:

    use Math::RiceMath::HtHx qw(ntu);
    printf "%.6f\n", ntu( 0, 0.5, 0.5 );

Output:

    0.810930

=head2 size_ua

Finds the conductance needed to move a requested heat duty. Use it when you know the inlet temperatures and flow capacities and need to choose a device size.

Call form: C<Math::RiceMath::HtHx::size_ua($arrangement, $t_hot_in, $t_cold_in, $c_hot, $c_cold, $duty)>. For single precision, call C<size_ua_f32> with the same arguments.

=over 4

=item Double precision: C<size_ua>

The double-precision call.

=item Single precision: C<size_ua_f32>

The single-precision call.

=back

The inputs, in call order, are:

Input C<arrangement> - Type: integer or arrayref. Unit: none. Meaning: flow arrangement code: 0 counterflow, 1 parallel flow, 2 shell and tube, 3 crossflow unmixed, 4 crossflow Cmax mixed, 5 crossflow Cmin mixed, 6 crossflow both mixed. Limits: 0 to 6; for shell and tube write C<[2, shell_passes]> with at least 1 pass.

Input C<t_hot_in> - Type: number. Unit: °C or K. Meaning: hot inlet temperature. Limits: any finite value.

Input C<t_cold_in> - Type: number. Unit: same temperature unit. Meaning: cold inlet temperature. Limits: finite and at most C<t_hot_in>.

Input C<c_hot> - Type: number. Unit: W/K. Meaning: hot heat capacity rate. Limits: finite and greater than 0.

Input C<c_cold> - Type: number. Unit: W/K. Meaning: cold heat capacity rate. Limits: finite and greater than 0.

Input C<duty> - Type: number. Unit: W. Meaning: heat to move per second. Limits: finite and at least 0.

Return value: a Perl number. Conductance in W/K.

Errors: dies with an object that derives from C<Math::RiceMath::HtHx::Error> (usually C<InvalidInput>; also C<NoValue> or C<NoConvergence>).
Cause: An input is outside its allowed range, or the result is not finite. Equal inlet temperatures require zero duty and then give zero conductance. Otherwise the derived effectiveness must be valid and below the selected inverse limit. Both-mixed crossflow is unsupported when an inverse is needed. A solver can reach its step limit.

Method: Computes the required effectiveness, finds NTU and multiplies it by Cmin.

Example:

    use Math::RiceMath::HtHx qw(size_ua);
    printf "%.6f\n", size_ua( 0, 100, 20, 2, 3, 60 );

Output:

    1.093929

=head1 ERRORS

A failed call throws an object that derives from
C<Math::RiceMath::HtHx::Error>. Catch it with C<eval>, save C<$@> at once, and
use C<-E<gt>isa> to find the class. The classes are in the namespace
C<Math::RiceMath::HtHx::Error::*>:

=over 4

=item C<InvalidInput>

Thrown when an input is outside its domain.

=item C<NoValue>

Thrown when there is no finite result for the valid inputs.

=item C<NoConvergence>

Thrown when the iteration limit is reached.

=item C<NullPointer>

Thrown when the C output pointer is null.

=item C<Panic>

Thrown when the C boundary caught a Rust panic.

=item C<UnknownError>

Thrown for an unrecognized core error.

=item C<LibraryNotFound>

Thrown when the shared library is missing. The message names
C<RICEMATH_HT_HX_LIB> and the release page. This class has no C detail fields.

=back

The methods are C<status>, C<kind>, C<kind_name>, C<position>, C<field> and
C<reason>. C<position> is the zero-based C argument position. It includes the
separate shell-count argument of the arrangement functions. It is undefined for
unnamed errors. The methods C<expected>, C<found>, C<index>, C<expected_value>
and C<found_value> are defined only when their C detail bits are set. Heat
exchanger errors set none of them now. An exception stringifies to a message.
Each call owns its error detail. A wrong argument count raises a plain Perl
exception.

=head1 NUMBER TYPES AND ACCURACY

Perl numbers are the input. The C<_f32> calls round them to single precision
first. Shell passes and unit counts are positive integers that fit in 32 bits.
A result is a Perl number, an array reference or a hash reference. All numbers
are Perl floating-point numbers, also for C<_f32> calls.

The Perl module does not calculate the formulas. It calls the C library, which
calls the Rust core. For the same inputs and precision, the results have the
same bits as the C library and the Rust core. The validation report lists 44
entries: 22 functions, each in double and single precision. The Rust tests
compared each with mpmath at 70 digits and with numpy and scipy. The largest
error in the report is 16.5 times the machine epsilon multiplied by the scale
of the row. These numbers are checks of stored rows. They are not a bound for
every input.

=head1 SEE ALSO

L<Math::RiceMath::HtHx::Error>, L<Math::RiceMath::HtHx::FFI>,
L<Math::RiceMath>, L<FFI::Platypus>,
L<https://github.com/ricemath/ricemath-ht-hx/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>

=head1 SUPPORT

Report bugs at L<https://github.com/ricemath/ricemath-ht-hx/issues>. The
documentation is at L<https://metacpan.org/pod/Math::RiceMath::HtHx>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright Kevin J. Rice. This software is licensed under MIT OR Apache-2.0.
See L<https://justanyone.com>.

=cut
