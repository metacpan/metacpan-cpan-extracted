package Math::RiceMath::Quad::FFI;
use strict;
use warnings;
use FFI::Platypus 2.00;
## no critic (Modules::ProhibitMultiplePackages) -- the assigned file owns all internal C record classes
use File::Basename qw(dirname);
use File::Spec;
use POSIX qw(nan);
use Math::RiceMath::Quad::Error;

package Math::RiceMath::Quad::FFI::Options;
use FFI::Platypus::Record;
record_layout_1(qw(double epsabs double epsrel uint32 max_evaluations));

package Math::RiceMath::Quad::FFI::Integral;
use FFI::Platypus::Record;
record_layout_1(qw(double value double abserr uint32 evaluations uint32 steps sint32 status));

package Math::RiceMath::Quad::FFI::Rule;
use FFI::Platypus::Record;
record_layout_1(qw(double result double abserr double resabs double resasc uint32 evaluations));

package Math::RiceMath::Quad::FFI::Extrapolation;
use FFI::Platypus::Record;
record_layout_1(qw(double value double abserr));

package Math::RiceMath::Quad::FFI::Options32;
use FFI::Platypus::Record;
record_layout_1(qw(float epsabs float epsrel uint32 max_evaluations));

package Math::RiceMath::Quad::FFI::Integral32;
use FFI::Platypus::Record;
record_layout_1(qw(float value float abserr uint32 evaluations uint32 steps sint32 status));

package Math::RiceMath::Quad::FFI::Rule32;
use FFI::Platypus::Record;
record_layout_1(qw(float result float abserr float resabs float resasc uint32 evaluations));

package Math::RiceMath::Quad::FFI::Extrapolation32;
use FFI::Platypus::Record;
record_layout_1(qw(float value float abserr));

package Math::RiceMath::Quad::FFI::Detail;
use FFI::Platypus::Record;
record_layout_1(
    qw(sint32 code uint32 set uint64 expected uint64 found uint64 index double expected_value double found_value string(32) field string(128) reason)
);

package Math::RiceMath::Quad::FFI;
my $ffi;
my $RELEASES = 'https://github.com/ricemath/ricemath-quad/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_quad_capi.dll libricemath_quad_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_quad_capi.dylib')                      if $os eq 'darwin';
    return ('libricemath_quad_capi.so');
}

sub first_in_dirs {
    my ( $names, @dirs ) = @_;
    for my $dir ( grep { defined && length } @dirs ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub from_alien {
    my $found = eval {
        require Alien::RiceMath;
        my @dirs = Alien::RiceMath->dynamic_libs;
        $dirs[0];
    };
    return $found && -f $found ? $found : undef;
}

sub from_checklib {
    my $found = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_quad_capi' );
    };
    return $found && -f $found ? $found : undef;
}

sub search_path {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/msx, $ENV{$_} // q{} } qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @dirs, split /\Q$sep\E/msx, $ENV{PATH} // q{} if $os eq 'MSWin32';
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub find_library {
    my ($os) = @_;
    $os //= $^O;
    my @names = library_names($os);
    my $root  = dirname( dirname(__FILE__) );
    $root = dirname($root) for 1 .. 4;
    my $repo = first_in_dirs( \@names, File::Spec->catdir( $root, qw(target release) ) );
    my $env  = $ENV{RICEMATH_QUAD_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        Math::RiceMath::Quad::Error::LibraryNotFound->throw(
            {   reason => "Cannot load RICEMATH_QUAD_LIB ($env): no such file; repository library "
                    . "(target/release/$names[0]); prebuilt archives: $RELEASES"
            }
        );
    }
    my $found = from_alien()
        // first_in_dirs( \@names,
        map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Quad) ) } @INC )
        // from_checklib() // first_in_dirs( \@names, search_path($os) ) // $repo;
    return $found if defined $found;
    Math::RiceMath::Quad::Error::LibraryNotFound->throw(
        {         reason => "Cannot find $names[0]; set RICEMATH_QUAD_LIB to the file; "
                . "repository library (target/release/$names[0]) is missing; "
                . "prebuilt archives: $RELEASES"
        }
    );
    return;
}

