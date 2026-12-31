package Math::RiceMath::Frame::FFI;
use 5.020;
use strict;
use warnings;
{

    ## no critic (Modules::ProhibitMultiplePackages) -- The binding owns its internal record.
    package Math::RiceMath::Frame::FFI::Detail;
    my @fields = qw(code set expected found index expected_value found_value field reason);

    sub size { return 208 }

    sub decode {
        my ( $class, $bytes ) = @_;
        my %self;
        @self{@fields} = unpack 'l< L< Q< Q< Q< d< d< Z32 Z128', pack 'C*', @{$bytes};
        return bless \%self, $class;
    }
    for my $name (@fields) {
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Table accessors.
        no strict 'refs';
        *{$name} = sub { return $_[0]{$name} };
    }

}
use Carp qw(croak);
use Math::RiceMath::Frame::Error;
my $ffi;
my %arguments;

sub arguments {
    my ( $name, $args ) = @_;
    return $arguments{$name} //= [ split /[ ]/msx, $args ];
}

sub ffi {
    return $ffi if $ffi;
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    my $path = Math::RiceMath::Frame::library_path();
    $ffi = FFI::Platypus->new( api => 2 );
    $ffi->lib($path);
    return $ffi;
}

sub binding {
    my ( $name, $cname, $names, $length, $single ) = @_;
    return model_binding( $name, $cname, $names, $single ) if $names =~ /\A(?:frame|truss) /msx;
    return combine_binding( $cname, $single )              if $name  =~ /\Aframe3d_combine/msx;
    return array_binding( $name, $cname, $names, $length, $single );
}

# The C export takes the cases as one row-major block of count rows of len values.
sub combine_binding {
    my ( $cname, $single ) = @_;
    my $float = $single ? 'float' : 'double';
    my $fun
        = ffi()
        ->function( $cname,
        [ "$float\[\]", "$float\[\]", 'size_t', 'size_t', "$float\[\]", 'uint8[208]' ], 'sint32' );
    return sub {
        my @args = @_;
        croak "wrong argument count for frame3d_combine\n" if @args != 2;
        my ( $cases, $factors ) = @args;
        croak "cases must be an array of array references\n"
            if ref $cases ne 'ARRAY' || grep { ref ne 'ARRAY' } @{$cases};
        croak "factors must hold one value per case\n"
            if ref $factors ne 'ARRAY' || @{$factors} != @{$cases};
        my $len = @{$cases} ? @{ $cases->[0] } : 0;
        croak "each case must have the same length\n" if grep { @{$_} != $len } @{$cases};
        my @flat   = map { @{$_} } @{$cases};
        my $out    = [ (0) x $len ];
        my $bytes  = [ (0) x Math::RiceMath::Frame::FFI::Detail->size ];
        my $status = $fun->call( \@flat, $factors, scalar @{$cases}, $len, $out, $bytes );
        Math::RiceMath::Frame::Error->throw( Math::RiceMath::Frame::FFI::Detail->decode($bytes) )
            if $status;
        return $out;
    };
}

# Lengths of the array arguments; points and vectors have three values in 3-D.
sub widths {
    my ($name) = @_;
    return ( start => 3, end => 3, up => 3 ) if $name =~ /\Aframe3d_/msx;
    return ( start => 2, end => 2, fef => 6, q => 6, d => 6, load => 4 );
}

