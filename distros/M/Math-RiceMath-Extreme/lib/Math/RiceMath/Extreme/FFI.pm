#<<<
package Math::RiceMath::Extreme::FFI;
use strict;
use warnings;

package Math::RiceMath::Extreme::FFI::Detail;    ## no critic (Modules::ProhibitMultiplePackages) -- C records need distinct layout classes.
use strict;
use warnings;

sub define {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import;
    return record_layout_1(
        sint32         => q{code},
        uint32         => q{set},
        uint64         => q{expected},
        uint64         => q{found},
        uint64         => q{index},
        double         => q{expected_value},
        double         => q{found_value},
        q{string(32)}  => q{field},
        q{string(128)} => q{reason},
    );
}

package Math::RiceMath::Extreme::FFI::Params;    ## no critic (Modules::ProhibitMultiplePackages) -- C records need distinct layout classes.

sub define {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import;
    return record_layout_1( double => q{loc}, double => q{scale}, double => q{shape} );
}

package Math::RiceMath::Extreme::FFI::Params32;    ## no critic (Modules::ProhibitMultiplePackages) -- C records need distinct layout classes.

sub define {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import;
    return record_layout_1( float => q{loc}, float => q{scale}, float => q{shape} );
}

package Math::RiceMath::Extreme::FFI::LMoments;    ## no critic (Modules::ProhibitMultiplePackages) -- C records need distinct layout classes.

sub define {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import;
    return record_layout_1( double => q{l1}, double => q{l2}, double => q{l3}, double => q{t3} );
}

package Math::RiceMath::Extreme::FFI::LMoments32;    ## no critic (Modules::ProhibitMultiplePackages) -- C records need distinct layout classes.

sub define {
    require FFI::Platypus::Record;
    FFI::Platypus::Record->import;
    return record_layout_1( float => q{l1}, float => q{l2}, float => q{l3}, float => q{t3} );
}

package Math::RiceMath::Extreme::FFI;                ## no critic (Modules::ProhibitMultiplePackages) -- C records need distinct layout classes.
#>>>
use Carp qw(croak);
use Math::RiceMath::Extreme::Error;

my $ffi;

sub library {
    return $ffi if $ffi;
    require Math::RiceMath::Extreme;
    my $path = Math::RiceMath::Extreme::find_library();
    require FFI::Platypus;
    for my $class (qw(Detail Params Params32 LMoments LMoments32)) {
        my $define = __PACKAGE__ . "::${class}::define";
        no strict q{refs};    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Named exports.
        &{$define}();
    }
    $ffi = FFI::Platypus->new( api => 2, lib => $path );
    return $ffi;
}

sub input_types {
    my ( $names, $type ) = @_;
    my @types;
    for my $name ( @{$names} ) {
        push @types,
              $name eq q{data}                                  ? ( "$type\[\]", q{size_t} )
            : $name eq q{cov}                                   ? "$type\[9\]"
            : $name eq q{r} || $name eq q{run} || $name eq q{k} ? q{size_t}
            :                                                     $type;
    }
    return @types;
}

sub prepare {
    my ( $names, @args ) = @_;
    croak q{wrong argument count} if @args != @{$names};
    for my $i ( 0 .. $#{$names} ) {
        next if $names->[$i] ne q{cov};
        my $cov = $args[$i];
        croak q{cov must be a 3 by 3 array reference}
            if ref $cov ne q{ARRAY}
            || @{$cov} != 3
            || grep { ref $_ ne q{ARRAY} || @{$_} != 3 } @{$cov};
        $args[$i] = [ map { @{$_} } @{$cov} ];
    }
    if ( @{$names} && $names->[0] eq q{data} ) {
        my $data = shift @args;
        croak q{data must be an array reference} if ref $data ne q{ARRAY};
        unshift @args, ( @{$data} ? $data : [0] ), scalar @{$data};
    }
    return @args;
}

sub decode {
    my ( $output, $out, $slots ) = @_;
    return { map { $_ => $out->$_ } qw(loc scale shape) } if $output eq q{params};
    return { map { $_ => $out->$_ } qw(l1 l2 l3 t3) }     if $output eq q{lmoments};
    return [ map { $_->[0] } @{$slots} ] if $output eq q{gradient};
    return $out->[0]                     if $output eq q{count} || $output == 1;
    return [ [ @{$out}[ 0 .. 2 ] ], [ @{$out}[ 3 .. 5 ] ], [ @{$out}[ 6 .. 8 ] ] ] if $output == 9;
    return [ [ @{$out}[ 0 .. 1 ] ], [ @{$out}[ 2 .. 3 ] ] ]                        if $output == 4;
    return $out;
}

sub binding {
    my ( $c_name, $names, $output, $single ) = @_;
    my $type         = $single                ? q{float}    : q{double};
    my $layout       = $output eq q{lmoments} ? q{LMoments} : q{Params};
    my $record_class = __PACKAGE__ . q{::} . $layout . ( $single ? q{32} : q{} );
    my $structured   = $output eq q{params} || $output eq q{lmoments};
    my $gradient     = $output eq q{gradient};
    my $length       = $structured ? 1 : $gradient ? 3 : $output eq q{count} ? 1 : $output;
    my $out_type
        = $structured         ? "record($record_class)*"
        : $output eq q{count} ? q{size_t[1]}
        :                       "$type\[$length\]";
    my @outputs  = $gradient ? ( ("$type\[1\]") x 3 ) : ($out_type);
    my $function = library()->function(
        $c_name,
        [   input_types( $names, $type ), @outputs,
            q{record(Math::RiceMath::Extreme::FFI::Detail)*}
        ],
        q{sint32}
    );
    return sub {
        my @args   = prepare( $names, @_ );
        my $detail = Math::RiceMath::Extreme::FFI::Detail->new;
        my $out    = $structured ? $record_class->new : [ (0) x $length ];
        my @slots  = $gradient   ? map { [0] } 1 .. 3 : ($out);
        my $code   = $function->call( @args, @slots, $detail );
        Math::RiceMath::Extreme::Error->from_detail($detail) if $code;
        return decode( $output, $out, \@slots );
    };
}

1;

__END__

=head1 NAME

Math::RiceMath::Extreme::FFI - internal C loader and record layouts

Uses the cross-platform discovery in L<Math::RiceMath::Extreme>. Each call owns its
result and error storage; samples are array references.

=cut
