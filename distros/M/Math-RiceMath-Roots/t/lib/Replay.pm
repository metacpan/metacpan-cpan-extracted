package Replay;
use strict;
use warnings;
use Carp     qw(croak);
use Exporter qw(import);
require FFI::Platypus;
require FFI::Platypus::Buffer;
FFI::Platypus::Buffer->import('scalar_to_pointer');
use POSIX qw(HUGE_VAL);
require Math::RiceMath::Roots;
our @EXPORT_OK = qw(catalog fixtures run_record signature routes callback bits64 bits32 from_bits);

sub bits64 { my ($x) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $x; }
sub bits32 { my ($x) = @_; return sprintf '%08x',  unpack 'L<', pack 'f<', $x; }

sub from_bits {
    my ( $bits, $type ) = @_;
    return if $bits eq '-';
    my $single = $type && $type eq 'f32';
    my $integer
        = $single ? hex($bits) : ( hex( substr $bits, 0, 8 ) << 32 ) | hex( substr $bits, 8, 8 );
    return unpack $single ? 'f<' : 'd<', pack $single ? 'L<' : 'Q<', $integer;
}

sub catalog {
    my $path = $ENV{RICEMATH_ROOTS_CATALOG}
        or croak 'RICEMATH_ROOTS_CATALOG must name catalog_results.tsv';
    open my $fh, '<', $path or croak "$path: $!";
    my ( %problems, @records, $end );
    my @lines = <$fh>;
    close $fh or croak $!;
    for my $line (@lines) {
        chomp $line;
        my @f = split /\t/x, $line;
        croak 'record after END' if defined $end;
        if ( $f[0] eq 'P' ) {
            croak 'invalid P record' if @f != 8 || exists $problems{ $f[1] };
            $problems{ $f[1] } = [ @f[ 2 .. 7 ] ];
        }
        elsif ( $f[0] eq 'END' ) {
            croak 'invalid END record' if @f != 2;
            $end = $f[1];
        }
        else {
            croak 'invalid result record'
                if $f[0] !~ /\A[RE]\z/x
                || $f[1] !~ /\Af(?:32|64)\z/x
                || !exists $problems{ $f[2] }
                || @f != ( $f[0] eq 'R' ? 12 : 11 );
            push @records, \@f;
        }
    }
    croak 'catalog count mismatch'
        if keys(%problems) != 204
        || !defined $end
        || $end != @records;
    return ( \%problems, \@records );
}

sub fixtures {
    my ($name) = @_;
    open my $fh, '<', "tests/fixtures/$name" or croak $!;
    my @rows;
    my @lines = <$fh>;
    close $fh or croak $!;
    for my $line (@lines) {
        next if $line =~ /\A\#/x;
        chomp $line;
        my @f = split /\t/x, $line;
        next                        if $f[0] eq 'id';
        croak 'invalid fixture row' if @f != 11;
        push @rows, \@f;
    }
    return \@rows;
}
my %arithmetic = (
    f1 => sub { my ($x) = @_; return $x * ( $x - 1.0 ); },
    f2 => sub { my ($x) = @_; return $x * $x - 1.0; },
    f3 => sub { my ($x) = @_; return $x * ( $x - 1.0 ) * ( $x - 2.0 ) * ( $x - 3.0 ); },
    f4 =>
        sub { my ($x) = @_; return $x > 1.0 ? 1.0 + 0.1 * $x : $x < 1.0 ? -1.0 + 0.1 * $x : 0.0; },
    f5    => sub { my ($x) = @_; return $x != 1.0 ? 1.0 / ( 1.0 - $x ) : 0.0; },
    aps07 => sub {
        my ( $x, $n ) = @_;
        return ( 1.0 + ( 1.0 - $n ) * ( 1.0 - $n ) ) * $x - ( 1.0 - $n * $x ) * ( 1.0 - $n * $x );
    },
    aps11 => sub { my ( $x, $n ) = @_; return _divide( $n * $x - 1.0, ( $n - 1.0 ) * $x ); },
    fun1  => sub { my ($x) = @_; return $x * $x * $x - 2.0 * $x - 5.0; },
    fun2  => sub { my ($x) = @_; return 1.0 - _divide( 1.0, $x * $x ); },
    fun3  => sub { my ($x) = @_; my $d = $x - 3.0; return $d * $d * $d; },
);
my %d1 = (
    f1    => sub { my ($x) = @_; return 2.0 * $x - 1.0; },
    f2    => sub { my ($x) = @_; return 2.0 * $x; },
    f3    => sub { my ($x) = @_; return ( ( 4.0 * $x - 18.0 ) * $x + 22.0 ) * $x - 6.0; },
    aps07 => sub {
        my ( $x, $n ) = @_;
        return ( 1.0 + ( 1.0 - $n ) * ( 1.0 - $n ) ) + 2.0 * $n * ( 1.0 - $n * $x );
    },
    aps11 => sub { my ( $x, $n ) = @_; return _divide( 1.0, ( $n - 1.0 ) * $x * $x ); },
);
my %d2 = (
    f1    => sub { return 2.0; },
    f2    => sub { return 2.0; },
    f3    => sub { my ($x) = @_; return ( 12.0 * $x - 36.0 ) * $x + 22.0; },
    aps07 => sub { my ( undef, $n ) = @_; return -2.0 * $n * $n; },
    aps11 => sub { my ( $x,    $n ) = @_; return _divide( -2.0, ( $n - 1.0 ) * $x * $x * $x ); },
);

