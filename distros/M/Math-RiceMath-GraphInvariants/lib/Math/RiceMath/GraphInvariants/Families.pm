package Math::RiceMath::GraphInvariants::Families;

use strict;
use warnings;

use Exporter qw(import);
use Math::BigInt lib => 'FastCalc';
use Math::RiceMath::GraphInvariants::Error ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(
    labeled_graph_count connected_labeled_graph_count labeled_tree_count
    unlabeled_graph_count unlabeled_tree_count labeled_rooted_tree_count
    labeled_forest_count unlabeled_rooted_tree_count unlabeled_connected_graph_count
    unlabeled_forest_count labeled_even_graph_count labeled_bicoloured_graph_count
);

my $LIMIT = Math::BigInt->new(2)->bpow(128);

# A Rust u128 result: any value outside 0 .. 2^128 - 1 is the NoValue error.
sub _fit {
    my ($v) = @_;
    Math::RiceMath::GraphInvariants::Error::NoValue->overflow if $v < 0 || $v >= $LIMIT;
    return $v;
}
sub _add { my ( $x, $y ) = @_; return _fit( Math::BigInt->new("$x")->badd("$y") ); }
sub _sub { my ( $x, $y ) = @_; return _fit( Math::BigInt->new("$x")->bsub("$y") ); }
sub _mul { my ( $x, $y ) = @_; return _fit( Math::BigInt->new("$x")->bmul("$y") ); }
sub _pow { my ( $x, $e ) = @_; return _fit( Math::BigInt->new("$x")->bpow($e) ); }

sub _div {
    my ( $x, $y ) = @_;
    my $q = Math::BigInt->new("$x")->bdiv("$y");
    return $q;
}

sub _check_n {
    my ( $n, $max ) = @_;
    return if $n <= $max;
    return Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'n',
        reason => 'n is above the largest value of this function'
    );
}

sub _binomial {
    my ( $n, $k ) = @_;
    $k = $n - $k if $n - $k < $k;
    my $r = Math::BigInt->new(1);
    $r = _div( _mul( $r, $n - $_ ), $_ + 1 ) for 0 .. $k - 1;
    return $r;
}

sub _gcd {
    my ( $x, $y ) = @_;
    ( $x, $y ) = ( $y, $x % $y ) while $y;
    return $x;
}

sub labeled_graph_count {
    my ($n) = @_;
    _check_n( $n, 16 );
    return _pow( 2, $n * ( $n > 0 ? $n - 1 : 0 ) / 2 );
}

sub connected_labeled_graph_count {
    my ($n) = @_;
    _check_n( $n, 16 );
    return Math::BigInt->new(1) if $n == 0;
    my @c = (0) x 17;
    for my $m ( 1 .. $n ) {
        my $sum = 0;
        for my $k ( 1 .. $m - 1 ) {
            my $term = _mul( _mul( _binomial( $m - 1, $k - 1 ), $c[$k] ),
                labeled_graph_count( $m - $k ) );
            $sum = _add( $sum, $term );
        }
        $c[$m] = _sub( labeled_graph_count($m), $sum );
    }
    return $c[$n];
}

sub labeled_tree_count {
    my ($n) = @_;
    _check_n( $n, 28 );
    return Math::BigInt->new(1) if $n < 2;
    return _pow( $n, $n - 2 );
}

# The next partition of n in decreasing lexicographic order, or false at the end.
sub _next_partition {
    my ($parts) = @_;
    my ($i)     = grep { $parts->[$_] > 1 } reverse 0 .. $#{$parts};
    return 0 if !defined $i;
    my $rest = @{$parts} - $i;
    my $v    = $parts->[$i] - 1;
    splice @{$parts}, $i;
    push @{$parts}, $v;
    while ( $rest > 0 ) {
        my $p = $v < $rest ? $v : $rest;
        push @{$parts}, $p;
        $rest -= $p;
    }
    return 1;
}

# The cycle-index term of one partition of n for graphs: (n! / z) 2^edges.
sub _partition_term {
    my ( $parts, $fact ) = @_;
    my ( $z, $run, $previous ) = ( Math::BigInt->new(1), 0, 0 );
    for my $l ( @{$parts} ) {
        ( $run, $previous ) = $l == $previous ? ( $run + 1, $previous ) : ( 1, $l );
        $z = _mul( $z, $l * $run );
    }
    my $e = 0;
    for my $i ( 0 .. $#{$parts} ) {
        $e += int( $parts->[$i] / 2 );
        $e += _gcd( $parts->[$i], $parts->[$_] ) for $i + 1 .. $#{$parts};
    }
    return _mul( _div( $fact, $z ), _pow( 2, $e ) );
}

sub unlabeled_graph_count {
    my ($n) = @_;
    _check_n( $n, 16 );
    return Math::BigInt->new(1) if $n == 0;
    my $fact = Math::BigInt->new(1);
    $fact = _mul( $fact, $_ ) for 1 .. $n;
    my @parts = ($n);
    my $total = 0;
    do { $total = _add( $total, _partition_term( \@parts, $fact ) ); }
        while ( _next_partition( \@parts ) );
    return _div( $total, $fact );
}

my @rooted_counts = ( 0, 1 );
my @rooted_sums   = (0);

