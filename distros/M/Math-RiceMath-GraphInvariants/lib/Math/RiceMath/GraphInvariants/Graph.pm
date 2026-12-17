package Math::RiceMath::GraphInvariants::Graph;

## no critic (Modules::ProhibitMultiplePackages, ValuesAndExpressions::ProhibitConstantPragma, NamingConventions::ProhibitAmbiguousNames) -- Rust names, no Readonly in the core, two classes in one file

use strict;
use warnings;

use Math::RiceMath::GraphInvariants::Error ();

our $VERSION = 'v0.1.2';

use constant MAX_VERTICES => 32;
use constant MASK         => 0xFFFF_FFFF;
use constant INVALID      => 'Math::RiceMath::GraphInvariants::Error::InvalidInput';

sub _invalid {
    my ( $name, $reason ) = @_;
    return INVALID->throw( name => $name, reason => $reason );
}

sub _is_count {
    my ($n) = @_;
    return defined $n && $n =~ /\A\d+\z/xms;
}

# The set of the vertices 0..n-1.
sub low_bits {
    my ($n) = @_;
    return $n >= MAX_VERTICES ? MASK : ( 1 << $n ) - 1;
}

# The bit of a vertex; no bit for a vertex out of range.
sub bit {
    my ($v) = @_;
    return _is_count($v) && $v < MAX_VERTICES ? 1 << $v : 0;
}

# The lowest vertex of a set; MAX_VERTICES for the empty set.
sub lowest {
    my ($members) = @_;
    my $v = 0;
    while ( $v < MAX_VERTICES && !( $members & ( 1 << $v ) ) ) {
        $v++;
    }
    return $v;
}

sub _count_ones {
    my ($members) = @_;
    my $count = 0;
    while ($members) {
        $count += $members & 1;
        $members >>= 1;
    }
    return $count;
}

