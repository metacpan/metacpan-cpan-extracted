package Math::RiceMath::Verify;
use 5.020;
use strict;
use warnings;
use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Spec;
use Encode                        qw(encode);
use FFI::Platypus::Buffer         qw(scalar_to_buffer buffer_to_scalar);
use Exporter                      qw(import);
use Math::RiceMath::Verify::Error ();
use Math::RiceMath::Verify::FFI   ();
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

sub platform_libraries {
    my ($os) = @_;
    return qw(ricemath_verify_capi.dll libricemath_verify_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_verify_capi.dylib')                        if $os eq 'darwin';
    return ('libricemath_verify_capi.so');
}

sub _alien_libraries {
    my @paths;
    eval { require Alien::RiceMath; @paths = Alien::RiceMath->dynamic_libs; 1 } or return ();
    return @paths;
}

sub _check_libraries {
    my @paths;
    eval {
        require FFI::CheckLib;
        @paths = FFI::CheckLib::find_lib( lib => 'ricemath_verify_capi' );
        1;
    } or return ();
    return @paths;
}

sub _system_dirs {
    my ($os)      = @_;
    my @vars      = $os eq 'MSWin32' ? ('PATH') : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my $separator = $os eq 'MSWin32' ? qr/;/msx : qr/:/msx;
    return (
        (   map {
                grep {length} split $separator, $ENV{$_} // q{}
            } @vars
        ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
}

sub _missing_library {
    my ( $os, $env ) = @_;
    my $names = join ', ', platform_libraries($os);
    my $named = defined $env && length $env ? $env : '(unset)';
    return Math::RiceMath::Verify::Error::LibraryNotFound->throw(
        reason => "library not found: RICEMATH_VERIFY_LIB=$named; expected $names; "
            . 'https://github.com/ricemath/ricemath-verify/releases',
        field => 'RICEMATH_VERIFY_LIB',
    );
}

# Optional arguments isolate filesystem roots for discovery tests.
sub library_path {
    my (%paths) = @_;
    my $os      = $paths{os} // $^O;
    my $env     = $ENV{RICEMATH_VERIFY_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        return _missing_library( $os, $env );
    }
    for my $file ( _alien_libraries() ) {
        return $file if defined $file && -f $file;
    }
    my @names = platform_libraries($os);
    my $inc   = $paths{inc} // \@INC;
    for my $dir ( @{$inc} ) {
        next if ref $dir;
        for my $name (@names) {
            my $file = File::Spec->catfile( $dir, 'auto', 'share', 'dist',
                'Math-RiceMath-Verify', $name );
            return $file if -f $file;
        }
    }
    for my $file ( _check_libraries() ) {
        return $file if defined $file && -f $file;
    }
    my $dirs = $paths{dirs} // [ _system_dirs($os) ];
    my $root = $paths{root}
        // File::Spec->catdir( dirname( File::Spec->rel2abs(__FILE__) ), (q{..}) x 4 );
    for my $dir ( @{$dirs}, File::Spec->catdir( $root, 'target', 'release' ) ) {
        for my $name (@names) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return _missing_library( $os, $env );
}

my @BOTH  = ( [ q{}, 'double' ], [ '_f32', 'float' ] );
my @F64   = ( [ q{}, 'double' ] );
my @F32   = ( [ q{}, 'float' ] );
my @TABLE = (
    [ 'class',            'class',            [qw(x)],            [qw(T)],    'sint32',    \@BOTH ],
    [ 'class_match',      'class_match',      [qw(expected got)], [qw(T T)],  'sint32',    \@BOTH ],
    [ 'abs_error',        'abs_error',        [qw(expected got)], [qw(T T)],  'T',         \@BOTH ],
    [ 'rel_error',        'rel_error',        [qw(expected got)], [qw(T T)],  'T',         \@BOTH ],
    [ 'ulp_distance',     'ulp_distance',     [qw(a b)],          [qw(T T)],  'distance',  \@BOTH ],
    [ 'ulp_size',         'ulp_size',         [qw(x)],            [qw(T)],    'T',         \@BOTH ],
    [ 'parse_f64',        'parse_f64',        [qw(text)],         [qw(text)], 'T',         \@F64 ],
    [ 'parse_f32',        'parse_f32',        [qw(text)],         [qw(text)], 'T',         \@F32 ],
    [ 'ulp_error',        'ulp_error',        [qw(oracle got)],   [qw(D T)],  'D',         \@BOTH ],
    [ 'signed_ulp_error', 'signed_ulp_error', [qw(oracle got)],   [qw(D T)],  'D',         \@BOTH ],
    [ 'max_ulp_error',    'max_ulp_error',    [qw(oracle got)], [qw(Darr Tarr)], 'ulpmax', \@BOTH ],
    [ 'parse_table',      'parse_table',      [qw(text)],       [qw(text)],      'table',  \@BOTH ],
    [ 'read_file',        'read_file',        [qw(path)],       [qw(text)],      'bytes',  \@BOTH ],
    [ 'check', 'check', [qw(tolerance expected got)], [qw(tolerance T T)],       'sint32', \@BOTH ],
    [ 'first_passing', 'first_passing', [qw(tiers expected got)], [qw(tiers T T)], 'tier', \@BOTH ],
    [ 'min_abs',       'min_abs',       [qw(expected got)],       [qw(T T)],       'T',    \@BOTH ],
    [ 'min_rel',       'min_rel',       [qw(expected got)],       [qw(T T)],       'T',    \@BOTH ],
    [ 'growth_fit',    'growth_fit',    [qw(sizes errors)], [qw(Tarr Tarr)],    'growth',  \@BOTH ],
    [ 'write_summary', 'write_summary', [qw(w score)],      [qw(writer score)], 'count',   \@BOTH ],
    [   'write_markdown',    'write_markdown',
        [qw(w title score)], [qw(writer text score)],
        'count',             \@BOTH
    ],
    [ 'l2_norm',       'l2_norm',       [qw(x)],            [qw(Tarr)],      'T',      \@BOTH ],
    [ 'rel_l2_error',  'rel_l2_error',  [qw(expected got)], [qw(Tarr Tarr)], 'T',      \@BOTH ],
    [ 'rel_max_error', 'rel_max_error', [qw(expected got)], [qw(Tarr Tarr)], 'T',      \@BOTH ],
    [ 'max_abs_error', 'max_abs_error', [qw(expected got)], [qw(Tarr Tarr)], 'absmax', \@BOTH ],
    [ 'l1_norm',       'l1_norm',       [qw(x)],            [qw(Tarr)],      'T',      \@BOTH ],
    [ 'rel_l1_error',  'rel_l1_error',  [qw(expected got)], [qw(Tarr Tarr)], 'T',      \@BOTH ],
    [   'max_ulp_distance', 'max_ulp_distance', [qw(expected got)], [qw(Tarr Tarr)],
        'distmax',          \@BOTH
    ],
);
my %OUT = (
    sint32   => [ ['sint32*'], sub { [ \( my $v = 0 ) ] }, sub { ${ $_[0][0] } } ],
    T        => [ ['T*'],      sub { [ \( my $v = 0 ) ] }, sub { ${ $_[0][0] } } ],
    D        => [ ['double*'], sub { [ \( my $v = 0 ) ] }, sub { ${ $_[0][0] } } ],
    distance => [
        [ 'uint64*', 'sint32*' ],
        sub { [ \( my $v = 0 ), \( my $p = 0 ) ] },
        sub { ${ $_[0][1] } ? ${ $_[0][0] } : undef },
    ],
    ulpmax => [
        ['ulp_maximum_t'],
        sub { [ Math::RiceMath::Verify::FFI::UlpMaximum->new ] },
        sub { { value => $_[0][0]->value, index => $_[0][0]->index } },
    ],
);
$OUT{count} = [ ['size_t*'], sub { [ \( my $v = 0 ) ] }, sub { ${ $_[0][0] } } ];

for my $precision (qw(double float)) {
    for my $row (
        [ table   => 'Table',           [qw(columns header records)] ],
        [ tier    => 'Tier',            [qw(value present)] ],
        [ growth  => 'Growth',          [qw(exponent intercept)] ],
        [ absmax  => 'AbsMaximum',      [qw(value index)] ],
        [ distmax => 'DistanceMaximum', [qw(value index)] ]
        )
    {
        my ( $key, $class, $fields ) = @{$row};
        $class .= '32' if $precision eq 'float' && ( $key eq 'growth' || $key eq 'absmax' );
        $class = 'Math::RiceMath::Verify::FFI::' . $class;
        $OUT{"${key}_$precision"} = [
            ['opaque'],
            sub { [ $class->new ] },
            sub {
                my $v = $_[0][0];
                return $v->present ? $v->value : undef if $key eq 'tier';
                return { map { $_ => $v->$_ } @{$fields} };
            }
        ];
    }
}

sub _record {
    my ( $name, $precision, $values ) = @_;
    my $class = 'Math::RiceMath::Verify::FFI::' . $name . ( $precision eq 'float' ? '32' : q{} );
    return $class->new( %{$values} );
}

sub _buffer {
    my ( $buffer, $keep ) = @_;
    require FFI::Platypus::Buffer;
    push @{$keep}, length($buffer) ? $buffer : "\0";
    my ($pointer) = FFI::Platypus::Buffer::scalar_to_buffer( $keep->[-1] );
    return $pointer;
}

sub _score {
    my ( $precision, $score, $keep ) = @_;
    croak 'score needs exactly three tiers' if @{ $score->{tiers} } != 3;
    my %values = map { $_ => $score->{$_} } qw(axis lo hi);
    for my $i ( 0 .. 2 ) {
        for my $field (qw(kind abs rel ulps)) {
            $values{"$field$i"} = $score->{tiers}[$i]{$field} // 0;
        }
    }
    my $cases = join q{}, map { ${ _record( 'Case', $precision, $_ ) } } @{ $score->{cases} };
    $values{cases} = _buffer( $cases, $keep );
    $values{len}   = scalar @{ $score->{cases} };
    return _record( 'Score', $precision, \%values );
}

sub _lower {
    my ( $kind, $precision, $value, $keep ) = @_;
    return $value if $kind eq 'T' || $kind eq 'D';
    return _buffer( ${ _score( $precision, $value, $keep ) }, $keep ) if $kind eq 'score';
    if ( $kind eq 'tolerance' || $kind eq 'tiers' ) {
        my @tiers = $kind eq 'tiers' ? @{$value} : ($value);
        my $bytes = join q{}, map {
            ${  _record(
                    'Tolerance',
                    $precision,
                    {   kind => $_->{kind} // 0,
                        abs  => $_->{abs}  // 0,
                        rel  => $_->{rel}  // 0,
                        ulps => $_->{ulps} // 0
                    }
                )
            }
        } @tiers;
        my $pointer = _buffer( $bytes, $keep );
        return $kind eq 'tiers' ? ( $pointer, scalar @tiers ) : $pointer;
    }
    if ( $kind eq 'writer' ) {
        my $callback = Math::RiceMath::Verify::FFI::platypus()->closure(
            sub {
                my ( $ctx, $data, $len ) = @_;
                my $ok
                    = eval { $value->( FFI::Platypus::Buffer::buffer_to_scalar( $data, $len ) ); 1 };
                return $ok ? 0 : 1;
            }
        );
        push @{$keep}, $callback;
        return ( $callback, undef );
    }
    my $text = $kind eq 'text';
    my $buffer
        = $text
        ? encode( 'UTF-8', $value )
        : pack( $kind eq 'Tarr' && $precision eq 'float' ? 'f*' : 'd*', @{$value} );
    return ( _buffer( $buffer, $keep ), $text ? length($buffer) : scalar @{$value} );
}

sub _ctypes {
    my ( $types, $out, $precision ) = @_;
    my @c = map {
              $_ eq 'writer'                        ? ( '(opaque,opaque,size_t)->sint32', 'opaque' )
            : $_ eq 'tolerance' || $_ eq 'score'    ? ('opaque')
            : $_ =~ /\A(?:text|tiers|[TD]arr)\z/msx ? ( 'opaque', 'size_t' )
            : ( $_ eq 'T' ? $precision : 'double' )
    } @{$types};
    for my $type ( @{ $OUT{$out}[0] } ) {
        my $resolved = $type;
        $resolved =~ s/\AT/$precision/msx;
        push @c, $resolved;
    }
    return [ @c, 'detail_t' ];
}

sub _make_sub {
    my ( $row, $precision ) = @_;
    my ( $name, $cname, $args, $types, $out ) = @{$row};
    return _file_sub($cname) if $out eq 'bytes';
    $out .= "_$precision"    if $out =~ /\A(?:table|tier|growth|absmax|distmax)\z/msx;
    my $function;
    return sub {
        croak "$name expects " . scalar @{$args} . ' arguments' if @_ != @{$args};
        $function //= Math::RiceMath::Verify::FFI::platypus()
            ->function( "rm_verify_$cname" => _ctypes( $types, $out, $precision ), 'sint32' );
        my @keep;
        my @values  = map { _lower( $types->[$_], $precision, $_[$_], \@keep ) } 0 .. $#_;
        my $state   = $OUT{$out}[1]->();
        my $detail  = Math::RiceMath::Verify::FFI::Detail->new;
        my @outputs = map {
            $OUT{$out}[0][0] eq 'opaque'
                ? ( FFI::Platypus::Buffer::scalar_to_buffer( ${$_} ) )[0]
                : $_
        } @{$state};
        my $code = $function->call( @values, @outputs, $detail );
        if ($code) {
            $detail->code($code) if !$detail->code;
            Math::RiceMath::Verify::Error->from_detail($detail);
        }
        return $OUT{$out}[2]->($state);
    };
}

sub _file_sub {
    my ($cname) = @_;
    my $function;
    return sub {
        croak 'read_file expects one path' if @_ != 1;
        $function //= Math::RiceMath::Verify::FFI::platypus()->function(
            "rm_verify_$cname" => [ 'opaque', 'size_t', 'opaque', 'size_t', 'size_t*', 'detail_t' ],
            'sint32'
        );
        my @keep;
        my @path     = _lower( 'text', 'double', $_[0], \@keep );
        my $capacity = 4096;
        while (1) {
            my $buffer    = "\0" x $capacity;
            my ($pointer) = FFI::Platypus::Buffer::scalar_to_buffer($buffer);
            my $out       = 0;
            my $detail    = Math::RiceMath::Verify::FFI::Detail->new;
            my $code      = $function->call( @path, $pointer, $capacity, \$out, $detail );
            return substr( $buffer, 0, $out ) if !$code;
            Math::RiceMath::Verify::Error->from_detail($detail)
                if $detail->field !~ /\Acapacity(?:\x00|\z)/msx;
            $capacity *= 2;
        }
    };
}

for my $row (@TABLE) {
    my ( $name, $cname, $args, $types, $out, $precisions ) = @{$row};
    for my $pair ( @{$precisions} ) {
        my ( $suffix, $precision ) = @{$pair};
        my $public = $name . $suffix;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- the loop installs one public sub per table line
        no strict 'refs';
        *{$public} = _make_sub( [ $public, $cname . $suffix, $args, $types, $out ], $precision );
        push @EXPORT_OK, $public;
    }
}
1;
__END__

=head1 NAME

Math::RiceMath::Verify - Measure numerical errors and check tolerance limits

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Verify qw(abs_error ulp_distance l2_norm);
    printf "absolute error = %g\n", abs_error(1, 1.25);
    printf "ULP distance = %d\n", ulp_distance(1, 1);
    printf "vector length = %g\n", l2_norm([3, 4]);

This prints 0.25, 0, and 5, with the labels shown above.

=head1 DESCRIPTION

This module compares floats, checks tolerance limits, measures vector errors, reads tables, and writes scores. It calls the Rust core through the C shared library C<ricemath-verify-capi> with L<FFI::Platypus>. It adds no formulas of its own.

=head1 INSTALLATION

Use Perl 5.20 or newer and L<FFI::Platypus> 2.00 or newer. Install the prebuilt C<ricemath-verify-capi> shared library from L<https://github.com/ricemath/ricemath-verify/releases>. Put it in a system library folder, or set C<RICEMATH_VERIFY_LIB> to its path. Then install the Perl module:

    cpanm Math::RiceMath::Verify

=head1 EXPORTS

Nothing is exported by default. Select names from C<@EXPORT_OK>, as in the SYNOPSIS. Each function below is in C<@EXPORT_OK>.

=over 4

=item class(), class_f32(), class_match(), class_match_f32(), abs_error(), abs_error_f32(), rel_error(), rel_error_f32(), ulp_distance(), ulp_distance_f32(), ulp_size(), ulp_size_f32(), parse_f64()

=item parse_f32(), ulp_error(), ulp_error_f32(), signed_ulp_error(), signed_ulp_error_f32(), max_ulp_error(), max_ulp_error_f32(), parse_table(), parse_table_f32(), read_file(), read_file_f32(), check(), check_f32()

=item first_passing(), first_passing_f32(), min_abs(), min_abs_f32(), min_rel(), min_rel_f32(), growth_fit(), growth_fit_f32(), write_summary(), write_summary_f32(), write_markdown(), write_markdown_f32(), l2_norm()

=item l2_norm_f32(), rel_l2_error(), rel_l2_error_f32(), rel_max_error(), rel_max_error_f32(), max_abs_error(), max_abs_error_f32(), l1_norm(), l1_norm_f32(), rel_l1_error(), rel_l1_error_f32(), max_ulp_distance(), max_ulp_distance_f32()

See L</FUNCTIONS> for each call and its input limits.

=back

=head1 FUNCTIONS

Inputs are Perl numbers unless stated otherwise. Error names below are subclasses of C<Math::RiceMath::Verify::Error>. All native calls can throw the library errors in L</ERRORS>. Import each name before use. The examples share C<$score> from L</write_summary>.

=head2 class

Classifies any float. C<class($x)> returns an integer from 0 to 8: NaN, negative infinity, negative normal, negative subnormal, negative zero, positive zero, positive subnormal, positive normal, positive infinity. No domain errors. Example: C<class(0)> returns 5.

=head2 class_f32

C<class_f32($x)>: binary32. See L</class> for limits, results, and errors. Example: C<< class_f32(0) >>.

=head2 class_match

Checks the number class. C<class_match($expected, $got)> accepts any floats. It returns integer 1 for a match, else 0. NaN needs NaN. Infinity and zero need the same sign and value. Finite nonzero expected values need finite results. No domain errors. Example: C<class_match(1, 2.5)> returns 1.

=head2 class_match_f32

C<class_match_f32($expected, $got)>: binary32. See L</class_match> for limits, results, and errors. Example: C<< class_match_f32(1, 2.5) >>.

=head2 abs_error

Measures absolute error. C<abs_error($expected, $got)> takes finite numbers. It returns the number C<|got - expected|> in input units. Throws C<InvalidInput> for non-finite inputs, or C<NoValue> for overflow. Example: C<abs_error(1, 1.25)> returns 0.25.

=head2 abs_error_f32

C<abs_error_f32($expected, $got)>: binary32. See L</abs_error> for limits, results, and errors. Example: C<< abs_error_f32(1, 1.25) >>.

=head2 rel_error

Measures relative error. C<rel_error($expected, $got)> takes finite numbers with nonzero C<expected>. It returns the unitless number C<|got - expected| / |expected|>. Throws C<InvalidInput> for inputs outside this domain, or C<NoValue> for overflow. Example: C<rel_error(2, 2.5)> returns 0.25.

=head2 rel_error_f32

C<rel_error_f32($expected, $got)>: binary32. See L</rel_error> for limits, results, and errors. Example: C<< rel_error_f32(1, 1.25) >>.

=head2 ulp_distance

Counts float steps. C<ulp_distance($a, $b)> accepts any floats. It returns an integer distance. Signed zeros share one point. Equal infinities have distance 0. NaN, one infinity, or opposite infinities give C<undef>. No domain errors. Example: C<ulp_distance(1, 1)> returns 0.

=head2 ulp_distance_f32

C<ulp_distance_f32($a, $b)>: binary32. See L</ulp_distance> for limits, results, and errors. Example: C<< ulp_distance_f32(1, 1 + 2**-23) >>.

=head2 ulp_size

Measures one float step. C<ulp_size($x)> takes a finite number and returns the step size at C<|x|> in input units. At zero it returns the smallest positive float. The result stays finite at the largest finite input. Throws C<InvalidInput> for NaN or infinity. Example: C<ulp_size(1)> returns C<2**-52>.

=head2 ulp_size_f32

C<ulp_size_f32($x)>: binary32. See L</ulp_size> for limits, results, and errors. Example: C<< ulp_size_f32(1) >>.

=head2 ulp_error

Measures fractional ULP error. C<ulp_error($oracle, $got)> takes finite numbers. The oracle magnitude must fit the got type. It returns a nonnegative binary64 number in ULPs. Throws C<InvalidInput> for inputs outside this domain, or C<NoValue> for a non-finite result. Example: C<ulp_error(1, 1)> returns 0.

=head2 ulp_error_f32

C<ulp_error_f32($oracle, $got)>: binary32. See L</ulp_error> for limits, results, and errors. Example: C<< ulp_error_f32(1, 1 + 2**-23) >>.

=head2 signed_ulp_error

Measures fractional ULP error with a sign. C<signed_ulp_error($oracle, $got)> has the domain, return type, and errors of L</ulp_error>. The sign follows C<got - oracle>. Example: C<signed_ulp_error(1, 1)> returns 0.

=head2 signed_ulp_error_f32

C<signed_ulp_error_f32($oracle, $got)>: binary32. See L</signed_ulp_error> for limits, results, and errors. Example: C<< signed_ulp_error_f32(1, 1 - 2**-24) >>.

=head2 max_ulp_error

Finds the largest fractional ULP error. C<max_ulp_error(\@oracle, \@got)> takes finite, nonempty array refs of equal length. Each oracle magnitude must fit the got type. It returns a hash ref with binary64 C<value> and zero-based C<index>. Ties keep the first index. Throws C<InvalidInput> for inputs outside this domain, or C<NoValue> for a non-finite entry error. Example: C<max_ulp_error([1], [1])> returns C<{value =E<gt> 0, index =E<gt> 0}>.

=head2 max_ulp_error_f32

C<max_ulp_error_f32(\@oracle, \@got)>: binary32. See L</max_ulp_error> for limits, results, and errors. Example: C<< max_ulp_error_f32([1, 2], [1, 2 + 2**-22]) >>.

=head2 check

Checks a tolerance. C<check($tolerance, $expected, $got)> accepts any floats and a tolerance hash ref from L</NUMBER TYPES AND ACCURACY>. It returns integer 1 for a pass, else 0. Throws C<InvalidInput> for an unknown kind, negative or non-finite absolute or relative limits, or a relative-only limit with zero expected value. Example: C<check({kind =E<gt> 1, ulps =E<gt> 0}, 1, 1)> returns 1.

=head2 check_f32

C<check_f32($tolerance, $expected, $got)>: binary32. See L</check> for limits, results, and errors. Example: C<< check_f32({kind => 1, ulps => 0}, 1, 1) >>.

=head2 first_passing

Finds the first passing tier. C<first_passing(\@tiers, $expected, $got)> takes a nonempty array ref of tolerances, from strict to loose, and any floats. It returns a zero-based integer tier index, or C<undef> if none passes. Throws C<InvalidInput> for empty tiers. Errors from L</check> stop the search at once. Example: C<first_passing([{kind =E<gt> 1, ulps =E<gt> 0}], 1, 1)> returns 0.

=head2 first_passing_f32

C<first_passing_f32(\@tiers, $expected, $got)>: binary32. See L</first_passing> for limits, results, and errors. Example: C<< first_passing_f32([{kind => 1, ulps => 0}], 1, 1) >>.

=head2 min_abs

Finds the smallest absolute limit that passes. C<min_abs($expected, $got)> has the finite input domain, numeric return type, and errors of L</abs_error>. Example: C<min_abs(1, 1.25)> returns 0.25.

=head2 min_abs_f32

C<min_abs_f32($expected, $got)>: binary32. See L</min_abs> for limits, results, and errors. Example: C<< min_abs_f32(1, 1.25) >>.

=head2 min_rel

Finds the smallest relative limit that passes. C<min_rel($expected, $got)> has the input domain, unitless numeric return type, and errors of L</rel_error>. Example: C<min_rel(2, 2.5)> returns 0.25.

=head2 min_rel_f32

C<min_rel_f32($expected, $got)>: binary32. See L</min_rel> for limits, results, and errors. Example: C<< min_rel_f32(2, 2.5) >>.

=head2 l2_norm

Measures vector length. C<l2_norm(\@x)> takes a nonempty array ref of finite numbers. It returns the Euclidean norm in input units. Throws C<InvalidInput> for empty or non-finite input, or C<NoValue> for overflow. Example: C<l2_norm([3, 4])> returns 5.

=head2 l2_norm_f32

C<l2_norm_f32(\@x)>: binary32. See L</l2_norm> for limits, results, and errors. Example: C<< l2_norm_f32([3, 4]) >>.

=head2 l1_norm

Sums absolute values. C<l1_norm(\@x)> has the domain, numeric return type, and errors of L</l2_norm>. Example: C<l1_norm([3, -4])> returns 7.

=head2 l1_norm_f32

C<l1_norm_f32(\@x)>: binary32. See L</l1_norm> for limits, results, and errors. Example: C<< l1_norm_f32([3, -4]) >>.

=head2 rel_l2_error

Measures relative vector error with Euclidean norms. C<rel_l2_error(\@expected, \@got)> takes finite, nonempty array refs of equal length. The expected vector must not be all zero. It returns the norm of the difference divided by the expected norm, as a unitless number. Throws C<InvalidInput> for inputs outside this domain, or C<NoValue> if a norm or quotient overflows. Example: C<rel_l2_error([3, 4], [3, 4.5])> returns 0.1.

=head2 rel_l2_error_f32

C<rel_l2_error_f32(\@expected, \@got)>: binary32. See L</rel_l2_error> for limits, results, and errors. Example: C<< rel_l2_error_f32([3, 4], [3, 4.5]) >>.

=head2 rel_l1_error

Measures relative vector error with sums of absolute values. C<rel_l1_error(\@expected, \@got)> has the domain, unitless numeric return type, and errors of L</rel_l2_error>. Example: C<rel_l1_error([2, 2], [2, 2.5])> returns 0.125.

=head2 rel_l1_error_f32

C<rel_l1_error_f32(\@expected, \@got)>: binary32. See L</rel_l1_error> for limits, results, and errors. Example: C<< rel_l1_error_f32([2, 2], [2, 2.5]) >>.

=head2 rel_max_error

Measures the largest absolute difference divided by the largest absolute expected value. C<rel_max_error(\@expected, \@got)> has the domain, unitless numeric return type, and errors of L</rel_l2_error>. Example: C<rel_max_error([1, 2], [1, 2.5])> returns 0.25.

=head2 rel_max_error_f32

C<rel_max_error_f32(\@expected, \@got)>: binary32. See L</rel_max_error> for limits, results, and errors. Example: C<< rel_max_error_f32([1, 2], [1, 2.5]) >>.

=head2 max_abs_error

Finds the largest absolute error and its first index. C<max_abs_error(\@expected, \@got)> takes finite, nonempty array refs of equal length. Zero expected values are allowed. It returns a hash ref with numeric C<value> in input units and zero-based C<index>. Throws C<InvalidInput> for inputs outside this domain, or C<NoValue> if a difference overflows. Example: C<max_abs_error([1, 2], [1, 2.5])> returns C<{value =E<gt> 0.5, index =E<gt> 1}>.

=head2 max_abs_error_f32

C<max_abs_error_f32(\@expected, \@got)>: binary32. See L</max_abs_error> for limits, results, and errors. Example: C<< max_abs_error_f32([1, 2], [1, 2.5]) >>.

=head2 max_ulp_distance

Finds the largest integer ULP distance and its first index. C<max_ulp_distance(\@expected, \@got)> takes finite, nonempty array refs of equal length. It returns a hash ref with integer C<value> and zero-based C<index>. Throws C<InvalidInput> for inputs outside this domain. Example: C<max_ulp_distance([1], [1])> returns C<{value =E<gt> 0, index =E<gt> 0}>.

=head2 max_ulp_distance_f32

C<max_ulp_distance_f32(\@expected, \@got)>: binary32. See L</max_ulp_distance> for limits, results, and errors. Example: C<< max_ulp_distance_f32([1, 2], [1, 2 + 2**-22]) >>.

=head2 write_summary

Writes a score as one short line. C<write_summary($writer, $score)> takes a code ref and a score hash ref from L</NUMBER TYPES AND ACCURACY>. It returns an integer byte count. Throws C<Io> if the writer throws, or C<InvalidInput> for invalid score fields. Example: C<my $score = {tiers =E<gt> [map { {kind =E<gt> 1, ulps =E<gt> 0} } 1..3], axis =E<gt> 0, lo =E<gt> 0, hi =E<gt> 10, cases =E<gt> []}; write_summary(sub { print $_[0] }, $score);>.

=head2 write_summary_f32

C<write_summary_f32($writer, $score)>: binary32. See L</write_summary> for limits, results, and errors. Example: C<< write_summary_f32(sub { print $_[0] }, $score) >>.

=head2 write_markdown

Writes a score as a Markdown table. C<write_markdown($writer, $title, $score)> takes a code ref, any title string, and a score hash ref. It returns an integer byte count. It has the score limits and errors of L</write_summary>. Example: C<write_markdown(sub { print $_[0] }, 'demo', $score);>.

=head2 write_markdown_f32

C<write_markdown_f32($writer, $title, $score)>: binary32. See L</write_markdown> for limits, results, and errors. Example: C<< write_markdown_f32(sub { print $_[0] }, 'demo', $score) >>.

=head2 parse_table

Reads table text. C<parse_table($text)> takes a string with optional initial C<#> header lines, a line of unique nonempty column names, and data lines with tab-separated fields. It returns a hash ref with integer counts C<columns>, C<header>, and C<records>. Throws C<Format> for a missing column line, empty or duplicate names, or a wrong field count. Example: C<parse_table("x\n1\n")> returns one column, no header lines, and one record.

=head2 parse_table_f32

C<parse_table_f32($text)>: binary32. See L</parse_table> for limits, results, and errors. Example: C<< parse_table_f32("x\n1\n") >>.

=head2 read_file

Reads UTF-8 file contents. C<read_file($path)> takes a path string and returns a byte string. Throws C<Io> for a missing, unreadable, or non-UTF-8 file. Example: C<my $text = read_file('table.tsv');> reads an existing file.

=head2 read_file_f32

C<read_file_f32($path)>: binary32. See L</read_file> for limits, results, and errors. Example: C<< my $bytes = read_file_f32('table.tsv'); # Use an existing UTF-8 file. >>.

=head2 parse_f64

Parses a binary64 float. C<parse_f64($text)> takes a decimal string, such as C<1.5> or C<-2e10>, or C<inf> or C<nan>. Upper and lower case are allowed. It returns the nearest float as a Perl number. Throws C<InvalidInput> for invalid text. Example: C<parse_f64('2.5')> returns 2.5.

=head2 parse_f32

Parses a binary32 float. C<parse_f32($text)> has the string domain and errors of L</parse_f64>. It returns the nearest binary32 float as a Perl number. Example: C<parse_f32('2.5')> returns 2.5.

=head2 growth_fit

Fits log2(error) against log2(size). C<growth_fit(\@sizes, \@errors)> takes equal-length array refs with at least two finite positive entries each. Sizes must not all be equal. It returns a hash ref with numeric C<exponent> (slope) and C<intercept>. Throws C<InvalidInput> for inputs outside this domain, or C<NoValue> for a non-finite fit. Example: C<growth_fit([1, 2, 4], [1, 4, 16])> returns exponent 2 and intercept 0.

=head2 growth_fit_f32

C<growth_fit_f32(\@sizes, \@errors)>: binary32. See L</growth_fit> for limits, results, and errors. Example: C<< growth_fit_f32([1, 2, 4], [1, 4, 16]) >>.

=head1 ERRORS

A failed call throws an object. Catch it with C<eval>. Test its class with C<< $error->isa('Math::RiceMath::Verify::Error') >>. Every class below inherits from L<Math::RiceMath::Verify::Error>.

C<Math::RiceMath::Verify::Error::InvalidInput>: An argument is outside its domain. C<field> names the argument.

C<Math::RiceMath::Verify::Error::NoValue>: The inputs are valid, but the result is not finite in its type.

C<Math::RiceMath::Verify::Error::Format>: Table text has a wrong form. C<index> gives the line when present.

C<Math::RiceMath::Verify::Error::Io>: A file cannot be read, a file is not UTF-8, or a writer threw an exception.

C<Math::RiceMath::Verify::Error::NullPointer>: The C library reports a null pointer (kind 5).

C<Math::RiceMath::Verify::Error::Panic>: The C library reports an internal panic (kind 6).

C<Math::RiceMath::Verify::Error::UnknownError>: The C library reports an unknown error (kind 7).

C<Math::RiceMath::Verify::Error::LibraryNotFound>: The native library was not found. C<field> names C<RICEMATH_VERIFY_LIB>. C<reason> includes the override, platform filenames, and the release URL.

All objects provide C<status>, C<kind>, C<kind_name>, C<position>, C<field>, and C<reason> readers. C<status> is the full C error code. C<kind> is its low byte. C<position> is the code shifted right by 8. It identifies the C argument position, including C length arguments. C<expected>, C<found>, C<index>, C<expected_value>, and C<found_value> return C<undef> unless the C library set that field. C<message> returns readable text. String conversion also calls C<message>. For C<LibraryNotFound>, C<status> and C<kind> are C<undef>, C<position> is 0, and C<kind_name> is C<library_not_found>.

A wrong argument count throws a plain C<croak> message. A score without exactly three tiers also throws a plain C<croak> message.

=head1 NUMBER TYPES AND ACCURACY

Plain names use binary64. C<_f32> names convert float inputs to binary32 first. Oracle values and input coordinates remain binary64. Fractional ULP errors return binary64. Maximum error results keep the first tied index. Results are Perl numbers. Integer distances and counts use C integer types. Keep them as integers to preserve their value. Vectors are array refs. Text is a Perl string sent as UTF-8. C<read_file> returns bytes. C<ulp_distance> and C<first_passing> return C<undef> when no result exists. Indices start at zero.

A tolerance is a hash ref with C<kind> (0 for absolute and relative limits, 1 for ULPs), C<abs>, C<rel>, and C<ulps>. Missing fields default to 0. A score is a hash ref with C<tiers> (exactly three tolerances), C<axis> (0 linear, 1 log10), C<lo>, C<hi>, and C<cases>. Each case is a hash ref with C<index>, C<input>, C<expected>, and C<got>. Axis bounds must be finite with C<lo E<lt> hi>. Log10 bounds must be positive. A writer is a code ref that receives byte chunks. A thrown exception becomes an C<Io> error. Writers return the total byte count.

Results come from the Rust core through the C library. The Perl tests replay reference rows and check each result against its row's bound. They do not record a largest error. No additional accuracy guarantee is made by this binding.

=head1 SEE ALSO

L<Math::RiceMath::Verify::Error>, L<Math::RiceMath::Verify::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-verify/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report problems or ask questions at L<https://github.com/ricemath/ricemath-verify/issues>. See L<https://metacpan.org/pod/Math::RiceMath::Verify>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See L<https://github.com/ricemath/ricemath-verify/blob/HEAD/LICENSE-MIT> and L<https://github.com/ricemath/ricemath-verify/blob/HEAD/LICENSE-APACHE>. L<https://justanyone.com> is the author's home page.

=cut
