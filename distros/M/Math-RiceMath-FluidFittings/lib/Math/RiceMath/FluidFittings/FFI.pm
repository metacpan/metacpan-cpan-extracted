package Math::RiceMath::FluidFittings::FFI;
use strict;
use warnings;
{

    package Math::RiceMath::FluidFittings::FFI::Detail;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the private ABI buffer with its loader.
    use strict;
    use warnings;
    my $size   = 208;
    my @layout = (
        [ code           => 0,  'l<' ],
        [ set            => 4,  'L<' ],
        [ expected       => 8,  'Q<' ],
        [ found          => 16, 'Q<' ],
        [ index          => 24, 'Q<' ],
        [ expected_value => 32, 'd<' ],
        [ found_value    => 40, 'd<' ],
    );
    for my $row (@layout) {
        my ( $name, $offset, $template ) = @{$row};
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the field readers and writers.
        *{$name} = sub {
            my ( $self, @value ) = @_;
            if (@value) {
                substr(
                    ${$self}, $offset,
                    length pack( $template, 0 ),
                    pack( $template, $value[0] )
                );
                return $value[0];
            }
            return unpack $template, substr ${$self}, $offset;
        };
    }
    for my $row ( [ field => 48, 32 ], [ reason => 80, 128 ] ) {
        my ( $name, $offset, $length ) = @{$row};
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the text readers.
        *{$name} = sub { my ($self) = @_; return unpack q{Z*}, substr ${$self}, $offset, $length };
    }
    sub new { my ($class) = @_; my $buffer = "\0" x $size; return bless \$buffer, $class }
    sub size { my ($self) = @_; return length ${$self} }

    sub pointer {
        my ($self) = @_;
        require FFI::Platypus::Buffer;
        return ( FFI::Platypus::Buffer::scalar_to_buffer( ${$self} ) )[0];
    }

}
use File::Basename                       qw(dirname);
use File::Spec                           ();
use Math::RiceMath::FluidFittings::Error ();

my $root = File::Spec->rel2abs( dirname(__FILE__) );
$root = dirname($root) for 1 .. 5;
my $ffi;

my $release_url = 'https://github.com/ricemath/ricemath-fluid-fittings/releases';

sub library_names {
    return ( 'ricemath_fluid_fittings_capi.dll', 'libricemath_fluid_fittings_capi.dll' )
        if $^O eq 'MSWin32';
    return ('libricemath_fluid_fittings_capi.dylib') if $^O eq 'darwin';
    return ('libricemath_fluid_fittings_capi.so');
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if !defined $dir || $dir eq q{};
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _env_dirs {
    my ($name) = @_;
    my $value = $ENV{$name};
    return () if !defined $value;
    my $separator = $^O eq 'MSWin32' ? q{;} : q{:};
    return split /\Q$separator\E/xms, $value;
}

sub _alien_path {
    my ($names) = @_;
    my $path = eval {
        require Alien::RiceMath;
        my @libs = Alien::RiceMath->dynamic_libs;
        $libs[0];
    };
    return $path if defined $path && -f $path;
    return;
}

sub _checklib_path {
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_fluid_fittings_capi' );
    };
    return defined $path && -f $path ? $path : undef;
}

sub library {
    my ($class)  = @_;
    my @names    = $class->library_names;
    my $fallback = File::Spec->catfile( $root, 'target', 'release', $names[0] );
    my ($variable)
        = grep { defined $ENV{$_} && $ENV{$_} ne q{} }
        qw(RICEMATH_FLUIDFITTINGS_LIB RICEMATH_FLUID_FITTINGS_LIB);
    if ( defined $variable ) {
        my $explicit = $ENV{$variable};
        return $explicit if -f $explicit;
        Math::RiceMath::FluidFittings::Error::LibraryNotFound->throw(
            "C library not found: $variable=$explicit; file name $names[0]; see $release_url");
    }
    my $share
        = [ map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-FluidFittings' ) }
            @INC ];
    my $system = [
        _env_dirs('LD_LIBRARY_PATH'),
        _env_dirs('DYLD_LIBRARY_PATH'),
        ( $^O eq 'MSWin32' ? _env_dirs('PATH') : () ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib),
    ];
    my $found = _alien_path( \@names ) // _first_in( $share, \@names ) // _checklib_path()
        // _first_in( $system,                                              \@names )
        // _first_in( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $found if defined $found;
    Math::RiceMath::FluidFittings::Error::LibraryNotFound->throw(
        "C library not found: set RICEMATH_FLUIDFITTINGS_LIB to $names[0]; fallback=$fallback; prebuilt archives: $release_url"
    );
    return;
}

# Zero based positions of the arguments that the C library takes as sint32.
my %integer_at = (
    rm_fluidfittings_orifice_coefficient   => [3],
    rm_fluidfittings_mass_flow             => [0],
    rm_fluidfittings_differential_pressure => [0],
);

sub function {
    my ( $class, $name, $type, $count ) = @_;
    my ($base) = $name =~ m{\A (.+?) (?: _f32 )? \z}xms;
    my %int = map { $_ => 1 } @{ $integer_at{$base} // [] };
    if ( !$ffi ) {
        require FFI::Platypus;
        my $loaded = FFI::Platypus->new( api => 2 );
        $loaded->lib( $class->library );
        $ffi = $loaded;
    }
    my @types = map { $int{$_} ? 'sint32' : $type } 0 .. $count - 1;
    return $ffi->function( $name, [ @types, "$type*", 'opaque' ], 'sint32' );
}
1;
__END__
=head1 NAME

Math::RiceMath::FluidFittings::FFI - internal C loader and ABI record

=head1 DESCRIPTION

Uses C<RICEMATH_FLUIDFITTINGS_LIB> (or the old C<RICEMATH_FLUID_FITTINGS_LIB>) when set. Otherwise it searches Alien::RiceMath, the share directory, FFI::CheckLib, system paths and the repository release
library. Each call owns a detail buffer matching the 208-byte C header layout.
The current header has scalar outputs and no result structs.

=cut
