package Math::RiceMath::Orbit::FFI;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);

# Load at runtime so perl -c works without the optional FFI dependency.
require FFI::Platypus;
FFI::Platypus->VERSION(2.00);
require FFI::Platypus::Record;
require FFI::Platypus::Buffer;
FFI::Platypus::Buffer->import(qw(scalar_to_buffer));
use Math::RiceMath::Orbit::Error;
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::Detail {
    FFI::Platypus::Record::record_layout_1(
        'sint32'      => 'code',
        'uint32'      => 'set',
        'uint64'      => 'expected',
        'uint64'      => 'found',
        'uint64'      => 'index',
        'double'      => 'expected_value',
        'double'      => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason'
    );
}
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::Hohmann {
    FFI::Platypus::Record::record_layout_1( map { ( 'double' => $_ ) } qw(dv1 dv2 tof) );
}
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::HohmannF32 {
    FFI::Platypus::Record::record_layout_1( map { ( 'float' => $_ ) } qw(dv1 dv2 tof) );
}
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::Bielliptic {
    FFI::Platypus::Record::record_layout_1( map { ( 'double' => $_ ) } qw(dv1 dv2 dv3 tof) );
}
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::BiellipticF32 {
    FFI::Platypus::Record::record_layout_1( map { ( 'float' => $_ ) } qw(dv1 dv2 dv3 tof) );
}
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::Rates {
    FFI::Platypus::Record::record_layout_1( map { ( 'double' => $_ ) }
            qw(raan_dot argp_dot mean_anomaly_dot) );
}
## no critic (Modules::ProhibitMultiplePackages) -- C record classes belong to this internal loader.
package Math::RiceMath::Orbit::FFI::RatesF32 {
    FFI::Platypus::Record::record_layout_1( map { ( 'float' => $_ ) }
            qw(raan_dot argp_dot mean_anomaly_dot) );
}

# Structs contain only contiguous scalars; keep packed buffers alive until the C call returns.
my %shapes = (
    Vector      => [qw(v:3)],
    State       => [qw(r:3 v:3)],
    Lambert     => [qw(v1:3 v2:3)],
    Classical   => [qw(p e i raan argp nu)],
    Equinoctial => [qw(p f g h k l)],
    Delaunay    => [qw(big_l big_g big_h l g h)],
    Pair        => [qw(axis time)],
);
my $ffi;

sub width {
    my ($shape) = @_;
    my $n = 0;
    for my $field ( @{ $shapes{$shape} } ) {
        my ( undef, $size ) = split /:/xms, $field;
        $n += $size // 1;
    }
    return $n;
}

sub array_input {
    my ( $value, $shape ) = @_;
    return if !defined $value;
    if ( $shape eq 'Vector' ) {
        croak Math::RiceMath::Orbit::Error::InvalidInput->new(
            message => 'Vector requires three values' )
            if ref $value ne 'ARRAY' || @{$value} != 3;
        return [ @{$value} ];
    }
    croak Math::RiceMath::Orbit::Error::InvalidInput->new(
        message => 'Expected element or state hash' )
        if ref $value ne 'HASH';
    my @values;
    for ( @{ $shapes{$shape} } ) {
        my ( $field, $size ) = split /:/xms, $_;
        push @values,
            $size ? @{ array_input( $value->{$field}, 'Vector' ) // [] } : $value->{$field};
    }
    croak Math::RiceMath::Orbit::Error::InvalidInput->new( message => 'Incomplete input record' )
        if @values != width($shape) || grep { !defined } @values;
    return \@values;
}

sub array_result {
    my ( $values, $shape ) = @_;
    return $values if $shape eq 'Vector';
    my %result;
    for ( @{ $shapes{$shape} } ) {
        my ( $field, $size ) = split /:/xms, $_;
        $result{$field} = $size ? [ splice @{$values}, 0, $size ] : shift @{$values};
    }
    return \%result;
}

sub marshal {
    my ( $values, $input_shapes, $single ) = @_;
    my @buffers;
    for my $index ( 0 .. $#{$input_shapes} ) {
        next if !$input_shapes->[$index] || !defined $values->[$index];
        my $parts = array_input( $values->[$index], $input_shapes->[$index] );
        $buffers[$index] = pack $single ? 'f*' : 'd*', @{$parts};
        ( $values->[$index] ) = scalar_to_buffer( $buffers[$index] );
    }
    return map { \$_ } @buffers;
}

sub instance {
    return $ffi if $ffi;
    my $path = Math::RiceMath::Orbit::find_library();
    $ffi = FFI::Platypus->new( api => 2, lib => $path );
    return $ffi;
}
## no critic (Subroutines::ProhibitManyArgs) -- Internal factory matches the function table metadata.
sub wrapper {
    my ( $class, $cname, $args, $single, $layout, $fields ) = @_;
    my $type = $single ? 'float' : 'double';
    my ( @input_shapes, @types );
    for ( @{$args} ) {
        my ( $name, $shape ) = split /:/xms, $_;
        push @input_shapes, $shape;
        push @types,
              $shape                                          ? 'opaque'
            : $name eq 'revs'                                 ? 'uint32'
            : $name eq 'direction' || $name eq 'right_branch' ? 'sint32'
            :                                                   $type;
    }
    my $array  = $layout && exists $shapes{$layout};
    my $result = $layout ? __PACKAGE__ . '::' . $layout . ( $single ? 'F32' : q{} ) : undef;
    my $out_type
        = $array  ? $type . '[' . width($layout) . ']'
        : $layout ? "record($result)*"
        :           "$type*";
    return sub {
        my $call
            = instance()
            ->function(
            $cname => [ @types, $out_type, 'record(Math::RiceMath::Orbit::FFI::Detail)*' ] =>
                'sint32' );
        croak(
            Math::RiceMath::Orbit::Error::InvalidInput->new( message => 'Wrong argument count' ) )
            if @_ != @{$args};
        my @values  = @_;
        my @buffers = marshal( \@values, \@input_shapes, $single );
        my $detail  = Math::RiceMath::Orbit::FFI::Detail->new;
        my $out     = $array ? [ (0) x width($layout) ] : $layout ? $result->new : 0;
        my $status  = $call->call( @values, $layout ? $out : \$out, $detail );
        Math::RiceMath::Orbit::Error->throw($detail) if $status;
        return array_result( $out, $layout )         if $array;
        return $layout ? { map { $_ => $out->$_() } @{$fields} } : $out;
    };
}
1;
__END__

=head1 NAME

Math::RiceMath::Orbit::FFI - Internal Platypus loader and C records

=cut
