## no critic (Modules::ProhibitMultiplePackages) -- Keep internal FFI records with their loader.
package Math::RiceMath::Mie::FFI;

use strict;
use warnings;
use Cwd            ();
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Mie::Error;

our $VERSION = 'v0.1.2';

my $ERROR = 'Math::RiceMath::Mie::Error';
my $PFX   = 'Math::RiceMath::Mie::FFI::';
my ( $FFI, %FUNCTION );

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return ( 'ricemath_mie_capi.dll', 'libricemath_mie_capi.dll' ) if $os eq 'MSWin32';
    return ('libricemath_mie_capi.dylib')                          if $os eq 'darwin';
    return ('libricemath_mie_capi.so');
}

sub _first_in {
    my ( $dirs, $names ) = @_;
    for my $dir ( @{$dirs} ) {
        next if !defined $dir || $dir eq q{};
        for my $name ( @{$names} ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

sub _optional {
    my ($code) = @_;
    my $found = eval { $code->() };
    return defined $found && -f $found ? $found : undef;
}

sub _search_dirs {
    my $sep = $^O eq 'MSWin32' ? ';' : ':';
    my @dirs;
    for my $var ( 'LD_LIBRARY_PATH', 'DYLD_LIBRARY_PATH', ( $^O eq 'MSWin32' ? 'PATH' : () ) ) {
        push @dirs, split /\Q$sep\E/xms, $ENV{$var} // q{};
    }
    return ( @dirs, '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib' );
}

sub library_path {
    my @names = library_names();
    my $env   = $ENV{RICEMATH_MIE_LIB};
    my $url   = 'https://github.com/ricemath/ricemath-mie/releases';
    if ( defined $env && $env ne q{} ) {
        return $env if -f $env;
        return "${ERROR}::LibraryNotFound"->throw(
            kind_name => 'library_not_found',
            reason    =>
                "library not found: RICEMATH_MIE_LIB is set to a missing file ($env); get a prebuilt archive from $url",
        );
    }
    my $here  = dirname( File::Spec->rel2abs(__FILE__) );
    my $root  = Cwd::abs_path( File::Spec->catdir( $here, ( File::Spec->updir ) x 5 ) );
    my @share = map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Mie) ) } @INC;
    my $found = _optional( sub { require Alien::RiceMath; ( Alien::RiceMath->dynamic_libs )[0] } )
        // _first_in( \@share, \@names )
        // _optional(
        sub { require FFI::CheckLib; FFI::CheckLib::find_lib( lib => 'ricemath_mie_capi' ) } )
        // _first_in( [ _search_dirs() ], \@names ) // (
        defined $root
        ? _first_in( [ File::Spec->catdir( $root, 'target', 'release' ) ], \@names )
        : undef
        );
    return $found if defined $found;
    return "${ERROR}::LibraryNotFound"->throw(
        kind_name => 'library_not_found',
        reason    => 'library not found: set RICEMATH_MIE_LIB to the path of '
            . $names[0]
            . " or get a prebuilt archive from $url",
    );
}

# The records are made on first use, so that the module compiles without FFI::Platypus.
sub _records {
    require FFI::Platypus::Record;
    {

        package Math::RiceMath::Mie::FFI::Complex;
        FFI::Platypus::Record::record_layout_1( double => 're', double => 'im' );
    }
    {

        package Math::RiceMath::Mie::FFI::ComplexF32;
        FFI::Platypus::Record::record_layout_1( float => 're', float => 'im' );
    }
    {

        package Math::RiceMath::Mie::FFI::Detail;
        FFI::Platypus::Record::record_layout_1(
            sint32        => 'code',
            uint32        => 'set',
            uint64        => 'expected',
            uint64        => 'found',
            uint64        => 'index',
            double        => 'expected_value',
            double        => 'found_value',
            'string(32)'  => 'field',
            'string(128)' => 'reason',
        );
    }
    return;
}

sub _ffi {
    return $FFI if $FFI;
    my $lib = library_path();
    require FFI::Platypus;
    require FFI::Platypus::Buffer;
    _records();
    $FFI = FFI::Platypus->new( api => 2, lib => $lib );
    return $FFI;
}

sub _function {
    my ( $cname, $types ) = @_;
    return $FUNCTION{$cname} //= _ffi()->function( $cname => [ @{$types} ] => 'sint32' );
}

sub _scalar_arg {
    my ( $ctx, $name ) = @_;
    push @{ $ctx->{types} }, $ctx->{t};
    push @{ $ctx->{vals} },  $ctx->{args}{$name};
    return;
}

sub _complex_arg {
    my ( $ctx, $name ) = @_;
    my $m = $ctx->{args}{$name};
    my ( $re, $im )
        = ref $m eq 'ARRAY' ? @{$m}
        : ref $m eq 'HASH'  ? @{$m}{qw(re im)}
        :                     ( $m, 0 );
    push @{ $ctx->{types} }, 'record(' . $ctx->{cx} . ')';
    push @{ $ctx->{vals} },  $ctx->{cx}->new( re => $re, im => $im );
    return;
}

sub _buffer_arg {
    my ( $ctx, $name, $count, $bytes ) = @_;
    my $buf = $bytes . ( "\0" x 16 );
    my ($ptr) = FFI::Platypus::Buffer::scalar_to_buffer($buf);
    push @{ $ctx->{types} }, 'opaque', 'size_t';
    push @{ $ctx->{vals} },  $ptr,     $count;
    $ctx->{buf}{$name} = \$buf;
    return;
}