sub new {
    my ( $class, %arg ) = @_;
    my $self = { n => $arg{n} // 0, adj => $arg{adj} // [ (0) x MAX_VERTICES ] };
    return bless $self, $class;
}

sub empty {
    my ( $class, $n ) = @_;
    if ( !_is_count($n) || $n > MAX_VERTICES ) {
        _invalid( 'n', 'must be at most MAX_VERTICES' );
    }
    return $class->new( n => $n );
}

sub from_edges {
    my ( $class, $n, $edges ) = @_;
    my $g = $class->empty($n);
    for my $pair ( @{$edges} ) {
        my ( $u, $v ) = @{$pair};
        _invalid( 'edges', 'a vertex is out of range' ) if $u >= $n || $v >= $n;
        _invalid( 'edges', 'a loop is not allowed' )    if $u == $v;
        _invalid( 'edges', 'an edge is repeated' )      if $g->has_edge( $u, $v );
        $g->_join( $u, $v );
    }
    return $g;
}

sub copy {
    my ($self) = @_;
    return ( ref $self )->new( n => $self->{n}, adj => [ @{ $self->{adj} } ] );
}

sub equals {
    my ( $self, $other ) = @_;
    return $self->{n} == $other->{n} && "@{ $self->{adj} }" eq "@{ $other->{adj} }";
}

sub _join {
    my ( $self, $u, $v ) = @_;
    $self->{adj}[$u] |= bit($v) if $u < MAX_VERTICES;
    $self->{adj}[$v] |= bit($u) if $v < MAX_VERTICES;
    return $self;
}

sub order {
    my ($self) = @_;
    return $self->{n};
}

sub size {
    my ($self) = @_;
    my $twice = 0;
    $twice += _count_ones($_) for @{ $self->{adj} };
    return int $twice / 2;
}

sub has_edge {
    my ( $self, $u, $v ) = @_;
    return ( $self->neighbors($u) & bit($v) ) != 0;
}

sub neighbors {
    my ( $self, $v ) = @_;
    return _is_count($v) && $v < MAX_VERTICES ? $self->{adj}[$v] : 0;
}

sub degree {
    my ( $self, $v ) = @_;
    return _count_ones( $self->neighbors($v) );
}

sub vertex_set {
    my ($self) = @_;
    return low_bits( $self->{n} );
}

sub complement {
    my ($self) = @_;
    my $all    = $self->vertex_set;
    my $g      = ( ref $self )->new( n => $self->{n} );
    for my $v ( 0 .. $self->{n} - 1 ) {
        $g->{adj}[$v] = $all & ~$self->neighbors($v) & ~bit($v) & MASK;
    }
    return $g;
}

sub edges {
    my ($self) = @_;
    return Math::RiceMath::GraphInvariants::Graph::Edges->new($self);
}

sub without_edge {
    my ( $self, $u, $v ) = @_;
    my $g = $self->copy;
    $g->{adj}[$u] &= ~bit($v) & MASK if _is_count($u) && $u < MAX_VERTICES;
    $g->{adj}[$v] &= ~bit($u) & MASK if _is_count($v) && $v < MAX_VERTICES;
    return $g;
}

sub with_edge {
    my ( $self, $u, $v ) = @_;
    my $g = $self->copy;
    if ( _is_count($u) && _is_count($v) && $u != $v && $u < $self->{n} && $v < $self->{n} ) {
        $g->_join( $u, $v );
    }
    return $g;
}

sub without_vertex {
    my ( $self, $v ) = @_;
    return $self->copy if !_is_count($v) || $v >= $self->{n};
    my $g    = ( ref $self )->new( n => $self->{n} - 1 );
    my @kept = grep { $_ != $v } 0 .. $self->{n} - 1;
    for my $slot ( 0 .. $#kept ) {
        my $b = $self->neighbors( $kept[$slot] );
        $g->{adj}[$slot] = ( $b & low_bits($v) ) | ( ( $b >> ( $v + 1 ) ) << $v );
    }
    return $g;
}

sub contract {
    my ( $self, $u, $v ) = @_;
    my ( $lo, $hi ) = $u < $v ? ( $u, $v ) : ( $v, $u );
    return $self->copy if $lo == $hi || $hi >= $self->{n};
    my $g      = $self->copy;
    my $merged = ( $self->neighbors($lo) | $self->neighbors($hi) ) & ~bit($lo) & ~bit($hi);
    for my $w ( 0 .. $self->{n} - 1 ) {
        $g->_join( $lo, $w ) if $merged & bit($w);
    }
    return $g->without_vertex($hi);
}

sub _build {
    my ( $class, $n, $edge ) = @_;
    my $g = $class->empty($n);
    for my $u ( 0 .. $n - 1 ) {
        for my $v ( $u + 1 .. $n - 1 ) {
            $g->_join( $u, $v ) if $edge->( $u, $v );
        }
    }
    return $g;
}

sub path {
    my ( $class, $n ) = @_;
    return $class->_build( $n, sub { my ( $u, $v ) = @_; return $v == $u + 1; } );
}

sub cycle {
    my ( $class, $n ) = @_;
    _invalid( 'n', 'a cycle needs at least 3 vertices' ) if !_is_count($n) || $n < 3;
    return $class->_build( $n,
        sub { my ( $u, $v ) = @_; return $v == $u + 1 || ( $u == 0 && $v == $n - 1 ); } );
}

sub complete {
    my ( $class, $n ) = @_;
    return $class->_build( $n, sub { return 1; } );
}

sub complete_bipartite {
    my ( $class, $size_a, $size_b ) = @_;
    my $n = _is_count($size_a) && _is_count($size_b) ? $size_a + $size_b : MAX_VERTICES + 1;
    _invalid( 'a', 'a + b must be at most MAX_VERTICES' ) if $n > MAX_VERTICES;
    return $class->_build( $n, sub { my ( $u, $v ) = @_; return $u < $size_a && $v >= $size_a; } );
}

sub star {
    my ( $class, $n ) = @_;
    _invalid( 'n', 'a star needs at least 1 vertex' ) if !_is_count($n) || $n == 0;
    return $class->_build( $n, sub { my ($u) = @_; return $u == 0; } );
}

sub wheel {
    my ( $class, $n ) = @_;
    _invalid( 'n', 'a wheel needs at least 4 vertices' ) if !_is_count($n) || $n < 4;
    return $class->_build(
        $n,
        sub {
            my ( $u, $v ) = @_;
            return $u == 0 || $v == $u + 1 || ( $u == 1 && $v == $n - 1 );
        }
    );
}

sub hypercube {
    my ( $class, $d ) = @_;
    _invalid( 'd', 'must be at most 5' ) if !_is_count($d) || $d > 5;
    return $class->_build(
        1 << $d,
        sub {
            my ( $u, $v ) = @_;
            my $x = $u ^ $v;
            return !( $x & ( $x - 1 ) );
        }
    );
}

sub grid {
    my ( $class, $r, $c ) = @_;
    my $n = _is_count($r) && _is_count($c) ? $r * $c : MAX_VERTICES + 1;
    _invalid( 'r', 'r * c must be at most MAX_VERTICES' ) if $n > MAX_VERTICES;
    return $class->_build( $n,
        sub { my ( $u, $v ) = @_; return ( $v == $u + 1 && $v % $c != 0 ) || $v == $u + $c; } );
}

sub petersen {
    my ($class) = @_;
    my $g = $class->new( n => 10 );
    for my $i ( 0 .. 4 ) {
        $g->_join( $i,     ( $i + 1 ) % 5 );
        $g->_join( $i,     $i + 5 );
        $g->_join( 5 + $i, 5 + ( $i + 2 ) % 5 );
    }
    return $g;
}

package Math::RiceMath::GraphInvariants::Graph::Edges;

sub new {
    my ( $class, $g ) = @_;
    my $rest = $g->neighbors(0) & ~Math::RiceMath::GraphInvariants::Graph::low_bits(1);
    return bless { g => $g, u => 0, rest => $rest }, $class;
}

# The next edge [u, v] with u < v, or undef at the end (Rust Iterator::next).
sub next_edge {
    my ($self) = @_;
    my $g = $self->{g};
    while ( $self->{rest} == 0 ) {
        $self->{u}++;
        return if $self->{u} >= $g->order;
        my $above = ~Math::RiceMath::GraphInvariants::Graph::low_bits( $self->{u} + 1 );
        $self->{rest} = $g->neighbors( $self->{u} ) & $above;
    }
    my $v = Math::RiceMath::GraphInvariants::Graph::lowest( $self->{rest} );
    $self->{rest} &= $self->{rest} - 1;
    return [ $self->{u}, $v ];
}

1;

__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Graph - A simple undirected graph of at most 32 vertices

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Graph ();

    my $g = Math::RiceMath::GraphInvariants::Graph->from_edges( 3, [ [ 0, 1 ], [ 1, 2 ] ] );
    my $it = $g->edges;
    while ( my $edge = $it->next_edge ) { print "@{$edge}\n" }

=head1 DESCRIPTION

The port of C<src/graph.rs>. The fields are C<n> (the vertex count) and C<adj>
(one 32-bit adjacency set per vertex). A bad input throws
C<Math::RiceMath::GraphInvariants::Error::InvalidInput> with the argument name of the Rust function.

=head2 Constructors

C<new>, C<empty>, C<from_edges>, C<path>, C<cycle>, C<complete>,
C<complete_bipartite>, C<star>, C<wheel>, C<hypercube>, C<grid>, C<petersen>.

=head2 Methods

C<order>, C<size>, C<has_edge>, C<neighbors>, C<degree>, C<vertex_set>,
C<complement>, C<edges>, C<without_edge>, C<with_edge>, C<without_vertex>,
C<contract>, C<copy>, C<equals>. An edit returns a new graph. The functions
C<low_bits>, C<bit> and C<lowest> are the bit helpers.

=head2 Math::RiceMath::GraphInvariants::Graph::Edges

The iterator of C<edges>. The method C<next_edge> returns C<[u, v]> with
C<u E<lt> v> in ascending order, then C<undef>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
