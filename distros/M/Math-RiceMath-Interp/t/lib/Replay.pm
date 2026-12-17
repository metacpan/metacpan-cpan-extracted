package Replay;
use strict;
use warnings;
use Carp                   qw(croak);
use Math::RiceMath::Interp ();
use Scalar::Util           qw(blessed);
our $VERSION = '0.1.2';

# Public subs of the Perl dist for the Rust trace function names.
my @REPLAYED = qw(find_interval akima_slopes makima_slopes pchip_slopes
    periodic_spline_slopes cubic_spline_slopes bilinear bicubic_slopes bicubic);

# Positions (0-based, after the name) of integer arguments in each trace line.
my %INTEGER_ARGS = (
    find_interval          => [],
    cubic_spline_slopes    => [2],
    periodic_spline_slopes => [0],
    akima_slopes           => [0],
    makima_slopes          => [0],
    pchip_slopes           => [0],
    bilinear               => [ 2, 3 ],
    bicubic                => [ 2, 3 ],
);

sub functions { return @REPLAYED }

sub integer_args { my ($name) = @_; return @{ $INTEGER_ARGS{$name} // [] } }

# Bit helpers: 64-bit hex words to doubles and back; f32 values are held as doubles.
sub bits_to_double { my ($hex) = @_; return unpack 'd<', scalar reverse pack 'H16', $hex }
sub double_to_bits { my ($v)   = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $v }
sub float_bits     { my ($v)   = @_; return sprintf '%08x',  unpack 'L<', pack 'f<', $v }

sub decode {
    my ($text) = @_;
    return [] if $text eq q{-};
    return [ map { bits_to_double($_) } split /,/msx, $text ];
}

sub encode {
    my ($values) = @_;
    return q{-} if !@{$values};
    return join q{,}, map { double_to_bits($_) } @{$values};
}

# Reads the file. Returns ( \@lines, $end ) where each line is a hash.
sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @text = <$fh>;
    close $fh or croak "$path: $!";
    my ( @lines, $end );
    for my $line (@text) {
        chomp $line;
        croak 'END is not the last line' if defined $end;
        if ( $line =~ /\AEND[ ](\d+)\z/msx ) { $end = $1; next }
        my %row;
        @row{qw(tag precision file case name rule args status result field)} = split /\t/msx, $line;
        croak "bad line: $line" if $row{tag} ne 'C' && $row{tag} ne 'R';
        push @lines, \%row;
    }
    return ( \@lines, $end );
}

sub call_public {
    my ( $name, @args ) = @_;
    return Math::RiceMath::Interp->can($name)->(@args);
}

# Runs one line through the public sub. Returns ( status, \@result, $field ).
sub run_line {
    my ($row)  = @_;
    my $name   = $row->{name};
    my $suffix = $row->{precision} eq 'f32' ? '_f32' : q{};
    my @a      = @{ decode( $row->{args} ) };
    my $rule   = $row->{rule};
    my ( $status, $field, @out ) = ( 0, q{-} );
    my $ok = eval { @out = _dispatch( $name . $suffix, $name, $rule, \@a ); 1 };
    if ( !$ok ) {
        my $e = $@;
        croak $e if !blessed($e) || !$e->can('status');

        # The trace stores the core kind; C also encodes the argument position.
        return ( $e->status & 255, [], $e->field || q{-} );
    }
    return ( $status, \@out, $field );
}

sub _dispatch {
    my ( $public, $name, $rule, $a ) = @_;
    my @a    = @{$a};
    my $take = sub { return [ splice @a, 0, $_[0] ] };
    if ( $name eq 'find_interval' ) {
        my $t = shift @a;
        return ( call_public( $public, \@a, $t ) );
    }
    if ( $name =~ /\Abi(?:linear|cubic)/msx ) {
        my @p = $name eq 'bicubic_slopes' ? () : splice @a, 0, 2;
        my ( $nx, $ny ) = splice @a, 0, 2;
        my @grid = map { $take->($_) } ( $nx, $ny, $nx * $ny );
        if ( !@p ) {
            my $d = [ (0) x ( 3 * $nx * $ny ) ];
            call_public( $public, @grid, [ (0) x ( 3 * ( $nx > $ny ? $nx : $ny ) ) ], $d );
            return @{$d};
        }
        push @grid, \@a if $name eq 'bicubic';
        my $r = call_public( $public, @grid, \@p, $rule );
        return @{$r}{qw(value dx dy)};
    }
    my @end  = $name eq 'cubic_spline_slopes' ? splice @a, 0, 2 : ();
    my $n    = shift @a;
    my @args = ( $take->($n), \@a );
    push @args, { kind => $rule, left => $end[0], right => $end[1] } if @end;
    push @args, [ (0) x ( 2 * $n ) ] if $name =~ /spline/msx;
    my $d = [ (0) x $n ];
    call_public( $public, @args, $d );
    return @{$d};
}

1;

__END__

=head1 NAME

Replay - helpers for replaying the fixture results through Math::RiceMath::Interp

=head1 DESCRIPTION

Reads the results file, converts bit words, and maps each Rust function name to
the public sub of the Perl dist. Used only by F<t/10-replay.t>.

=cut
