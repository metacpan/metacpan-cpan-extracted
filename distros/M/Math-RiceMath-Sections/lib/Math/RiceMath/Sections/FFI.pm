package Math::RiceMath::Sections::FFI;
use 5.020;
use strict;
use warnings;
use Carp                            ();
use Math::RiceMath::Sections::Error ();
our $VERSION = 'v0.1.2';
my @SECTION = qw(area cx cy ixx iyy ixy polar i1 i2 theta rx ry r1 r2
    c_left c_right c_bottom c_top zx_bottom zx_top zy_left zy_right zpx zpy);
my %SHAPE = (
    section   => [ 'Section',   \@SECTION ],
    plastic   => [ 'Plastic',   [qw(zpx zpy x_pna y_pna)] ],
    moments   => [ 'Moments',   [qw(ixx iyy ixy)] ],
    principal => [ 'Principal', [qw(i1 i2 theta)] ],
);
my $PKG = 'Math::RiceMath::Sections::FFI::';

# One record class per C struct: the detail struct, and each result struct in two widths.
sub _record {
    my ( $name, @layout ) = @_;
    my $class = $PKG . $name;
    my $code  = "package $class; FFI::Platypus::Record::record_layout_1(\@layout); 1";
    ## no critic (ProhibitStringyEval) -- record_layout_1 acts on the calling package
    return eval($code) || Carp::croak($@);
}

my ( $FFI, %FUNCTION );

# FFI::Platypus loads on first use, so that the module compiles without it.
sub _records {
    require FFI::Platypus;
    FFI::Platypus->VERSION(2.00);
    require FFI::Platypus::Record;
    _record(
        'Detail',
        sint32 => 'code',
        uint32 => 'set',
        ( map { ( uint64 => $_ ) } qw(expected found index) ),
        ( map { ( double => $_ ) } qw(expected_value found_value) ),
        'string(32)'  => 'field',
        'string(128)' => 'reason'
    );
    for my $shape ( values %SHAPE ) {
        my ( $name, $fields ) = @{$shape};
        _record( $name,         map { ( double => $_ ) } @{$fields} );
        _record( $name . 'F32', map { ( float  => $_ ) } @{$fields} );
    }
    return 1;
}

sub library_path {
    require Math::RiceMath::Sections;
    return Math::RiceMath::Sections::library_path();
}

sub ffi {
    return $FFI if $FFI;
    my $lib = library_path();
    _records();
    $FFI = FFI::Platypus->new( api => 2, lib => $lib );
    return $FFI;
}

sub function {
    my ( $cname, $types ) = @_;
    my $key = join q{ }, $cname, @{$types};
    $FUNCTION{$key} //= ffi()->function( $cname => $types => 'sint32' );
    return $FUNCTION{$key};
}

sub layout {
    my ( $shape, $f32 ) = @_;
    return () if $shape eq 'scalar';
    ffi();
    my ( $name, $fields ) = @{ $SHAPE{$shape} };
    return ( $PKG . $name . ( $f32 ? 'F32' : q{} ), $fields );
}

sub kind_name {
    my ($code) = @_;
    $FUNCTION{kind_name}
        //= ffi()->function( rm_sections_error_kind_name => ['sint32'] => 'string' );
    return $FUNCTION{kind_name}->call($code);
}

sub detail_class {
    ffi();
    return $PKG . 'Detail';
}
1;
__END__

=head1 NAME

Math::RiceMath::Sections::FFI - Internal FFI::Platypus plumbing for Math::RiceMath::Sections

=head1 DESCRIPTION

Internal FFI function cache and C record layouts for L<Math::RiceMath::Sections>.

=cut
