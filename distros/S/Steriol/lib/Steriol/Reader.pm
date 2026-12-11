package Steriol::Reader;

use v5.36;
use strict;
use warnings;
use Carp ();
use Math::BigInt ();

our $VERSION = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;

# A strict UTF-8 sequence: shortest forms, no surrogates, nothing above U+10FFFF.
my $UTF8 = qr/\G(?:[\x00-\x7F]|[\xC2-\xDF][\x80-\xBF]|\xE0[\xA0-\xBF][\x80-\xBF]
    |[\xE1-\xEC\xEE\xEF][\x80-\xBF]{2}|\xED[\x80-\x9F][\x80-\xBF]
    |\xF0[\x90-\xBF][\x80-\xBF]{2}|[\xF1-\xF3][\x80-\xBF]{3}|\xF4[\x80-\x8F][\x80-\xBF]{2})*/x;

sub new ($class, %a) {
    my $self = bless {
        b     => $a{buffer},
        p     => $a{pos} // 0,
        end   => $a{end} // length ${ $a{buffer} },
        depth => 0,
        max_depth  => $a{max_recursion_depth} // 10000,
        max_string => $a{max_string_length} // 0,
        page_bits  => $a{page_bits} // 0,
    }, $class;
    return $self;
}

sub pos       ($self) { $self->{p} }
sub end       ($self) { $self->{end} }
sub remaining ($self) { $self->{end} - $self->{p} }
sub at_end    ($self) { $self->{p} >= $self->{end} }
sub page_bits ($self) { $self->{page_bits} }

sub fail ($self, $msg, $at = undef) {
    $at //= $self->{p};
    local $Carp::MaxArgNums = -1;    # no malformed string among them (see Encoder::PP::_fail)
    Carp::croak("Steriol: $msg at byte offset $at");
}

sub peek ($self) {
    $self->fail('truncated document') if $self->{p} >= $self->{end};
    return ord(substr(${ $self->{b} }, $self->{p}, 1));
}

sub byte ($self) {
    $self->fail('truncated document') if $self->{p} >= $self->{end};
    return ord(substr(${ $self->{b} }, $self->{p}++, 1));
}

sub bytes ($self, $n, $what = 'string') {
    $self->fail("$what of $n bytes runs past the end") if $n > $self->{end} - $self->{p};
    my $s = substr(${ $self->{b} }, $self->{p}, $n);
    $self->{p} += $n;
    return $s;
}

# An unsigned varint of any size: a native integer, or a Math::BigInt
# above 2**64 - 1. An overlong varint is rejected.
sub varint ($self) {
    my $start = $self->{p};
    my $buf   = $self->{b};
    my $p     = $start;
    my $end   = $self->{end};
    while (1) {
        $self->fail('truncated varint', $start) if $p >= $end;
        last unless ord(substr($$buf, $p++, 1)) & 0x80;
    }
    $self->{p} = $p;
    my $n = $p - $start;
    if ($n == 1) { return ord(substr($$buf, $start, 1)) }
    my @b = unpack('C*', substr($$buf, $start, $n));
    $self->fail('overlong varint', $start) if $b[-1] == 0;
    if ($n < 10 || ($n == 10 && $b[-1] <= 1)) {
        my $v = 0;
        $v |= ($b[$_] & 0x7f) << (7 * $_) for 0 .. $#b;
        return $v;
    }
    $self->fail("a varint above 64 bits (Sereal's limit)", $start) if $self->{max64};
    my $v = Math::BigInt->bzero;
    for my $i (reverse 0 .. $#b) {
        $v->blsft(7)->badd($b[$i] & 0x7f);
    }
    return $v;
}

# A varint used as a length or a count: native, and at most $limit.
sub count ($self, $what, $limit) {
    my $start = $self->{p};
    my $n     = $self->varint;
    if (ref $n || $n > $limit) {
        my $left = $self->remaining;
        $self->fail("$what $n does not fit in the $left byte" . ($left == 1 ? q() : q(s)) . q( left), $start);
    }
    return $n;
}