sub _list_arg {
    my ( $ctx, $name ) = @_;
    my @list = @{ $ctx->{args}{$name} };
    return _buffer_arg( $ctx, $name, scalar @list, pack( $ctx->{pk} . '*', @list ) );
}

sub _work_arg {
    my ( $ctx, $name ) = @_;
    my $n = $ctx->{args}{$name};
    if ( !defined $ctx->{args}{x} ) {
        my $max = 1;
        for my $x ( @{ $ctx->{args}{xs} } ) { $max = $x if $x > $max; }
        $ctx->{args}{x} = $max;
    }
    $n //= _count( 'rm_mie_work_len', $ctx );
    return _buffer_arg( $ctx, $name, $n, "\0" x ( 2 * $n * $ctx->{size} ) );
}

sub _out_arg {
    my ( $ctx, $name ) = @_;
    my $n = $ctx->{args}{$name};
    $n //= _count( 'rm_mie_terms', $ctx );
    return _buffer_arg( $ctx, $name, $n, "\0" x ( 2 * $n * $ctx->{size} ) );
}

my %ARG = (
    ( map { $_ => \&_scalar_arg } qw(x mu g u radius wavelength n_medium q c q_ext density) ),
    m          => \&_complex_arg,
    m_particle => \&_complex_arg,
    xs         => \&_list_arg,
    weights    => \&_list_arg,
    work       => \&_work_arg,
    a          => \&_out_arg,
    b          => \&_out_arg,
    c          => \&_out_arg,
    d          => \&_out_arg,
);

sub _context {
    my ( $spec, $args ) = @_;
    my $f32 = $spec->{f32};
    return {
        args  => $args,
        f32   => $f32,
        t     => $f32 ? 'float' : 'double',
        pk    => $f32 ? 'f'     : 'd',
        size  => $f32 ? 4       : 8,
        cx    => $PFX . ( $f32 ? 'ComplexF32' : 'Complex' ),
        types => [],
        vals  => [],
        buf   => {},
    };
}

sub _count {
    my ( $cname, $ctx ) = @_;
    my $spec = {
        cname => $cname . ( $ctx->{f32} ? '_f32' : '' ),
        f32   => $ctx->{f32},
        out   => 'size',
        names => ['x']
    };
    return invoke( $spec, { x => $ctx->{args}{x} } );
}

sub _pairs {
    my ( $ctx, $name, $count ) = @_;
    my @flat = unpack $ctx->{pk} . '*', substr ${ $ctx->{buf}{$name} }, 0,
        $count * 2 * $ctx->{size};
    my @pairs;
    push @pairs, { re => shift @flat, im => shift @flat } while @flat;
    return \@pairs;
}

my %OUT = (
    size => sub {
        my $o;
        return ( 'size_t*', \$o, sub { return $o } );
    },
    real => sub {
        my ($ctx) = @_;
        my $o;
        return ( $ctx->{t} . '*', \$o, sub { return $o } );
    },
    complex => sub {
        my ($ctx) = @_;
        my $r = $ctx->{cx}->new;
        return ( 'record(' . $ctx->{cx} . ')*', $r, sub { return { re => $r->re, im => $r->im } } );
    },
    coef => sub {
        my ($ctx) = @_;
        my $o;
        return (
            'size_t*',
            \$o,
            sub {
                return {
                    count => $o,
                    map { $_ => _pairs( $ctx, $_, $o ) }
                        grep { exists $ctx->{buf}{$_} } qw(a b c d),
                };
            }
        );
    },
);

sub invoke {
    my ( $spec, $args ) = @_;
    _ffi();
    my $ctx = _context( $spec, $args );
    for my $name ( @{ $spec->{names} } ) {

        # c is a coefficient buffer only for coefficient results.
        my $arg = $name eq 'c' && $spec->{out} ne 'coef' ? \&_scalar_arg : $ARG{$name};
        $arg->( $ctx, $name );
    }
    my ( $type, $out, $result ) = $OUT{ $spec->{out} }->($ctx);
    my $detail = "${PFX}Detail"->new;
    push @{ $ctx->{types} }, $type, "record(${PFX}Detail)*";
    push @{ $ctx->{vals} },  $out,  $detail;
    my $code = _function( $spec->{cname}, $ctx->{types} )->( @{ $ctx->{vals} } );

    if ($code) {
        my %d = map { $_ => $detail->$_ }
            qw(set expected found index expected_value found_value field reason);
        s/\0.*//sx for @d{qw(field reason)};
        $ERROR->throw_status( $code, \%d );
    }
    return $result->();
}

1;

__END__

=head1 NAME

Math::RiceMath::Mie::FFI - internal FFI::Platypus plumbing of Math::RiceMath::Mie

=head1 DESCRIPTION

Internal. Finds the C library, defines the records of the C structs and calls
a C function from a table row. Use L<Math::RiceMath::Mie> instead.

=head1 FUNCTIONS

=over 4

=item library_path

The path in C<RICEMATH_MIE_LIB>, else the first library found through
C<Alien::RiceMath>, the share directory, C<FFI::CheckLib>, the library
search paths and C<target/release> under the repository root. The file name is
C<libricemath_mie_capi.so>, C<.dylib> on macOS, or C<ricemath_mie_capi.dll> on
Windows. Dies with C<Math::RiceMath::Mie::Error::LibraryNotFound> when no
library is found.

=item library_names

The file names to try for an operating system name (default C<$^O>).

=item invoke

Calls one C function from a spec hash and an argument hash.

=back

=cut