sub array_binding {
    my ( $name, $cname, $names, $length, $single ) = @_;
    my $api   = ffi();
    my $float = $single ? 'float' : 'double';
    my @names = split /[ ]/msx, $names;
    my %width = widths($name);
    my $count = $name =~ /\A(?:work_len|check_slices)/msx;
    my @types = map {
              $count          ? 'size_t'
            : $_ eq 'release' ? 'sint32'
            : $width{$_}      ? "$float\[$width{$_}]"
            : $float
    } @names;
    @types = ( "$float\[\]", 'size_t', "$float\[\]", 'size_t' ) if $name =~ /\Aldlt_solve/msx;
    my @out_type = $length ? ( $count ? 'size_t*' : "$float\[$length]" ) : ();
    my $fun      = $api->function( $cname, [ @types, @out_type, 'uint8[208]' ], 'sint32' );
    return sub {
        my @args = @_;
        croak "wrong argument count for $name\n" if @args != @names;
        for my $j ( 0 .. $#names ) {
            my $w = $width{ $names[$j] };
            croak "$names[$j] must have $w values\n"
                if $w
                && ( ref( $args[$j] ) ne 'ARRAY' || @{ $args[$j] } != $w );
        }
        if ( $name =~ /\Acheck_slices/msx ) {
            @args = ( $args[0], map { scalar @{$_} } @args[ 1 .. 3 ] );
        }
        my $linear = $name =~ /\Aldlt_solve/msx;
        my ( $matrix, $rhs );
        if ($linear) {
            ( $matrix, $rhs ) = map { [ @{$_} ] } @args;
            @args = ( $matrix, scalar @{$matrix}, $rhs, scalar @{$rhs} );
        }
        my $out    = $count ? 0 : [ (0) x $length ];
        my $bytes  = [ (0) x Math::RiceMath::Frame::FFI::Detail->size ];
        my $status = $fun->call( @args, ( $length ? ( $count ? \$out : $out ) : () ), $bytes );
        Math::RiceMath::Frame::Error->throw( Math::RiceMath::Frame::FFI::Detail->decode($bytes) )
            if $status;
        return $linear ? { a => $matrix, b => $rhs } : $out;
    };
}

# Each entry: argument count, C types, and the code that makes the call and the result.
my %skew_band = (
    inclined_rotation => [
        2,
        [qw(real real real[9])],
        sub {
            my ( $call, $cos, $sin ) = @_;
            my $out = [ (0) x 9 ];
            $call->( $cos, $sin, $out );
            return $out;
        }
    ],
    inclined_restrain => [
        5,
        [qw(real[] size_t real[] size_t size_t real real)],
        sub {
            my ( $call, $k, $f, $node, $cos, $sin ) = @_;
            my ( $matrix, $load ) = ( [ @{$k} ], [ @{$f} ] );
            $call->( $matrix, scalar @{$matrix}, $load, scalar @{$load}, $node, $cos, $sin );
            return { k => $matrix, f => $load };
        }
    ],
    inclined_restore => [
        4,
        [qw(real[] size_t size_t real real)],
        sub {
            my ( $call, $v, $node, $cos, $sin ) = @_;
            my $values = [ @{$v} ];
            $call->( $values, scalar @{$values}, $node, $cos, $sin );
            return $values;
        }
    ],
    half_bandwidth => [
        2,
        [qw(real[] size_t size_t size_t*)],
        sub {
            my ( $call, $a, $n ) = @_;
            my $width = 0;
            $call->( [ @{$a} ], scalar @{$a}, $n, \$width );
            return $width;
        }
    ],
    band_from_dense => [
        3,
        [qw(real[] size_t size_t size_t real[] size_t)],
        sub {
            my ( $call, $a, $n, $bw ) = @_;
            my $band = [ (0) x ( $n * ( $bw + 1 ) ) ];
            $call->( [ @{$a} ], scalar @{$a}, $n, $bw, $band, scalar @{$band} );
            return $band;
        }
    ],
    band_ldlt_solve => [
        3,
        [qw(real[] size_t size_t real[] size_t)],
        sub {
            my ( $call, $band, $bw, $b ) = @_;
            my ( $factors, $x ) = ( [ @{$band} ], [ @{$b} ] );
            $call->( $factors, scalar @{$factors}, $bw, $x, scalar @{$x} );
            return { band => $factors, b => $x };
        }
    ],
);

