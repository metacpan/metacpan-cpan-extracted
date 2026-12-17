package Math::RiceMath::Interp::FFI;
use strict;
use warnings;

package Math::RiceMath::Interp::FFI::Detail;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records require separate layout classes.
use FFI::Platypus::Record;
record_layout_1(
    qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
        double expected_value double found_value string(32) field string(128) reason)
);

package Math::RiceMath::Interp::FFI::End;       ## no critic (Modules::ProhibitMultiplePackages) -- ABI records require separate layout classes.
use FFI::Platypus::Record;
record_layout_1(qw(sint32 kind double left double right));

package Math::RiceMath::Interp::FFI::End32;     ## no critic (Modules::ProhibitMultiplePackages) -- ABI records require separate layout classes.
use FFI::Platypus::Record;
record_layout_1(qw(sint32 kind float left float right));

package Math::RiceMath::Interp::FFI::Grid;      ## no critic (Modules::ProhibitMultiplePackages) -- ABI records require separate layout classes.
use FFI::Platypus::Record;
record_layout_1(qw(opaque x size_t nx opaque y size_t ny opaque z));

package Math::RiceMath::Interp::FFI;            ## no critic (Modules::ProhibitMultiplePackages) -- Public internal package follows ABI records.
use strict;
use warnings;
use FFI::Platypus 2.00;
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use File::Basename        qw(dirname);
use File::Spec;
use Math::RiceMath::Interp::Error;
my $ffi;

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_interp_capi.dll libricemath_interp_capi.dll) if $os eq 'MSWin32';
    return qw(libricemath_interp_capi.dylib)                        if $os eq 'darwin';
    return qw(libricemath_interp_capi.so);
}

sub not_found {
    my ($detail) = @_;
    my $names    = join q{/}, library_names();
    Math::RiceMath::Interp::Error::LibraryNotFound->throw(
        message => "Library not found: set RICEMATH_INTERP_LIB to the path of $names ($detail). "
            . 'Prebuilt archives: https://github.com/ricemath/ricemath-interp/releases' );
    return;
}