sub _divide {
    my ( $a, $b ) = @_;
    return $a / $b if $b != 0;
    return
          ( substr( bits64($a), 0, 1 ) ge '8' ? -1 : 1 )
        * ( substr( bits64($b), 0, 1 ) ge '8' ? -1 : 1 )
        * HUGE_VAL;
}

sub callback {
    my ( $p, $method ) = @_;
    my $family = $p->[1];
    return if !exists $arithmetic{$family};
    my $n = $p->[5] eq '-' ? 0 : from_bits( ( split /,/x, $p->[5] )[0] );
    return sub {
        my ($x) = @_;
        my @v = ( $arithmetic{$family}->( $x, $n ) );
        push @v, $d1{$family}->( $x, $n ) if $method eq 'newton' || $method eq 'halley';
        push @v, $d2{$family}->( $x, $n ) if $method eq 'halley';
        return @v;
    };
}
my $ffi = FFI::Platypus->new( api => 2, lib => $ENV{RICEMATH_ROOTS_LIB} );
my %symbols;

sub run_record {
    my ( $f,   $p,    $perl )  = @_;
    my ( $tag, $type, $index ) = @{$f};
    my $method = $tag eq 'E'    ? 'expand_bracket' : $f->[3];
    my $suffix = $type eq 'f32' ? '_f32'           : q{};
    my @ends
        = $tag eq 'E'
        ? map { from_bits( $_, $type ) } @{$f}[ 3, 4 ]
        : map { from_bits($_) } @{$p}[ 2, 3 ];
    my @args = $tag eq 'E' ? ( factor => 2.0, max_steps => 60 ) : ();
    push @args, from_bits( $p->[4] ) if $method eq 'newton' || $method eq 'halley';
    my ( $result, $error );
    my $ok = eval {
        if ($perl) {
            $result = Math::RiceMath::Roots->can("$method$suffix")
                ->( callback( $p, $method ), @ends, @args );
        }
        else {
            my $symbol = $method eq 'newton' ? 'fd1' : $method eq 'halley' ? 'fd2' : 'f';
            my $name   = "rm_roots_catalog_$symbol$suffix";
            my $ptr    = $symbols{$name} //= $ffi->find_symbol($name) or croak "missing $name";
            my $ctx    = pack 'L', $index;
            @args = ( 2.0, 60 ) if $tag eq 'E';
            ## no critic (Subroutines::ProtectPrivateSubs) -- Catalog replay needs native pointers through the internal test entry.
            $result = Math::RiceMath::Roots::_run_native( $method, $type, $ptr,
                scalar_to_pointer($ctx), @ends, @args );
        }
        1;
    };
    $error = $@  if !$ok;
    croak $error if !$ok && !ref $error;
    return ( $result, $error );
}

sub signature {
    my ( $f, $r, $e ) = @_;
    my $expansion = $f->[0] eq 'E';
    my $bits      = $f->[1] eq 'f32' ? \&bits32 : \&bits64;
    if ($e) {
        return [
            $e->status, $bits->( $e->best ),
            'nan', ( map { $bits->( $e->$_() ) } qw(lo hi) ),
            $e->iterations, $e->evaluations, 0
            ]
            if $e->status == 4 && !$expansion;
        return [ $e->status, ('-') x ( $expansion ? 5 : 7 ) ];
    }
    my @keys = $expansion ? qw(lo hi f_lo f_hi) : qw(root value lo hi);
    my @out  = ( 0, map { $bits->( $r->{$_} ) } @keys );
    push @out, $r->{iterations} if !$expansion;
    push @out, $r->{evaluations};
    push @out, { none => 0, exact_zero => 1, tolerance => 2, no_progress => 3 }->{ $r->{stop} }
        if !$expansion;
    return \@out;
}

sub routes {
    my ( $row, $type, $r ) = @_;
    my ( $root, $h ) = @{$row}[ 6, 10 ];
    my $eps  = $type eq 'f32' ? 2**-23  : 2**-52;
    my $tiny = $type eq 'f32' ? 2**-149 : 2**-1074;
    my $ulp  = abs($root) * $eps;
    my $s    = 2 * ( $ulp > $tiny ? $ulp : $tiny );
    my $w    = $r->{stop} eq 'exact_zero' ? 0 : $r->{hi} - $r->{lo};
    my @fail;
    push @fail, 'O' if !( abs( $r->{root} - $root ) <= $w + $h + $s );

    for my $y ( @{$row}[ 8, 9 ] ) {
        next if $y eq '-';
        push @fail, 'X' if !( abs( $r->{root} - $y ) <= $w + 2 * $h + 8 * 2**-52 * abs($y) + $s );
    }
    return @fail;
}
1;

=head1 NAME

Replay - Catalog and fixture helpers for the Perl binding tests

=head1 DESCRIPTION

Reads generated reference records, runs native and Perl callbacks, compares result
bits, and applies the oracle and SciPy route tolerances.

=cut
