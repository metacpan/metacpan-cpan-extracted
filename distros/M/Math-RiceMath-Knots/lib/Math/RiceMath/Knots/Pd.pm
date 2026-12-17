package Math::RiceMath::Knots::Pd;

use strict;
use warnings;
use integer;

use Math::RiceMath::Knots::Error;

our $VERSION = 'v0.1.2';

my $MAX_CROSSINGS = 64;
my $NONE          = 65_535;

my $INVALID   = 'Math::RiceMath::Knots::Error::InvalidInput';
my $MAX_EDGES = 2 * $MAX_CROSSINGS;

sub bad { my ($s) = @_; return $INVALID->throw( 'crossings', $s ) }

sub dart { my ( $x, $p ) = @_; return 4 * $x + $p }

sub label_at {
    my ( $cr, $d ) = @_;
    my $t = $cr->[ $d / 4 ];
    return $t ? ( $t->[ $d % 4 ] // 0 ) : 0;
}

sub other {
    my ( $occ, $e, $d ) = @_;
    my $o = $occ->[$e] or return $NONE;
    return $o->[0] == $d ? $o->[1] : $o->[0];
}

sub occurrences {
    my ($cr)  = @_;
    my $edges = 2 * @{$cr};
    my @occ   = map { [ $NONE, $NONE ] } 0 .. $MAX_EDGES;
    for my $x ( 0 .. $#{$cr} ) {
        for my $p ( 0 .. 3 ) {
            my $e = $cr->[$x][$p];
            bad('a label is outside 1..=2n')
                if !defined $e || $e !~ m{\A\d+\z}xms || $e == 0 || $e > $edges;
            my $o = $occ[$e];
            if    ( $o->[0] == $NONE ) { $o->[0] = dart( $x, $p ) }
            elsif ( $o->[1] == $NONE ) { $o->[1] = dart( $x, $p ) }
            else                       { bad('a label appears more than twice') }
        }
    }
    bad('a label appears once') if grep { $occ[$_][1] == $NONE } 1 .. $edges;
    return \@occ;
}

sub faces {
    my ( $cr, $occ ) = @_;
    my @seen;
    my $count = 0;
    for my $d0 ( 0 .. 4 * @{$cr} - 1 ) {
        next if $seen[$d0];
        $count++;
        my $d = $d0;
        while ( $d < 4 * $MAX_CROSSINGS && !$seen[$d] ) {
            $seen[$d] = 1;
            my $o = other( $occ, label_at( $cr, $d ), $d );
            $d = ( $o / 4 ) * 4 + ( $o % 4 + 1 ) % 4;
        }
    }
    return $count;
}

sub pieces {
    my ( $cr, $occ ) = @_;
    my @parent = 0 .. $MAX_CROSSINGS - 1;
    my $find   = sub {
        my ($n) = @_;
        while ( $parent[$n] != $n ) { $n = $parent[$n] }
        return $n;
    };
    for my $e ( 1 .. 2 * @{$cr} ) {
        my ( $ra, $rb ) = map { $find->( $_ / 4 ) } @{ $occ->[$e] };
        $parent[$ra] = $rb;
    }
    return scalar grep { $find->($_) == $_ } 0 .. $#{$cr};
}

# The length k of the component from edge m leaving by dart h0, or undef.
sub direction {
    my ( $cr, $occ, $m, $h0 ) = @_;
    my ( $e, $h, $k ) = ( $m, $h0, 1 );
    while (1) {
        my $tail = other( $occ, $e, $h );
        return if $h % 4 == 2 || $tail % 4 == 0;
        my $next_tail = ( $h / 4 ) * 4 + ( $h % 4 + 2 ) % 4;
        my $e2        = label_at( $cr, $next_tail );
        my $h2        = other( $occ, $e2, $next_tail );
        if ( $e2 == $m ) {
            bad('a component has one edge') if $k == 1;
            return $h2 == $h0 ? $k : undef;
        }
        return if $e2 != $e + 1 || $k > 2 * @{$cr};
        ( $e, $h, $k ) = ( $e2, $h2, $k + 1 );
    }
    return;
}

sub assign {
    my ( $cr, $occ, $head, $m, $h0 ) = @_;
    my ( $e, $h ) = ( $m, $h0 );
    while ( $e <= $MAX_EDGES && $head->[$e] == $NONE ) {
        $head->[$e] = $h;
        my $next_tail = ( $h / 4 ) * 4 + ( $h % 4 + 2 ) % 4;
        $e = label_at( $cr, $next_tail );
        $h = other( $occ, $e, $next_tail );
    }
    return;
}

sub orient {
    my ( $cr, $occ ) = @_;
    my @head = ($NONE) x ( $MAX_EDGES + 1 );
    my @starts;
    for my $m ( 1 .. 2 * @{$cr} ) {
        next if $head[$m] != $NONE;
        push @starts, $m;
        my ( $o1, $o2 ) = @{ $occ->[$m] };
        my $d1 = direction( $cr, $occ, $m, $o1 );
        my $d2 = direction( $cr, $occ, $m, $o2 );
        if    ( defined $d1 && !defined $d2 ) { assign( $cr, $occ, \@head, $m, $o1 ) }
        elsif ( !defined $d1 && defined $d2 ) { assign( $cr, $occ, \@head, $m, $o2 ) }
        else {
            bad('the orientation of a component is not defined by the labels and the under passes');
        }
    }
    return ( \@head, \@starts );
}

sub check_planar {
    my ( $cr, $occ ) = @_;
    return @{$cr} == 0 || faces( $cr, $occ ) == @{$cr} + 2 * pieces( $cr, $occ );
}

sub substitute {
    my ( $roles, $old, $new ) = @_;
    for my $r ( @{$roles} ) {
        for my $f (qw(under_in under_out over_in over_out)) {
            $r->{$f} = $new if $r->{$f} == $old;
        }
    }
    return;
}

sub successors {
    my ($roles) = @_;
    my ( @next, @outs );
    for my $r ( @{$roles} ) {
        for my $pair ( [ $r->{under_in}, $r->{under_out} ], [ $r->{over_in}, $r->{over_out} ] ) {
            my ( $i, $o ) = @{$pair};
            return if $i > 255 || $o > 255 || $i == 0 || $o == 0 || $next[$i] || $outs[$o];
            $next[$i] = $o;
            $outs[$o] = 1;
        }
    }
    return if grep { ( $next[$_] ? 1 : 0 ) != ( $outs[$_] ? 1 : 0 ) } 0 .. 255;
    return \@next;
}

sub relabel {
    my ($next) = @_;
    my ( @new, @starts );
    my $label = 1;
    for my $id ( 1 .. 255 ) {
        next if !$next->[$id] || $new[$id];
        push @starts, $label;
        my $e = $id;
        while ( $e < 256 && !$new[$e] ) {
            $new[$e] = $label;
            $label   = $label < 255 ? $label + 1 : 255;
            $e       = $next->[$e] // 0;
        }
    }
    return ( \@new, \@starts );
}

## no critic (Modules::ProhibitMultiplePackages) -- the Rust module has two public types
package Math::RiceMath::Knots::Pd::Roles;

sub new {
    my ( $class, %f ) = @_;
    my %self = map { $_ => $f{$_} // 0 } qw(under_in under_out over_in over_out positive);
    return bless \%self, $class;
}

sub tuple {
    my ($s) = @_;
    my @t
        = $s->{positive}
        ? ( $s->{under_in}, $s->{over_out}, $s->{under_out}, $s->{over_in} )
        : ( $s->{under_in}, $s->{over_in}, $s->{under_out}, $s->{over_out} );
    return \@t;
}

sub switched {
    my ($s) = @_;
    return ref($s)->new(
        under_in  => $s->{over_in},
        under_out => $s->{over_out},
        over_in   => $s->{under_in},
        over_out  => $s->{under_out},
        positive  => $s->{positive} ? 0 : 1,
    );
}

package Math::RiceMath::Knots::Pd::PdCode;

sub unknot {
    my ($class) = @_;
    return bless { crossings => [], count => 0, positive => [], starts => [] }, $class;
}

sub new {
    my ( $class, $crossings ) = @_;
    $crossings //= [];
    Math::RiceMath::Knots::Pd::bad('more than MAX_CROSSINGS crossings')
        if @{$crossings} > $MAX_CROSSINGS;
    for my $t ( @{$crossings} ) {
        Math::RiceMath::Knots::Pd::bad('a label is outside 1..=2n')
            if ref $t ne 'ARRAY' || @{$t} != 4;
    }
    my $occ = Math::RiceMath::Knots::Pd::occurrences($crossings);
    Math::RiceMath::Knots::Pd::bad('the diagram is not planar')
        if !Math::RiceMath::Knots::Pd::check_planar( $crossings, $occ );
    my ( $head, $starts ) = Math::RiceMath::Knots::Pd::orient( $crossings, $occ );
    my $pd = $class->unknot;
    for my $x ( 0 .. $#{$crossings} ) {
        my $t = $crossings->[$x];
        push @{ $pd->{crossings} }, [ @{$t} ];
        push @{ $pd->{positive} },
            $head->[ $t->[3] ] == Math::RiceMath::Knots::Pd::dart( $x, 3 ) ? 1 : 0;
    }
    $pd->{count}  = @{$crossings};
    $pd->{starts} = $starts;
    return $pd;
}

sub from_oriented {
    my ( $class, $roles ) = @_;
    my $bad = sub { return $INVALID->throw( 'roles', $_[0] ) };
    $bad->('more than MAX_CROSSINGS crossings')
        if @{$roles} > $MAX_CROSSINGS;
    my $next = Math::RiceMath::Knots::Pd::successors($roles)
        or $bad->('each id must be nonzero, once incoming and once outgoing');
    my ( $new, $starts ) = Math::RiceMath::Knots::Pd::relabel($next);
    my $pd = $class->unknot;
    for my $r ( @{$roles} ) {
        my %m = map { $_ => $new->[ $r->{$_} ] // 0 } qw(under_in under_out over_in over_out);
        push @{ $pd->{crossings} },
            Math::RiceMath::Knots::Pd::Roles->new( %m, positive => $r->{positive} )->tuple;
        push @{ $pd->{positive} }, $r->{positive} ? 1 : 0;
    }
    $pd->{count}  = @{$roles};
    $pd->{starts} = $starts;
    my $occ = eval { Math::RiceMath::Knots::Pd::occurrences( $pd->{crossings} ) }
        or $bad->('labels');
    $bad->('the diagram is not planar')
        if !Math::RiceMath::Knots::Pd::check_planar( $pd->{crossings}, $occ );
    return $pd;
}

sub crossings       { my ($s) = @_; return $s->{crossings} }
sub crossing_count  { my ($s) = @_; return $s->{count} }
sub edge_count      { my ($s) = @_; return 2 * $s->{count} }
sub component_count { my ($s) = @_; return $s->{count} == 0 ? 1 : scalar @{ $s->{starts} } }

sub _valid_edge {
    my ( $s, $edge ) = @_;
    return defined $edge && $edge =~ m{\A\d+\z}xms && $edge >= 1 && $edge <= $s->edge_count;
}

sub component_of {
    my ( $s, $edge ) = @_;
    return if !$s->_valid_edge($edge);
    my $below = grep { $_ <= $edge } @{ $s->{starts} };
    return $below > 0 ? $below - 1 : undef;
}

sub next_edge {
    my ( $s, $edge ) = @_;
    return if !$s->_valid_edge($edge);
    my $starts_next = $edge == $s->edge_count || grep { $_ == $edge + 1 } @{ $s->{starts} };
    return $edge + 1 < 256 ? $edge + 1 : undef if !$starts_next;
    my ($first) = reverse grep { $_ <= $edge } @{ $s->{starts} };
    return $first;
}

sub roles {
    my ( $s, $x ) = @_;
    return if !defined $x || $x !~ m{\A\d+\z}xms || $x >= $s->{count};
    my ( $a, $b, $c, $d ) = @{ $s->{crossings}[$x] };
    my $pos = $s->{positive}[$x];
    return Math::RiceMath::Knots::Pd::Roles->new(
        under_in  => $a,
        under_out => $c,
        over_in   => $pos ? $d : $b,
        over_out  => $pos ? $b : $d,
        positive  => $pos,
    );
}

sub sign {
    my ( $s, $x ) = @_;
    my $r = $s->roles($x) or return;
    return $r->{positive} ? 1 : -1;
}

sub _roles_or_throw {
    my ( $s, $x ) = @_;
    return $s->roles($x) // $INVALID->throw( 'crossing', 'must be below the crossing count' );
}

sub switched {
    my ( $s, $x ) = @_;
    my $r  = $s->_roles_or_throw($x);
    my $pd = bless {
        crossings => [ map { [ @{$_} ] } @{ $s->{crossings} } ],
        count     => $s->{count},
        positive  => [ @{ $s->{positive} } ],
        starts    => [ @{ $s->{starts} } ],
        },
        ref $s;
    $pd->{crossings}[$x] = $r->switched->tuple;
    $pd->{positive}[$x] ^= 1;
    return $pd;
}

sub smoothed {
    my ( $s, $x ) = @_;
    my $r    = $s->_roles_or_throw($x);
    my @rest = map { $s->roles($_) } grep { $_ != $x } 0 .. $s->{count} - 1;
    my ( $oi, $uo ) = ( $r->{over_in}, $r->{under_out} );
    my $loops = 0;
    if ( $r->{under_in} == $r->{over_out} ) { $loops++ }
    else {
        Math::RiceMath::Knots::Pd::substitute( \@rest, $r->{over_out}, $r->{under_in} );
        $oi = $r->{under_in} if $oi == $r->{over_out};
        $uo = $r->{under_in} if $uo == $r->{over_out};
    }
    if   ( $oi == $uo ) { $loops++ }
    else                { Math::RiceMath::Knots::Pd::substitute( \@rest, $uo, $oi ) }
    return ( ref($s)->unknot,                  $loops > 0 ? $loops - 1 : 0 ) if !@rest;
    return ( ref($s)->from_oriented( \@rest ), $loops );
}

1;

__END__

=head1 NAME

Math::RiceMath::Knots::Pd - PD codes and crossing roles

=head1 SYNOPSIS

    use Math::RiceMath::Knots::Pd;
    my $pd = Math::RiceMath::Knots::Pd::PdCode->new( [ [ 4, 2, 5, 1 ], [ 2, 6, 3, 5 ], [ 6, 4, 1, 3 ] ] );
    print $pd->component_count;

=head1 DESCRIPTION

Port of the Rust C<pd> module: the classes C<Roles> and C<PdCode>
(packages C<Math::RiceMath::Knots::Pd::Roles> and C<Math::RiceMath::Knots::Pd::PdCode>).
Errors are C<Math::RiceMath::Knots::Error> objects. The fields of C<PdCode> are
C<crossings>, C<count>, C<positive> (one flag per crossing) and C<starts> (the first edge of each component).

=head1 METHODS

=head2 unknot

The empty diagram.

=head2 new

Checks a list of crossings and orients it.

=head2 from_oriented

Builds a diagram from a list of C<Roles>.

=head2 crossings

The crossings as an array reference.

=head2 crossing_count

The number of crossings.

=head2 edge_count

Twice the number of crossings.

=head2 component_count

The number of components (1 for the unknot).

=head2 component_of

The component index of an edge, or undef.

=head2 next_edge

The edge after an edge along its component, or undef.

=head2 roles

The C<Roles> of a crossing, or undef.

=head2 sign

C<1> or C<-1>, or undef.

=head2 switched

The diagram with one crossing changed.

=head2 smoothed

The list of the diagram with one crossing smoothed and the count of extra loops.

=head2 tuple

(Roles) The four labels in PD order.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0, at your option.

=cut
