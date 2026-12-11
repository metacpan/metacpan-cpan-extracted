package Steriol::Plugin;

use v5.36;
use strict;
use warnings;
use Carp ();
use Scalar::Util qw(reftype);
use Steriol::Registry ();

our $VERSION = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;

my (%BY_OFFSET, %BY_NAME);

sub register ($class, %arg) {
    my $offset = delete $arg{offset};
    my $id     = delete $arg{id};
    Carp::croak(q(Steriol::Plugin: give the page by offset or by id, not both)) if defined $offset && defined $id;
    if (defined $id) {
        Carp::croak(q(Steriol::Plugin: id is a plugin id from 2 to 63))
            unless $id =~ /\A[0-9]+\z/ && $id >= 2 && $id <= 63;
        $offset = $id << 2;
    }
    Carp::croak(q(Steriol::Plugin: offset is a page byte from 0x08 to 0xFC, a multiple of 4 (plugin id << 2)))
        unless defined $offset && $offset =~ /\A[0-9]+\z/ && $offset >= 8 && $offset <= 0xfc && !($offset & 3);
    Carp::croak(sprintf('Steriol::Plugin: page 0x%02x is taken by %s', $offset, $BY_OFFSET{$offset}{name}))
        if $BY_OFFSET{$offset};
    my $name = delete $arg{name};
    Carp::croak("Steriol::Plugin: name is lowercase letters, digits and underscores, such as 'geo'")
        unless defined $name && $name =~ /\A[a-z][a-z0-9_]*\z/;
    Carp::croak("Steriol::Plugin: name '$name' is taken")
        if $BY_NAME{$name} || grep { $_ eq $name } values %Steriol::Registry::PAGE;
    for my $h (qw(encode decode)) {
        Carp::croak("Steriol::Plugin: $h is a code ref") unless (reftype($arg{$h}) // '') eq 'CODE';
    }
    my $self = bless {
        offset => 0 + $offset, name => $name,
        encode => delete $arg{encode}, decode => delete $arg{decode},
    }, $class;
    Carp::croak('Steriol::Plugin: unknown argument ' . join(', ', sort keys %arg)) if %arg;
    $BY_OFFSET{$offset} = $BY_NAME{$name} = $self;
    return $self;
}

sub unregister ($class, $which) {
    my $p = $BY_NAME{$which} // ($which =~ /\A[0-9]+\z/ ? $BY_OFFSET{$which} : undef)
        // Carp::croak("Steriol::Plugin: no plugin '$which'");
    delete $BY_OFFSET{ $p->{offset} };
    delete $BY_NAME{ $p->{name} };
    return;
}

sub by_offset ($class, $offset) { $BY_OFFSET{$offset} }
sub by_name   ($class, $name)   { $BY_NAME{$name} }
sub by_id     ($class, $id)     { $BY_OFFSET{ $id << 2 } }
sub plugins   ($class)          { map { $BY_OFFSET{$_} } sort { $a <=> $b } keys %BY_OFFSET }

sub offset ($self) { $self->{offset} }
sub id     ($self) { $self->{offset} >> 2 }
sub name   ($self) { $self->{name} }

sub encode_body ($self, $writer, $value) { $self->{encode}->($writer, $value); return }
sub decode_body ($self, $reader)         { return $self->{decode}->($reader) }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Plugin - register a page of your own: a whole type set with its codec

=head1 SYNOPSIS

    use Steriol::Plugin;

    Steriol::Plugin->register(
        offset => 0xF0,              # plugin id 60
        name   => 'geo',
        encode => \&geo_encode,      # ($writer, $value)
        decode => \&geo_decode,      # ($reader) -> $value
    );

    my $doc  = Steriol::Encoder->new({ plugin => 'geo' })->encode($points);
    my $back = Steriol::Decoder->new->decode($doc);

=head1 DESCRIPTION

A Steriol document names one plugin in its header, by its page byte (the
plugin id shifted left by 2; the two low bits are reserved flags), and
every type byte in it belongs to that page
(L<Steriol::Spec/"PAGES AND THE REGISTRY">). Steriol defines plugin 0,
Perl (page 0x00), and plugin 1, rud1 (page 0x04). The plugins 2 to 63,
pages 0x08 to 0xFC, are unassigned: a third party can define a page of its
own, with its whole type set, containers included. Steriol then fixes only
the header and the varints; everything after the header is the page's.

This module registers such a page with the Perl encoder and decoder: an
offset, a name, and two handlers. The encode handler writes the body of a
document through a L<Steriol::Writer>; the decode handler reads it through
a L<Steriol::Reader> and returns the value. The decoder checks that the
handler read the body to its last byte.

A plugin id used by others should be registered with the Steriol
registry (L<Steriol::Spec/"PAGES AND THE REGISTRY">), so that two plugins
never share one. The two low bits of the page byte belong to the plugin:
its encode handler may set them with C<< $writer->page_bits >>, and its
decode handler reads them with C<< $reader->page_bits >>.

=head2 A worked example

A page C<geo> for lists of points, in which a point is a pair of
integers. Its type set, one byte each:

    0x01  POINT   <ZIGZAG x> <ZIGZAG y>
    0x02  LIST    <COUNT-VARINT> <ITEM> ...

The Perl side, with a class C<Geo::Point>:

    package Geo::Point {
        sub new ($class, $x, $y) { bless [ $x, $y ], $class }
        sub x ($self) { $self->[0] }
        sub y ($self) { $self->[1] }
    }

    sub geo_encode ($w, $v) {
        if (ref $v eq 'ARRAY') {
            $w->byte(0x02)->varint(scalar @$v);
            geo_encode($w, $_) for @$v;
        }
        elsif (ref $v eq 'Geo::Point') {
            $w->byte(0x01)->zigzag($v->x)->zigzag($v->y);
        }
        else {
            die "Steriol: the geo page has no form for '$v'\n";
        }
    }

    sub geo_decode ($r) {
        my $at  = $r->pos;
        my $tag = $r->byte;
        if ($tag == 0x01) {
            return Geo::Point->new($r->zigzag, $r->zigzag);
        }
        if ($tag == 0x02) {
            # each item takes at least 1 byte: a larger count is a lie
            my $n = $r->count('list count', $r->remaining);
            $r->enter($at);
            my @list = map { geo_decode($r) } 1 .. $n;
            $r->leave;
            return \@list;
        }
        $r->fail(sprintf('unknown geo tag 0x%02x', $tag), $at);
    }

    Steriol::Plugin->register(offset => 0xF0, name => 'geo',
        encode => \&geo_encode, decode => \&geo_decode);

    my $doc  = Steriol::Encoder->new({ plugin => 'geo' })
                   ->encode([ Geo::Point->new(3, -4), Geo::Point->new(0, 7) ]);
    my $back = Steriol::Decoder->new->decode($doc);
    say $back->[0]->y;                 # -4

The reader does the checking a decoder owes its callers: a count larger
than the bytes left, a truncated varint or an overlong one croaks with the
byte offset; C<enter> and C<leave> apply the decoder's
C<max_recursion_depth>.

=head1 CLASS METHODS

=head2 register

    Steriol::Plugin->register(offset => $page, name => $name,
                              encode => \&encode, decode => \&decode);

C<offset> is the page byte, 0x08 to 0xFC and a multiple of 4: the plugin id
(2 to 63) shifted left by 2. C<< id => $id >> may be given instead. C<name> is lowercase letters, digits and
underscores. Croaks when either is taken. Returns the plugin.

=head2 unregister

    Steriol::Plugin->unregister('geo');    # or by offset

=head2 by_offset, by_id, by_name

Look a plugin up; undef when there is none.

=head2 plugins

All registered plugins, ordered by offset.

=head1 METHODS

=head2 offset

The page byte, 0x08 to 0xFC.

=head2 id

The plugin id, 2 to 63: the page byte shifted right by 2.

=head2 name

The page name.

=head2 encode_body

    $plugin->encode_body($writer, $value);

Calls the encode handler; the encoder does this.

=head2 decode_body

    my $value = $plugin->decode_body($reader);

Calls the decode handler; the decoder does this.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec>, L<Steriol::Reader>, L<Steriol::Writer>,
L<Steriol::Registry>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
