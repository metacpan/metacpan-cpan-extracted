#<<<
package Math::RiceMath::Dynamics::FFI;
use 5.020;
use strict;
use warnings;
{
    package Math::RiceMath::Dynamics::FFI::System;    ## no critic (Modules::ProhibitMultiplePackages) -- ABI records live in the assigned internal module.
    use FFI::Platypus::Record;
    record_layout_1( 'double' => 'omega', 'double' => 'zeta' );
    package Math::RiceMath::Dynamics::FFI::System32;    ## no critic (Modules::ProhibitMultiplePackages) -- Precision-specific ABI record.
    use FFI::Platypus::Record;
    record_layout_1( 'float' => 'omega', 'float' => 'zeta' );
    package Math::RiceMath::Dynamics::FFI::Detail;      ## no critic (Modules::ProhibitMultiplePackages) -- Caller-owned ABI error record.
    use FFI::Platypus::Record;
    record_layout_1(split /[ ]/xms, 'sint32 code uint32 set uint64 expected uint64 found '
        . 'uint64 index double expected_value double found_value string(32) field string(128) reason');

}
use FFI::Platypus;
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use File::Basename        qw(dirname);
use Cwd qw(abs_path);
use Config ();
use Math::RiceMath::Dynamics::Error; my $ffi;
my $releases = 'https://github.com/ricemath/ricemath-dynamics/releases';
sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_dynamics_capi.dll', 'libricemath_dynamics_capi.dll' ) if $os eq 'MSWin32';
    return ('libricemath_dynamics_capi.dylib')                                if $os eq 'darwin';
    return ('libricemath_dynamics_capi.so');
}
sub _not_found {
    my ($detail) = @_;
    my $name = join q{ or }, library_names();
    return Math::RiceMath::Dynamics::Error::LibraryNotFound->throw(
        message => "Library not found: set RICEMATH_DYNAMICS_LIB to $name ($detail); "
            . "prebuilt archives: $releases" );
}
sub _first_in {
    my ( $dirs, @names ) = @_;
    for my $dir ( grep { defined && length } @{$dirs} ) {
        for my $name (@names) {
            return "$dir/$name" if -f "$dir/$name";
        }
    }
    return;
}
sub _optional_paths {
    my @found;
    my $alien = eval { require Alien::RiceMath; [ Alien::RiceMath->dynamic_libs ] };
    push @found, grep { -f } @{ $alien // [] };
    my $check = eval { require FFI::CheckLib; [ FFI::CheckLib::find_lib( lib => 'ricemath_dynamics_capi' ) ] };
    push @found, grep { -f } @{ $check // [] };
    return @found;
}
sub find_library {
    my ($root) = @_;
    my @names = library_names();
    my $env = $ENV{RICEMATH_DYNAMICS_LIB};
    if ( defined $env && length $env ) {
        return $env if -f $env;
        _not_found("RICEMATH_DYNAMICS_LIB=$env does not exist");
    }
    my @alien = _optional_paths();
    return $alien[0] if @alien;
    my @share = map { "$_/auto/share/dist/Math-RiceMath-Dynamics" } grep { !ref } @INC;
    my $hit = _first_in( \@share, @names );
    return $hit if defined $hit;
    my @dirs = map { split /\Q$Config::Config{path_sep}\E/xms, $ENV{$_} // q{} }
        $^O eq 'MSWin32' ? qw(LD_LIBRARY_PATH PATH) : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @dirs, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    $hit = _first_in( \@dirs, @names );
    return $hit if defined $hit;
    $root //= abs_path( dirname(__FILE__) . '/../../../../..' );
    $hit = _first_in( ["$root/target/release"], @names ) if defined $root;
    return $hit if defined $hit;
    return _not_found("searched share-dir, system paths and target/release");
}
sub library {
    return $ffi if $ffi;
    my $path = find_library();
    $ffi = FFI::Platypus->new( api => 2 );
    $ffi->lib($path);
    return $ffi;
}
sub marshal {
    my ( $wire, $v, $size, $pack, $single ) = @_; my ( @call, @buffers, @copy );
    for my $token ( @{$wire} ) {
        my ( $key, $shape ) = split /:/xms, $token; my $write = $key =~ s/^\+//xms;
        if ($shape) {
            my $array = $v->{$key};
            Math::RiceMath::Dynamics::Error->from_detail(
                Math::RiceMath::Dynamics::FFI::Detail->new({code=>1+256*(@call+1),
                    field=>$key, reason=>'too short', set=>3,
                    expected=>$size->{$shape}, found=>scalar @{$array}})) if defined $array && @{$array} < $size->{$shape};
            push @buffers, defined $array ? pack( $pack, @{$array}, 0 )             : undef;
            push @call,    defined $array ? ( scalar_to_buffer( $buffers[-1] ) )[0] : undef;
            push @copy, [ $array, $#buffers, $key ] if defined $array && $write;
        }
        elsif ( $key eq 'sys' ) {
            my $class = __PACKAGE__ . ( $single ? '::System32' : '::System' );
            push @buffers, defined $v->{sys} ? $class->new( $v->{sys} )                     : undef;
            push @call,    defined $v->{sys} ? ( scalar_to_buffer( ${ $buffers[-1] } ) )[0] : undef;
        }
        elsif ( $key =~ /^\#(.*)/xms ) { push @call, scalar @{ $v->{$1} // [] } }
        else                           { push @call, $v->{$key} }
    }
    return ( \@call, \@buffers, \@copy );
}
sub binding {
    my ( $name, $args, $wire, $fields, $single ) = @_; my @args   = split /[ ]/xms, $args;
    my @wire   = split /[ ]/xms, $wire;
    my ($real, $pack) = $single ? ('float','f*') : ('double','d*');
    my %type   = ( sys => 'opaque', n => 'size_t', dof => 'size_t', cycles => 'uint32' );
    my @types  = map { /^\#/xms ? 'size_t' : /:/xms ? 'opaque' : $type{$_} // $real } @wire;
    my $helper = $name =~ /_work_len\z/xms;
    push @types, 'record(Math::RiceMath::Dynamics::FFI::Detail)*' if !$helper; my $native;
    return sub {
        $native
            //= library()->function( "rm_dynamics_$name", \@types, $helper ? 'size_t' : 'sint32' );
        my %v;
        @v{@args} = @_;
        if ( $v{matrices} ) {
            @v{qw(m c k)} = @{ $v{matrices} }{qw(m c k)};
            @v{qw(u0 v0)} = @{ $v{init} };
        }
        if ( $v{basis} ) {
            @v{qw(omega2 phi n gamma)} = @{ $v{basis} }{qw(omega2 phi n gamma)};
        }
        my $n    = $v{n} // 0;
        my %size = (n=>$n, nn=>$n*$n, modes=>3*$n*$n, mdof=>2*$n*$n+2*$n, pair=>2, n2=>2*$n);
        for my $key (qw(p ag periods r omega)) {
            $size{$key} = ref $v{$key} eq 'ARRAY' ? scalar @{ $v{$key} } : 0;
        }
        $size{p3}       = 3 * $size{p};
        $size{p4}       = 4 * $size{p};
        $size{ag3}      = 3 * $size{ag};
        $size{periods3} = 3 * $size{periods};
        $size{ag4}      = 4 * $size{ag};
        $size{periods2} = 2 * $size{periods}; my @fields = split /[ ]/xms, $fields;
        $size{result} = scalar @fields;
        $v{result}    = [ (0) x @fields ];
        my ( $call, $buffers, $copy ) = marshal( \@wire, \%v, \%size, $pack, $single );
        return $native->call( @{$call} ) if $helper;
        my $detail = Math::RiceMath::Dynamics::FFI::Detail->new;
        my $status = $native->call( @{$call}, $detail );
        for my $item ( @{$copy} ) {
            my ( $array, $i, $key ) = @{$item};
            next if $status && $key ne 'work' && $name !~ /(?:input_energy|response|constant_ductility)_spectrum/xms;
            my @values = unpack( $pack, $buffers->[$i] );
            @{$array} = @values[ 0 .. $#{$array} ];
        }
        Math::RiceMath::Dynamics::Error->from_detail($detail) if $status;
        return                                                if !@fields;
        return $v{result}[0]                                  if $fields eq 'value'; my %result;
        @result{@fields} = @{ $v{result} };
        return \%result;
    };
}
1;
#>>>
__END__
=head1 NAME

Math::RiceMath::Dynamics::FFI - Internal C library loader and records

=cut
