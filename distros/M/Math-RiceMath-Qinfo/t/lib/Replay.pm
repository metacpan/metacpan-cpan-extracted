package Replay;

use strict;
use warnings;
use Exporter 'import';
use Carp                  qw(croak);
use Math::RiceMath::Qinfo ();

our @EXPORT_OK = qw(double_bits single_bits real_from_hex real_hex read_results call_row names);

# Bits of a real as a 64 bit word; bits of a real as a 32 bit word.
sub double_bits { my ($x) = @_; return unpack 'Q<', pack 'd<', $x }
sub single_bits { my ($x) = @_; return unpack 'L<', pack 'f<', $x }

# A real from the 16 hex digits of its 64 bit word, and the digits of a real.
sub real_from_hex { my ($text) = @_; return unpack 'd<', pack 'Q<', hex $text }
sub real_hex { my ($x) = @_; return sprintf '%016x', double_bits($x) }

# Reads the result file: the rows (array of array refs of the nine fields) and the END count.
sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!\n";
    my @lines = <$fh>;
    close $fh or croak "cannot close $path: $!\n";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        if ( $line =~ m{\AEND\s+(\d+)\z}msx ) { $end = $1; next }
        croak "row after END: $line\n" if defined $end;
        my @field = split /\t/msx, $line, -1;
        croak "bad line: $line\n" if @field != 9 || $field[0] ne 'R';
        push @rows, \@field;
    }
    return ( \@rows, $end );
}

sub _list { my ($text) = @_; return $text eq q{-} ? () : split /,/msx, $text }

# A buffer of $n reals; the first $n reals of an array and the rest of it.
sub _z { my ($n) = @_; return [ (0) x $n ] }