sub skew_band_binding {
    my ($name) = @_;
    my $single = $name =~ /_f32\z/msx;
    my $float  = $single ? 'float' : 'double';
    my ( $count, $types, $body ) = @{ $skew_band{ $name =~ s/_f32\z//msxr } };
    my @types = map {s/\Areal/$float/msxr} @{$types};
    my $fun   = ffi()->function( "rm_frame_$name", [ @types, 'uint8[208]' ], 'sint32' );
    my $call  = sub {
        my @args   = @_;
        my $bytes  = [ (0) x Math::RiceMath::Frame::FFI::Detail->size ];
        my $status = $fun->call( @args, $bytes );
        Math::RiceMath::Frame::Error->throw( Math::RiceMath::Frame::FFI::Detail->decode($bytes) )
            if $status;
        return;
    };
    return sub {
        my @args = @_;
        croak "wrong argument count for $name\n" if @args != $count;
        return $body->( $call, @args );
    };
}

# Numbers with an uncertainty: each input is a number or { value => ..., std_dev => ... }.
sub measured {
    my ( $arg, $name ) = @_;
    return ( $arg, 0 ) if !ref $arg;
    croak
        "$name: an Uncertain object would lose its correlations; pass { value => ..., std_dev => ... } and use the gradient\n"
        if Scalar::Util::blessed($arg);
    croak "$name: a record needs the fields value and std_dev\n"
        if ref $arg ne 'HASH' || !defined $arg->{value} || !defined $arg->{std_dev};
    return ( $arg->{value}, $arg->{std_dev} );
}

sub uncertain_binding {
    my ($base) = @_;
    require Scalar::Util;
    require Math::RiceMath::Frame::UncertainTable;
    my ( $names, $m, $rel ) = @{ $Math::RiceMath::Frame::UncertainTable::TABLE{$base} };
    my $n     = @{$names};
    my @types = ( "double[$n]", "double[$n]", 'opaque', ( $rel ? 'sint32' : () ) );
    push @types, "double[$m]", "double[$m]", "sint32[$m]", 'double[' . ( $m * $n ) . ']',
        'uint8[208]';
    my $fun = ffi()->function( "rm_frame_${base}_propagate", \@types, 'sint32' );
    return sub {
        my @args = @_;
        croak "wrong argument count for $base\n" if @args != $n + $rel;
        my ( @value, @std_dev );
        for my $j ( 0 .. $n - 1 ) {
            my ( $v, $s ) = measured( $args[$j], $names->[$j] );
            push @value,   $v;
            push @std_dev, $s;
        }
        my @out_value   = (0) x $m;
        my @out_std_dev = (0) x $m;
        my @out_note    = (0) x $m;
        my @out_grad    = (0) x ( $m * $n );
        my $bytes       = [ (0) x Math::RiceMath::Frame::FFI::Detail->size ];
        my $status      = $fun->call(
            \@value,     \@std_dev,     undef, ( $rel ? $args[$n] : () ),
            \@out_value, \@out_std_dev, \@out_note, \@out_grad,
            $bytes
        );
        Math::RiceMath::Frame::Error->throw( Math::RiceMath::Frame::FFI::Detail->decode($bytes) )
            if $status;
        my ( @warnings, %unavailable, %seen );
        my @grad = map { [ @out_grad[ $_ * $n .. $_ * $n + $n - 1 ] ] } 0 .. $m - 1;

        for my $k ( 0 .. $m - 1 ) {
            my $kind = $out_note[$k] & 255;
            if ( $kind == 1 ) {
                my $input = $names->[ ( $out_note[$k] >> 8 ) - 1 ];
                push @warnings,
                    "near_limit: input $input: the nominal value plus or minus 2 std_dev leaves its range"
                    if !$seen{$input}++;
            }
            elsif ( $kind == 2 ) {
                $unavailable{$k} = 'no correct std_dev exists for this output';
                ( $out_value[$k], $out_std_dev[$k] ) = ( undef, undef );
            }
        }
        Carp::carp($_) for @warnings;
        return {
            value       => \@out_value,
            std_dev     => \@out_std_dev,
            gradient    => \@grad,
            warnings    => \@warnings,
            unavailable => \%unavailable,
        };
    };
}

# Native pointer/count records retain their backing scalars for the whole C call.
sub model_record {
    my ( $model, $truss, $single ) = @_;
    require FFI::Platypus::Buffer;
    my $t      = $single ? 'f' : 'd';
    my @groups = ( 'nodes', $truss ? 'bars' : 'members', 'supports', 'loads' );
    push @groups, 'member_loads' if !$truss;
    my %format = (
        nodes        => "$t$t",
        bars         => "J J $t$t x![J]",
        members      => "J J $t$t$t l x![J]",
        supports     => "J l3 x![$t] $t$t$t x![J]",
        loads        => "J $t$t$t x![J]",
        member_loads => "J $t$t$t$t$t$t x![J]",
    );
    my %width
        = ( nodes => 2, bars => 4, members => 6, supports => 7, loads => 4, member_loads => 7 );
    my ( @keep, @fields );

    for my $group (@groups) {
        my $rows  = $model->{$group} // [];
        my $bytes = q{};
        for my $row ( @{$rows} ) {
            croak "$group records must have $width{$group} values\n"
                if ref $row ne 'ARRAY' || @{$row} != $width{$group};
            $bytes .= pack $format{$group}, @{$row};
        }
        push @keep, $bytes;
        my ($ptr) = FFI::Platypus::Buffer::scalar_to_buffer( $keep[-1] );
        push @fields, $ptr, scalar @{$rows};
    }
    return ( pack( 'J*', @fields ), \@keep );
}

sub model_binding {
    my ( $name, $cname, $names, $single ) = @_;
    my @names = split /[ ]/msx, $names;
    my $float = $single ? 'float' : 'double';
    my @types = ('opaque');
    for my $arg ( @names[ 1 .. $#names ] ) {
        push @types,
            $arg eq 'max_iter' ? 'size_t' : $arg eq 'tol' ? $float : ( "$float\[\]", 'size_t' );
    }
    my $iterated = $name =~ /\Aframe_solve_p_delta/msx;
    push @types, 'size_t*' if $iterated;
    my $fun = ffi()->function( $cname, [ @types, 'uint8[208]' ], 'sint32' );
    return sub {
        my @args = @_;
        croak "wrong argument count for $name\n"           if @args != @names;
        croak "$names[0] must be a model hash reference\n" if ref $args[0] ne 'HASH';
        my ( $model_bytes, $keep ) = model_record( $args[0], $names[0] eq 'truss', $single );
        my ($ptr) = FFI::Platypus::Buffer::scalar_to_buffer($model_bytes);
        my @call = ($ptr);
        for my $j ( 1 .. $#names ) {
            if ( $names[$j] eq 'max_iter' || $names[$j] eq 'tol' ) {
                push @call, $args[$j];
            }
            else {
                croak "$names[$j] must be an array reference\n" if ref $args[$j] ne 'ARRAY';
                my $count = scalar @{ $args[$j] };
                if ( $name =~ /\Amember_end_forces/msx && $names[$j] eq 'out' ) {
                    croak "out must hold complete six-value vectors\n" if $count % 6;
                    $count /= 6;
                }
                push @call, $args[$j], $count;
            }
        }
        my $steps = 0;
        push @call, \$steps if $iterated;
        my $bytes  = [ (0) x Math::RiceMath::Frame::FFI::Detail->size ];
        my $status = $fun->call( @call, $bytes );
        Math::RiceMath::Frame::Error->throw( Math::RiceMath::Frame::FFI::Detail->decode($bytes) )
            if $status;
        return $iterated ? $steps : undef;
    };
}

1;
__END__
=head1 NAME

Math::RiceMath::Frame::FFI - Internal stateless C binding factory

=head1 DESCRIPTION

Uses the lazy native library discovery in Math::RiceMath::Frame. Each invocation owns its output buffers and C error detail record.

=cut
