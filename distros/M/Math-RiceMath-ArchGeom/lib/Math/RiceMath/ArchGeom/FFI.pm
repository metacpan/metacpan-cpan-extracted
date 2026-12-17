package Math::RiceMath::ArchGeom::FFI;
use strict;
use warnings;
use Carp qw(croak);
use FFI::Platypus 2.00;
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use Math::RiceMath::ArchGeom::Error;
my $ffi;
END { undef $ffi; }
our %FIELDS;

sub library {
    return $ffi if $ffi;
    my $path = Math::RiceMath::ArchGeom::library_path();
    $ffi = FFI::Platypus->new( api => 2, lib => [$path] );
    initialize_layouts();
    return $ffi;
}

sub ring {
    my ( $points, $single, $keep ) = @_;
    croak 'vertices must be an array reference' if ref $points ne 'ARRAY';
    my @flat;
    for my $point ( @{$points} ) {
        croak 'each vertex must contain two coordinates' if ref $point ne 'ARRAY' || @{$point} != 2;
        push @flat, @{$point};
    }
    push @{$keep}, pack( $single ? 'f*' : 'd*', @flat, 0 );
    my ($pointer) = scalar_to_buffer( $keep->[-1] );
    return ( $pointer, scalar @{$points} );
}

sub record_arg {
    my ( $value, $name, $single ) = @_;
    croak "$name must be a hash reference" if ref $value ne 'HASH';
    my $class = __PACKAGE__ . '::' . $name . ( $single ? '32' : '64' );
    my $item  = $class->new();
    for my $field ( @{ $FIELDS{$name} } ) {
        croak "missing $name field $field" if !exists $value->{$field};
        $item->$field( $value->{$field} );
    }
    return $item;
}

sub array_arg {
    my ( $name, $value, $single, $keep ) = @_;
    if ( $name eq 'triangle' ) {
        croak 'vertices must contain three pairs' if ref $value ne 'ARRAY' || @{$value} != 3;
        my ($pointer) = ring( $value, $single, $keep );
        return $pointer;
    }
    croak 'heights must be an array reference' if ref $value ne 'ARRAY';
    croak 'heights must contain three values'  if $name eq 'elevations' && @{$value} != 3;
    push @{$keep}, pack( $single ? 'f*' : 'd*', @{$value}, 0 );
    my ($pointer) = scalar_to_buffer( $keep->[-1] );
    return ( $pointer, scalar @{$value} ) if $name eq 'heights';
    return $pointer;
}

sub marshal {
    my ( $name, $value, $single, $keep ) = @_;
    return ring( $value, $single, $keep ) if $name eq 'vertices' || $name eq 'outer';
    return record_arg( $value, 'StairLimits',    $single ) if $name eq 'limits';
    return record_arg( $value, 'FiniteOverhang', $single ) if $name eq 'overhang';
    return array_arg( $name, $value, $single, $keep )
        if $name =~ /\A(?:heights|elevations|triangle)\z/xms;
    if ( $name eq 'columns' ) {
        croak 'columns must be a nonnegative integer'
            if !defined $value || $value !~ /\A[0-9]+\z/xms;
    }
    return $value                            if $name ne 'holes';
    croak 'holes must be an array reference' if ref $value ne 'ARRAY';
    my ( @pointers, @lengths );
    for my $hole ( @{$value} ) {
        my ( $pointer, $length ) = ring( $hole, $single, $keep );
        push @pointers, $pointer;
        push @lengths,  $length;
    }
    return ( \@pointers, \@lengths, scalar @{$value} );
}

sub arguments {
    my ( $names, $values, $single, $keep ) = @_;
    croak 'wrong number of arguments' if @{$names} != @{$values};
    return map { marshal( $_, shift @{$values}, $single, $keep ) } @{$names};
}

