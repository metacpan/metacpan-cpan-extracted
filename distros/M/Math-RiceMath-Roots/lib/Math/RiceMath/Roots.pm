package Math::RiceMath::Roots;
use strict;
use warnings;
our $VERSION = 'v0.1.2';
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
FFI::Platypus::Buffer->import('scalar_to_buffer');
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

package Math::RiceMath::Roots;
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
    newton newton_f32 halley halley_f32 expand_bracket expand_bracket_f32);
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
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Installs the public wrappers.
        *{"$name$suffix"} = sub { return _solve( $suffix, $name, $shape, @_ ); };
    }
}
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

This document describes version v0.1.2.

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