sub first_file {
    my @dirs = @_;
    for my $dir ( grep { defined && length } @dirs ) {
        for my $name ( library_names() ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub search_dirs {
    my $sep  = $^O eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/msx, $_ // q{} } @ENV{qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH)};
    push @dirs, split /\Q$sep\E/msx, $ENV{PATH} // q{} if $^O eq 'MSWin32';
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub find_library {
    my $env = $ENV{RICEMATH_INTERP_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        not_found("RICEMATH_INTERP_LIB=$env does not exist");
    }
    my $alien = eval { require Alien::RiceMath; [ Alien::RiceMath->dynamic_libs ] };
    my $found = ( grep {-f} @{ $alien || [] } )[0];
    return $found if $found;
    $found = first_file( map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Interp) ) }
            @INC );
    return $found if $found;
    my $check
        = eval { require FFI::CheckLib; FFI::CheckLib::find_lib( lib => 'ricemath_interp_capi' ) };
    return $check if $check && -f $check;
    $found = first_file( search_dirs() );
    return $found if $found;
    my $root = dirname( dirname( dirname( dirname( dirname( dirname(__FILE__) ) ) ) ) );
    $found = first_file( File::Spec->catdir( $root, qw(target release) ) );
    return $found if $found;
    return not_found('no library in the standard places');
}

sub library {
    return $ffi if $ffi;
    my $path = find_library();
    $ffi = FFI::Platypus->new( api => 2, lib => $path );
    $ffi->type( 'record(Math::RiceMath::Interp::FFI::Detail)*' => 'detail' );
    $ffi->type( 'record(Math::RiceMath::Interp::FFI::Grid)*'   => 'grid' );
    $ffi->type( 'record(Math::RiceMath::Interp::FFI::End)'     => 'end' );
    $ffi->type( 'record(Math::RiceMath::Interp::FFI::End32)'   => 'end32' );
    return $ffi;
}

sub failure {
    my ($detail) = @_;
    my $code = $detail->code;
    return if !$code;
    my $kind = $code & 255;
    my %fields;
    @fields{qw(status kind position field reason)} = (
        $code, $kind,
        ( $code >> 8 ) - 1,
        unpack( 'Z*', $detail->field ),
        unpack( 'Z*', $detail->reason )
    );
    $fields{kind_name}
        = library()->function( 'rm_interp_error_kind_name', ['sint32'], 'string' )->call($code);
    my $bit = 1;

    for my $key (qw(expected found index expected_value found_value)) {
        $fields{$key} = $detail->$key if $detail->set & $bit;
        $bit *= 2;
    }
    my $class     = $Math::RiceMath::Interp::Error::KINDS[$kind] // 'UnknownError';
    my $exception = "Math::RiceMath::Interp::Error::$class";
    $exception->throw(%fields);
    return;
}

sub length_check {
    my ( $array, $needed, $field, $position, $minimum ) = @_;
    my $found = ref $array eq 'ARRAY' ? scalar @{$array} : 0;
    return if ref $array eq 'ARRAY' && ( $minimum ? $found >= $needed : $found == $needed );
    my %fields;
    @fields{qw(code set expected found field reason)}
        = ( ( $minimum ? 5 : 4 ) + 256 * ( $position + 1 ), 3, $needed, $found, $field, q{} );
    my $detail = Math::RiceMath::Interp::FFI::Detail->new(%fields);
    failure($detail);
    return;
}

sub array_argument {
    my ( $s, $arg ) = @_;
    my ( $v, $name, $n, $ny, $grid ) = @{$s}{qw(v name n ny grid)};
    my $needed = $n;
    $needed = $n * $ny     if $arg eq 'z';
    $needed = 3 * $n * $ny if $arg eq 'slopes';
    $needed = $ny          if $grid && $arg eq 'y';
    if ( $arg eq 'work' ) {
        $needed
            = $grid                             ? 3 * ( $n > $ny ? $n : $ny )
            : $name eq 'periodic_spline_slopes' ? 2 * $n
            :                                     $n;
    }
    length_check( $v->{$arg}, $needed, $arg, scalar @{ $s->{call} }, $arg eq 'work' );
    my ( $type, $value ) = ( $s->{real} . '[]', @{ $v->{$arg} } ? $v->{$arg} : [0] );
    if ( $grid && $arg =~ /\A[xyz]\z/msx ) {
        push @{ $s->{buffers} }, pack $s->{pack}, @{$value};
        ($value) = scalar_to_buffer( $s->{buffers}[-1] );
        $type = 'opaque';
    }
    push @{ $s->{types} }, $type;
    push @{ $s->{call} },  $value;
    if ( !$grid && ( $arg eq 'y' || ( $arg eq 'x' && $name !~ /slopes/msx ) || $arg eq 'v' ) ) {
        push @{ $s->{types} }, 'size_t';
        push @{ $s->{call} },  $n;
    }
    return;
}

sub argument {
    my ( $s, $arg ) = @_;
    my $v = $s->{v};
    if ( $arg eq 'p' ) {
        length_check( $v->{p}, 2, 'p', 1, 0 );
        push @{ $s->{types} }, ( $s->{real} ) x 2;
        push @{ $s->{call} }, @{ $v->{p} };
    }
    elsif ( $arg eq 'end' ) {
        my $class = __PACKAGE__ . ( $s->{single} ? '::End32' : '::End' );
        push @{ $s->{types} }, $s->{single} ? 'end32' : 'end';
        push @{ $s->{call} },  $class->new( %{ $v->{end} } );
    }
    elsif ( $arg =~ /\A(?:x|y|v|z|work|d|slopes)\z/msx ) {
        array_argument( $s, $arg );
    }
    else {
        push @{ $s->{types} },
            $arg eq 't' ? $s->{real} : $arg eq 'min_points' ? 'size_t' : 'sint32';
        push @{ $s->{call} }, $v->{$arg};
    }
    return;
}

sub invoke {
    my ( $row, $single, @values ) = @_;
    my $f = library();
    my ( $name, $cname, $args ) = @{$row};
    my @names = split /\s+/msx, $args;
    my %v;
    @v{@names} = @values;
    length_check( $v{x} // $v{v}, 0, 'x', 0, 1 );
    my $s = { v => \%v, name => $name, single => $single, grid => exists $v{z} };
    @{$s}{qw(pack real)} = $single ? ( 'f*', 'float' ) : ( 'd*', 'double' );
    $s->{$_} = [] for qw(types call buffers);
    $s->{n}  = scalar @{ $v{x} // $v{v} };
    $s->{ny} = ref $v{y} eq 'ARRAY' ? scalar @{ $v{y} } : 0;
    argument( $s, $_ ) for grep { $_ ne 'name' && $_ ne 'len' } @names;

    if ( $s->{grid} ) {
        my @pointers = splice @{ $s->{call} }, 0, 3;
        splice @{ $s->{types} }, 0, 3;
        my %grid;
        @grid{qw(x nx y ny z)} = ( $pointers[0], $s->{n}, $pointers[1], $s->{ny}, $pointers[2] );
        unshift @{ $s->{call} },  Math::RiceMath::Interp::FFI::Grid->new(%grid);
        unshift @{ $s->{types} }, 'grid';
    }
    length_check( $v{v}, $v{len}, 'y', 0, 0 ) if $name eq 'check_values';
    my $index  = 0;
    my $output = $name eq 'find_interval' ? \$index : [ 0, 0, 0 ];
    if ( $name eq 'find_interval' || $name eq 'bilinear' || $name eq 'bicubic' ) {
        push @{ $s->{call} },  $output;
        push @{ $s->{types} }, $name eq 'find_interval' ? 'size_t*' : $s->{real} . '[3]';
    }
    my $detail = Math::RiceMath::Interp::FFI::Detail->new;
    my $symbol = $row->[1] . ( $single ? '_f32' : q{} );
    $f->function( $symbol, [ @{ $s->{types} }, 'detail' ], 'sint32' )
        ->call( @{ $s->{call} }, $detail );
    $detail->field( $s->{v}{name} ) if $detail->code && exists $s->{v}{name};
    failure($detail);
    return $index if $name eq 'find_interval';

    if ( $name eq 'bilinear' || $name eq 'bicubic' ) {
        my %result;
        @result{qw(value dx dy)} = @{$output};
        return \%result;
    }
    return;
}
1;

=head1 NAME

Math::RiceMath::Interp::FFI - Internal C ABI loader and records

=cut
