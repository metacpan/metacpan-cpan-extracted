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
    return array_binding( $name, $cname, $names, $length, $single );
}

sub array_binding {
    my ( $name, $cname, $names, $length, $single ) = @_;
    my $api   = ffi();
    my $float = $single ? 'float' : 'double';
    my @names = split /[ ]/msx, $names;
    my %width = ( start => 2, end => 2, fef => 6, q => 6, d => 6, load => 4 );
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
