package Math::RiceMath::Ode::FFI;
use strict;
use warnings;
use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Ode::Error;
my $NAN    = 'NaN' + 0;
my $DETAIL = 'Math::RiceMath::Ode::FFI::Detail';
my @REAL
    = ( { fmt => 'd', size => 8, type => 'double' }, { fmt => 'f', size => 4, type => 'float' } );
my %METHOD = (
    bs23      => 0,
    dopri5    => 1,
    rkf45     => 2,
    cash_karp => 3,
    rk4       => 4,
    euler     => 5,
    midpoint  => 6,
    heun      => 7,
    ralston   => 8,
    ssprk3    => 9,
    rk38      => 10
);
my %WRITTEN = map { $_ => 1 } qw(y k y_new work y_out integral out err a ab b jy jt pivots);
my $PLATYPUS;

my $RELEASES = 'https://github.com/ricemath/ricemath-ode/releases';

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_ode_capi.dll libricemath_ode_capi.dll) if $os eq 'MSWin32';
    return 'libricemath_ode_capi.dylib'                       if $os eq 'darwin';
    return 'libricemath_ode_capi.so';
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

sub _alien_dirs {
    my @dirs;
    eval {
        require Alien::RiceMath;
        push @dirs, Alien::RiceMath->rpath;
        1;
    } or return ();
    return @dirs;
}

sub _checklib_file {
    my $found;
    eval {
        require FFI::CheckLib;
        $found = FFI::CheckLib::find_lib( lib => 'ricemath_ode_capi' );
        1;
    } or return;
    return $found;
}

sub _search_dirs {
    my ($os) = @_;
    my $sep  = $os eq 'MSWin32' ? q{;} : q{:};
    my @dirs = map { split /\Q$sep\E/msx, $ENV{$_} // q{} } qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @dirs, split /\Q$sep\E/msx, $ENV{PATH} // q{} if $os eq 'MSWin32';
    return ( @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib) );
}

sub library_path {
    my $env   = $ENV{RICEMATH_ODE_LIB};
    my @names = library_names();
    if ( defined $env && length $env ) {
        return $env if -f $env;
        return Math::RiceMath::Ode::Error::LibraryNotFound->throw(
            message => "library not found: RICEMATH_ODE_LIB=$env does not exist; see $RELEASES" );
    }
    my $found = _first_in( [ _alien_dirs() ], \@names );
    return $found if $found;
    my @share = map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Ode' ) } @INC;
    $found = _first_in( \@share, \@names );
    return $found if $found;
    $found = _checklib_file() // _first_in( [ _search_dirs($^O) ], \@names );
    return $found if $found;
    my $root = File::Spec->catdir( dirname(__FILE__), (q{..}) x 5, 'target', 'release' );
    $found = _first_in( [$root], \@names );
    return $found if $found;
    return Math::RiceMath::Ode::Error::LibraryNotFound->throw( message =>
            "library not found: set RICEMATH_ODE_LIB to $names[0] (platform file name); prebuilt archives are at $RELEASES"
    );
}

sub platypus {
    return $PLATYPUS if $PLATYPUS;
    require FFI::Platypus;
    require FFI::Platypus::Buffer;
    require FFI::Platypus::Memory;
    {
        ## no critic (Modules::ProhibitMultiplePackages) -- the C detail record needs its own package
        package Math::RiceMath::Ode::FFI::Detail;
        require FFI::Platypus::Record;
        FFI::Platypus::Record::record_layout_1(
            qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
                double expected_value double found_value),
            'string(32)'  => 'field',
            'string(128)' => 'reason'
        );
    }
    my $ffi = FFI::Platypus->new( api => 2, lib => [ library_path() ] );
    for my $f32 ( q{}, '_f32' ) {
        my $real = $f32 ? 'float' : 'double';
        $ffi->type( "($real,opaque,opaque,size_t,opaque)->void"        => "rm_rhs$f32" );
        $ffi->type( "($real,opaque,size_t,opaque)->$real"              => "rm_event$f32" );
        $ffi->type( "($real,opaque,opaque,opaque,size_t,opaque)->void" => "rm_jac$f32" );
    }
    $ffi->type( '(opaque,opaque)->int' => 'rm_observe' );
    return $PLATYPUS = $ffi;
}

sub guarded {
    my ( $st, $run ) = @_;
    return if $st->{failed};
    my $result;
    return $result if eval { $result = $run->(); 1 };
    @{$st}{qw(failed error)} = ( 1, $@ );
    return;
}

