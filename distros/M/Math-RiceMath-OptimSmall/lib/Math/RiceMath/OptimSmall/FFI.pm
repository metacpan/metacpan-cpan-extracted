package Math::RiceMath::OptimSmall::FFI;
use 5.020;
use strict;
use warnings;
## no critic (Modules::ProhibitMultiplePackages) -- C records need separate layout classes.
my %schemas = (
    Options =>
        't:xtol_abs t:xtol_rel t:ftol_abs t:ftol_rel t:gtol uint32:max_iter uint32:max_evals',
    Scalar  => 't:x t:value t:lo t:hi uint32:iterations uint32:evaluations sint32:stop',
    Bracket => 't:a t:b t:c t:fa t:fb t:fc uint32:evaluations',
    Minimum => 't:value uint32:iterations uint32:evaluations uint32:jacobians sint32:stop',
    Detail  =>
        'sint32:code uint32:set uint64:expected uint64:found uint64:index double:expected_value double:found_value string(32):field string(128):reason',
);

sub layout {
    my ( $name, $single ) = @_;
    my $type   = $single ? 'float' : 'double';
    my $schema = $schemas{$name};
    $schema =~ s/\bt:/$type:/gxms;
    return split /[:\s]+/xms, $schema;
}

# Each record class applies its own layout; record_layout_1 reads the calling package.
package Math::RiceMath::OptimSmall::FFI::Options;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Options', 0 ) );
}

package Math::RiceMath::OptimSmall::FFI::Scalar;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Scalar', 0 ) );
}

package Math::RiceMath::OptimSmall::FFI::Bracket;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Bracket', 0 ) );
}

package Math::RiceMath::OptimSmall::FFI::Detail;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Detail', 0 ) );
}

package Math::RiceMath::OptimSmall::FFI::OptionsF32;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Options', 1 ) );
}

package Math::RiceMath::OptimSmall::FFI::ScalarF32;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Scalar', 1 ) );
}

package Math::RiceMath::OptimSmall::FFI::BracketF32;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Bracket', 1 ) );
}

package Math::RiceMath::OptimSmall::FFI::Minimum;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Minimum', 0 ) );
}

package Math::RiceMath::OptimSmall::FFI::MinimumF32;

sub define {
    FFI::Platypus::Record->import;
    return record_layout_1( Math::RiceMath::OptimSmall::FFI::layout( 'Minimum', 1 ) );
}

package Math::RiceMath::OptimSmall::FFI;
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::OptimSmall::Error;
use Carp    qw(croak);
use English qw(-no_match_vars);
my $ffi;
my $platypus_ready;
my %fields = (
    Scalar  => [qw(x value lo hi iterations evaluations stop)],
    Bracket => [qw(a b c fa fb fc evaluations)],
    Minimum => [qw(value iterations evaluations jacobians stop)],
);

# FFI::Platypus is loaded on first use, so that the file compiles without it.
# The record layouts are defined once, even when library() is called again after an error.
sub load_platypus {
    return if $platypus_ready;
    require FFI::Platypus;
    require FFI::Platypus::Buffer;
    require FFI::Platypus::Memory;
    require FFI::Platypus::Record;
    FFI::Platypus::Buffer->import('scalar_to_pointer');
    FFI::Platypus::Memory->import('memcpy');
    for my $class (
        qw(Options Scalar Bracket Detail Minimum OptionsF32 ScalarF32 BracketF32 MinimumF32))
    {
        my $define = __PACKAGE__ . "::${class}::define";
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- call the record definer by name.
        &{$define}();
    }
    $platypus_ready = 1;
    return;
}

my $release_url = 'https://github.com/ricemath/ricemath-optim-small/releases';

# Platform file names for the shared C library, best name first.
sub library_names {
    my ($os) = @_;
    $os //= $OSNAME;
    return ( 'ricemath_optim_small_capi.dll', 'libricemath_optim_small_capi.dll' )
        if $os eq 'MSWin32';
    return ('libricemath_optim_small_capi.dylib') if $os eq 'darwin';
    return ('libricemath_optim_small_capi.so');
}