sub _cut {
    my ( $array, $n ) = @_;
    $n = @{$array} if $n > @{$array};
    my @head = @{$array}[ 0 .. $n - 1 ];
    my @tail = @{$array}[ $n .. $#{$array} ];
    return ( \@head, \@tail );
}

# One entry for each function: gets the public sub, the integer arguments and the real arguments,
# makes the call as the Rust adapter does (same split, same buffer sizes), gives the flat reals.
# Integer positions: all of them are dimensions, except the keep or which flag (last) of the
# partial trace and transpose, the channel code of qubit_channel_kraus and the Pauli codes.
my %CALL = (
    hermitian_eigenvalues => sub {
        my ( $f, $i, $a ) = @_;
        my ( $d, $v ) = ( $i->[0], _z( $i->[0] ) );
        $f->( $d, $a, $v, _z( 2 * $d * $d ) );
        return @{$v};
    },
    hermitian_eigen => sub {
        my ( $f, $i, $a ) = @_;
        my ( $d, $v, $w ) = ( $i->[0], _z( $i->[0] ), _z( 2 * $i->[0]**2 ) );
        $f->( $d, $a, $v, $w, _z( 2 * $d * $d ) );
        return ( @{$v}, @{$w} );
    },
    psd_sqrt => sub {
        my ( $f, $i, $a ) = @_;
        my ( $d, $o ) = ( $i->[0], _z( 2 * $i->[0]**2 ) );
        $f->( $d, $a, $o, _z( 4 * $d * $d ) );
        return @{$o};
    },
    density_from_ket => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z( 2 * $i->[0]**2 );
        $f->( $i->[0], $a, $o );
        return @{$o};
    },
    purity => sub { my ( $f, $i, $a ) = @_; return $f->( $i->[0], $a ) },
    kron   => sub {
        my ( $f, $i, $a ) = @_;
        my ( $d, $db )    = @{$i};
        my ( $x, $y )     = _cut( $a, 2 * $d * $d );
        my $o = _z( 2 * ( $d * $db )**2 );
        $f->( $d, $x, $db, $y, $o );
        return @{$o};
    },
    partial_trace => sub {
        my ( $f, $i, $a )     = @_;
        my ( $d, $db, $keep ) = @{$i};
        my $k = $keep ? $db : $d;
        my $o = _z( 2 * $k * $k );
        $f->( $d, $db, $keep, $a, $o );
        return @{$o};
    },
    partial_transpose => sub {
        my ( $f, $i,  $a )     = @_;
        my ( $d, $db, $which ) = @{$i};
        my $o = _z( 2 * ( $d * $db )**2 );
        $f->( $d, $db, $which, $a, $o );
        return @{$o};
    },
    negativity => sub {
        my ( $f, $i, $a ) = @_;
        return $f->( @{$i}[ 0, 1 ], $a, _z( 4 * ( $i->[0] * $i->[1] )**2 ) );
    },
    log_negativity => sub {
        my ( $f, $i, $a ) = @_;
        return $f->( @{$i}[ 0, 1 ], $a, _z( 4 * ( $i->[0] * $i->[1] )**2 ) );
    },
    shannon_entropy           => sub { my ( $f, $i, $a ) = @_; return $f->($a) },
    concurrence               => sub { my ( $f, $i, $a ) = @_; return $f->( $a, _z(128) ) },
    entanglement_of_formation => sub { my ( $f, $i, $a ) = @_; return $f->( $a, _z(128) ) },
    bloch_vector              => sub { my ( $f, $i, $a ) = @_; return @{ $f->($a) } },
    density_from_bloch        => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z(8);
        $f->( [ @{$a}[ 0 .. 2 ] ], $o );
        return @{$o};
    },
    pauli_expectation   => sub { my ( $f, $i, $a ) = @_; return $f->( $i, $a ) },
    von_neumann_entropy => sub {
        my ( $f, $i, $a ) = @_;
        return $f->( $i->[0], $a, _z( 8 * $i->[0]**2 ) );
    },
    relative_entropy => sub {
        my ( $f, $i, $a ) = @_;
        my ( $rho, $sigma ) = _cut( $a, 2 * $i->[0]**2 );
        return $f->( $i->[0], $rho, $sigma, _z( 8 * $i->[0]**2 ) );
    },
    fidelity => sub {
        my ( $f, $i, $a ) = @_;
        my ( $rho, $sigma ) = _cut( $a, 2 * $i->[0]**2 );
        return $f->( $i->[0], $rho, $sigma, _z( 8 * $i->[0]**2 ) );
    },
    trace_distance => sub {
        my ( $f, $i, $a ) = @_;
        my ( $rho, $sigma ) = _cut( $a, 2 * $i->[0]**2 );
        return $f->( $i->[0], $rho, $sigma, _z( 8 * $i->[0]**2 ) );
    },
    bures_distance => sub {
        my ( $f, $i, $a ) = @_;
        my ( $rho, $sigma ) = _cut( $a, 2 * $i->[0]**2 );
        return $f->( $i->[0], $rho, $sigma, _z( 8 * $i->[0]**2 ) );
    },
    renyi_entropy => sub {
        my ( $f, $i, $a ) = @_;
        my ( $alpha, $rho ) = _cut( $a, 1 );
        return $f->( $i->[0], $alpha->[0], $rho, _z( 8 * $i->[0]**2 ) );
    },
    qubit_channel_kraus => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z(32);
        my $n = $f->( $i->[0], $a->[0], $o );
        return ( $n + 0, @{$o}[ 0 .. 8 * $n - 1 ] );
    },
    apply_kraus => sub {
        my ( $f, $i, $a ) = @_;
        my $d = $i->[0];
        my ( $k, $r ) = _cut( $a, @{$a} > 2 * $d * $d ? @{$a} - 2 * $d * $d : 0 );
        my $o = _z( 2 * $d * $d );
        $f->( $d, $k, $r, $o, _z( 2 * $d * $d ) );
        return @{$o};
    },
    depolarize => sub {
        my ( $f, $i, $a ) = @_;
        my ( $p, $r ) = _cut( $a, 1 );
        my $o = _z( 2 * $i->[0]**2 );
        $f->( $i->[0], $p->[0], $r, $o );
        return @{$o};
    },
    choi_from_kraus => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z( 2 * $i->[0]**4 );
        $f->( $i->[0], $a, $o );
        return @{$o};
    },
    superoperator_from_kraus => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z( 2 * $i->[0]**4 );
        $f->( $i->[0], $a, $o );
        return @{$o};
    },
    ptm_from_kraus => sub {
        my ( $f, $i, $a ) = @_;
        my $dim = $i->[0] < 8 ? 1 << $i->[0] : 1;
        my $o   = _z( $dim**4 );
        $f->( $i->[0], $a, $o, _z( 6 * $dim * $dim ) );
        return @{$o};
    },
    kraus_from_choi => sub {
        my ( $f, $i, $a ) = @_;
        my ( $d, $size ) = ( $i->[0], $i->[0]**4 );
        my $o = _z( 2 * $size );
        my $n = $f->( $d, $a, $o, _z( 4 * $size ) );
        return ( $n + 0, @{$o}[ 0 .. 2 * $n * $d * $d - 1 ] );
    },
    haar_state => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z( 2 * $i->[0] );
        $f->( $i->[0], $a, $o );
        return @{$o};
    },
    haar_unitary => sub {
        my ( $f, $i, $a ) = @_;
        my $o = _z( 2 * $i->[0]**2 );
        $f->( $i->[0], $a, $o );
        return @{$o};
    },
);

# The names of the functions of the table.
sub names { my @names = sort keys %CALL; return @names }

# Replays one row through the public sub of its precision. Gives (status, result hex or '-', field).
sub call_row {
    my ($row) = @_;
    my ( undef, $precision, $name, undef, $ints, $args ) = @{$row};
    my $entry  = $CALL{$name} or return ( -1, q{-}, "no table entry for $name" );
    my $public = $precision eq 'f32' ? "${name}_f32" : $name;
    my $sub    = Math::RiceMath::Qinfo->can($public) or return ( -1, q{-}, "no sub $public" );
    my @reals  = map { real_from_hex($_) } _list($args);
    my @result = eval { $entry->( $sub, [ _list($ints) ], \@reals ) };
    if ( my $error = $@ ) {
        return ( -1, q{-}, "$error" ) if !ref $error || !$error->can('status');
        my $field = $error->field;
        return ( $error->status, q{-}, $field eq q{} ? q{-} : $field );
    }
    return ( 0, @result ? join( q{,}, map { real_hex($_) } @result ) : q{-}, q{-} );
}

1;

__END__

=head1 NAME

Replay - helpers of the fixture replay test

=head1 DESCRIPTION

Reads the file of fixture results and replays each row through the public subs of
L<Math::RiceMath::Qinfo>. The bit helpers use the little-endian codes of C<pack>: 64-bit integer, double, 32-bit integer and float.

=cut
