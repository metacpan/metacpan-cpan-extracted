package Math::RiceMath::Roots;
use strict;
use warnings;
our $VERSION = 'v0.2.0';
## no critic (Modules::ProhibitMultiplePackages) -- Private records and error classes share the public module to keep the dist within six files.
package Math::RiceMath::Roots::Error;
use strict;
use warnings;
use Carp qw(croak);
## no critic (Subroutines::RequireArgUnpacking, Subroutines::ProhibitBuiltinHomonyms, Modules::ProhibitMultiplePackages) -- Fixed ABI field names and colocated exception classes keep the distribution small.
use overload '""' => 'message', fallback => 1;
sub throw       { my ( $class, %fields ) = @_; croak bless \%fields, $class; }
sub status      { return $_[0]->{status}; }
sub status_name { return $_[0]->{status_name}; }
sub message     { return $_[0]->{message}; }
sub lo          { return $_[0]->{lo}; }
sub hi          { return $_[0]->{hi}; }
sub f_lo        { return $_[0]->{f_lo}; }
sub f_hi        { return $_[0]->{f_hi}; }
sub x           { return $_[0]->{x}; }
sub value       { return $_[0]->{value}; }
sub reason      { return $_[0]->{reason}; }
sub best        { return $_[0]->{best}; }
sub iterations  { return $_[0]->{iterations}; }
sub evaluations { return $_[0]->{evaluations}; }

package Math::RiceMath::Roots::Error::NoSignChange;
use parent -norequire, 'Math::RiceMath::Roots::Error';

package Math::RiceMath::Roots::Error::NonFiniteValue;
use parent -norequire, 'Math::RiceMath::Roots::Error';

package Math::RiceMath::Roots::Error::InvalidInput;
use parent -norequire, 'Math::RiceMath::Roots::Error';

package Math::RiceMath::Roots::Error::IterationLimit;
use parent -norequire, 'Math::RiceMath::Roots::Error';

package Math::RiceMath::Roots::Error::Overflow;
use parent -norequire, 'Math::RiceMath::Roots::Error';

package Math::RiceMath::Roots::Error::LibraryNotFound;
use parent -norequire, 'Math::RiceMath::Roots::Error';

package Math::RiceMath::Roots::FFI;
use strict;
use warnings;
## no critic (Modules::ProhibitMultiplePackages, Subroutines::RequireArgUnpacking) -- C ABI records are private colocated packages.
use File::Basename qw(dirname);
use File::Spec;

sub _library_names {
    my ($platform) = @_;
    return qw(ricemath_roots_capi.dll libricemath_roots_capi.dll) if $platform eq 'MSWin32';
    return 'libricemath_roots_capi.dylib'                         if $platform eq 'darwin';
    return 'libricemath_roots_capi.so';
}

sub _first_file {
    my (@paths) = @_;
    for my $path (@paths) { return $path if defined $path && -f $path; }
    return;
}

sub _in_dirs {
    my ( $names, @dirs ) = @_;
    for my $dir (@dirs) {
        next if !defined $dir || ref $dir || !length $dir;
        my $found = _first_file( map { File::Spec->catfile( $dir, $_ ) } @{$names} );
        return $found if defined $found;
    }
    return;
}

sub _not_found {
    my ( $names, $detail ) = @_;
    Math::RiceMath::Roots::Error::LibraryNotFound->throw(
              message => 'Math::RiceMath::Roots::Error::LibraryNotFound: RICEMATH_ROOTS_LIB '
            . $detail
            . '; need '
            . join( ', ', @{$names} )
            . '; get https://github.com/ricemath/ricemath-roots/releases' );
    return;
}

