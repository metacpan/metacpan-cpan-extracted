package Math::RiceMath::Beams::FFI;
use 5.020;
use strict;
use warnings;
use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Spec;
use FFI::Platypus 2.00;
use FFI::Platypus::Record;
use Math::RiceMath::Beams::Error;
my $ffi;
my $root = File::Spec->rel2abs(__FILE__);
$root = dirname($root) for 1 .. 6;
my %fields = (
    Response  => [qw(shear moment slope deflection)],
    Reactions => [qw(force_a force_b moment_a moment_b)],
    Extremes  => [qw(moment_value moment_x deflection_value deflection_x)],
    Moving    => [qw(value section front)],
    Span      => [qw(length w p a)],
    Ends      => [qw(moment_left moment_right shear_left shear_right)],
    Beam      => [ 'kind', 'args' ],
    Solution  => [qw(force_a force_b moment_a moment_b deflection_a slope_a deflection_b slope_b)],
);
sub fields { my ( $class, $name ) = @_; return $fields{$name}; }

my $releases = 'https://github.com/ricemath/ricemath-beams/releases';

sub library_filenames {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_beams_capi.dll libricemath_beams_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_beams_capi.dylib')                       if $os eq 'darwin';
    return ('libricemath_beams_capi.so');
}

sub _first_in {
    my ( $names, @dirs ) = @_;
    for my $dir ( grep { defined && length } @dirs ) {
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub _alien_library {
    my ($names) = @_;
    my %want    = map { $_ => 1 } @{$names};
    my $fits    = sub {
        my ($file) = @_;
        return defined $file && -f $file && $want{ ( File::Spec->splitpath($file) )[2] };
    };
    my $found = eval {
        require Alien::RiceMath;
        my $one;
        if ( Alien::RiceMath->can('library_for') ) {
            $one = Alien::RiceMath->library_for('ricemath_beams_capi');
            return $one if $fits->($one);
        }
        ( grep { $fits->($_) } Alien::RiceMath->dynamic_libs )[0];
    };
    return $found;
}

sub find_library {
    my ($os) = @_;
    $os //= $^O;
    my @names = library_filenames($os);
    my $sep   = $os eq 'MSWin32' ? q{;} : q{:};
    my $env   = $ENV{RICEMATH_BEAMS_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        Math::RiceMath::Beams::Error::LibraryNotFound->throw(
            {   message => "Cannot find C library: RICEMATH_BEAMS_LIB=$env does not exist;"
                    . " expected file $names[0]; prebuilt archives: $releases"
            }
        );
    }
    my $path = _alien_library( \@names );
    return $path if $path;
    $path = _first_in( \@names,
        map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Beams' ) } @INC );
    return $path if $path;
    $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_beams_capi' );
    };
    return $path if $path;
    my @dirs = map { split /\Q$sep\E/xms, $ENV{$_} // q{} } qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH),
        ( $os eq 'MSWin32' ? 'PATH' : () );
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    $path = _first_in( \@names, @dirs, File::Spec->catdir( $root, 'target', 'release' ) );
    return $path if $path;
    Math::RiceMath::Beams::Error::LibraryNotFound->throw(
        {   message => 'Cannot find C library: set RICEMATH_BEAMS_LIB to the path of '
                . "$names[0]; prebuilt archives: $releases"
        }
    );
    return;
}

sub instance {
    return $ffi if $ffi;
    my $path = find_library();
    my $new  = FFI::Platypus->new( api => 2, lib => $path );
    for my $precision (qw(double float)) {
        for my $shape ( sort keys %fields ) {
            my $class  = __PACKAGE__ . "::${shape}_${precision}";
            my @layout = map { ( $precision, $_ ) } @{ $fields{$shape} };
            @layout = ( 'uint32', 'kind', "$precision\[4]", 'args' ) if $shape eq 'Beam';
            _record( $class, @layout );
            $new->type( "record($class)*" => "${shape}_${precision}" );
        }
    }
    for my $precision (qw(double float)) {
        _record(
            __PACKAGE__ . "::Stiffness_$precision",
            ( map { ( $precision, $_ ) } qw(length e i) ),
            'opaque', 'loads', 'size_t', 'count'
        );
    }
    _record(
        __PACKAGE__ . '::Detail', 'sint32',      'code',        'uint32',
        'set',                    'uint64',      'expected',    'uint64',
        'found',                  'uint64',      'index',       'double',
        'expected_value',         'double',      'found_value', 'string(32)',
        'field',                  'string(128)', 'reason'
    );
    $new->type( 'record(' . __PACKAGE__ . '::Detail)*' => 'Detail' );
    $ffi = $new;
    return $ffi;
}

sub _record {
    my ( $class, @layout ) = @_;
    my $declare = "package $class; FFI::Platypus::Record::record_layout_1(\@layout); 1;";
    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- Record layouts require their caller package.
    eval $declare or croak $@;
    return;
}
1;
__END__
=head1 NAME

Math::RiceMath::Beams::FFI - internal loader and C ABI records

=cut
