package Math::RiceMath::Diamond::FFI;

use strict;
use warnings;
use File::Basename qw(basename dirname);
use File::Spec;
use Carp qw(croak);
use Math::RiceMath::Diamond::Error;
my $ffi;

sub records {
    require FFI::Platypus::Record;
    {

        package Math::RiceMath::Diamond::FFI::Detail;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the internal loader.
        FFI::Platypus::Record::record_layout_1(
            qw(sint32 code uint32 set uint64 expected uint64 found uint64 index double expected_value double found_value),
            'string(32)'  => 'field',
            'string(128)' => 'reason'
        );
    }
    {

        package Math::RiceMath::Diamond::FFI::Bounds;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the internal loader.
        FFI::Platypus::Record::record_layout_1(qw(double lower double upper));
    }
    {

        package Math::RiceMath::Diamond::FFI::Bounds32;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records stay with the internal loader.
        FFI::Platypus::Record::record_layout_1(qw(float lower float upper));
    }
    return;
}

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_diamond_capi.dll', 'libricemath_diamond_capi.dll' ) if $os eq 'MSWin32';
    return ('libricemath_diamond_capi.dylib')                              if $os eq 'darwin';
    return ('libricemath_diamond_capi.so');
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( grep { defined && length } @{$dirs} ) {
        for my $name ( @{$names} ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

sub _alien_path {
    my ($names) = @_;
    my @files;
    eval {
        require Alien::RiceMath;
        if ( Alien::RiceMath->can('library_for') ) {
            @files = Alien::RiceMath->library_for('ricemath_diamond_capi');
        }
        elsif ( Alien::RiceMath->can('dynamic_libs') ) {
            @files = Alien::RiceMath->dynamic_libs;
        }
        1;
    } or return;
    for my $file ( grep { defined && length } @files ) {
        return $file if -f $file && grep { basename($file) eq $_ } @{$names};
    }
    return;
}

sub _checklib_path {
    my ($names) = @_;
    my $found;
    eval {
        require FFI::CheckLib;
        $found = FFI::CheckLib::find_lib( lib => 'ricemath_diamond_capi' );
        1;
    } or return;
    return $found && -f $found ? $found : undef;
}

sub find_library {
    my ( $os, $env ) = @_;
    $os  //= $^O;
    $env //= \%ENV;
    my @names = library_names($os);
    my $given = $env->{RICEMATH_DIAMOND_LIB};
    if ( defined $given && length $given ) {
        return $given if -f $given;
        Math::RiceMath::Diamond::Error::LibraryNotFound->throw(
            message => "library not found: RICEMATH_DIAMOND_LIB=$given is not a file" );
    }
    my $found = _alien_path( \@names );
    return $found if $found;
    my @share = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Diamond' ) }
        grep { !ref } @INC;
    $found = _first_in( \@share, \@names );
    return $found if $found;
    $found = _checklib_path( \@names );
    return $found if $found;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/x, $_ }
        grep {defined} @{$env}{qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH)};
    push @dirs, split /\Q$sep\E/x, $env->{PATH} // q{} if $os eq 'MSWin32';
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    $found = _first_in( \@dirs, \@names );
    return $found if $found;
    my $root = dirname(
        dirname( dirname( dirname( dirname( dirname( File::Spec->rel2abs(__FILE__) ) ) ) ) ) );
    $found = _first_in( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names );
    return $found if $found;
    Math::RiceMath::Diamond::Error::LibraryNotFound->throw( message =>
            "library not found: set RICEMATH_DIAMOND_LIB to $names[0] or download a prebuilt archive from https://github.com/ricemath/ricemath-diamond/releases"
    );
    return;
}

sub load {
    return $ffi if $ffi;
    my $path = find_library();
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    require FFI::Platypus::Buffer;
    records();
    $ffi = FFI::Platypus->new( api => 2 );
    $ffi->lib($path);
    return $ffi;
}

sub make {
    my ( $symbol, $text, $wide ) = @_;
    my $api;
    my $real   = $wide ? 'float' : 'double';
    my $format = $wide ? 'f*'    : 'd*';
    my @args   = map { [ split /:/x, $_ ] } split /\s+/x, $text;
    my @types  = map {
              $_->[1] eq 'D'       ? 'size_t'
            : $_->[1] eq 'R'       ? $real
            : $_->[1] eq 'U'       ? 'uint32'
            : $_->[1] =~ /[crCV]/x ? ( 'opaque', 'size_t' )
            : 'opaque'
    } @args;
    my $fn;
    return sub {
        $api //= load();
        $fn  //= $api->function( $symbol,
            [ @types, 'record(Math::RiceMath::Diamond::FFI::Detail)*' ] => 'sint32' );
        my @given = @_;
        croak 'wrong argument count' if @given != grep { $_->[1] !~ /[BSN]/x } @args;
        my ( @native, @buffers, @outputs );
        my $single;
        for my $arg (@args) {
            my ( $name, $kind ) = @{$arg};
            if ( $kind =~ /[DRU]/x ) { push @native, shift @given; next; }
            if ( $kind eq 'B' ) {
                my $class = __PACKAGE__ . ( $wide ? '::Bounds32' : '::Bounds' );
                $single = $class->new;
                push @native, $api->cast( 'record(' . $class . ')*' => 'opaque', $single );
                next;
            }
            array_arg( $arg, $format, \@given, [ \@native, \@buffers, \@outputs ] );
        }
        my $detail = Math::RiceMath::Diamond::FFI::Detail->new;
        Math::RiceMath::Diamond::Error::check( $fn->call( @native, $detail ), $detail );
        finish( $_, $format ) for @outputs;
        return { lower => $single->lower, upper => $single->upper } if $single;
        return $outputs[0][0][0] if @outputs && $outputs[0][2] =~ /[SN]/x;
        return @outputs == 1 ? $outputs[0][0] : [ map { $_->[0] } @outputs ];
    };
}

sub array_arg {
    my ( $arg, $format, $given, $state ) = @_;
    my ( $name, $kind )                  = @{$arg};
    my ( $native, $buffers, $outputs )   = @{$state};
    my $items = $kind =~ /[SN]/x ? [0] : shift @{$given};
    croak "$name must be an array reference" if ref $items ne 'ARRAY';
    my $complex = $kind =~ /[cC]/x;
    for my $item ( @{$items} ) {
        croak "$name needs complex pairs" if $complex  && ( ref $item ne 'ARRAY' || @{$item} != 2 );
        croak "$name needs real entries"  if !$complex && ref $item;
    }
    my @values = map { ref $_ eq 'ARRAY' ? @{$_} : $_ } @{$items};
    push @{$buffers}, pack( $kind eq 'N' ? 'L*' : $format, @values ? @values : ( 0, 0 ) );
    my ($ptr) = FFI::Platypus::Buffer::scalar_to_buffer( $buffers->[-1] );
    push @{$native},  $ptr;
    push @{$native},  scalar @{$items}                   if $kind !~ /[SN]/x;
    push @{$outputs}, [ $items, \$buffers->[-1], $kind ] if $kind =~ /[CVSN]/x;
    return;
}

sub finish {
    my ( $out, $format ) = @_;
    my ( $items, $buffer, $kind ) = @{$out};
    my @v = unpack $kind eq 'N' ? 'L*' : $format, ${$buffer};
    @{$items} = $kind eq 'C' ? map { [ splice @v, 0, 2 ] } 1 .. @{$items} : splice @v, 0,
        scalar @{$items};
    return;
}

1;
__END__
=head1 NAME

Math::RiceMath::Diamond::FFI - internal Platypus loader and ABI records

=cut
