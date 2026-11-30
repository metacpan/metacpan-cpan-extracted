package Text::MediaWiki::Parser::NodeList;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;

use Tie::Array;
our @ISA = ('Tie::Array');

our $VERSION = '0.003';

# A view is a tied array covering [start, start + len) of a shared list. Every
# view is adjusted when any of them changes the shared list, which gives
# Wikicode sections the same behaviour as SmartList slices in the original:
# editing a section edits the page it came from.

sub make_view {
    my ($class, $store, $start, $len) = @_;
    my @view;
    tie @view, $class, $store, $start, $len;
    return \@view;
}

sub TIEARRAY {
    my ($class, $store, $start, $len) = @_;
    $start //= 0;
    $len = @{ $store->{data} } - $start unless defined $len;
    my $self = { store => $store, start => $start, len => $len };
    push @{ $store->{views} }, $self;
    return bless $self, $class;
}

sub FETCH {
    my ($self, $index) = @_;
    $index += $self->{len} if $index < 0;
    return undef if $index < 0 || $index >= $self->{len};
    return $self->{store}{data}[ $self->{start} + $index ];
}

sub STORE {
    my ($self, $index, $value) = @_;
    $index += $self->{len} if $index < 0;
    die "Modification of a non-existent element attempted\n"
      if $index < 0 || $index >= $self->{len};
    $self->{store}{data}[ $self->{start} + $index ] = $value;
    return;
}

sub FETCHSIZE { $_[0]{len} }

sub STORESIZE {
    my ($self, $count) = @_;
    my $delta = $count - $self->{len};
    return unless $delta;
    if ($delta > 0) {
        $self->_splice($self->{len}, 0, (undef) x $delta);
    }
    else {
        $self->_splice($count, -$delta);
    }
    return;
}

sub EXTEND { }

sub CLEAR { $_[0]->_splice(0, $_[0]{len}) }

sub SPLICE {
    my $self   = shift;
    my $offset = shift;
    my $length = shift;
    return $self->_splice($offset, $length, @_);
}

sub PUSH {
    my $self = shift;
    $self->_splice($self->{len}, 0, @_);
    return $self->{len};
}

sub POP {
    my $self = shift;
    return undef unless $self->{len};
    my @removed = $self->_splice($self->{len} - 1, 1);
    return $removed[0];
}

sub SHIFT {
    my $self = shift;
    return undef unless $self->{len};
    my @removed = $self->_splice(0, 1);
    return $removed[0];
}

sub UNSHIFT {
    my $self = shift;
    $self->_splice(0, 0, @_);
    return $self->{len};
}

# Change the shared list at the given position and shift every view whose
# boundaries lie after (or across) the changed range.
sub _splice {
    my ($self, $offset, $length, @list) = @_;
    my $len = $self->{len};

    $offset += $len if $offset < 0;
    $offset = 0   if $offset < 0;
    $offset = $len if $offset > $len;
    $length = $len - $offset unless defined $length;
    $length = 0 if $length < 0;
    $length = $len - $offset if $length > $len - $offset;

    my $store = $self->{store};
    my $abs   = $self->{start} + $offset;
    my $diff  = scalar(@list) - $length;

    my @removed = splice @{ $store->{data} }, $abs, $length, @list;

    if ($diff) {
        for my $view (@{ $store->{views} }) {
            my $start = $view->{start};
            my $stop  = $start + $view->{len};
            $start += $diff if $start > $abs;
            $stop  += $diff if $stop >= $abs + $length;
            $view->{start} = $start;
            $view->{len}   = $stop - $start;
        }
    }

    return wantarray ? @removed : $removed[-1];
}

sub DESTROY {
    my $self  = shift;
    my $store = $self->{store};
    return unless ref $store && ref $store->{views};
    $store->{views} = [ grep { defined && $_ != $self } @{ $store->{views} } ];
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::NodeList - Shared node lists for Wikicode sections

=head1 DESCRIPTION

Internal helper. A C<NodeList> is a tied array view over a shared list of
nodes; several views may cover different ranges of the same data. Changing one
view updates the shared list and moves the boundaries of the other views, so a
section returned by L<Text::MediaWiki::Parser::Wikicode/get_sections> stays in
sync with the page it was taken from.

This mirrors the C<SmartList>/C<ListProxy> pair in the original Python
implementation.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
