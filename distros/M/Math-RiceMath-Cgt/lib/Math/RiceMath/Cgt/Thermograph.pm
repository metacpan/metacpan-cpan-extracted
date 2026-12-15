package Math::RiceMath::Cgt::Thermograph;

use strict;
use warnings;

use Exporter qw(import);
use Math::RiceMath::Cgt::Dyadic;
use Math::RiceMath::Cgt::Error;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(thermograph_of_number thermograph);

sub MAX_POINTS { return 32 }
sub MAX_TIMES  { return 1024 }

my $D = 'Math::RiceMath::Cgt::Dyadic';

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Cgt::Error::NoValue->throw( reason => $reason );
}

sub new {
    my ( $class, %arg ) = @_;
    return bless { map { $_ => $arg{$_} } qw(mast temp left right) }, $class;
}

sub mast        { my ($self) = @_; return $self->{mast} }
sub temperature { my ($self) = @_; return $self->{temp} }
sub left_wall   { my ($self) = @_; return $self->{left} }
sub right_wall  { my ($self) = @_; return $self->{right} }

sub _max { my ( $x, $y ) = @_; return $x >= $y ? $x : $y }
sub _min { my ( $x, $y ) = @_; return $x <= $y ? $x : $y }

sub _slide {
    my ( $v0, $v1, $d ) = @_;
    my $c = $v1 <=> $v0;
    return $c > 0 ? $v0->try_add($d) : $c < 0 ? $v0->try_sub($d) : $v0;
}

# The value of a wall at t (linear between points; the last value above the last point).
sub _wall_at {
    my ( $points, $t ) = @_;
    my $prev;
    for my $p ( @{$points} ) {
        if ( $t <= $p->[0] ) {
            return $p->[1] if !defined $prev;
            return _slide( $prev->[1], $p->[1], $t->try_sub( $prev->[0] ) );
        }
        $prev = $p;
    }
    return defined $prev ? $prev->[1] : _no_value('empty wall');
}

sub _side_wall {
    my ( $g, $left_side ) = @_;
    return $left_side ? $g->right_wall : $g->left_wall;
}

sub _line_at {
    my ( $g, $left_side, $t ) = @_;
    my $v = _wall_at( _side_wall( $g, $left_side ), $t );
    return $left_side ? $v->try_sub($t) : $v->try_add($t);
}

sub _pick {
    my ( $left_side, $best, $v ) = @_;
    return $v if !defined $best;
    return $left_side ? _max( $best, $v ) : _min( $best, $v );
}

sub _scaffold {
    my ( $opts, $left_side, $t ) = @_;
    my $best;
    $best = _pick( $left_side, $best, _line_at( $_, $left_side, $t ) ) for @{$opts};
    return defined $best ? $best : _no_value('no options');
}

# The time in (a, b) where the sloped scaffold line meets the flat one, or undef.
sub _crossing {
    my ( $opts, $left_side, $lo, $hi ) = @_;
    my ( $flat, $sloped );
    for my $g ( @{$opts} ) {
        my ( $va, $vb ) = ( _line_at( $g, $left_side, $lo ), _line_at( $g, $left_side, $hi ) );
        if   ( $va == $vb ) { $flat   = _pick( $left_side, $flat,   $va ) }
        else                { $sloped = _pick( $left_side, $sloped, $va ) }
    }
    return if !defined $flat || !defined $sloped;
    my $gap = $left_side ? $sloped->try_sub($flat) : $flat->try_sub($sloped);
    return if $gap <= $D->zero;
    my $t = $lo->try_add($gap);
    return $t < $hi ? $t : undef;
}

sub _push_time {
    my ( $times, $v ) = @_;
    _no_value('too many times') if @{$times} >= MAX_TIMES;
    push @{$times}, $v;
    return;
}

sub _normalize {
    my ($times) = @_;
    my @sorted = sort { $a <=> $b } @{$times};
    my @out;
    for my $v (@sorted) {
        push @out, $v if !@out || ( $out[-1] <=> $v ) != 0;
    }
    return \@out;
}

# Adds the point (t, v) to a wall; a point on the line of the last two replaces the last.
sub _push_point {
    my ( $wall, $t, $v ) = @_;
    if ( @{$wall} >= 2 ) {
        my ( $p0, $p1 ) = @{$wall}[ -2, -1 ];
        pop @{$wall} if ( $p1->[1] <=> $p0->[1] ) == ( $v <=> $p1->[1] );
    }
    _no_value('wall too long') if @{$wall} >= MAX_POINTS;
    push @{$wall}, [ $t, $v ];
    return;
}