# Directories from a path-list variable; the separator depends on the platform.
sub env_dirs {
    my ( $value, $os ) = @_;
    return () if !defined $value || $value eq q{};
    my $separator = ( $os // $OSNAME ) eq 'MSWin32' ? q{;} : q{:};
    return grep {length} split /\Q$separator\E/xms, $value;
}

sub first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub alien_path {
    my @found = eval {
        require Alien::RiceMath;
        Alien::RiceMath->dynamic_libs;
    };
    my ($alien) = grep {-f} @found;
    return $alien;
}

sub checklib_path {
    my $check = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_optim_small_capi' );
    };
    return $check if defined $check && -f $check;
    return;
}

# Resolve the library path in a fixed order; die with LibraryNotFound when none exists.
sub find_library {
    my ($os) = @_;
    $os //= $OSNAME;
    my @names = library_names($os);
    my $root  = dirname( dirname( dirname( dirname( dirname( dirname(__FILE__) ) ) ) ) );
    my $fallback
        = File::Spec->rel2abs( File::Spec->catfile( $root, 'target', 'release', $names[-1] ) );
    my $explicit = $ENV{RICEMATH_OPTIMSMALL_LIB};
    my $variable = 'RICEMATH_OPTIMSMALL_LIB';
    if ( !defined $explicit || $explicit eq q{} ) {
        $explicit = $ENV{RICEMATH_OPTIM_SMALL_LIB};
        $variable = 'RICEMATH_OPTIM_SMALL_LIB';
    }
    my $names_text = join q{ or }, @names;
    my $hint       = "set RICEMATH_OPTIMSMALL_LIB to the full path of $names_text; "
        . "prebuilt archives are at $release_url";
    if ( defined $explicit && $explicit ne q{} ) {
        return $explicit if -f $explicit;
        Math::RiceMath::OptimSmall::Error->missing(
            "C library not found: $variable ($explicit); repository default ($fallback); $hint");
    }
    my @share
        = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-OptimSmall' ) }
        @INC;
    my @system
        = ( env_dirs( $ENV{LD_LIBRARY_PATH}, $os ), env_dirs( $ENV{DYLD_LIBRARY_PATH}, $os ) );
    push @system, env_dirs( $ENV{PATH}, $os ) if $os eq 'MSWin32';
    push @system, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    my $path = alien_path() // first_in( \@share, \@names ) // checklib_path()
        // first_in( \@system, \@names ) // ( -f $fallback ? $fallback : undef );
    return $path if defined $path;
    Math::RiceMath::OptimSmall::Error->missing(
        "C library not found: RICEMATH_OPTIMSMALL_LIB is not set; searched share dir, system paths and repository default ($fallback); $hint"
    );
    return;
}

sub library {
    return $ffi if $ffi;
    load_platypus();
    my $path   = find_library();
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib($path);
    return $ffi = $loaded;
}

sub record_class {
    my ( $name, $single ) = @_;
    return __PACKAGE__ . q{::} . $name . ( $single ? 'F32' : q{} );
}

