package Math::RiceMath::Conv::FFI;

use 5.020;
use strict;
use warnings;
use Cwd                         qw(abs_path);
use File::Spec                  ();
use Math::RiceMath::Conv::Error ();

our $VERSION = 'v0.1.2';

# Record layouts of the C header, built on first use (FFI::Platypus may be absent).

sub _define_records {
    require FFI::Platypus::Record;
    {

        package Math::RiceMath::Conv::FFI::Detail;    ## no critic (Modules::ProhibitMultiplePackages) -- Internal records share the loader file.
        FFI::Platypus::Record::record_layout_1(
            sint32        => 'code',
            uint32        => 'set',
            uint64        => 'expected',
            uint64        => 'found',
            uint64        => 'index',
            double        => 'expected_value',
            double        => 'found_value',
            'string(32)'  => 'field',
            'string(128)' => 'reason',
        );
    }
    {

        package Math::RiceMath::Conv::FFI::Complex;    ## no critic (Modules::ProhibitMultiplePackages) -- Internal records share the loader file.
        FFI::Platypus::Record::record_layout_1( double => 're', double => 'im' );
    }
    {

        package Math::RiceMath::Conv::FFI::ComplexF32;    ## no critic (Modules::ProhibitMultiplePackages) -- Internal records share the loader file.
        FFI::Platypus::Record::record_layout_1( float => 're', float => 'im' );
    }
    return 1;
}
my $platypus;

my $RELEASES = 'https://github.com/ricemath/ricemath-conv/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_conv_capi.dll libricemath_conv_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_conv_capi.dylib')                      if $os eq 'darwin';
    return ('libricemath_conv_capi.so');
}

sub _first_in_dirs {
    my ( $dirs, $names ) = @_;
    for my $dir ( grep { defined && length } @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien_path {
    my ($names) = @_;
    return if !eval { require Alien::RiceMath; 1 };
    my @libs = grep {-f} eval { Alien::RiceMath->dynamic_libs };
    return $libs[0] if @libs;
    my @dirs = eval { Alien::RiceMath->rpath };
    return _first_in_dirs( \@dirs, $names );
}

sub _share_path {
    my ($names) = @_;
    my @dirs = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Conv' ) } @INC;
    return _first_in_dirs( \@dirs, $names );
}

sub _system_path {
    my ($names) = @_;
    my $sep     = $^O eq 'MSWin32' ? q{;}     : q{:};
    my @vars    = $^O eq 'MSWin32' ? qw(PATH) : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my @dirs    = map { split /\Q$sep\E/x, $ENV{$_} // q{} } @vars;
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    my $found = _first_in_dirs( \@dirs, $names );
    return $found if defined $found;
    return if !eval { require FFI::CheckLib; 1 };
    my $lib = eval { FFI::CheckLib::find_lib( lib => 'ricemath_conv_capi' ) };
    return defined $lib && -f $lib ? $lib : undef;
}

sub _repo_path {
    my ($names) = @_;
    my @dirs = File::Spec->splitdir( abs_path(__FILE__) );
    splice @dirs, -6;
    return _first_in_dirs( [ File::Spec->catdir( @dirs, 'target', 'release' ) ], $names );
}

sub library_path {
    my @names = library_names();
    my $env   = $ENV{RICEMATH_CONV_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        return Math::RiceMath::Conv::Error::LibraryNotFound->throw(
            message => "C library not found: RICEMATH_CONV_LIB=$env does not exist; "
                . "prebuilt archives: $RELEASES" );
    }
    for my $finder ( \&_alien_path, \&_share_path, \&_system_path, \&_repo_path ) {
        my $path = $finder->( \@names );
        return $path if defined $path;
    }
    return Math::RiceMath::Conv::Error::LibraryNotFound->throw(
        message => "C library not found: set RICEMATH_CONV_LIB to the path of $names[0]; "
            . "prebuilt archives: $RELEASES" );
}

sub function {
    my ( $c_name, $types ) = @_;
    if ( !$platypus ) {
        require FFI::Platypus;
        FFI::Platypus->VERSION('2.00');
        _define_records();
        $platypus = FFI::Platypus->new( api => 2, lib => library_path() );
        $platypus->type( 'record(Math::RiceMath::Conv::FFI::Detail)*' => 'detail_t' );
    }
    return $platypus->function( $c_name => $types => 'sint32' );
}

1;

__END__

=head1 NAME

Math::RiceMath::Conv::FFI - Internal FFI::Platypus loader of Math::RiceMath::Conv

=head1 DESCRIPTION

Internal loader for L<Math::RiceMath::Conv>. C<RICEMATH_CONV_LIB> selects a library file.
Otherwise, it checks optional C<Alien::RiceMath>, distribution share directories, system paths and C<target/release>.
An absent library throws C<Math::RiceMath::Conv::Error::LibraryNotFound>. L<FFI::Platypus> 2.00 or newer loads it on first use.

=cut
