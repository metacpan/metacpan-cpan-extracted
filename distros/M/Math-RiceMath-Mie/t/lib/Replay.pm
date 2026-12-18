package Replay;

use strict;
use warnings;
use Carp                qw(croak);
use Exporter            qw(import);
use Math::RiceMath::Mie ();

our @EXPORT_OK = qw(read_results from_bits to_bits function_names call_row);

# Argument layout per function: a = x, m, mu; s = x, m; n = plain numbers; i = m, n_medium.
my %LAYOUT = (
    (   map { $_ => 'a' }
            qw(amplitude_s1 amplitude_s2 linear_polarization mueller_s11 mueller_s12 mueller_s33 mueller_s34 phase_function)
    ),
    (   map { ( $_, "s" ) }
            qw(asymmetry coefficients q_abs q_back q_ext q_pr q_sca rayleigh_q_abs rayleigh_q_ext rayleigh_q_sca)
    ),
    ( map { $_ => 'n' } qw(cross_section size_parameter terms work_len) ),
    relative_index => 'i',
);

sub function_names { my @names = sort keys %LAYOUT; return @names }

sub from_bits { my ($hex) = @_; return unpack 'd>', pack 'H16', $hex }

sub to_bits { my ($value) = @_; return unpack 'H16', pack 'd>', $value }

# Read the stream: returns ( \@rows, $end ).
sub read_results {
    my $file = $ENV{RICEMATH_MIE_RESULTS};
    croak 'RICEMATH_MIE_RESULTS must name the native fixture_results.tsv'
        if !defined $file || !length $file;
    open my $in, '<', $file or croak "RICEMATH_MIE_RESULTS file $file: $!";
    my ( @rows, $end );
    my @lines = <$in>;
    close $in or croak "close: $!";
    for my $line (@lines) {
        chomp $line;
        croak 'record after END' if defined $end;
        if ( $line =~ /^END[ ](\d+)$/xms ) { $end = $1; next }
        my @f = split /\t/xms, $line, -1;
        croak 'invalid R record' if @f != 9 || $f[0] ne 'R';
        my %row;
        @row{qw(precision function location args selection code expected field)} = @f[ 1 .. 8 ];
        push @rows, \%row;
    }
    croak 'missing END count' if !defined $end;
    return ( \@rows, $end );
}

sub _flat {
    my ( $row, $got ) = @_;
    if ( $row->{function} eq 'coefficients' ) {
        my ( $n, $part ) = split /:/xms, $row->{selection};
        my $z = $got->{$part}[ $n - 1 ];
        return ( $got->{count}, $z->{re}, $z->{im} );
    }
    return ref $got ? ( $got->{re}, $got->{im} ) : ($got);
}

# Call the public sub; returns ( status, result bits, detail field ).
sub call_row {
    my ($row)  = @_;
    my $name   = $row->{function};
    my $layout = $LAYOUT{$name} or croak "unknown function $name";
    my @v      = map { from_bits($_) } split /,/xms, $row->{args};
    my @args
        = $layout eq 'a' ? ( $v[0], [ @v[ 1, 2 ] ], $v[3] )
        : $layout eq 's' ? ( $v[0], [ @v[ 1, 2 ] ] )
        : $layout eq 'i' ? ( [ @v[ 0, 1 ] ], $v[2] )
        :                  @v;
    my $sub = Math::RiceMath::Mie->can( $name . ( $row->{precision} eq 'f32' ? '_f32' : q{} ) )
        or croak "no public sub for $name";
    my $got = eval { $sub->(@args) };
    if ( my $err = $@ ) {
        croak $err if !ref $err || !$err->can('status');
        my $field = $err->field;
        return ( $err->status, q{-}, ( defined $field && length $field ) ? $field : q{-} );
    }
    my @flat = _flat( $row, $got );
    return ( 0, join( q{,}, map { to_bits($_) } @flat ), q{-} );
}

1;

__END__

=head1 NAME

Replay - read native fixture results and replay them through Math::RiceMath::Mie

=cut