sub _rooted_counts {
    my ($n) = @_;
    for my $m ( $#rooted_counts .. $n - 1 ) {
        my $sk = 0;
        $sk = _add( $sk, _mul( $_, $rooted_counts[$_] ) ) for grep { $m % $_ == 0 } 1 .. $m;
        $rooted_sums[$m] = $sk;
        my $sum = 0;
        $sum = _add( $sum, _mul( $rooted_sums[$_], $rooted_counts[ $m - $_ + 1 ] ) ) for 1 .. $m;
        Math::RiceMath::GraphInvariants::Error::NoValue->overflow if $sum % $m != 0;
        $rooted_counts[ $m + 1 ] = _div( $sum, $m );
    }
    return \@rooted_counts;
}

sub unlabeled_tree_count {
    my ($n) = @_;
    _check_n( $n, 84 );
    return Math::BigInt->new(1) if $n < 3;
    my $r     = _rooted_counts($n);
    my $pairs = 0;
    $pairs = _add( $pairs, _mul( $r->[$_], $r->[ $n - $_ ] ) ) for 1 .. $n - 1;
    $pairs = _sub( $pairs, $r->[ $n / 2 ] ) if $n % 2 == 0;
    return _sub( $r->[$n], _div( $pairs, 2 ) );
}

sub labeled_rooted_tree_count {
    my ($n) = @_;
    _check_n( $n, 27 );
    return Math::BigInt->new(0) if $n == 0;
    return _pow( $n, $n - 1 );
}

sub labeled_forest_count {
    my ($n) = @_;
    _check_n( $n, 28 );
    my @forests = ( 1, (0) x 28 );
    for my $m ( 1 .. $n ) {
        my $sum = 0;
        for my $k ( 1 .. $m ) {
            my $term = _mul( _mul( _binomial( $m - 1, $k - 1 ), labeled_tree_count($k) ),
                $forests[ $m - $k ] );
            $sum = _add( $sum, $term );
        }
        $forests[$m] = $sum;
    }
    return Math::BigInt->new( $forests[$n] );
}

sub unlabeled_rooted_tree_count {
    my ($n) = @_;
    _check_n( $n, 84 );
    return Math::BigInt->new( _rooted_counts($n)->[$n] );
}

sub unlabeled_connected_graph_count {
    my ($n) = @_;
    _check_n( $n, 16 );
    my ( @graphs, @log, @connected ) = (1) x 17;
    @log       = (0) x 17;
    @connected = (1) x 17;
    for my $m ( 1 .. $n ) {
        $graphs[$m] = unlabeled_graph_count($m);
        my $count = _mul( $m, $graphs[$m] );
        $count   = _sub( $count, _mul( $log[$_], $graphs[ $m - $_ ] ) ) for 1 .. $m - 1;
        $log[$m] = $count;
        $count   = _sub( $count, _mul( $_, $connected[$_] ) ) for grep { $m % $_ == 0 } 1 .. $m - 1;
        $connected[$m] = _div( $count, $m );
    }
    return Math::BigInt->new( $connected[$n] );
}

sub unlabeled_forest_count {
    my ($n) = @_;
    _check_n( $n, 84 );
    my ( @trees, @divisor_sums ) = (0) x 85;
    @divisor_sums = (0) x 85;
    my @forests = (1) x 85;
    for my $m ( 1 .. $n ) {
        $trees[$m] = unlabeled_tree_count($m);
        my $divisor_sum = 0;
        $divisor_sum = _add( $divisor_sum, _mul( $_, $trees[$_] ) )
            for grep { $m % $_ == 0 } 1 .. $m;
        $divisor_sums[$m] = $divisor_sum;
        my $sum = 0;
        $sum = _add( $sum, _mul( $divisor_sums[$_], $forests[ $m - $_ ] ) ) for 1 .. $m;
        $forests[$m] = _div( $sum, $m );
    }
    return Math::BigInt->new( $forests[$n] );
}

sub labeled_even_graph_count {
    my ($n) = @_;
    _check_n( $n, 17 );
    my $a = $n > 0 ? $n - 1 : 0;
    my $b = $n > 1 ? $n - 2 : 0;
    return _pow( 2, $a * $b / 2 );
}

sub labeled_bicoloured_graph_count {
    my ($n) = @_;
    _check_n( $n, 20 );
    my $sum = 0;
    $sum = _add( $sum, _mul( _binomial( $n, $_ ), _pow( 2, $_ * ( $n - $_ ) ) ) ) for 0 .. $n;
    return Math::BigInt->new($sum);
}

1;

__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Families - Exact counts of graph families

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Families qw(labeled_tree_count);

    print labeled_tree_count(10), "\n";

=head1 DESCRIPTION

Twelve functions, each taking C<n> and giving a Math::BigInt holding the Rust
C<u128> value: C<labeled_graph_count>, C<connected_labeled_graph_count>,
C<labeled_tree_count>, C<unlabeled_graph_count>, C<unlabeled_tree_count>,
C<labeled_rooted_tree_count>, C<labeled_forest_count>,
C<unlabeled_rooted_tree_count>, C<unlabeled_connected_graph_count>,
C<unlabeled_forest_count>, C<labeled_even_graph_count> and
C<labeled_bicoloured_graph_count>. An C<n> above the largest value of the
function throws InvalidInput named C<n>; a result or an intermediate value
outside the C<u128> range throws NoValue. The operation order follows the
Rust code.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