sub thermograph_of_number {
    my ($x) = @_;
    if ( $x->is_integer ) {
        my $minus_one = $D->from_int(-1);
        return __PACKAGE__->new(
            mast  => $x,
            temp  => $minus_one,
            left  => [ [ $minus_one, $x ] ],
            right => [ [ $minus_one, $x ] ],
        );
    }
    my $d  = $D->new( 1, $x->exponent );
    my $lo = thermograph_of_number( $x->try_sub($d) );
    my $hi = thermograph_of_number( $x->try_add($d) );
    return thermograph( [$lo], [$hi] );
}

# The sorted times: -1, the option points and the crossings.
sub _times {
    my ( $left_options, $right_options ) = @_;
    my @sides = ( [ $left_options, 1 ], [ $right_options, 0 ] );
    my @ts    = ( $D->from_int(-1) );
    for my $s (@sides) {
        for my $g ( @{ $s->[0] } ) {
            _push_time( \@ts, $_->[0] ) for @{ _side_wall( $g, $s->[1] ) };
        }
    }
    my $times = _normalize( \@ts );
    my $base  = @{$times};
    @ts = @{$times};
    for my $i ( 1 .. $base - 1 ) {
        for my $s (@sides) {
            my $t = _crossing( $s->[0], $s->[1], @{$times}[ $i - 1, $i ] );
            _push_time( \@ts, $t ) if defined $t;
        }
    }
    return _normalize( \@ts );
}

# The first time where the scaffolds meet.
sub _temperature {
    my ( $left_options, $right_options, $times ) = @_;
    my $minus_one = $times->[0];
    my $diff      = sub {
        return _scaffold( $left_options, 1, $_[0] )
            ->try_sub( _scaffold( $right_options, 0, $_[0] ) );
    };
    _no_value('the form hides a number')
        if _scaffold( $left_options, 1, $minus_one ) < _scaffold( $right_options, 0, $minus_one );
    my @prev = ( $minus_one, $diff->($minus_one) );
    my $temp = $prev[1] <= $D->zero ? $minus_one : undef;
    for my $t ( @{$times}[ 1 .. $#{$times} ] ) {
        my $d = $diff->($t);
        if ( !defined $temp && $d <= $D->zero ) {
            my $same = $prev[1]->try_sub($d) == $t->try_sub( $prev[0] );
            $temp = $prev[0]->try_add( $same ? $prev[1] : $prev[1]->try_half );
        }
        @prev = ( $t, $d );
    }
    return defined $temp ? $temp : $prev[0]->try_add( $prev[1]->try_half );
}

sub thermograph {
    my ( $left_options, $right_options ) = @_;
    for my $o ( [ $left_options, 'left' ], [ $right_options, 'right' ] ) {
        Math::RiceMath::Cgt::Error::InvalidInput->throw( name => $o->[1], reason => 'no option' )
            if !@{ $o->[0] };
    }
    my $times = _times( $left_options, $right_options );
    my $temp  = _temperature( $left_options, $right_options, $times );
    my $mast  = _scaffold( $left_options, 1, $temp );
    my ( @lwall, @rwall );
    for my $t ( grep { $_ < $temp } @{$times} ) {
        _push_point( \@lwall, $t, _scaffold( $left_options,  1, $t ) );
        _push_point( \@rwall, $t, _scaffold( $right_options, 0, $t ) );
    }
    _push_point( \@lwall, $temp, $mast );
    _push_point( \@rwall, $temp, $mast );
    return __PACKAGE__->new( mast => $mast, temp => $temp, left => \@lwall, right => \@rwall );
}

1;

__END__

=head1 NAME

Math::RiceMath::Cgt::Thermograph - Thermographs of short games

=head1 SYNOPSIS

    use Math::RiceMath::Cgt::Thermograph qw(thermograph_of_number thermograph);
    my $g = thermograph_of_number( Math::RiceMath::Cgt::Dyadic->from_int(2) );
    print $g->mast;    # 2

=head1 DESCRIPTION

The mast, the temperature and the two walls of a game, by the scaffold
construction of the Rust module. An object is a hash with the fields C<mast>,
C<temp>, C<left> and C<right>; a wall is an array of C<[ $t, $v ]> points of
L<Math::RiceMath::Cgt::Dyadic> values, C<t> from -1 up.

=head1 FUNCTIONS

=head2 thermograph_of_number( $x )

The thermograph of the dyadic C<$x>. Throws C<NoValue> when a coordinate or a
buffer limit is exceeded.

=head2 thermograph( $left_options, $right_options )

The thermograph of C<{ left | right }> from array references of option
thermographs. Throws C<InvalidInput> (C<left>, then C<right>) for an empty
list, and C<NoValue> when the form hides a number or a limit is exceeded.

=head1 METHODS

=head2 new( mast => $m, temp => $t, left => $l, right => $r )

Builds a thermograph from its fields.

=head2 mast, temperature, left_wall, right_wall

The fields; the walls are array references.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 LICENSE

Licensed under MIT OR Apache-2.0, at your option.

=cut
