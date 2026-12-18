package Math::RiceMath::ChemProps::FFI;

use strict;
use warnings;

use Carp                             qw(croak);
use Encode                           ();
use File::Basename                   qw(dirname);
use File::Spec                       ();
use Math::RiceMath::ChemProps::Error ();

our $VERSION = 'v0.1.2';

my $RECORD = 'record(Math::RiceMath::ChemProps::FFI::Record)*';
my $DETAIL = 'record(Math::RiceMath::ChemProps::FFI::Detail)*';
my ( $FFI, %FUNCTION );

my $RELEASES = 'https://github.com/ricemath/ricemath-chem-props/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_chem_props_capi.dll', 'libricemath_chem_props_capi.dll' )
        if $os eq 'MSWin32';
    return ('libricemath_chem_props_capi.dylib') if $os eq 'darwin';
    return ('libricemath_chem_props_capi.so');
}

sub _first_in {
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

sub _search_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/msx, $ENV{$_} // q{} } qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @dirs, split /\Q$sep\E/msx, $ENV{PATH} // q{} if $os eq 'MSWin32';
    return ( @dirs, '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib' );
}

sub _optional_path {
    my ($alien) = @_;
    my $found;
    eval {
        if ($alien) {
            require Alien::RiceMath;
            $found = ( grep {-f} Alien::RiceMath->dynamic_libs )[0];
        }
        else {
            require FFI::CheckLib;
            $found = FFI::CheckLib::find_lib( lib => 'ricemath_chem_props_capi' );
        }
        1;
    } or $found = undef;
    return defined $found && -f $found ? $found : undef;
}

sub library_path {
    my ($os)  = @_;
    my $plat  = $os // $^O;
    my @names = library_names($plat);
    my $env   = $ENV{RICEMATH_CHEM_PROPS_LIB};
    if ( defined $env && $env ne q{} ) {
        return $env if -f $env;
        return Math::RiceMath::ChemProps::Error::LibraryNotFound->throw(
            kind_name => 'library_not_found',
            reason    => "RICEMATH_CHEM_PROPS_LIB names a missing file: $env; see $RELEASES",
        );
    }
    my $alien = _optional_path(1);
    return $alien if $alien;
    my @share
        = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-ChemProps' ) } @INC;
    my $hit = _first_in( \@share, \@names ) // _optional_path(0)
        // _first_in( [ _search_dirs($plat) ], \@names );
    return $hit if $hit;
    my $root
        = File::Spec->catdir( dirname( File::Spec->rel2abs(__FILE__) ), ( File::Spec->updir ) x 5 );
    $hit = _first_in( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $hit if $hit;
    return Math::RiceMath::ChemProps::Error::LibraryNotFound->throw(
        kind_name => 'library_not_found',
        reason    => 'not found: set RICEMATH_CHEM_PROPS_LIB to the path of '
            . $names[0]
            . "; prebuilt archives: $RELEASES",
    );
}

sub _ffi {
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    Math::RiceMath::ChemProps::FFI::Detail::init();
    Math::RiceMath::ChemProps::FFI::Record::init();
    $FFI //= FFI::Platypus->new( api => 2, lib => [ library_path() ] );
    return $FFI;
}

sub _function {
    my ( $name, $real, $specs ) = @_;
    my @types = map {
              /[@]\z/msx    ? $RECORD
            : /[\$]\z/msx   ? ( 'string', 'size_t' )
            : /[*]\z/msx    ? ( "$real\[]", 'size_t' )
            : /:(\d+)\z/msx ? "$real\[$1]"
            : $real
    } @{$specs};
    my $out
        = $name =~ /parse_record(?:_f32)?\z/msx ? $RECORD
        : grep( {/[\$]\z/msx} @{$specs} )       ? 'sint32*'
        :                                         "$real*";
    $FUNCTION{$name} //= _ffi()->function( $name => [ @types, $out, $DETAIL ] => 'sint32' );
    return $FUNCTION{$name};
}

sub _flatten {
    my ( $name, $specs, $args ) = @_;
    croak "$name: expected " . scalar @{$specs} . ' arguments' if @{$specs} != @{$args};
    my @flat;
    for my $i ( 0 .. $#{$specs} ) {
        my ( $spec, $arg ) = ( $specs->[$i], $args->[$i] );
        if ( $spec =~ /[\$]\z/msx ) {
            my $b = Encode::encode( 'UTF-8', $arg );
            push @flat, $b, length $b;
        }
        elsif ( $spec =~ /[*]\z/msx )                     { push @flat, $arg, scalar @{$arg} }
        elsif ( $spec =~ /:(\d+)\z/msx && @{$arg} != $1 ) { croak "$name: $spec needs $1 elements" }
        else                                              { push @flat, $arg }
    }
    return @flat;
}

sub call {
    my ( $name, $real, $specs, @args ) = @_;
    my $function = _function( $name, $real, $specs );
    my @flat     = _flatten( $name, $specs, \@args );
    my $detail   = Math::RiceMath::ChemProps::FFI::Detail->new;
    my $is_parse = $name =~ /parse_record(?:_f32)?\z/msx;
    my $out      = $is_parse ? Math::RiceMath::ChemProps::FFI::Record->new : 0;
    my $code     = $function->call( @flat, $is_parse ? $out : \$out, $detail );
    return $out if $code == 0;
    my $kind
        = _ffi()->function( rm_chemprops_error_kind_name => ['sint32'] => 'string' )->call($code);
    die Math::RiceMath::ChemProps::Error->from_detail( $code, $detail, $kind );    ## no critic (ErrorHandling::RequireCarping) -- croak would turn the object into text
}

## no critic (Modules::ProhibitMultiplePackages) -- the C record is a small class of this file
package Math::RiceMath::ChemProps::FFI::Detail;

my $ready;

sub init {
    return 1 if $ready++;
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

## no critic (Modules::ProhibitMultiplePackages) -- the C numeric record shares the FFI layout initialization
package Math::RiceMath::ChemProps::FFI::Record;

my $record_ready;

sub init {
    return 1 if $record_ready++;
    require FFI::Platypus::Record;
    FFI::Platypus::Record::record_layout_1(
        sint32      => 'present',
        sint32      => 'form',
        uint64      => 'count',
        double      => 'tmin',
        double      => 'tmax',
        'double[8]' => 'coefficients',
    );
    return 1;
}

1;

__END__

=head1 NAME

Math::RiceMath::ChemProps::FFI - internal FFI::Platypus plumbing of ChemProps

=cut
