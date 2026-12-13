package Rocket::Touchdown::CLI::Panel;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown::CLI::Craft ();
use Rocket::Touchdown::CLI::Raster ();
use Rocket::Touchdown::CLI::Scene ();

our $VERSION = '0.03';

use constant APART => 4;                # of the states remembered, one in so many is shown

my ($ACROSS, $DOWN) = (Rocket::Touchdown::CLI::Raster::ACROSS, Rocket::Touchdown::CLI::Raster::DOWN);

my %INK = (
    ground => 0x0a0e16, bar => 0x141b2a, track => 0x1c2536, edge => 0x2a3650,
    dim => 0x7d8cab, text => 0xd5deee, bright => 0xffffff,
    good => 0x5dffa0, bad => 0xff5a4a, note => 0xffd166, key => 0x8fd0ff,
);

my %HUE = (
    altitude => 0x58a6ff, velocity => 0x58d8ff, fuel => 0xf4d35e, throttle => 0xffa040,
    togo => 0xc77dff, lean => 0x7ee0b0, wind => 0xb9c8dc, replan => 0xc77dff,
);

sub new {
    my ($class, %option) = @_;
    my $raster = $option{raster};
    my $self = bless { raster => $raster, plain => $option{plain} ? 1 : 0 }, $class;
    $self->{left} = $raster->columns - $option{columns};
    $self->{columns} = $option{columns};
    return $self;
}

