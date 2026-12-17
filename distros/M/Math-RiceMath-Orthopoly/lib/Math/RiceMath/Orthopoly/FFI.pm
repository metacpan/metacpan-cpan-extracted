package Math::RiceMath::Orthopoly::FFI;
use strict;
use warnings;
use FFI::Platypus 2.00;
use File::Basename                   qw(dirname);
use File::Spec                       ();
use Math::RiceMath::Orthopoly::Error ();

my $releases = 'https://github.com/ricemath/ricemath-orthopoly/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_orthopoly_capi.dll libricemath_orthopoly_capi.dll) if $os eq 'MSWin32';
    return 'libricemath_orthopoly_capi.dylib'                             if $os eq 'darwin';
    return 'libricemath_orthopoly_capi.so';
}

sub _first_file {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if !defined $dir || $dir eq q{};
        for my $name ( @{$names} ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

sub _optional {
    my ( $module, $code ) = @_;
    my $found = eval {
        ( my $file = "$module.pm" ) =~ s{::}{/}gxms;
        require $file;
        $code->();
    };
    return $found;
}

sub _alien {
    return _optional(
        'Alien::RiceMath',
        sub {
            my @files = Alien::RiceMath->dynamic_libs;
            return ( grep { defined $_ && -f $_ } @files )[0];
        }
    );
}

sub _checklib {
    my ($names) = @_;
    for my $name ( @{$names} ) {
        ( my $bare = $name ) =~ s{\A lib | \.(?:so|dylib|dll) \z}{}gxms;
        my $path = _optional( 'FFI::CheckLib', sub { FFI::CheckLib::find_lib( lib => $bare ) } );
        return $path if $path && -f $path;
    }
    return;
}

sub _search_dirs {
    my $sep  = $^O eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/xms, $ENV{$_} // q{} } qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @dirs, split /\Q$sep\E/xms, $ENV{PATH} // q{} if $^O eq 'MSWin32';
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub find_library {
    my $names = [ library_names() ];
    my $over  = $ENV{RICEMATH_ORTHOPOLY_LIB};
    if ( defined $over && $over ne q{} ) {
        return $over if -f $over;
        Math::RiceMath::Orthopoly::Error->throw(
            status  => 10,
            message => "LibraryNotFound: RICEMATH_ORTHOPOLY_LIB=$over does not exist; "
                . "get a prebuilt archive at $releases"
        );
    }
    my $path = _alien();
    return $path if $path && -f $path;
    $path = _first_file(
        [   map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Orthopoly' ) }
                @INC
        ],
        $names
    );
    return $path if $path;
    $path = _checklib($names) // _first_file( [ _search_dirs() ], $names );
    return $path if $path;
    my $root = dirname(__FILE__);
    $root = dirname($root) for 1 .. 5;
    $path = _first_file( [ File::Spec->catdir( $root, 'target', 'release' ) ], $names );
    return $path if $path;
    return Math::RiceMath::Orthopoly::Error->throw(
        status  => 10,
        message => 'LibraryNotFound: no native library '
            . join( q{ or }, @{$names} )
            . ". Set RICEMATH_ORTHOPOLY_LIB to its path or get a prebuilt archive at $releases"
    );
}

sub load {
    my $path = find_library();
    my $ffi  = FFI::Platypus->new( api => 2 );
    if ( !eval { $ffi->lib($path); $ffi->find_symbol('rm_orthopoly_version') } ) {
        Math::RiceMath::Orthopoly::Error->throw(
            status  => 10,
            message =>
                "LibraryNotFound: cannot load $path; set RICEMATH_ORTHOPOLY_LIB or get a prebuilt archive at $releases"
        );
    }
    $ffi->type( 'record(Math::RiceMath::Orthopoly::FFI::Detail)' => 'detail' );
    return $ffi;
}
{
    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the sole ABI record beside its internal loader.
    package Math::RiceMath::Orthopoly::FFI::Detail;
    use FFI::Platypus::Record;
    record_layout_1(qw(uint64 value uint64 limit sint32 status string(20) name string(64) reason));
}
1;
__END__
=head1 NAME

Math::RiceMath::Orthopoly::FFI - internal loader and ABI record

=head1 DESCRIPTION

Finds the native library in this order: RICEMATH_ORTHOPOLY_LIB, Alien::RiceMath, the share directory, FFI::CheckLib and system directories, then the repository release directory.
The record matches rm_orthopoly_error (20-byte name, 64-byte reason).

=head1 LICENSE

MIT OR Apache-2.0

=cut