sub arg_types {
    my ( $name, $scalar, $single ) = @_;
    return 'size_t'               if $name eq 'columns';
    return ( 'opaque', 'size_t' ) if $name eq 'heights'  || $name eq 'vertices' || $name eq 'outer';
    return 'opaque'               if $name eq 'triangle' || $name eq 'elevations';
    return ( 'opaque[]', 'size_t[]', 'size_t' ) if $name eq 'holes';
    return $scalar                              if $name ne 'limits' && $name ne 'overhang';
    my $class = $name eq 'limits' ? 'StairLimits' : 'FiniteOverhang';
    return 'record(' . __PACKAGE__ . '::' . $class . ( $single ? '32' : '64' ) . ')*';
}

sub make {
    my ( $cname, $names, $result, $single ) = @_;
    my $scalar       = $single ? 'float' : 'double';
    my @types        = map { arg_types( $_, $scalar, $single ) } @{$names};
    my $class        = __PACKAGE__ . '::' . $result . ( $single ? '32' : '64' );
    my $detail_class = __PACKAGE__ . '::Detail';
    my $function;
    return sub {
        $function
            //= library()
            ->function( $cname,
            [ @types, $result ? "record($class)*" : "$scalar*", "record($detail_class)*" ],
            'sint32' );
        my ( $out, $detail, @keep ) = ( 0, $detail_class->new() );
        my @args = arguments( $names, [@_], $single, \@keep );
        $out = $class->new() if $result;
        my $status = $function->call( @args, $result ? $out : \$out, $detail );
        if ($status) {
            my %data = map { $_ => $detail->$_() }
                qw(set expected found index expected_value found_value field reason);
            $data{$_} =~ s/\x00.*\z//xms for qw(field reason);
            $data{kind_name}
                = library()
                ->function( 'rm_archgeom_error_kind_name', ['sint32'], 'string' )
                ->call($status);
            Math::RiceMath::ArchGeom::Error->throw( $status, \%data );
        }
        return $result ? { map { $_ => $out->$_() } @{ $FIELDS{$result} } } : $out;
    };
}

sub register_layout {
    my ( $class, @layout ) = @_;
    my $layout_ffi = $ffi;

    my $ok = eval 'package '    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- The record API uses the calling package.
        . $class . '; FFI::Platypus::Record::record_layout_1($layout_ffi, @layout); 1;';
    croak $@ if !$ok;
    return;
}
use FFI::Platypus::Record ();

sub initialize_layouts {
    my %layouts = (
        ShadowAngles      => 'horizontal vertical facing',
        StairLayout       => 'risers riser treads total_run angle nosing_line step_sum',
        StairCheck        => 'riser_ok tread_ok step_sum_ok all_ok',
        SpiralStairLayout =>
            'risers riser treads tread_angle walkline_tread walkline_angle rise_per_turn',
        StairLimits      => 'riser_min riser_max tread_min tread_max step_sum_min step_sum_max',
        FiniteOverhang   => 'projection gap left right',
        HipValley        => 'plan_length length pitch plan_angle dihedral',
        ArcSegment       => 'radius angle chord rise arc_length area',
        PolygonProps     => 'area signed_area perimeter cx cy',
        CurvedRampSlopes => 'inner centre outer centre_length',
        RampLayout       => 'runs run_rise run_length slope_length total_length angle',
        RampCheck        => 'slope_ok rise_ok all_ok'
    );
    for my $name ( sort keys %layouts ) {
        $FIELDS{$name} = [ split /[ ]/xms, $layouts{$name} ];
        for my $single ( 0, 1 ) {
            my @layout = map {
                (     $name eq 'RampCheck' || $name eq 'StairCheck' || $_ eq 'facing' ? 'sint32'
                    : $_ eq 'runs' || $_ eq 'risers' || $_ eq 'treads'                ? 'uint32'
                    : $single                                                         ? 'float'
                    :                                                                   'double'
                ) => $_
            } @{ $FIELDS{$name} };
            register_layout( __PACKAGE__ . '::' . $name . ( $single ? '32' : '64' ), @layout );
        }
    }
    my @detail = qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
        double expected_value double found_value);
    register_layout(
        __PACKAGE__ . '::Detail', @detail,
        'string(32)'  => 'field',
        'string(128)' => 'reason'
    );
    return;
}
1;
__END__
=head1 NAME

Math::RiceMath::ArchGeom::FFI - Internal loader, caller-owned records and buffers

=cut