# A text in so many columns.
sub _put {
    my ($self, $column, $row, $text, $ink, %how) = @_;
    $text = substr $text, 0, $how{in} if defined $how{in} && length $text > $how{in};
    $self->{raster}->text($column, $row, $text, exists $INK{$ink} ? $INK{$ink} : $ink, $how{ground} // -1, $how{bold} ? 1 : 0);
    return $column + length $text;
}

sub _box {
    my ($self, $column, $row, $columns, $rows, $rgb) = @_;
    $self->{raster}->rect($column * $ACROSS, $row * $DOWN, $columns * $ACROSS, $rows * $DOWN, $self->{plain} ? 0 : $rgb);
    return;
}

# ---- what never changes -----------------------------------------------------

sub backdrop {
    my ($self) = @_;
    my $raster = $self->{raster};
    $self->_box(0, 0, $raster->columns, $raster->rows, $INK{ground});
    $self->_box(0, 0, $raster->columns, 1, $INK{bar});
    $self->_box(0, $raster->rows - 1, $raster->columns, 1, $INK{bar});
    $raster->rect($self->{left} * $ACROSS + 1, $DOWN, 1, ($raster->rows - 2) * $DOWN, $INK{edge}) unless $self->{plain};
    return $self;
}

# What the keys do, as many of them as there is room for.
sub legend {
    my ($self, @keys) = @_;
    my $raster = $self->{raster};
    my $row = $raster->rows - 1;
    my $column = 1;
    for my $key (@keys) {
        my ($press, $does) = @{$key};
        last if $column + 1 + length("$press $does") > $raster->columns;
        $column = $self->_put($column, $row, $press, 'key', bold => 1);
        $column = 2 + $self->_put($column + 1, $row, $does, 'dim');
    }
    return $self;
}

# ---- the top ----------------------------------------------------------------

sub header {
    my ($self, $title, $clock, $mode, $tone) = @_;
    my $all = $self->{raster}->columns;
    my $column = $self->_put(1, 0, 'TOUCHDOWN', 'bright', bold => 1);
    $self->_put($column + 2, 0, $title, 'dim');
    $self->_put(int(($all - length $clock) / 2), 0, $clock, 'text', bold => 1);
    $mode = " $mode ";
    if ($self->{plain}) { $self->_put($all - 1 - length $mode, 0, $mode, 'text') }
    else { $self->_put($all - 1 - length $mode, 0, $mode, 0x0a0e16, ground => $INK{$tone}, bold => 1) }
    return $self;
}

# ---- gauges -----------------------------------------------------------------

# How it has been, as the height of a line under which it is filled.
sub _history {
    my ($self, $values, $column, $row, $columns, $rgb) = @_;
    my $raster = $self->{raster};
    my ($x, $y) = (($column + $columns) * $ACROSS - 2 * @{$values}, ($row + 1) * $DOWN);
    my @points = ($x, $y);
    for my $value (@{$values}) {
        push @points, $x, $y - 1 - 5 * $value, $x + 2, $y - 1 - 5 * $value;
        $x += 2;
    }
    $raster->poly([ @points, $x, $y ], $rgb, 0.95, $rgb, $self->{plain} ? 0.95 : 0.3, 0, $y - 6, 0, $y);
    return;
}

# The gauges, each on a row or each on two with how it has been. Returns the row
# after them.
sub gauges {
    my ($self, $view, $row, $tall) = @_;
    my $raster = $self->{raster};
    my $left = $self->{left} + 2;
    my $wide = $self->{columns} - 3;
    my $n = 0;
    for my $gauge ($view->gauges) {
        my $rgb = $gauge->{warn} ? $INK{bad} : $HUE{ $gauge->{name} };
        $self->_put($left, $row, sprintf('%-5s', $gauge->{label}), 'dim');
        $self->_put($left + 5, $row, sprintf('%6s', $gauge->{text}), $gauge->{warn} ? 'bad' : 'bright', bold => 1);
        $self->_put($left + 12, $row, sprintf('%-3s', $gauge->{unit}), 'dim');
        my ($from, $columns, $y) = ($left + 16, $wide - 16, $row * $DOWN + 4);
        if ($tall) {
            my $past = $view->history($n++, ($wide - 17) * $ACROSS / 2, APART);
            $self->_history($past, $left + 17, $row, $wide - 17, $rgb);
            ($from, $columns, $y) = ($left, $wide, ++$row * $DOWN);
        }
        my ($x, $long) = ($from * $ACROSS, $columns * $ACROSS);
        $raster->rect($x, $y, $long, 4, $self->{plain} ? 0x303030 : $INK{track});
        my $share = $gauge->{share} * $long;
        if ($self->{plain}) { $raster->rect($x, $y, $share, 4, 0xffffff) }
        else { $raster->poly([ $x, $y, $x + $share, $y, $x + $share, $y + 4, $x, $y + 4 ], $rgb, 0.4, $rgb, 1, $x, 0, $x + $share, 0) }
        $row++;
    }
    return $row;
}

# What there is to say, in so many rows.
sub says {
    my ($self, $row, $rows, $text, $ink) = @_;
    my $wide = $self->{columns} - 3;
    my @line;
    for my $word (split / /, $text) {
        if (@line && length("$line[-1] $word") <= $wide) { $line[-1] .= " $word" }
        else { push @line, $word }
    }
    splice @line, $rows;
    $self->_put($self->{left} + 2, $row + $_, $line[$_], $ink, in => $wide) for 0 .. $#line;
    return $row + $rows;
}

# ---- the strip --------------------------------------------------------------

# How hard the engines have worked, to the left of now, and will, to the right.
sub strip {
    my ($self, $view, $row, $rows, $columns) = @_;
    my $raster = $self->{raster};
    my $s = $view->state;
    $self->_put(1, $row, 'THR', 'dim');
    my ($x, $wide) = (6 * $ACROSS, ($columns - 14) * $ACROSS);
    my ($y, $high) = ($row * $DOWN + 2, $rows * $DOWN - 4);
    my $plan = $view->plan;
    my $c = Rocket::Touchdown::CLI::Craft->of($s->{vehicle})->constants;
    my $now = $s->{frame} / $c->{frames};
    my $all = $now + (@{$plan} ? $s->{tf} : 0);
    $all = 1 if $all < 1;
    $raster->rect($x, $y, $wide, $high, $self->{plain} ? 0 : 0x0e1420);
    my @bar = map { [ @{$_}, 0 ] } @{ $view->past };
    push @bar, [ $now, $s->{level}, 0 ];
    my $apart = $view->apart;
    my ($least, $most) = @{$c}{qw/plan_least plan_most/};
    push @bar, [ $now + $_ * $apart, $least + $plan->[$_][2] * ($most - $least), 1 ] for 0 .. $#{$plan};
    my $from = int($x + 0.5);
    for my $i (1 .. $#bar) {
        my (undef, $level, $later) = @{ $bar[$i] };
        my $to = int($x + $wide * $bar[$i][0] / $all + 0.5);
        next if $to - $from < 2;
        my $top = $y + $high * (1 - $level);
        my $rgb = Rocket::Touchdown::CLI::Scene::heat($level);
        $raster->rect($from, $top, $to - $from, $y + $high - $top, $rgb, $later ? 0.28 : 0.9, $rgb, $later ? 0.10 : 0.45);
        $raster->rect($from, $top, $to - $from, 1, $rgb, $later ? 0.8 : 1);
        $from = $to;
    }
    my $at = int($x + $wide * $now / $all);
    $raster->rect($at, $y - 1, 1, $high + 2, $INK{bright});
    my $after = 6 + $columns - 14;
    $self->_put($after + 1, $row, sprintf('%3.0f %%', $s->{level} * 100), 'text', bold => 1);
    $self->_put($after + 1, $row + 1, sprintf('%4.1f s', $all), 'dim');
    return;
}

1;

__END__

=head1 NAME

Rocket::Touchdown::CLI::Panel - what is beside the picture

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::CLI::Panel;

    my $panel = Rocket::Touchdown::CLI::Panel->new(raster => $raster, columns => 32);
    $panel->backdrop->legend([ q => 'quit' ]);
    $panel->header('seed 3', 'T+ 1.0 s', 'PAUSED', 'note');
    my $row = $panel->gauges($view, 1, 0);
    $panel->says($row, 2, $view->says, 'text');

=head1 DESCRIPTION

The top and the bottom of the screen, the column at its right and the strip
under the picture, drawn on a L<Rocket::Touchdown::CLI::Raster>.

The colours that have names are C<ground>, C<bar>, C<track>, C<edge>, C<dim>,
C<text>, C<bright>, C<good>, C<bad>, C<note> and C<key>.

=head1 CONSTANTS

=head2 APART

Of the states a view remembers, one in so many is shown: 4, which makes one a
half second.

=head1 METHODS

=head2 new

    my $panel = Rocket::Touchdown::CLI::Panel->new(raster => $raster, columns => 32, plain => 0);

A panel whose column at the right is so many characters wide.

=head2 backdrop

Draw what never changes.

=head2 legend

    $panel->legend([ q => 'quit' ], [ space => 'pause' ]);

What the keys do, along the bottom, as many of them as there is room for.

=head2 header

    $panel->header($title, $clock, $mode, $colour);

The top: what it is, the time in the middle, and a word at the right.

=head2 gauges

    my $row = $panel->gauges($view, $row, $tall);

The gauges from a row down, each with a bar; tall ones have two rows and how it
has been. Returns the row after them.

=head2 says

    my $row = $panel->says($row, $rows, $text, $colour);

A text in so many rows, broken between words. Returns the row after them.

=head2 strip

    $panel->strip($view, $row, $rows, $columns);

How hard the engines have worked, and how hard the plan has them work, with now
between.

=head1 SEE ALSO

L<Rocket::Touchdown::CLI>, L<Rocket::Touchdown::CLI::Scene>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
