package Math::RiceMath::Qinfo::FFI;

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Spec     ();
use Math::RiceMath::Qinfo::Error;

our $VERSION = 'v0.2.0';

my $HERE     = dirname( File::Spec->rel2abs(__FILE__) );
my $DETAIL   = 'record(Math::RiceMath::Qinfo::FFI::Detail)*';
my $platypus = undef;

# File names of the C library on this platform, in the order to try.
sub library_filenames {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_qinfo_capi.dll libricemath_qinfo_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_qinfo_capi.dylib')                       if $os eq 'darwin';
    return ('libricemath_qinfo_capi.so');
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( grep { defined $_ && $_ ne q{} } @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien_path {
    my ($names) = @_;
    my %want    = map { $_ => 1 } @{$names};
    my @cands   = eval {
        require Alien::RiceMath;
        my $class = 'Alien::RiceMath';
        my @list
            = $class->can('library_for')
            ? ( $class->library_for('ricemath_qinfo_capi') )
            : $class->dynamic_libs;
        @list;
    };
    for my $file ( grep { defined $_ && $_ ne q{} } @cands ) {
        return $file if $want{ ( File::Spec->splitpath($file) )[2] } && -f $file;
    }
    return;
}

sub _share_path {
    my ($names) = @_;
    my @dirs
        = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Qinfo' ) } @INC;
    return _first_in( \@dirs, $names );
}

sub _system_path {
    my ($names)  = @_;
    my $sep      = $^O eq 'MSWin32' ? q{;} : q{:};
    my $checklib = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_qinfo_capi' );
    };
    return $checklib if defined $checklib && -f $checklib;
    my @dirs;
    for my $var (qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH)) {
        push @dirs, split m{\Q$sep\E}msx, $ENV{$var} // q{};
    }
    push @dirs, split m{\Q$sep\E}msx, $ENV{PATH} // q{} if $^O eq 'MSWin32';
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    return _first_in( \@dirs, $names );
}

# The library: RICEMATH_QINFO_LIB, Alien::RiceMath, the share directory, the system, target/release.
sub library_path {
    my @names = library_filenames();
    my $env   = $ENV{RICEMATH_QINFO_LIB};
    if ( defined $env && $env ne q{} ) {
        return $env if -f $env;
        return Math::RiceMath::Qinfo::Error::LibraryNotFound->throw(
            kind_name => 'library_not_found',
            reason    => "RICEMATH_QINFO_LIB is set to $env and that file does not exist",
        );
    }
    my $found = _alien_path( \@names ) // _share_path( \@names ) // _system_path( \@names );
    return $found if defined $found;
    my @up      = ( File::Spec->updir ) x 5;
    my $release = File::Spec->catdir( $HERE, @up, 'target', 'release' );
    $found = _first_in( [$release], \@names );
    return $found if defined $found;
    my $url = 'https://github.com/ricemath/ricemath-qinfo/releases';
    return Math::RiceMath::Qinfo::Error::LibraryNotFound->throw(
        kind_name => 'library_not_found',
        reason    => "library $names[0] not found: set RICEMATH_QINFO_LIB to its path "
            . "or install a prebuilt archive from $url",
    );
}

sub platypus {
    return $platypus if defined $platypus;
    require FFI::Platypus;
    require FFI::Platypus::Buffer;
    my $path = library_path();
    Math::RiceMath::Qinfo::FFI::Detail->layout;
    my $ffi = FFI::Platypus->new( api => 2 );
    $ffi->lib($path);
    $platypus = $ffi;
    return $ffi;
}

# A function of the C library: the argument types, then the detail record, give a status.
sub function {
    my ( $class, $cname, $types ) = @_;
    my @all = ( @{$types}, $DETAIL );
    return platypus()->function( $cname => \@all => 'sint32' );
}

sub new_detail {
    return Math::RiceMath::Qinfo::FFI::Detail->new;
}

## no critic (Modules::ProhibitMultiplePackages) -- the record of the C error detail
package Math::RiceMath::Qinfo::FFI::Detail;

# Field order and types of rm_qinfo_error_detail in the C header.
sub layout {
    require FFI::Platypus::Record;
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
    return 1;
}

1;

__END__

=head1 NAME

Math::RiceMath::Qinfo::FFI - internal: loads the C library with FFI::Platypus

=head1 DESCRIPTION

This module is internal. It finds the C library, makes the L<FFI::Platypus> object and the
record of the C error detail. FFI::Platypus loads at the first call, not at C<use>.

=head1 FUNCTIONS

=over 4

=item C<library_path>

Gives the path of the library. The order is: the file named by C<RICEMATH_QINFO_LIB>,
C<Alien::RiceMath>, the share directory, C<FFI::CheckLib> and the system directories, then
C<target/release> under the repository root. A missing C<RICEMATH_QINFO_LIB> file throws at once.
It throws C<Math::RiceMath::Qinfo::Error::LibraryNotFound> when no file exists.

=item C<library_filenames>

Gives the file names to try for an operating system name (default C<$^O>): C<.dll> on C<MSWin32>,
C<.dylib> on C<darwin>, C<.so> else.

=item C<platypus>

Gives the shared L<FFI::Platypus> object, API level 2.

=item C<function>

Gives the function of a C name and a list of Platypus types. The detail record is the last argument.

=item C<new_detail>

Gives a new record of the C error detail.

=back

=head1 LICENSE

MIT OR Apache-2.0

=cut
