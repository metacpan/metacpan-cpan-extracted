package Math::RiceMath::FluidChannel::FFI;
use 5.020;
use strict;
use warnings;
use Carp                                qw(croak);
use FFI::Platypus                       ();
use FFI::Platypus::Record               ();
use Math::RiceMath::FluidChannel::Error ();
my $ffi;
END { undef $ffi }

sub library_path {
    require Math::RiceMath::FluidChannel;
    return Math::RiceMath::FluidChannel::library_path();
}

sub instance {
    return $ffi if $ffi;
    my $path = library_path();
    for my $class (qw(Section64 Section32 Culvert64 Culvert32 Reach64 Reach32 Detail)) {
        ( __PACKAGE__ . "::$class" )->_layout();
    }
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib($path);
    $ffi = $loaded;
    return $ffi;
}

sub record_arg {
    my ( $shape, $single, $hash ) = @_;
    croak "$shape expects a hash reference" if ref $hash ne 'HASH';
    my %fields = (
        Section => [qw(width bottom_width side_slope diameter kind)],
        Culvert => [qw(diameter span rise length n entrance_loss barrel)],
        Reach   => [qw(discharge n slope k g)],
    );
    my $class = __PACKAGE__ . "::$shape" . ( $single ? '32' : '64' );
    my $input = $class->new;
    for my $field ( @{ $fields{$shape} } ) { $input->$field( $hash->{$field} // 0 ) }
    return ( "record($class)*", $input );
}

sub call_args {
    my ( $names, $single, $args ) = @_;
    my $scalar = $single ? 'float' : 'double';
    my ( @types, @values );
    for my $name ( @{$names} ) {
        my $value = shift @{$args};
        if ( $name eq 'section' || $name eq 'culvert' || $name eq 'reach' ) {
            my ( $type, $input ) = record_arg( ucfirst($name), $single, $value );
            push @types,  $type;
            push @values, $input;
        }
        elsif ( $name eq 'steps' ) {
            croak 'steps must be an unsigned 32-bit integer'
                if !defined $value
                || ref $value
                || $value !~ /\A[0-9]+\z/xms
                || $value > 4_294_967_295;
            push @types,  'uint32';
            push @values, $value;
        }
        elsif ( $name eq 'depths' || $name eq 'stations' ) {
            croak "$name expects an array reference" if ref $value ne 'ARRAY';
            if ( $name eq 'stations' ) {
                push @types,  "$scalar\[\]", 'size_t';
                push @values, $value,        scalar @{$value};
            }
            else {
                push @types,  'size_t',         "$scalar\[\]";
                push @values, scalar @{$value}, $value;
            }
        }
        else { push @types, $scalar; push @values, $value }
    }
    return ( \@types, \@values );
}

sub make_function {
    my ( $cname, $names, $suffix ) = @_;
    return sub {
        my @args = @_;
        croak "$cname expects " . scalar @{$names} . " arguments" if @args != @{$names};
        my $api    = instance();
        my $single = $suffix eq '_f32';
        my @names  = @{$names};
        if ( $cname =~ /_(?:standard_step_depth|direct_step_length)(?:_f32)?\z/xms ) {
            my %reach;
            @reach{qw(discharge n slope k g)} = splice @args, 1, 5;
            splice @names, 1, 5, 'reach';
            splice @args,  1, 0, \%reach;
        }
        if ( $cname =~ /_direct_step_length(?:_f32)?\z/xms ) {
            my $pair = splice @args, -2, 1;
            croak 'depths must have two elements' if ref $pair ne 'ARRAY' || @{$pair} != 2;
            splice @args, -1, 0, @{$pair};
            splice @names, -2, 1, 'depth_start', 'depth_end';
        }
        my ( $types, $values ) = call_args( \@names, $single, \@args );
        my $detail  = Math::RiceMath::FluidChannel::FFI::Detail->new;
        my $out     = 0;
        my $profile = $cname =~ /_standard_step_profile(?:_f32)?\z/xms;
        my $class   = $cname =~ /_profile_class(?:_f32)?\z/xms;
        if ( !$profile ) {
            push @{$types}, ( $class ? 'sint32*' : $single ? 'float*' : 'double*' );
            push @{$values}, \$out;
        }
        push @{$types}, 'record(Math::RiceMath::FluidChannel::FFI::Detail)*';
        my $native = $api->function( $cname, $types, 'sint32' );
        my $status = $native->call( @{$values}, $detail );
        Math::RiceMath::FluidChannel::Error->from_detail($detail) if $status;

        # Keep Perl's zero-based profile numbers while C uses codes 1 through 12.
        return $profile ? 1 : $class ? $out - 1 : $out;
    };
}

package Math::RiceMath::FluidChannel::FFI::Section64;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep C records with their loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(double width double bottom_width double side_slope double diameter sint32 kind));
}

package Math::RiceMath::FluidChannel::FFI::Section32;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep C records with their loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(float width float bottom_width float side_slope float diameter sint32 kind));
}

package Math::RiceMath::FluidChannel::FFI::Culvert64;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep C records with their loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(double diameter double span double rise double length double n double entrance_loss sint32 barrel)
    );
}

package Math::RiceMath::FluidChannel::FFI::Culvert32;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep C records with their loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(float diameter float span float rise float length float n float entrance_loss sint32 barrel)
    );
}

package Math::RiceMath::FluidChannel::FFI::Reach64;      ## no critic (Modules::ProhibitMultiplePackages) -- Keep C records with their loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(double discharge double n double slope double k double g));
}

package Math::RiceMath::FluidChannel::FFI::Reach32;      ## no critic (Modules::ProhibitMultiplePackages) -- Keep C records with their loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(float discharge float n float slope float k float g));
}

package Math::RiceMath::FluidChannel::FFI::Detail;       ## no critic (Modules::ProhibitMultiplePackages) -- Keep the detail layout with its loader.

sub _layout {
    return FFI::Platypus::Record::record_layout_1(
        qw(sint32 code uint32 set uint64 expected uint64 found uint64 index double expected_value double found_value string(32) field string(128) reason)
    );
}
1;
__END__
=head1 NAME

Math::RiceMath::FluidChannel::FFI - Internal Platypus loader and C records

=cut