sub read_reals {
    my ( $st, $ptr, $n ) = @_;
    return [
        unpack $st->{real}{fmt} . q{*},
        FFI::Platypus::Buffer::buffer_to_scalar( $ptr, $n * $st->{real}{size} )
    ];
}

sub accepted_hash {
    my ( $st, $ptr ) = @_;
    my $fmt = $st->{real}{fmt};
    my ( $t0, $t1, @rest ) = unpack "${fmt}2 J5",
        FFI::Platypus::Buffer::buffer_to_scalar( $ptr, 2 * $st->{real}{size} + 40 );
    my $n    = pop @rest;
    my %step = ( t0 => $t0, t1 => $t1, n => $n );
    @step{qw(y0 y1 f0 f1)} = map { read_reals( $st, $_, $n ) } @rest;
    return \%step;
}

sub closure {
    my ( $st, $name, $code ) = @_;
    my ( $fmt, $size ) = @{ $st->{real} }{qw(fmt size)};
    return sub {
        my ( $t, $yp, $dyp, $n ) = @_;
        return guarded( $st, sub { $code->( accepted_hash( $st, $t ) ) ? 1 : 0 } ) // 1
            if $name eq 'observe';
        return guarded( $st, sub { 0 + $code->( $t, read_reals( $st, $yp, $dyp ) ) } ) // $NAN
            if $name eq 'g';
        my $out
            = guarded( $st, sub { pack "$fmt*", @{ $code->( $t, read_reals( $st, $yp, $n ) ) } } );
        $out = pack "$fmt*", ($NAN) x $n if !defined $out || length $out != $n * $size;
        FFI::Platypus::Memory::memcpy( $dyp, ( FFI::Platypus::Buffer::scalar_to_buffer($out) )[0],
            $n * $size );
        return;
    };
}

sub jac_closure {
    my ( $st,  $code ) = @_;
    my ( $fmt, $size ) = @{ $st->{real} }{qw(fmt size)};
    return sub {
        my ( $t, $yp, $jp, $tp, $n ) = @_;
        my $out
            = guarded( $st, sub { pack "$fmt*", @{ $code->( $t, read_reals( $st, $yp, $n ) ) } } );
        $out = pack "$fmt*", ($NAN) x ( $n * $n + $n )
            if !defined $out || length $out != ( $n * $n + $n ) * $size;
        my $src = ( FFI::Platypus::Buffer::scalar_to_buffer($out) )[0];
        FFI::Platypus::Memory::memcpy( $jp, $src,                   $n * $n * $size );
        FFI::Platypus::Memory::memcpy( $tp, $src + $n * $n * $size, $n * $size );
        return;
    };
}

sub buffer_arg {
    my ( $st, $name, $bytes ) = @_;
    $st->{bufs}{$name} = $bytes . "\0" x 8;
    return ( 'opaque', ( FFI::Platypus::Buffer::scalar_to_buffer( $st->{bufs}{$name} ) )[0] );
}