# A zigzag varint: any integer.
sub zigzag ($self) {
    my $z = $self->varint;
    if (ref $z) {
        return $z->is_odd ? $z->binc->brsft(1)->bneg : $z->brsft(1);
    }
    return $z & 1 ? -($z >> 1) - 1 : $z >> 1;
}

# A string of $n bytes, checked as strict UTF-8 and decoded. With
# $unchecked, invalid UTF-8 is kept as it stands, and utf8_bad holds the
# offset of its first invalid byte (else undef).
sub utf8 ($self, $n, $unchecked = 0) {
    my $start = $self->{p};
    my $s     = $self->bytes($n);
    $self->{utf8_bad} = undef;
    if ($s =~ /[\x80-\xFF]/) {
        $s =~ /$UTF8/g;
        my $ok = CORE::pos($s) // 0;
        if ($ok < $n) {
            $self->fail('invalid UTF-8', $start + $ok) unless $unchecked;
            # as it stands, with the UTF-8 flag on (Sereal without validate_utf8)
            $self->{utf8_bad} = $start + $ok;
            require Encode;
            Encode::_utf8_on($s);
            return $s;
        }
        utf8::decode($s);
    }
    utf8::upgrade($s);
    return $s;
}

sub check_string_length ($self, $n, $at) {
    $self->fail("string of $n bytes is longer than max_string_length ($self->{max_string})", $at)
        if $self->{max_string} && $n > $self->{max_string};
    return;
}

sub enter ($self, $at) {
    $self->fail("nesting deeper than max_recursion_depth ($self->{max_depth})", $at)
        if ++$self->{depth} > $self->{max_depth};
    return;
}

sub leave ($self) { $self->{depth}--; return }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Reader - reads the bytes of a Steriol document body, strictly

=head1 SYNOPSIS

    # in the decode handler of a Steriol::Plugin page:
    decode => sub ($r) {
        my $tag = $r->byte;
        $r->fail("unknown tag $tag", $r->pos - 1) unless $tag == 1;
        my $len = $r->count('string length', $r->remaining);
        return $r->utf8($len);
    },

=head1 DESCRIPTION

The low-level reader the pure-Perl decoder is built on, and the one a
L<Steriol::Plugin> page decodes with. Every method checks before it reads:
a length past the end, an overlong varint and invalid UTF-8 croak with
C<Steriol: >, a precise message and the byte offset in the document.

=head1 METHODS

=head2 new

    Steriol::Reader->new(buffer => \$doc, pos => $start, end => $end,
                         max_recursion_depth => $d, max_string_length => $m);

=head2 pos, end, remaining, at_end

The position (a byte offset in the document), the end, the bytes left,
and whether none are.

=head2 fail

    $r->fail($message, $offset);

Croaks with C<Steriol: $message at byte offset $offset>; the offset
defaults to the current position.

=head2 peek, byte

The next byte, without and with consuming it.

=head2 bytes

    my $raw = $r->bytes($n);

=head2 varint

An unsigned varint of any size: a native integer, or a L<Math::BigInt>
above 2**64 - 1. An overlong varint (a last byte of 0 after the first) is
rejected.

=head2 count

    my $n = $r->count($what, $limit);

A varint used as a length or count: rejected when it exceeds C<$limit>.

=head2 zigzag

A zigzag varint, any integer.

=head2 utf8

    my $text = $r->utf8($n);

C<$n> bytes, checked as strict UTF-8 (shortest forms, no surrogates,
nothing above U+10FFFF) and decoded to characters.

=head2 check_string_length

Croaks when a length exceeds C<max_string_length>.

=head2 page_bits

The two low bits of the page byte of a third-party plugin's document,
which the plugin defines (0 for the built-in pages, which check their own).

=head2 enter, leave

Count nesting; C<enter> croaks beyond C<max_recursion_depth>.

=head1 SEE ALSO

L<Steriol::Writer>, L<Steriol::Plugin>, L<Steriol::Decoder>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
