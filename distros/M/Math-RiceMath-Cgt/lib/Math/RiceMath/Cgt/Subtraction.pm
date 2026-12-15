package Math::RiceMath::Cgt::Subtraction;

use strict;
use warnings;

use Exporter qw(import);

use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(subtraction_grundy subtraction_period);

my $STEP_LIMIT = 1 << 24;

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $name, reason => $reason );
}

# Check the subtraction set and return its largest element.
sub _width {
    my ($moves) = @_;
    _invalid( 'set', 'must be an array reference' ) if ref $moves ne 'ARRAY';
    my $previous = 0;
    for my $s ( @{$moves} ) {
        my $ok = defined $s && $s =~ m{\A [0-9]+ \z}xms && $s > $previous && $s <= 64;
        _invalid( 'set', 'must be strictly increasing with entries in 1..=64' ) if !$ok;
        $previous = $s;
    }
    _invalid( 'set', 'must not be empty' ) if $previous == 0;
    return $previous;
}

# The mex of the values one move away, $get->( $s ) giving the value $s places back.
sub _mex {
    my ( $moves, $get ) = @_;
    my %seen = map { $get->($_) => 1 } @{$moves};
    my $g    = 0;
    $g++ while $seen{$g};
    return $g;
}

sub subtraction_grundy {
    my ( $moves, $out ) = @_;
    _width($moves);
    _invalid( 'out', 'must be an array reference' ) if ref $out ne 'ARRAY';
    for my $n ( 0 .. $#{$out} ) {
        my @reach = grep { $_ <= $n } @{$moves};
        $out->[$n] = _mex( \@reach, sub { $out->[ $n - $_[0] ] } );
    }
    return 1;
}

# One step of the sliding window of the last $w values.
sub _advance {
    my ( $moves, $window, $w, $steps ) = @_;
    ${$steps}++;
    if ( ${$steps} > $STEP_LIMIT ) {
        Math::RiceMath::Cgt::Error::NoValue->throw(
            reason => 'subtraction cycle search exceeded 2^24 steps' );
    }
    my $next = _mex( $moves, sub { $window->[ $w - $_[0] ] } );
    shift @{$window};
    push @{$window}, $next;
    return;
}

sub _same {
    my ( $x, $y ) = @_;
    return "@{$x}" eq "@{$y}";
}

sub subtraction_period {
    my ($moves) = @_;
    my $w       = _width($moves);
    my @initial = (0) x $w;
    subtraction_grundy( $moves, \@initial );
    my $steps = 0;
    my @hare  = @initial;
    _advance( $moves, \@hare, $w, \$steps );
    my @tortoise = @initial;
    my ( $power, $lambda ) = ( 1, 1 );

    while ( !_same( \@tortoise, \@hare ) ) {
        if ( $power == $lambda ) {
            @tortoise = @hare;
            $power *= 2;
            $lambda = 0;
        }
        _advance( $moves, \@hare, $w, \$steps );
        $lambda++;
    }
    @tortoise = @initial;
    @hare     = @initial;
    _advance( $moves, \@hare, $w, \$steps ) for 1 .. $lambda;
    my $mu = 0;
    while ( !_same( \@tortoise, \@hare ) ) {
        _advance( $moves, \@tortoise, $w, \$steps );
        _advance( $moves, \@hare,     $w, \$steps );
        $mu++;
    }
    return [ $mu, $lambda ];
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Subtraction - Grundy values of subtraction games

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Subtraction qw(subtraction_period);
    my $p = subtraction_period( [ 1, 2 ] );    # [ 0, 3 ]

=head1 DESCRIPTION

Port of the Rust module C<subtraction>. A set is an array reference of strictly
increasing integers in 1..64; anything else throws
C<Math::RiceMath::Cgt::Error::InvalidInput> named C<set>.

=head1 FUNCTIONS

=head2 subtraction_grundy( $moves, $out )

Fills the array reference C<$out> with the Grundy values of heaps 0, 1, and so on.

=head2 subtraction_period( $moves )

The array reference C<[ preperiod, period ]> of the sequence. Throws
C<Math::RiceMath::Cgt::Error::NoValue> when the search needs more than 2**24 steps.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