sub _find_library {
    my @names    = _library_names($^O);
    my $override = $ENV{RICEMATH_ROOTS_LIB};
    if ( defined $override && length $override ) {
        return $override if -f $override;
        return _not_found( \@names, "does not exist: $override" );
    }

    # Optional providers do not add required CPAN dependencies.
    my $alien = eval {
        require Alien::RiceMath;
        my $files
            = Alien::RiceMath->can('dynamic_libs')
            ? _first_file( Alien::RiceMath->dynamic_libs )
            : undef;
        $files // _in_dirs( \@names, Alien::RiceMath->dist_dir,
            File::Spec->catdir( Alien::RiceMath->dist_dir, 'lib' ) );
    };
    return $alien if defined $alien;
    my $share = _in_dirs( \@names,
        map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Roots) ) }
        grep { !ref $_ } @INC );
    return $share if defined $share;
    my $checked = eval {
        require FFI::CheckLib;
        _first_file( FFI::CheckLib::find_lib( lib => 'ricemath_roots_capi' ) );
    };
    return $checked if defined $checked;
    my $variable
        = $^O eq 'MSWin32' ? 'PATH' : $^O eq 'darwin' ? 'DYLD_LIBRARY_PATH' : 'LD_LIBRARY_PATH';
    my $separator = $^O eq 'MSWin32' ? qr/;/x : qr/:/x;
    my $system    = _in_dirs(
        \@names,
        split( $separator, $ENV{$variable} // q{} ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
    return $system if defined $system;
    my $root = dirname( File::Spec->rel2abs(__FILE__) );
    for ( 1 .. 4 ) { $root = dirname($root); }
    my $fallback = _in_dirs( \@names, File::Spec->catdir( $root, 'target', 'release' ) );
    return $fallback if defined $fallback;
    return _not_found( \@names, 'is unset or empty' );
}
my $library = _find_library();
require FFI::Platypus;
FFI::Platypus->VERSION('2.00');
require FFI::Platypus::Record;
require FFI::Platypus::Buffer;
require FFI::Platypus::Memory;
FFI::Platypus::Buffer->import(qw(scalar_to_buffer buffer_to_scalar));
FFI::Platypus::Memory->import('memcpy');
my $ffi    = FFI::Platypus->new( api => 2, lib => $library );
my $layout = \&FFI::Platypus::Record::record_layout_1;
my @counts = ( uint32 => 'iterations', uint32 => 'evaluations', sint32 => 'stop' );
my @d4     = map { ( 'double', $_ ) } qw(root value lo hi);
my @f4     = map { ( 'float',  $_ ) } qw(root value lo hi);
my @d6     = map { ( 'double', $_ ) } qw(x value lo hi f_lo f_hi);
my @f6     = map { ( 'float',  $_ ) } qw(x value lo hi f_lo f_hi);
{

    package Math::RiceMath::Roots::FFI::Options;
    $layout->( double => 'xtol', double => 'rtol', uint32 => 'max_iter' );

    package Math::RiceMath::Roots::FFI::Options32;
    $layout->( float => 'xtol', float => 'rtol', uint32 => 'max_iter' );

    package Math::RiceMath::Roots::FFI::Result;
    $layout->( @d4, @counts );

    package Math::RiceMath::Roots::FFI::Result32;
    $layout->( @f4, @counts );

    package Math::RiceMath::Roots::FFI::Bracket;
    $layout->( ( map { ( double => $_ ) } qw(lo hi f_lo f_hi) ), uint32 => 'evaluations' );

    package Math::RiceMath::Roots::FFI::Bracket32;
    $layout->( ( map { ( float => $_ ) } qw(lo hi f_lo f_hi) ), uint32 => 'evaluations' );

    package Math::RiceMath::Roots::FFI::Detail;
    $layout->( sint32 => 'status', @d6, 'string(64)' => 'reason' );

    package Math::RiceMath::Roots::FFI::Detail32;
    $layout->( sint32 => 'status', @f6, 'string(64)' => 'reason' );
}
for my $suffix ( '', '_f32' ) {
    my $width  = $suffix ? '32'    : q{};
    my $number = $suffix ? 'float' : 'double';
    for my $record (qw(Options Result Detail)) {
        $ffi->type( "record(Math::RiceMath::Roots::FFI::$record$width)*" => "$record$suffix" );
    }
    $ffi->type( "($number,opaque)->$number"                          => "Callback$suffix" );
    $ffi->type( "($number,opaque,opaque,opaque)->void"               => "CallbackD1$suffix" );
    $ffi->type( "($number,opaque,opaque,opaque,opaque)->void"        => "CallbackD2$suffix" );
    $ffi->type( "record(Math::RiceMath::Roots::FFI::Bracket$width)*" => "Bracket$suffix" );
    $ffi->attach( [ "rm_roots_options_default$suffix" => "defaults$suffix" ],
        ["Options$suffix"] => 'sint32' );
    my @tail  = ( "Options$suffix", "Result$suffix", "Detail$suffix" );
    my %shape = ( f => [ "Callback$suffix", 'opaque', $number, $number ] );
    $shape{d1} = [ "CallbackD1$suffix", 'opaque', $number, $number, $number ];
    $shape{d2} = [ "CallbackD2$suffix", 'opaque', $number, $number, $number ];
    my %kind = map { $_ => 'f' } qw(bisect brent toms748 chandrupatla itp ridders);
    @kind{qw(newton halley)} = qw(d1 d2);

    for my $name ( sort keys %kind ) {
        $ffi->attach(
            [ "rm_roots_${name}_detail$suffix" => "solve_$name$suffix" ],
            [ @{ $shape{ $kind{$name} } }, @tail ] => 'sint32'
        );
    }
    $ffi->attach(
        [ "rm_roots_expand_bracket_detail$suffix" => "solve_expand_bracket$suffix" ],
        [   "Callback$suffix", 'opaque', $number,          $number,
            $number,           'uint32', "Bracket$suffix", "Detail$suffix"
        ] => 'sint32'
    );
}
my @i64   = ( qw(sint64) x 4 );
my %sturm = (
    count_real_roots             => [qw(opaque size_t opaque Detail)],
    count_positive_roots         => [qw(opaque size_t opaque Detail)],
    count_negative_roots         => [qw(opaque size_t opaque Detail)],
    has_multiple_root            => [qw(opaque size_t opaque Detail)],
    sign_changes                 => [qw(opaque size_t opaque Detail)],
    root_bound                   => [qw(opaque size_t opaque Detail)],
    count_real_roots_rational    => [qw(opaque size_t opaque size_t opaque Detail)],
    count_real_roots_in          => [ qw(opaque size_t),               @i64, qw(opaque Detail) ],
    count_real_roots_in_rational => [ qw(opaque size_t opaque size_t), @i64, qw(opaque Detail) ],
    isolate_real_roots => [qw(opaque size_t opaque size_t opaque Detail)],
    refine_real_roots  => [qw(opaque size_t opaque size_t double opaque size_t opaque Detail)],
    real_roots         => [qw(opaque size_t opaque size_t opaque Detail)],
);
for my $name ( sort keys %sturm ) {
    $ffi->attach( [ "rm_roots_$name" => "n_$name" ], $sturm{$name} => 'sint32' );
}
sub buffer { return scalar_to_buffer( $_[0] ); }
for my $suffix ( '', '_f32' ) {
    my $number = $suffix ? 'float'    : 'double';
    my $detail = $suffix ? 'Detail32' : 'Detail';
    $ffi->type( "record(Math::RiceMath::Roots::FFI::$detail)*" => "PolyDetail$suffix" );
    $ffi->attach( [ "rm_roots_quadratic$suffix" => "quadratic$suffix" ],
        [ $number, $number, $number, 'opaque', 'opaque', "PolyDetail$suffix" ] => 'sint32' );
    $ffi->attach(
        [ "rm_roots_cubic$suffix" => "cubic$suffix" ],
        [ $number, $number, $number, $number, 'opaque', 'opaque', "PolyDetail$suffix" ] => 'sint32'
    );
    $ffi->attach(
        [ "rm_roots_polynomial$suffix" => "polynomial$suffix" ],
        [   'opaque', 'size_t', 'opaque', 'opaque',
            'opaque', 'size_t', 'uint32', 'opaque',
            "PolyDetail$suffix"
        ] => 'sint32'
    );
    $ffi->attach(
        [ "rm_roots_polynomial_errors$suffix" => "polynomial_errors$suffix" ],
        [ 'opaque', 'size_t', 'opaque', 'opaque', 'opaque', "PolyDetail$suffix" ] => 'sint32'
    );
}
$ffi->attach( [ rm_roots_polynomial_work_len => 'polynomial_work_len' ], ['size_t'] => 'size_t' );
$ffi->type( '(opaque,opaque,opaque)->sint32' => 'SystemCallback' );
$ffi->attach( [ rm_roots_system_work_len => 'system_work_len' ], ['uint32'] => 'uint32' );
for my $suffix ( '', '_f32' ) {
    $ffi->attach( [ "rm_roots_system_options_default$suffix" => "system_defaults$suffix" ],
        ['opaque'] => 'sint32' );
    my @tail = (
        'opaque', 'uint32', 'opaque', 'opaque', 'opaque', 'opaque',
        'uint32', 'opaque', "Detail$suffix"
    );
    $ffi->attach(
        [ "rm_roots_solve_system$suffix" => "solve_system$suffix" ],
        [ 'SystemCallback', 'opaque', @tail[ 1 .. $#tail ] ] => 'sint32'
    );
    $ffi->attach(
        [ "rm_roots_solve_system_with_jacobian$suffix" => "solve_system_jac$suffix" ],
        [ 'SystemCallback', 'SystemCallback', 'opaque', @tail[ 1 .. $#tail ] ] => 'sint32'
    );
}
$ffi->attach( [ rm_roots_status_name => 'status_name' ], ['sint32'] => 'string' );
$ffi->attach( [ rm_roots_version     => 'version' ],     []         => 'string' );
sub closure { return $ffi->closure( $_[0] ); }

sub store {
    my ( $ptr, $format, $value ) = @_;
    my $buf = pack $format, $value;
    my ( $src, $size ) = scalar_to_buffer($buf);
    memcpy( $ptr, $src, $size );
    return;
}

sub load_numbers {
    my ( $ptr, $format, $count ) = @_;
    my $size = $format eq 'f' ? 4 : 8;
    return unpack "$format$count", buffer_to_scalar( $ptr, $size * $count );
}

sub store_numbers {
    my ( $ptr, $format, @values ) = @_;
    my $buf = pack $format . scalar(@values), @values;
    my ( $src, $size ) = scalar_to_buffer($buf);
    memcpy( $ptr, $src, $size );
    return;
}

package Math::RiceMath::Roots;
FFI::Platypus::Buffer->import('scalar_to_buffer');
use strict;
use warnings;
use Exporter     qw(import);
use Scalar::Util qw(looks_like_number);
use POSIX        qw(nan);
use Carp         qw(croak);
## no critic (ErrorHandling::RequireCarping) -- Callback rethrows must preserve exceptions unchanged.
## no critic (Subroutines::RequireArgUnpacking) -- Forwarding wrappers and record accessors preserve argument lists.
our @EXPORT_OK = qw(default_options default_options_f32 bisect bisect_f32 brent brent_f32
    toms748 toms748_f32 chandrupatla chandrupatla_f32 itp itp_f32 ridders ridders_f32
    newton newton_f32 halley halley_f32 expand_bracket expand_bracket_f32
    count_real_roots count_positive_roots count_negative_roots has_multiple_root
    sign_changes root_bound count_real_roots_rational count_real_roots_in
    count_real_roots_in_rational isolate_real_roots refine_real_roots real_roots
    quadratic_roots quadratic_roots_f32 cubic_roots cubic_roots_f32
    polynomial_roots polynomial_roots_f32 polynomial_root_errors polynomial_root_errors_f32
    polynomial_roots_work_len
    system_work_len system_default_options system_default_options_f32
    solve_system solve_system_f32 solve_system_with_jacobian solve_system_with_jacobian_f32);
my $native = Math::RiceMath::Roots::FFI::version();
croak "C library version $native differs from distribution $VERSION\n" if "v$native" ne $VERSION;

sub _options {
    my ($suffix) = @_;
    my $width    = $suffix ? '32' : q{};
    my $options  = "Math::RiceMath::Roots::FFI::Options$width"->new;
    Math::RiceMath::Roots::FFI->can("defaults$suffix")->($options);
    return $options;
}
sub default_options     { return _defaults(q{}); }
sub default_options_f32 { return _defaults('_f32'); }

sub _defaults {
    my $options = _options( $_[0] );
    return { map { $_ => $options->$_() } qw(xtol rtol max_iter) };
}
my %shapes = ( f => 1, d1 => 2, d2 => 3 );
for my $name (qw(bisect brent toms748 chandrupatla itp ridders newton halley)) {
    for my $suffix ( q{}, '_f32' ) {
        my $shape = $name eq 'newton' ? 'd1' : $name eq 'halley' ? 'd2' : 'f';
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Installs wrappers.
        *{"$name$suffix"} = sub { return _solve( $suffix, $name, $shape, @_ ); };
    }
}

# Polynomial roots: caller buffers are packed strings; no Perl code runs inside the C call.
sub _poly_pack {
    my ( $suffix, $values ) = @_;
    croak "Expected an array reference\n" if ref $values ne 'ARRAY';
    for my $v ( @{$values} ) {
        croak "Expected a number\n" if !defined $v || !looks_like_number($v);
    }
    return pack( ( $suffix ? 'f' : 'd' ) . '*', @{$values} );
}

sub _poly_pair {
    my ( $suffix, $re, $im ) = @_;
    my $format = ( $suffix ? 'f' : 'd' ) . '*';
    my @re     = unpack $format, $re;
    my @im     = unpack $format, $im;
    return [ map { [ $re[$_], $im[$_] ] } 0 .. $#re ];
}

sub _poly_detail { return "Math::RiceMath::Roots::FFI::Detail" . ( $_[0] ? '32' : q{} ); }

sub _poly_small {
    my ( $suffix, $name, $size, @args ) = @_;
    my $format = ( $suffix ? 'f' : 'd' ) . '*';
    my $re     = pack $format, (0) x $size;
    my $im     = pack $format, (0) x $size;
    my ( $rp, undef ) = scalar_to_buffer($re);
    my ( $ip, undef ) = scalar_to_buffer($im);
    my $detail = _poly_detail($suffix)->new;
    my $status = Math::RiceMath::Roots::FFI->can("$name$suffix")->( @args, $rp, $ip, $detail );
    _finish( $status, {}, $detail, undef );
    return _poly_pair( $suffix, $re, $im );
}

sub _quadratic          { my ( $s, @a ) = @_; return _poly_small( $s, 'quadratic', 2, @a ); }
sub _cubic              { my ( $s, @a ) = @_; return _poly_small( $s, 'cubic', 3, @a ); }
sub quadratic_roots     { return _quadratic( q{},    @_ ); }
sub quadratic_roots_f32 { return _quadratic( '_f32', @_ ); }
sub cubic_roots         { return _cubic( q{},    @_ ); }
sub cubic_roots_f32     { return _cubic( '_f32', @_ ); }

sub polynomial_roots_work_len { return Math::RiceMath::Roots::FFI::polynomial_work_len( $_[0] ); }

sub _polynomial {
    my ( $suffix, $c, $max_iter ) = @_;
    my $coef = _poly_pack( $suffix, $c );
    my $n    = @{$c} - 1;
    croak "Need at least two coefficients\n" if $n < 1;
    my $size = $suffix ? 4 : 8;
    my $re   = "\0" x ( $size * $n );
    my $im   = "\0" x ( $size * $n );
    my $work = "\0" x ( $size * polynomial_roots_work_len($n) );
    my ( $cp, undef ) = scalar_to_buffer($coef);
    my ( $rp, undef ) = scalar_to_buffer($re);
    my ( $ip, undef ) = scalar_to_buffer($im);
    my ( $wp, $wl )   = scalar_to_buffer($work);
    my $detail = _poly_detail($suffix)->new;
    my $status = Math::RiceMath::Roots::FFI->can("polynomial$suffix")
        ->( $cp, scalar @{$c}, $rp, $ip, $wp, $wl / $size, $max_iter // 100, undef, $detail );
    _finish( $status, {}, $detail, undef );
    return _poly_pair( $suffix, $re, $im );
}
sub polynomial_roots     { return _polynomial( q{},    @_ ); }
sub polynomial_roots_f32 { return _polynomial( '_f32', @_ ); }

sub _polynomial_errors {
    my ( $suffix, $c, $roots ) = @_;
    my $coef = _poly_pack( $suffix, $c );
    croak "Expected an array reference\n" if ref $roots ne 'ARRAY';
    for my $z ( @{$roots} ) {
        croak "Each root must be [re, im]\n" if ref $z ne 'ARRAY' || @{$z} != 2;
    }
    my $re   = _poly_pack( $suffix, [ map { $_->[0] } @{$roots} ] );
    my $im   = _poly_pack( $suffix, [ map { $_->[1] } @{$roots} ] );
    my $size = $suffix ? 4 : 8;
    my $err  = "\0" x ( $size * @{$roots} );
    my ( $cp, undef ) = scalar_to_buffer($coef);
    my ( $rp, undef ) = scalar_to_buffer($re);
    my ( $ip, undef ) = scalar_to_buffer($im);
    my ( $ep, undef ) = scalar_to_buffer($err);
    croak "Need one root for each degree\n" if @{$roots} != @{$c} - 1;
    my $detail = _poly_detail($suffix)->new;
    my $status = Math::RiceMath::Roots::FFI->can("polynomial_errors$suffix")
        ->( $cp, scalar @{$c}, $rp, $ip, $ep, $detail );
    _finish( $status, {}, $detail, undef );
    return [ unpack( ( $suffix ? 'f' : 'd' ) . '*', $err ) ];
}
sub polynomial_root_errors     { return _polynomial_errors( q{},    @_ ); }
sub polynomial_root_errors_f32 { return _polynomial_errors( '_f32', @_ ); }

sub expand_bracket     { return _expand( q{},    @_ ); }
sub expand_bracket_f32 { return _expand( '_f32', @_ ); }

sub _setup {
    my ( $suffix, $opt ) = @_;
    my $options = _options($suffix);
    for my $key ( keys %{$opt} ) {
        croak "Unknown option: $key\n" if $key !~ /\A(?:xtol|rtol|max_iter)\z/x;
        $options->$key( $opt->{$key} );
    }
    return $options;
}

sub _callback {
    my ( $suffix, $shape, $f, $state ) = @_;
    my $count  = $shapes{$shape};
    my $format = $suffix ? 'f' : 'd';
    return Math::RiceMath::Roots::FFI::closure(
        sub {
            my ( $x, undef, @ptr ) = @_;
            my @v;
            my $ok = eval {
                @v = $f->($x);
                croak "Callback returned " . scalar(@v) . " values; expected $count\n"
                    if @v < $count;
                croak "Callback returned a non-numeric value\n"
                    if grep { !looks_like_number($_) } @v[ 0 .. $count - 1 ];
                1;
            };
            if ( !$ok ) {
                ( $state->{exception}, $state->{failed} ) = ( $@, 1 ) if !$state->{failed};
                @v = ( nan(0) ) x $count;
            }
            return $v[0] if !@ptr;
            Math::RiceMath::Roots::FFI::store( $ptr[$_], $format, $v[$_] ) for 0 .. $#ptr;
            return;
        }
    );
}

sub _finish {
    my ( $status, $state, $detail, $best ) = @_;
    die $state->{exception} if $state->{failed};
    return                  if !$status;
    my @classes = qw(NoSignChange NonFiniteValue InvalidInput IterationLimit);
    my $class   = 'Math::RiceMath::Roots::Error';
    $class .= "::$classes[$status - 1]" if $status <= 4;
    $class .= '::Overflow'              if $status == 8;
    my %fields = map { $_ => $detail->$_() } qw(x value lo hi f_lo f_hi reason);
    $fields{reason} =~ s/\x00.*\z//sx;
    @fields{qw(best iterations evaluations)} = @{$best} if $status == 4 && $best;
    my $name = Math::RiceMath::Roots::FFI::status_name($status);
    $class->throw( %fields, status => $status, status_name => $name, message => $name );
    return;
}

sub _solve {    ## no critic (Subroutines::ProhibitManyArgs) -- Shared runner takes the solver kind and the public arguments.
    my ( $suffix, $name, $shape, $f, $a, $b, @rest ) = @_;
    my @start   = $shape eq 'f' ? () : ( shift @rest );
    my $options = _setup( $suffix, {@rest} );
    my $width   = $suffix ? '32' : q{};
    my $out     = "Math::RiceMath::Roots::FFI::Result$width"->new;
    my $detail  = "Math::RiceMath::Roots::FFI::Detail$width"->new;
    my $state   = {};
    my $call    = _callback( $suffix, $shape, $f, $state );
    my $status  = Math::RiceMath::Roots::FFI->can("solve_$name$suffix")
        ->( $call, undef, $a, $b, @start, $options, $out, $detail );
    _finish( $status, $state, $detail, [ $out->root, $out->iterations, $out->evaluations ] );
    my %result = map { $_ => $out->$_() } qw(root value lo hi iterations evaluations);
    $result{stop} = (qw(none exact_zero tolerance no_progress))[ $out->stop ];
    return \%result;
}

sub _run_native {    ## no critic (Subroutines::ProhibitManyArgs, Subroutines::ProhibitUnusedPrivateSubroutines) -- Test-only native entry accepts callback and context pointers with solver arguments.
    my ( $method, $type, $fn_pointer, $ctx_pointer, $a, $b, @args ) = @_;
    my $suffix      = $type eq 'f32' ? '_f32'  : q{};
    my $width       = $suffix        ? '32'    : q{};
    my $number      = $suffix        ? 'float' : 'double';
    my $expansion   = $method eq 'expand_bracket';
    my @start       = $method eq 'newton' || $method eq 'halley' ? ( shift @args ) : ();
    my $record_type = $expansion                                 ? 'Bracket'       : 'Result';
    my $out         = "Math::RiceMath::Roots::FFI::$record_type$width"->new;
    my $detail      = "Math::RiceMath::Roots::FFI::Detail$width"->new;
    my @types       = ( 'opaque', 'opaque', $number, $number );
    my @tail;

    if ($expansion) {
        push @types, $number, 'uint32';
        @tail = @args;
    }
    else {
        push @types, $number if @start;
        push @types, "Options$suffix";
        @tail = ( @start, _setup( $suffix, {@args} ) );
    }
    push @types, "$record_type$suffix", "Detail$suffix";
    my $call   = $ffi->function( "rm_roots_${method}_detail$suffix", \@types, 'sint32' );
    my $status = $call->call( $fn_pointer, $ctx_pointer, $a, $b, @tail, $out, $detail );
    _finish( $status, {}, $detail,
        $expansion ? undef : [ $out->root, $out->iterations, $out->evaluations ] );
    return { map { $_ => $out->$_() } qw(lo hi f_lo f_hi evaluations) } if $expansion;
    my %result = map { $_ => $out->$_() } qw(root value lo hi iterations evaluations);
    $result{stop} = (qw(none exact_zero tolerance no_progress))[ $out->stop ];
    return \%result;
}

sub _invalid {
    my ($reason) = @_;
    my $name = Math::RiceMath::Roots::FFI::status_name(3);
    return Math::RiceMath::Roots::Error::InvalidInput->throw(
        reason      => $reason,
        status      => 3,
        status_name => $name,
        message     => $name
    );
}

# Pack an array reference of integers as int64 values; returns (buffer, pointer, length).
sub _ints {
    my ($c) = @_;
    _invalid('coefficients must be an array reference') if ref $c ne 'ARRAY';
    for my $v ( @{$c} ) {
        _invalid('coefficients must be integers')
            if !defined $v || $v !~ /\A-?[0-9]+\z/x;
    }
    my $buf = pack( 'q*', @{$c} ) . ( "\0" x 8 );
    my ($ptr) = Math::RiceMath::Roots::FFI::buffer($buf);
    return ( \$buf, $ptr, scalar @{$c} );
}

sub _out {
    my ($size) = @_;
    my $buf    = "\0" x $size;
    my ($ptr)  = Math::RiceMath::Roots::FFI::buffer($buf);
    return ( \$buf, $ptr );
}

sub _sturm_call {
    my ( $name, @args ) = @_;
    my $detail = Math::RiceMath::Roots::FFI::Detail->new;
    my $status = Math::RiceMath::Roots::FFI->can("n_$name")->( @args, $detail );
    _finish( $status, {}, $detail, undef );
    return;
}

sub _one {
    my ( $name, $format, $c ) = @_;
    my ( $keep, $ptr,    $n ) = _ints($c);
    my ( $out, $optr ) = _out(8);
    _sturm_call( $name, $ptr, $n, $optr );
    return unpack $format, ${$out};
}

sub count_real_roots     { return _one( 'count_real_roots',     'L', $_[0] ); }
sub count_positive_roots { return _one( 'count_positive_roots', 'L', $_[0] ); }
sub count_negative_roots { return _one( 'count_negative_roots', 'L', $_[0] ); }
sub sign_changes         { return _one( 'sign_changes',         'L', $_[0] ); }
sub root_bound           { return _one( 'root_bound',           'd', $_[0] ); }
sub has_multiple_root    { return _one( 'has_multiple_root',    'l', $_[0] ) ? 1 : 0; }

sub count_real_roots_rational {
    my ( $num, $den )    = @_;
    my ( $k1, $p1, $n1 ) = _ints($num);
    my ( $k2, $p2, $n2 ) = _ints($den);
    my ( $out, $optr )   = _out(8);
    _sturm_call( 'count_real_roots_rational', $p1, $n1, $p2, $n2, $optr );
    return unpack 'L', ${$out};
}

sub _end {
    my ( $x, $name ) = @_;
    _invalid("$name must be a pair [numerator, denominator] of integers")
        if ref $x ne 'ARRAY' || @{$x} != 2 || grep { !defined || !/\A-?[0-9]+\z/x } @{$x};
    return @{$x};
}

sub count_real_roots_in {
    my ( $c, $a, $b )      = @_;
    my ( $keep, $ptr, $n ) = _ints($c);
    my @ends = ( _end( $a, 'a' ), _end( $b, 'b' ) );
    my ( $out, $optr ) = _out(8);
    _sturm_call( 'count_real_roots_in', $ptr, $n, @ends, $optr );
    return unpack 'L', ${$out};
}

sub count_real_roots_in_rational {
    my ( $num, $den, $a, $b ) = @_;
    my ( $k1, $p1, $n1 )      = _ints($num);
    my ( $k2, $p2, $n2 )      = _ints($den);
    my @ends = ( _end( $a, 'a' ), _end( $b, 'b' ) );
    my ( $out, $optr ) = _out(8);
    _sturm_call( 'count_real_roots_in_rational', $p1, $n1, $p2, $n2, @ends, $optr );
    return unpack 'L', ${$out};
}

sub isolate_real_roots {
    my ($c) = @_;
    my ( $keep, $ptr, $n ) = _ints($c);
    my ( $pairs, $pptr )   = _out( 16 * 31 );
    my ( $cnt, $cptr )     = _out(8);
    _sturm_call( 'isolate_real_roots', $ptr, $n, $pptr, 31, $cptr );
    my @v = unpack 'd*', ${$pairs};
    return [ map { [ $v[ 2 * $_ ], $v[ 2 * $_ + 1 ] ] } 0 .. unpack( 'Q', ${$cnt} ) - 1 ];
}

sub _roots {
    my ( $out, $count ) = @_;
    my @v = unpack 'd*', ${$out};
    return [ map { { root => $v[ 2 * $_ ], width => $v[ 2 * $_ + 1 ] } } 0 .. $count - 1 ];
}

sub refine_real_roots {
    my ( $c,    $intervals, $tolerance ) = @_;
    my ( $keep, $ptr,       $n )         = _ints($c);
    _invalid('intervals must be an array reference of [lo, hi] pairs')
        if ref $intervals ne 'ARRAY' || grep { ref $_ ne 'ARRAY' || @{$_} != 2 } @{$intervals};
    my $m       = scalar @{$intervals};
    my $cap     = $m || 1;
    my $in      = pack( 'd*', map { @{$_} } @{$intervals} ) . ( "\0" x 8 );
    my ($inptr) = Math::RiceMath::Roots::FFI::buffer($in);
    my ( $out, $optr ) = _out( 16 * $cap );
    my ( $cnt, $cptr ) = _out(8);
    _sturm_call( 'refine_real_roots', $ptr, $n, $inptr, $m, $tolerance, $optr, $cap, $cptr );
    return _roots( $out, unpack( 'Q', ${$cnt} ) );
}

sub real_roots {
    my ($c) = @_;
    my ( $keep, $ptr, $n ) = _ints($c);
    my ( $out, $optr )     = _out( 16 * 31 );
    my ( $cnt, $cptr )     = _out(8);
    _sturm_call( 'real_roots', $ptr, $n, $optr, 31, $cptr );
    return _roots( $out, unpack( 'Q', ${$cnt} ) );
}
sub system_work_len { return Math::RiceMath::Roots::FFI::system_work_len( $_[0] ); }

# Options record: f_tol, x_tol, max_evals, then the scale and step pointers (64-bit pointers).
sub _system_pack {
    my ( $suffix, $opt, $n, $keep ) = @_;
    my $format = $suffix ? 'f' : 'd';
    my %o      = %{$opt};
    for my $key ( keys %o ) {
        croak "Unknown option: $key\n" if $key !~ /\A(?:f_tol|x_tol|max_evals|scale|step)\z/x;
    }
    my @pointer;
    for my $key (qw(scale step)) {
        if ( !defined $o{$key} ) { push @pointer, 0; next; }
        croak "Option $key needs $n numbers\n" if @{ $o{$key} } != $n;
        my $buf = pack "$format$n", @{ $o{$key} };
        push @{$keep}, $buf;
        push @pointer, ( Math::RiceMath::Roots::FFI::scalar_to_buffer($buf) )[0];
    }
    my $d = _system_defaults($suffix);
    $o{$_} //= $d->{$_} for qw(f_tol x_tol max_evals);
    return pack "$format$format L x![J] J J", @o{qw(f_tol x_tol max_evals)}, @pointer;
}

sub _system_defaults {
    my ($suffix) = @_;
    my $format   = $suffix ? 'f' : 'd';
    my $buf      = "\0" x 40;
    my ($ptr)    = Math::RiceMath::Roots::FFI::scalar_to_buffer($buf);
    my $status   = Math::RiceMath::Roots::FFI->can("system_defaults$suffix")->($ptr);
    croak "System default options failed\n" if $status;
    my @v = unpack "$format$format L", $buf;
    return { f_tol => $v[0], x_tol => $v[1], max_evals => $v[2] };
}
sub system_default_options     { return _system_defaults(q{}); }
sub system_default_options_f32 { return _system_defaults('_f32'); }

sub _system_closure {
    my ( $suffix, $n, $count, $f, $state ) = @_;
    my $format = $suffix ? 'f' : 'd';
    return Math::RiceMath::Roots::FFI::closure(
        sub {
            my ( $xp, $op ) = @_;
            return 0 if $state->{failed};
            my $ok = eval {
                my @x = Math::RiceMath::Roots::FFI::load_numbers( $xp, $format, $n );
                my $v = $f->( \@x );
                return 0 if !defined $v;
                croak "Callback returned a wrong count of numbers; expected $count\n"
                    if ref $v ne 'ARRAY' || @{$v} != $count;
                croak "Callback returned a non-numeric value\n"
                    if grep { !looks_like_number($_) } @{$v};
                Math::RiceMath::Roots::FFI::store_numbers( $op, $format, @{$v} );
                1;
            };
            if ( !defined $ok ) {
                ( $state->{exception}, $state->{failed} ) = ( $@, 1 );
                return 0;
            }
            return $ok;
        }
    );
}

sub _solve_system {    ## no critic (Subroutines::ProhibitManyArgs) -- Shared runner for four public functions.
    my ( $suffix, $f, $jac, $x0, %opt ) = @_;
    croak "Start point must be an array reference\n" if ref $x0 ne 'ARRAY';
    my $n      = scalar @{$x0};
    my $format = $suffix ? 'f' : 'd';
    my $size   = $suffix ? 4   : 8;
    my @keep;
    my $options = _system_pack( $suffix, \%opt, $n, \@keep );
    my $x       = pack "$format$n", @{$x0};
    my $fx      = "\0" x ( $size * ( $n || 1 ) );
    my $work_n  = Math::RiceMath::Roots::FFI::system_work_len($n);
    my $work    = "\0" x ( $size * ( $work_n || 1 ) );
    my $out     = "\0" x 32;
    my $detail
        = (
        $suffix ? 'Math::RiceMath::Roots::FFI::Detail32' : 'Math::RiceMath::Roots::FFI::Detail' )
        ->new;
    my $state     = {};
    my @callbacks = ( _system_closure( $suffix, $n, $n, $f, $state ) );
    push @callbacks, _system_closure( $suffix, $n, $n * $n, $jac, $state ) if $jac;
    my ( $xp, $fxp, $op, $wp, $rp )
        = map { ( Math::RiceMath::Roots::FFI::scalar_to_buffer($_) )[0] } $x, $fx, $options, $work,
        $out;
    my $name   = $jac ? 'solve_system_jac' : 'solve_system';
    my $status = Math::RiceMath::Roots::FFI->can("$name$suffix")
        ->( @callbacks, undef, $n, $xp, $fxp, $op, $wp, $work_n, $rp, $detail );
    _finish( $status, $state, $detail, undef );
    my ( $residual, $condition, $iterations, $evaluations, $jacobian_evaluations, $stop )
        = unpack( ( $suffix ? 'ff' : 'dd' ) . ' L L L l', $out );
    return {
        x                    => [ unpack "$format$n", $x ],
        f                    => [ unpack "$format$n", $fx ],
        stop                 => (qw(none residual step no_progress evaluation_limit))[$stop],
        residual             => $residual,
        condition            => $condition,
        iterations           => $iterations,
        evaluations          => $evaluations,
        jacobian_evaluations => $jacobian_evaluations,
    };
}
sub solve_system                   { return _solve_system( q{},    $_[0], undef, @_[ 1 .. $#_ ] ); }
sub solve_system_f32               { return _solve_system( '_f32', $_[0], undef, @_[ 1 .. $#_ ] ); }
sub solve_system_with_jacobian     { return _solve_system( q{},    @_ ); }
sub solve_system_with_jacobian_f32 { return _solve_system( '_f32', @_ ); }

sub _expand {
    my ( $suffix, $f, $a, $b, %opt ) = @_;
    my $width  = $suffix ? '32' : q{};
    my $out    = "Math::RiceMath::Roots::FFI::Bracket$width"->new;
    my $detail = "Math::RiceMath::Roots::FFI::Detail$width"->new;
    my $state  = {};
    for my $key ( keys %opt ) {
        croak "Unknown option: $key\n" if $key !~ /\A(?:factor|max_steps)\z/x;
    }
    my $call   = _callback( $suffix, 'f', $f, $state );
    my $status = Math::RiceMath::Roots::FFI->can("solve_expand_bracket$suffix")
        ->( $call, undef, $a, $b, $opt{factor} // 2, $opt{max_steps} // 60, $out, $detail );
    _finish( $status, $state, $detail, undef );
    return { map { $_ => $out->$_() } qw(lo hi f_lo f_hi evaluations) };
}
1;

=head1 NAME

Math::RiceMath::Roots - Find roots of real functions with verified Rust solvers

=head1 VERSION

This document describes version v0.2.0.

=head1 SYNOPSIS

 use strict;
 use warnings;
 use Math::RiceMath::Roots qw(brent expand_bracket);

 my $result = brent( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );
 printf "root %.10g after %d calls, stop: %s\n",
     $result->{root}, $result->{evaluations}, $result->{stop};

 my $bracket = expand_bracket( sub { my ($x) = @_; return $x * $x - 2; }, 2, 3,
     factor => 2, max_steps => 10 );
 printf "[%g, %g] after %d calls\n",
     $bracket->{lo}, $bracket->{hi}, $bracket->{evaluations};

This prints:

 root 1.414213562 after 18 calls, stop: tolerance
 [0.5, 4.5] after 6 calls

=head1 DESCRIPTION

This module finds a root of a function: a value C<x> where C<f(x)> is 0.
You give a code reference for C<f> and an interval with a sign change.
The module has bisection, Brent, TOMS 748, Chandrupatla, ITP and Ridders solvers.
It also has Newton and Halley solvers, and a function that looks for an interval with a sign change.

The module calls the verified Rust core through the C<ricemath-roots-capi> C shared library.
It uses L<FFI::Platypus> for the calls.
Prebuilt binaries are at L<https://github.com/ricemath/ricemath-roots/releases>.
You can also set the environment variable C<RICEMATH_ROOTS_LIB> to the path of the library file.
Every function has a C<_f32> twin for single precision.

=head1 INSTALLATION

Get the prebuilt C<ricemath-roots-capi> shared library from
L<https://github.com/ricemath/ricemath-roots/releases>.
Or set C<RICEMATH_ROOTS_LIB> to the path of the library file.
Then install the module:

 cpanm Math::RiceMath::Roots

The module needs Perl 5.20 or later and C<FFI::Platypus> 2.00 or later.
The C library version must be the same as the module version.

=head1 EXPORTS

The module exports nothing by default.
Ask for the functions that you need:

 use Math::RiceMath::Roots qw(bisect newton default_options);

All functions below are in C<@EXPORT_OK>.

=head1 FUNCTIONS

Each solver takes a code reference C<$f>.
A scalar callback returns the function value.
Each call of C<$f> counts as one evaluation.
Pass the options C<%opt> as key/value pairs, for example C<max_iter =E<gt> 200>.
The options are C<xtol> and C<rtol> (finite, at least 0) and C<max_iter> (a whole number from 1 to 4294967295).
An unknown option name throws an error with a message.
The ends C<$a> and C<$b> must be finite.
They can be in any order.

Each solver (not C<expand_bracket>) returns a hash reference with these keys:
C<root>, C<value>, C<lo>, C<hi>, C<iterations>, C<evaluations> and C<stop>.
C<stop> is C<exact_zero>, C<tolerance> or C<no_progress>.
Each solver can throw C<NoSignChange>, C<NonFiniteValue>, C<InvalidInput> and C<IterationLimit>.
See L</ERRORS>.

Every C<_f32> twin takes the same arguments and gives the same result keys.
It rounds inputs, options and callback results to single precision.

=head2 bisect

Finds a root by halving the interval again and again.
It is slow, but it always works on a valid bracket.
Call: C<bisect($f, $a, $b, %opt)>.
C<$f> must return a finite number.
Returns the hash reference described above.

 my $r = bisect( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );
 printf "root %.10g, %d iterations, %d calls\n",
     $r->{root}, $r->{iterations}, $r->{evaluations};

 # root 1.414213562, 40 iterations, 42 calls

=head2 bisect_f32

The single-precision twin of L</bisect>.
Call: C<bisect_f32($f, $a, $b, %opt)>.

=head2 brent

Finds a root in an interval quickly and safely.
Call: C<brent($f, $a, $b, %opt)>.
It takes the same inputs as L</bisect> and returns the same result keys.
It uses the two endpoints plus one evaluation per iteration.

 my $r = brent( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );

=head2 brent_f32

The single-precision twin of L</brent>.
Call: C<brent_f32($f, $a, $b, %opt)>.

=head2 toms748

Finds a root with few calls of your function.
Call: C<toms748($f, $a, $b, %opt)>.
It takes the same inputs as L</bisect> and returns the same result keys.
It uses at most four evaluations per iteration after the first.

 my $r = toms748( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );

=head2 toms748_f32

The single-precision twin of L</toms748>.
Call: C<toms748_f32($f, $a, $b, %opt)>.

=head2 chandrupatla

Finds a root with a good mix of speed and safety.
Call: C<chandrupatla($f, $a, $b, %opt)>.
It takes the same inputs as L</bisect> and returns the same result keys.
It uses the two endpoints plus one evaluation per iteration.

 my $r = chandrupatla( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );

=head2 chandrupatla_f32

The single-precision twin of L</chandrupatla>.
Call: C<chandrupatla_f32($f, $a, $b, %opt)>.

=head2 itp

Finds a root and bounds the work that it needs.
Call: C<itp($f, $a, $b, %opt)>.
It takes the same inputs as L</bisect> and returns the same result keys.
It uses up to two initial evaluations plus one per iteration.

 my $r = itp( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );

=head2 itp_f32

The single-precision twin of L</itp>.
Call: C<itp_f32($f, $a, $b, %opt)>.

=head2 ridders

Finds a root with a smooth, steady search.
Call: C<ridders($f, $a, $b, %opt)>.
It takes the same inputs as L</bisect> and returns the same result keys.
It uses two initial evaluations plus at most two per iteration.

 my $r = ridders( sub { my ($x) = @_; return $x * $x - 2; }, 0, 2 );

=head2 ridders_f32

The single-precision twin of L</ridders>.
Call: C<ridders_f32($f, $a, $b, %opt)>.

=head2 newton

Finds a root when you can also give the slope of the function.
Call: C<newton($f, $a, $b, $x0, %opt)>.
C<$f> returns the list C<($value, $d1)>: the value and the first derivative.
The value must be finite.
A derivative that is not finite makes the solver take a bisection step.
C<$f> must change sign between C<$a> and C<$b>.
C<$x0> is the first guess.
It must be finite and inside the closed interval.
The result keys are the same as for L</bisect>.
A callback that returns too few values, or a value that is not a number, throws an error with a message.

 my $r = newton( sub { my ($x) = @_; return ( $x * $x - 2, 2 * $x ); }, 0, 2, 1 );
 printf "root %.10g, %d iterations, %d calls\n",
     $r->{root}, $r->{iterations}, $r->{evaluations};

 # root 1.414213562, 36 iterations, 38 calls

=head2 newton_f32

The single-precision twin of L</newton>.
Call: C<newton_f32($f, $a, $b, $x0, %opt)>.

=head2 halley

Finds a root when you can give the slope and the slope of the slope.
Call: C<halley($f, $a, $b, $x0, %opt)>.
C<$f> returns the list C<($value, $d1, $d2)>.
The other inputs, the result keys and the errors are the same as for L</newton>.

 my $r = halley( sub { my ($x) = @_; return ( $x * $x - 2, 2 * $x, 2 ); }, 0, 2, 1 );

=head2 halley_f32

The single-precision twin of L</halley>.
Call: C<halley_f32($f, $a, $b, $x0, %opt)>.

=head2 expand_bracket

Looks for an interval with a sign change when you only know a place to start.
It widens the interval about its centre again and again.
Call: C<expand_bracket($f, $a, $b, factor =E<gt> 2, max_steps =E<gt> 60)>.
C<factor> is finite and greater than 1.
The default is 2.
C<max_steps> is a whole number from 0 to 4294967295.
The default is 60.
With 0, only the start interval is checked.
Returns a hash reference with C<lo>, C<hi>, C<f_lo>, C<f_hi> and C<evaluations>.
It makes at most 2 + 2*C<max_steps> evaluations.
It throws C<InvalidInput>, C<NonFiniteValue> or C<NoSignChange>.
It throws C<NoSignChange> when no sign change appears within C<max_steps> steps.

 my $b = expand_bracket( sub { my ($x) = @_; return $x * $x - 2; }, 2, 3,
     factor => 2, max_steps => 10 );
 printf "[%g, %g] after %d calls\n", $b->{lo}, $b->{hi}, $b->{evaluations};

 # [0.5, 4.5] after 6 calls

=head2 expand_bracket_f32

The single-precision twin of L</expand_bracket>.
Call: C<expand_bracket_f32($f, $a, $b, %opt)>.

=head2 solve_system

    my $r = solve_system( sub { my ($x) = @_; return [ ... ] }, \@x0, f_tol => 1e-10 );

Finds x with F(x) = 0 for n equations in n unknowns (n from 1 to 50). The callback gets an
array reference of n numbers and returns an array reference of n residuals, or C<undef> to refuse
the point. Options: C<f_tol>, C<x_tol>, C<max_evals>, C<scale>, C<step>. Returns a hash reference
with C<x>, C<f>, C<stop>, C<residual>, C<condition>, C<iterations>, C<evaluations> and
C<jacobian_evaluations>. Dies with C<InvalidInput> for a bad n, a refused point or a bad option.

=head2 solve_system_f32

Single precision form of C<solve_system>.

=head2 solve_system_with_jacobian

    my $r = solve_system_with_jacobian( $f, $jac, \@x0 );

Like C<solve_system>, with a Jacobian callback that returns n*n numbers row by row.

=head2 solve_system_with_jacobian_f32

Single precision form of C<solve_system_with_jacobian>.

=head2 system_default_options

Returns the default C<f_tol>, C<x_tol> and C<max_evals> as a hash reference.

=head2 system_default_options_f32

Single precision form of C<system_default_options>.

=head2 system_work_len

Returns C<2 n^2 + 11 n> for n from 1 to 50, or 0 for other n.

=head2 default_options

Gives you the standard settings as a new hash reference.
Call: C<default_options()>.
It takes no input and does not fail.
The keys are C<xtol> (2e-12), C<rtol> (4 times the machine epsilon) and C<max_iter> (100).

 my $o = default_options();
 printf "%.10g %.10g %d\n", @{$o}{qw(xtol rtol max_iter)};

 # 2e-12 8.881784197e-16 100

=head2 default_options_f32

The single-precision twin of L</default_options>.
Call: C<default_options_f32()>.
The values are rounded to single precision.
C<rtol> is 4 times the single-precision epsilon.

=head2 count_real_roots

Counts the distinct real roots of a polynomial with whole-number coefficients, exactly.
Call: C<count_real_roots($c)>. C<$c> is an array reference of integers, constant term first, degree 30 at most.
It returns a whole number. It throws C<InvalidInput> for a bad input and C<Overflow> when the exact arithmetic overflows.

 print count_real_roots( [ 1, -3, 0, 1 ] ), "\n";

 # 3

=head2 count_positive_roots

The number of distinct positive real roots. Call: C<count_positive_roots($c)>. Errors as for L</count_real_roots>.

=head2 count_negative_roots

The number of distinct negative real roots. Call: C<count_negative_roots($c)>. Errors as for L</count_real_roots>.

=head2 has_multiple_root

Gives 1 when the polynomial has a multiple root, else 0. Call: C<has_multiple_root($c)>.

=head2 sign_changes

The number of sign changes of the coefficients. Call: C<sign_changes($c)>.

=head2 root_bound

A bound B so that every real root is in [-B, B], in the unit of x. Call: C<root_bound($c)>.

=head2 count_real_roots_rational

Counts the distinct real roots of num/den. Call: C<count_real_roots_rational($num, $den)>.
Both are array references of integers.

=head2 count_real_roots_in

Counts the distinct real roots in the interval (a, b].
Call: C<count_real_roots_in($c, [$a_num, $a_den], [$b_num, $b_den])>.

=head2 count_real_roots_in_rational

Counts the distinct real roots of num/den in (a, b].
Call: C<count_real_roots_in_rational($num, $den, [$a_num, $a_den], [$b_num, $b_den])>.

=head2 isolate_real_roots

Gives one interval (lo, hi] for each distinct real root, in increasing order.
Call: C<isolate_real_roots($c)>. It returns an array reference of C<[lo, hi]> pairs.

=head2 refine_real_roots

Refines the intervals of C<isolate_real_roots> to a relative tolerance.
Call: C<refine_real_roots($c, $intervals, $tolerance)>.
It returns an array reference of hash references with the keys C<root> and C<width>.

=head2 real_roots

Finds all distinct real roots in increasing order. Call: C<real_roots($c)>.
It returns an array reference of hash references with the keys C<root> and C<width>.

 printf "%.9f\n", real_roots( [ 1, -3, 0, 1 ] )->[0]{root};

 # -1.879385242

=head2 quadratic_roots

Finds both roots of C<a*x^2 + b*x + c>, real or complex.
Call: C<quadratic_roots($a, $b, $c)>.
The inputs are finite numbers.
C<$a> must not be 0.
It returns an array reference of two C<[re, im]> pairs.
It throws C<InvalidInput> with a C<reason> for a zero leading coefficient or a non-finite input.

 my $r = quadratic_roots( 1, 0, 1 );    # roots i and -i

=head2 quadratic_roots_f32

The single-precision twin of L</quadratic_roots>.

=head2 cubic_roots

Finds the three roots of C<a*x^3 + b*x^2 + c*x + d>, real or complex.
Call: C<cubic_roots($a, $b, $c, $d)>.
It returns an array reference of three C<[re, im]> pairs.
Errors are as for L</quadratic_roots>.

=head2 cubic_roots_f32

The single-precision twin of L</cubic_roots>.

=head2 polynomial_roots

Finds all roots of a polynomial of any degree, real and complex.
Call: C<polynomial_roots($coefficients, $max_iter)>.
C<$coefficients> is an array reference with the constant term first.
It needs at least two values, all finite, and the last must not be 0.
C<$max_iter> is optional (default 100).
It returns an array reference of C<[re, im]> pairs, one for each degree.
It throws C<InvalidInput> for bad input and C<IterationLimit> when the iteration does not converge.

 my $r = polynomial_roots( [ 1, -3, 2 ] );    # roots 1 and 2

=head2 polynomial_roots_f32

The single-precision twin of L</polynomial_roots>.

=head2 polynomial_root_errors

Gives a bound for the distance from each given root to the nearest true root.
Call: C<polynomial_root_errors($coefficients, $roots)>.
C<$roots> is the result of L</polynomial_roots>.
It needs one root for each degree.
It returns an array reference of numbers.

=head2 polynomial_root_errors_f32

The single-precision twin of L</polynomial_root_errors>.

=head2 polynomial_roots_work_len

Gives the number of scratch values that the C library needs for a polynomial of a given degree.
Call: C<polynomial_roots_work_len($degree)>.
It returns a whole number.

=head1 ERRORS

Every error from a solver is an object.
Catch it with C<eval>, save C<$@> at once, and test its class with C<isa>.
All classes are below C<Math::RiceMath::Roots::Error>.
Native errors have the methods C<status>, C<status_name> and C<message>.
The text of the error object is its C<message>.

=over 4

=item C<Math::RiceMath::Roots::Error::NoSignChange>

Fields: C<lo>, C<hi>, C<f_lo>, C<f_hi>.
Thrown when C<f(a)> and C<f(b)> have the same sign and neither is 0.
C<expand_bracket> throws it when it finds no sign change.

=item C<Math::RiceMath::Roots::Error::NonFiniteValue>

Fields: C<x>, C<value>.
Thrown when your function returns NaN or infinity at C<x>.

=item C<Math::RiceMath::Roots::Error::InvalidInput>

Field: C<reason>.
Thrown when an end, C<$x0> or C<factor> is not valid, or an option is not valid.

=item C<Math::RiceMath::Roots::Error::IterationLimit>

Fields: C<best>, C<lo>, C<hi>, C<iterations>, C<evaluations>.
Thrown when the search uses C<max_iter> rounds before it meets the tolerance.
C<best> is only the best estimate so far. It is not a result.

=item C<Math::RiceMath::Roots::Error::Overflow>

Thrown by the root count functions when the exact integer arithmetic overflows (status 8).
A count is never wrong; it is a number or this error.

=item C<Math::RiceMath::Roots::Error::LibraryNotFound>

Method: C<message>.
Thrown when the module loads and the library file is missing.
Install the C library, or set C<RICEMATH_ROOTS_LIB>.

=back

A C<die> in your callback reaches you with its own string or object.
The module saves it, makes the library stop, and throws it after the call.
An unknown option name throws an error with a message.

=head1 NUMBER TYPES AND ACCURACY

Perl numbers are double precision.
The functions without a suffix use double precision (about 15 decimal digits).
The C<_f32> twins use single precision (about 7 decimal digits).
Their results are Perl numbers.
Counts cross to the C library as unsigned 32-bit integers.
Keep C<max_iter> and C<max_steps> from 0 to 4294967295.
C<stop> is a string: C<exact_zero>, C<tolerance> or C<no_progress>.
C<no_progress> means that the two ends of the interval are neighbouring floating-point numbers.

The tests compare the Perl results with the Rust results in every bit.
They check all solvers, in double and in single precision.
The difference is 0 bits.
This is test coverage.
It is not a promise for all inputs.

=head1 SEE ALSO

L<Math::RiceMath>,
L<Math::RiceMath::Roots::Error>,
L<https://github.com/ricemath/ricemath-roots/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-roots/issues>.
Read this documentation at L<https://metacpan.org/pod/Math::RiceMath::Roots>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice.
This library is licensed under MIT OR Apache-2.0.
See L<https://justanyone.com>.

=cut