sub callback {
    my ( $token,  $function, $state ) = @_;
    my ( $native, $t,        $pack )  = @{$state}{qw(native t pack)};
    return $native->closure(
        sub {
            my ( $ptr, $n, $out, $len ) = @_;
            my $r      = [ ( 0 + 'NaN' ) x ( $len // 0 ) ];
            my $answer = 0 + 'NaN';
            if ( !$state->{failed} ) {
                my $ok = eval {
                    my $input
                        = $token eq '1'
                        ? $ptr
                        : $native->cast( 'opaque', "$t\[$n\]", $ptr );
                    $answer = $token eq '3' ? $function->( $input, $r ) : $function->($input);
                    @{$r} = map { defined $r->[$_] ? 0 + $r->[$_] : 0 + 'NaN' }
                        0 .. ( $len // 0 ) - 1;
                    $answer = 0 + $answer if $token ne '3';
                    1;
                };
                if ( !$ok ) { $state->{exception} = $EVAL_ERROR; $state->{failed} = 1; }
            }
            if ( $token eq '3' ) {
                $r = [ ( 0 + 'NaN' ) x $len ] if $state->{failed};
                my $bytes = pack $pack, @{$r};
                memcpy( $out, scalar_to_pointer($bytes), length $bytes );
            }
            return $state->{failed} ? 0 + 'NaN' : $answer;
        }
    );
}

sub argument {
    my ( $token, $state ) = @_;
    my ( $values, $single, $detail, $t, $native ) = @{$state}{qw(values single detail t native)};
    if ( $token =~ /\A([123])(?::([a-z]+))?\z/xms ) {
        my ( $kind, $key ) = ( $1, $2 // 'f' );
        my %signature = (
            1 => "($t,opaque)->$t",
            2 => "(opaque,size_t,opaque)->$t",
            3 => '(opaque,size_t,opaque,size_t,opaque)->void'
        );
        return ( $signature{$kind}, callback( $kind, $values->{$key}, $state ) );
    }
    if ( $token eq 'options' ) {
        my $class   = record_class( 'Options', $single );
        my $options = $class->new;
        $native->function( 'rm_optimsmall_options_default' . ( $single ? '_f32' : q{} ),
            [ "record($class)*", 'record(Math::RiceMath::OptimSmall::FFI::Detail)*' ], 'sint32' )
            ->call( $options, $detail );
        for my $field ( keys %{ $values->{options} // {} } ) {
            $options->$field( $values->{options}{$field} );
        }
        return ( "record($class)*", $options );
    }
    return ( 'record(' . ref( $state->{output} ) . ')*', $state->{output} ) if $token eq 'res';
    if ( $token =~ /\A([+#])([a-z0-9_]+)\z/xms ) {
        my ( $mode, $key ) = ( $1, $2 );
        my $array = $values->{$key};
        return ( 'size_t', scalar @{$array} ) if $mode eq '#';
        return ( "$t\[\]", @{$array} ? $array : [0] );
    }
    return ( "$t*",     \$state->{val} )   if $token eq 'val';
    return ( 'uint32*', \$state->{evals} ) if $token eq 'evals';
    return ( 'opaque',  undef )            if $token eq 'ctx';
    return ( 'uint32',  $values->{loss} )  if $token eq 'loss';
    return ( $token =~ /\A[mn]\z/xms ? 'size_t' : $t, $values->{$token} );
}

sub invoke {
    my ( $row, $single, @values ) = @_;
    my ( $name, $params, $layout, $result ) = @{$row};
    my @names = split /\s+/xms, $params;
    push @values, undef if @values == @names - 1 && $names[-1] eq 'options';
    croak "$name expects $params" if @values != @names;
    my %values;
    @values{@names} = @values;
    my $state = {};
    @{$state}{qw(values single native detail t pack val evals)} = (
        \%values, $single, library(),
        Math::RiceMath::OptimSmall::FFI::Detail->new,
        $single ? 'float' : 'double',
        $single ? 'f*'    : 'd*',
        0, 0
    );
    my $output = $fields{$result} ? record_class( $result, $single )->new : undef;
    $state->{output} = $output;
    my ( @types, @args );

    for my $token ( split /\s+/xms, $layout ) {
        my ( $type, $value ) = argument( $token, $state );
        push @types, $type;
        push @args,  $value;
    }
    return $state->{native}->function( "rm_optimsmall_$name", \@types, 'size_t' )->call(@args)
        if $result eq 'size';
    my $status = $state->{native}->function( 'rm_optimsmall_' . $name . ( $single ? '_f32' : q{} ),
        [ @types, 'record(Math::RiceMath::OptimSmall::FFI::Detail)*' ], 'sint32' )
        ->call( @args, $state->{detail} );
    die $state->{exception}                                               if $state->{failed};    ## no critic (ErrorHandling::RequireCarping) -- Rethrow the saved callback exception unchanged.
    Math::RiceMath::OptimSmall::Error->throw( $status, $state->{detail} ) if $status;
    return {
        ( $result eq 'Minimum' ? ( x => $values{x} ) : () ),
        map { $_ => $output->$_ } @{ $fields{$result} }
        }
        if $output;
    return { value => $state->{val}, evaluations => $state->{evals} } if $result eq 'derivative';
    return $state->{val}                                              if $result eq 'value';
    return $state->{evals}                                            if $result eq 'count';
    return;
}
1;
__END__
=head1 NAME

Math::RiceMath::OptimSmall::FFI - Internal C library loader, records and call marshalling

=head1 DESCRIPTION

Loads RICEMATH_OPTIM_SMALL_LIB, or the repository target/release shared library. Every invocation owns its records, buffers and callback exception state.

=cut