sub options_arg {
    my ( $st, $name, $given ) = @_;
    my %o;
    @o{qw(rtol atol first_step max_step max_steps)} = ( 1e-3, 1e-6, 0, 9**9**9, 100_000 );
    @o{ keys %{ $given // {} } } = values %{ $given // {} };
    my $layout = $st->{real}{fmt} . '4 L' . ( $st->{f32} ? q{} : ' x4' );
    return buffer_arg( $st, $name, pack $layout, @o{qw(rtol atol first_step max_step max_steps)} );
}

sub accepted_arg {
    my ( $st, $name, $step ) = @_;
    return ( 'opaque', undef ) if !defined $step;
    my $fmt      = $st->{real}{fmt};
    my @pointers = map { ( buffer_arg( $st, "$name.$_", pack "$fmt*", @{ $step->{$_} } ) )[1] }
        qw(y0 y1 f0 f1);
    my $bytes = pack "${fmt}2 J5", @{$step}{qw(t0 t1)}, @pointers, scalar @{ $step->{y0} };
    return buffer_arg( $st, $name, $bytes );
}

# Table tokens select ABI types; a suffix after ':' derives a length from a Perl array.
sub marshal {
    my ( $st, $token, $val ) = @_;
    if ( index( $token, q{=} ) == 0 ) {
        $st->{out} = substr $token, 1;
        return buffer_arg( $st, q{@out}, "\0" x 32 );
    }
    my ( $name, $src ) = split /:/msx, $token;
    my $key = $src // $name;
    my $v   = $val->{$key};
    return ( 'opaque', undef ) if $name eq 'ctx';
    return ( 'size_t', defined $src ? scalar @{$v} : $v )
        if $name =~ /\A(?:\w+_len|stages|n|kl|ku)\z/msx;
    return ( $st->{real}{type}, $v ) if $name =~ /\A(?:t|t0|t1|h|atol|rtol|anorm)\z/msx;
    return ( 'uint32',          $v ) if $name eq 'steps' || $name eq 'q';
    return ( 'int',             $v->{direction} // 0 ) if $name eq 'direction';
    return ( 'int',
        $METHOD{$v} // ( $v =~ /\A(?:[0-9]|10)\z/msx ? $v : croak "unknown tableau $v" ) )
        if $name eq 'method';
    return buffer_arg( $st, $key, pack 'J*', @{$v} ) if $name eq 'pivots';

    if ( $name eq 'jac' ) {
        my $cb = platypus()->closure( jac_closure( $st, $v ) );
        push @{ $st->{keep} }, $cb;
        return ( 'rm_jac' . ( $st->{f32} ? '_f32' : q{} ), $cb );
    }
    return options_arg( $st, $key, $v )  if $name eq 'options';
    return accepted_arg( $st, $key, $v ) if $name eq 'step';

    if ( $name =~ /\A(?:f|g|observe)\z/msx ) {
        my $type = { f => 'rm_rhs', g => 'rm_event', observe => 'rm_observe' }->{$name};
        my $cb   = platypus()->closure( closure( $st, $name, $v ) );
        push @{ $st->{keep} }, $cb;
        return ( $type . ( $st->{f32} && $name ne 'observe' ? '_f32' : q{} ), $cb );
    }
    return buffer_arg( $st, $key, pack( $st->{real}{fmt} . q{*}, @{$v} ) );
}

sub result {
    my ($st) = @_;
    return if !defined $st->{out};
    my ( $kind, $fmt, $buf ) = ( $st->{out}, $st->{real}{fmt}, $st->{bufs}{q{@out}} );
    return unpack $kind eq 'size' ? 'J' : $fmt, $buf if $kind eq 'size' || $kind eq 'real';
    my ( $t, $found, @n )
        = $kind eq 'stats' ? ( undef, undef, unpack 'L5', $buf ) : unpack "$fmt l L5", $buf;
    my %stats;
    @stats{qw(steps accepted rejected evaluations jacobians)} = @n;
    return $kind eq 'stats' ? \%stats : { t => $t, found => $found, stats => \%stats };
}

sub invoke {
    my ( $name, $f32, $perl, $c, @args ) = @_;
    my $ffi = platypus();
    my %val;
    croak "$name: expected " . scalar @{$perl} . ' arguments'
        if @args != @{$perl};
    @val{ @{$perl} } = @args;
    my $st     = { f32 => $f32, real => $REAL[ $f32 ? 1 : 0 ], bufs => {}, keep => [] };
    my @pairs  = map { [ marshal( $st, $_, \%val ) ] } @{$c};
    my $detail = $DETAIL->new;
    my $cname
        = "rm_ode_$name" . ( $f32 && $name !~ /\A(?:richardson_)?work_len\z/msx ? '_f32' : q{} );
    my $function
        = $ffi->function( $cname => [ ( map { $_->[0] } @pairs ), "record($DETAIL)*" ] => 'int' );
    my $code = $function->call( ( map { $_->[1] } @pairs ), $detail );
    $st->{keep} = [];    # Break the state/closure cycle after C releases its callbacks.

    for my $name ( grep { $WRITTEN{$_} && $name ne 'error_norm' } keys %{ $st->{bufs} } ) {
        my $fmt = $name eq 'pivots' ? 'J' : $st->{real}{fmt};
        @{ $val{$name} } = ( unpack "$fmt*", $st->{bufs}{$name} )[ 0 .. $#{ $val{$name} } ];
    }
    ## no critic (ErrorHandling::RequireCarping) -- rethrow the callback exception unchanged
    die $st->{error} if $st->{failed};
    my %field = map { $_ => $detail->$_ }
        qw(set expected found index expected_value found_value field reason);
    s/\0.*//msx for @field{qw(field reason)};
    Math::RiceMath::Ode::Error->throw( status => $code, %field ) if $code;
    return result($st);
}
1;

=for comment Internal layer; see Math::RiceMath::Ode for the public API.