sub library {
    return $ffi if $ffi;
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib( find_library() );
    $ffi = $loaded;
    return $ffi;
}

sub new_record {
    my ( $name, $small ) = @_;
    my $class = __PACKAGE__ . '::' . $name . ( $small ? '32' : q{} );
    return $class->new;
}

sub options_record {
    my ( $lib, $small, $opts ) = @_;
    my $v = new_record( 'Options', $small );
    $lib->function( 'rm_quad_options_default' . ( $small ? '_f32' : q{} ),
        [ 'record(' . ref($v) . ')*' ], 'sint32' )->call($v);
    $opts //= {};
    $v->$_( $opts->{$_} ) for keys %{$opts};
    return $v;
}

sub callback {
    my ( $lib, $f, $state ) = @_;
    return if !defined $f;
    return $lib->closure(
        sub {
            return nan(0) if $state->[0];
            my $r;
            my $ok = eval { $r = $f->( $_[0] ); 1 };
            if ( !$ok ) { @{$state} = ( 1, $@ ); return nan(0); }
            return $r;
        }
    );
}

sub invoke {
    my ( $cname, $names, $kind, $small, @values ) = @_;
    my %bad = (
        qw(status 3 kind 3 kind_name invalid_input),
        field  => q{},
        reason => 'x and y lengths differ'
    );
    Math::RiceMath::Quad::Error::InvalidInput->throw( \%bad )
        if $cname =~ m{trapezoid_x}msx && @{ $values[0] } != @{ $values[1] };
    my $lib  = library();
    my $real = $small ? 'float' : 'double';
    my ( @types, @args );
    my $state = [];
    my %values;
    @values{ @{$names} } = @values;

    for my $name ( @{$names} ) {
        my $v = $values{$name};
        if ( $name eq 'f' ) {
            $v = callback( $lib, $v, $state );
            push @types, "($real,opaque)->$real", 'opaque';
            push @args,  $v,                      undef;
            next;
        }
        $v = options_record( $lib, $small, $v ) if $name eq 'options';
        my %types = ( map { ( $_ => 'uint32' ) } qw(n pair work) );
        @types{qw(x y points)} = ("${real}[]") x 3;
        push @types, $name eq 'options' ? 'record(' . ref($v) . ')*' : $types{$name} // $real;
        push @args,  $v;
        if ( $name eq 'points' || $name eq 'y' ) {
            push @types, 'size_t';
            push @args,  scalar @{$v};
        }
    }
    my $out    = $kind eq 'Scalar' ? 0 : new_record( $kind, $small );
    my $detail = Math::RiceMath::Quad::FFI::Detail->new;
    push @types, $kind eq 'Scalar' ? "$real*" : 'record(' . ref($out) . ')*',
        'record(Math::RiceMath::Quad::FFI::Detail)*';
    push @args, $kind eq 'Scalar' ? \$out : $out, $detail;
    my $code = $lib->function( $cname, \@types, 'sint32' )->call(@args);
    die $state->[1]                                                  if $state->[0];         ## no critic (ErrorHandling::RequireCarping) -- preserve the callback exception
    Math::RiceMath::Quad::Error->from_detail( $code, $detail, $lib ) if $code;
    return $out                                                      if $kind eq 'Scalar';
    my @fields
        = $kind eq 'Rule'
        ? qw(result abserr resabs resasc evaluations)
        : qw(value abserr evaluations steps status);
    return { map { $_ => $out->$_ } @fields };
}
1;
__END__
=head1 NAME

Math::RiceMath::Quad::FFI - Internal caller-owned C records and invocation

Loads RICEMATH_QUAD_LIB or the repository release library. Calls own their records.

=cut
