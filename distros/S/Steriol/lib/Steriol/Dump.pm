package Steriol::Dump;

use v5.36;
use strict;
use warnings;
no warnings 'recursion';
use Exporter 'import';
use Carp ();
use Steriol::Registry qw(:all);
use Steriol::Reader;
use Steriol::Exact;
use Steriol::Packed;

our $VERSION   = '0.002';
our @EXPORT_OK = qw(dump_steriol);

# Returns the annotated dump as text; on a malformed document the lines
# up to the problem, then a line starting with "error:", and croaks only
# when asked to ($opt{croak}).
sub dump_steriol ($doc, %opt) {
    my $d = { out => [], doc => $doc, page => undef, ld => undef };
    unless (utf8::downgrade($doc, 1)) {
        Carp::croak('Steriol: the document is not a byte string');
    }
    $d->{r} = Steriol::Reader->new(buffer => \$doc);
    my $ok = eval { _document($d); 1 };
    my $err = $ok ? undef : $@ =~ s/ at \S+ line \d+\.?\n\z//r;
    my $text = join '', map { "$_\n" } @{ $d->{out} };
    $text .= "error: $err\n" if defined $err;
    Carp::croak($err) if defined $err && $opt{croak};
    return wantarray ? ($text, $err) : $text;
}

sub _line ($d, $at, $depth, $desc) {
    my $r   = $d->{r};
    my $raw = substr($d->{doc}, $at, $r->pos - $at);
    my $hex = join ' ', map { sprintf '%02x', $_ } unpack('C*', substr($raw, 0, 8));
    $hex .= ' ..' if length $raw > 8;
    push @{ $d->{out} }, sprintf('%06x  %-26s %s%s', $at, $hex, '  ' x $depth, $desc);
    return;
}

sub _document ($d) {
    my $r = $d->{r};
    $r->fail('not a Steriol document (bad magic)', 0)
        unless length($d->{doc}) >= 4 && substr($d->{doc}, 0, 4) eq MAGIC;
    $r->bytes(4);
    _line($d, 0, 0, 'MAGIC =\xF3tl');
    my $vt = $r->byte;
    _line($d, 4, 0, sprintf('VERSION-TYPE version %d, type %d%s', $vt & 0x0f, $vt >> 4, $vt >> 4 ? '' : ' (raw)'));
    $r->fail('this dumper reads raw Steriol 1 documents only', 4) unless $vt == PROTOCOL_VERSION;
    my $page = $d->{page} = $r->byte;
    _line($d, 5, 0, sprintf('PAGE 0x%02x %s', $page, page_name($page)));
    $r->fail(sprintf('this dumper reads page bytes 0x00 and 0x04, not 0x%02x', $page), 5)
        if $page & PAGE_BITS && ($page & ~PAGE_BITS) <= PAGE_RUD1;
    my $at   = $r->pos;
    my $slen = $r->count('header suffix size', $r->remaining);
    _line($d, $at, 0, "HEADER-SUFFIX-SIZE $slen");
    if ($slen) {
        my $start = $r->pos;
        my $bits  = $r->byte;
        _line($d, $start, 0, sprintf('OPT-SUFFIX 0x%02x%s', $bits, $bits & 1 ? ' (user metadata follows)' : ''));
        if ($bits & 1) {
            push @{ $d->{out} }, '        -- header body';
            _body($d, $start + $slen);
        }
        $r->fail('header suffix size mismatch', $start) unless $r->pos == $start + $slen;
    }
    push @{ $d->{out} }, '        -- body';
    _body($d, length $d->{doc});
    return;
}

sub _body ($d, $end) {
    my $r = $d->{r};
    my $saved = $r->{end};
    $r->{end}  = $end;
    $d->{base} = $r->pos;
    if ($d->{page} != PAGE_PERL && $d->{page} != PAGE_RUD1) {
        while (!$r->at_end) {
            my $at = $r->pos;
            $r->bytes($r->remaining < 8 ? $r->remaining : 8);
            _line($d, $at, 0, 'plugin page bytes');
        }
    }
    else {
        if ($d->{page} == PAGE_PERL) { 1 while _declaration($d) }
        _item($d, 0);
        $r->fail('bytes after the root value') unless $r->at_end;
    }
    $r->{end} = $saved;
    return;
}

sub _declaration ($d) {
    my $r = $d->{r};
    return 0 unless $r->remaining >= 2 && $r->peek == EXTEND
        && ord(substr($d->{doc}, $r->pos + 1, 1)) == EXT_DECLARE;
    my $at = $r->pos;
    $r->bytes(2);
    my $len  = $r->count('declaration length', $r->remaining);
    my $kind = $r->varint;
    $r->fail("unknown declaration kind $kind", $at) unless !ref $kind && $kind == 1;
    $r->fail('a second LONG_DOUBLE declaration', $at) if defined $d->{ld};
    $r->fail('a LONG_DOUBLE declaration is 3 bytes long', $at) unless $len == 3;
    my ($fmt, $size) = ($r->byte, $r->byte);
    $d->{ld} = $size;
    _line($d, $at, 0, "EXTEND DECLARE LONG_DOUBLE format $fmt, $size bytes");
    return 1;
}

sub _show ($s) {
    my $q = substr($s, 0, 40) =~ s/(["\\])/\\$1/gr =~ s/([^\x20-\x7e])/sprintf(ord $1 > 255 ? '\\x{%x}' : '\\x%02x', ord $1)/ger;
    return '"' . $q . '"' . (length $s > 40 ? '..' : '');
}

sub _item ($d, $depth) {
    my $r    = $d->{r};
    my $page = $d->{page};
    my $at   = $r->pos;
    $r->enter($at);
    my $tag  = $r->byte;
    my $t    = $tag & 0x7f;
    my $name = tag_name($page, $tag);
    my $off  = $at - $d->{base} + 1;
    $name .= " \@$off" if $tag & TRACK_FLAG;
    my $perl = $page == PAGE_PERL;
    my @kids;
    my $desc;
    unless ($perl) {    # as the decoder says it
        $r->fail(tag_name($page, $t) . ': the rud1 page has no references', $at) if $t == REFN || $t == REFP || $t == ALIAS;
        $r->fail('no extended tags are defined on the rud1 page', $at) if $t == EXTEND;
    }
    if ($t <= 0x0f)    { $desc = $t }
    elsif ($t <= 0x1f) { $desc = $t - 32 }
    elsif ($t == VARINT) { $desc = $r->varint }
    elsif ($t == ZIGZAG) { $desc = $r->zigzag }
    elsif ($t == NEG_VARINT) { my $m = $r->varint; $desc = "-$m" }
    elsif ($t == FLOAT)  { $desc = unpack('f<', $r->bytes(4, 'FLOAT')) }
    elsif ($t == DOUBLE) { $desc = unpack('d<', $r->bytes(8, 'DOUBLE')) }
    elsif ($t == FLOAT_128) {
        require Steriol::Decoder::PP;
        $desc = '~' . Steriol::Decoder::PP::_binary128($r->bytes(16, 'FLOAT_128'));
    }
    elsif ($t == BINARY || $t == STR_UTF8) {
        my $n = $r->count('string length', $r->remaining);
        $desc = "$n byte" . ($n == 1 ? "" : "s") . " " . _show($t == STR_UTF8 ? $r->utf8($n) : $r->bytes($n));
    }
    elsif ($t >= SHORT_BINARY_0) { $desc = _show($r->bytes($t - SHORT_BINARY_0)) }
    elsif ($t == REFP || $t == ALIAS || $t == COPY) { $desc = 'to @' . $r->varint }
    elsif ($t == ARRAY || $t == HASH) {
        my $n = $r->count('count', $r->remaining);
        $desc = "$n entries";
        @kids = ($t == HASH ? 2 : 1) * $n;
    }
    elsif ($t >= ARRAYREF_0 && $t < HASHREF_0) { @kids = $t - ARRAYREF_0 }
    elsif ($t >= HASHREF_0 && $t < SHORT_BINARY_0) { @kids = 2 * ($t - HASHREF_0) }
    elsif (!$perl && $t == R_RATIONAL) { @kids = 2 }
    elsif (!$perl && $t == R_SPAN) { $r->fail('SPAN outside a compressed-spans (mode 1) document', $at) }
    elsif ($t == EXTEND) {
        my $id = $r->byte;
        if ($perl && ($id == EXT_VSTRING_BINARY || $id == EXT_VSTRING_UTF8)) {
            my $n = $r->count('v-string length', $r->remaining);
            $desc = sprintf('0x%02x VSTRING %s', $id, _show($r->bytes($n)));
        }
        elsif ($perl && $id == EXT_UNDEF_DEADLY) { $desc = '0xff UNDEF_DEADLY' }
        else { $r->fail(sprintf('unknown extended tag id 0x%02x', $id), $at) }
    }
    elsif ($t == PAD) {
        # padding belongs to the item after it; a tracked PAD is its offset
        _line($d, $at, $depth, $tag & TRACK_FLAG ? "$name  the next item" : $name);
        $r->leave;
        return _item($d, $depth);
    }
    elsif ($t == UNDEF || $t == NO || $t == YES) { }
    elsif ($perl) {
        if    ($t == REFN || $t == WEAKEN) { @kids = 1 }
        elsif ($t == OBJECT || $t == OBJECT_FREEZE) { @kids = 2 }
        elsif ($t == OBJECTV || $t == OBJECTV_FREEZE) { $desc = 'class @' . $r->varint; @kids = 1 }
        elsif ($t == REGEXP) { @kids = 2 }
        elsif ($t == CANONICAL_UNDEF || $t == TRUE || $t == FALSE) { }
        elsif ($t == LONG_DOUBLE) {
            my $n = $d->{ld} // $r->fail('LONG_DOUBLE without a LONG_DOUBLE declaration', $at);
            $desc = unpack('H*', $r->bytes($n, 'LONG_DOUBLE'));
        }
        else { $r->fail("reserved tag $name", $at) }
    }
    else {
        if ($t == R_POS_INF || $t == R_NEG_INF) { }
        elsif ($t == R_EXACT) {
            my $id = $r->varint;
            my $op = $Steriol::Exact::OP_BY_ID{$id} // $r->fail("unknown EXACT operation id $id", $at);
            my $n  = $r->count('argument count', $r->remaining);
            $desc = "$op->{name}, $n arguments";
            @kids = $n;
        }
        elsif ($t == R_CHUNKED_BINARY || $t == R_CHUNKED_STR_UTF8) {
            my $n = $r->count('chunk count', int($r->remaining / 2));
            _line($d, $at, $depth, "$name  $n chunk" . ($n == 1 ? '' : 's'));
            my $want = $t == R_CHUNKED_STR_UTF8 ? STR_UTF8 : BINARY;
            for my $i (1 .. $n) {
                $r->fail("chunk $i of " . tag_name($page, $t) . ' is not ' . tag_name($page, $want), $r->pos)
                    unless !$r->at_end && $r->peek == $want;
                _item($d, $depth + 1);
            }
            $r->leave;
            return;
        }
        elsif ($t == R_TYPED) { @kids = 2 }
        elsif ($t == R_STATE) { @kids = 4 }
        elsif ($t == R_PACKED) {
            _line($d, $at, $depth, $name);
            _item($d, $depth + 1);
            my $type = $d->{last_string} // '';
            my $ty   = $Steriol::Packed::TYPES{$type} // $r->fail("unknown packed element type '$type'", $at);
            my $cat  = $r->pos;
            my $n    = $r->count('packed count', int($r->remaining / $ty->[1]));
            _line($d, $cat, $depth + 1, "count $n");
            my $bat = $r->pos;
            $r->bytes($n * $ty->[1], 'packed block');
            _line($d, $bat, $depth + 1, ($n * $ty->[1]) . ' bytes of ' . $type);
            $r->leave;
            return;
        }
        else { $r->fail("reserved tag $name on the rud1 page", $at) }
    }
    $d->{last_string} = $1 if defined $desc && $desc =~ /"([^"\\]*)"\z/;
    _line($d, $at, $depth, defined $desc ? "$name  $desc" : $name);
    for (1 .. ($kids[0] // 0)) { _item($d, $depth + 1) }
    $r->leave;
    return;
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Dump - an annotated hex dump of a Steriol document

=head1 SYNOPSIS

    use Steriol::Dump qw(dump_steriol);

    print scalar dump_steriol($doc);
    my ($text, $error) = dump_steriol($doc);

=head1 DESCRIPTION

Reads a raw Steriol 1 document item by item, without building Perl data,
and returns one line per item: the byte offset in hex, the item's bytes
(the first eight), the tag name, and its value. Children are indented
under their parent. A tracked item shows the body offset that REFP, ALIAS
and COPY use as C<@N>; a tracked PAD (C<PAD+T @N  the next item>) gives
the item after it one more such offset.

On a malformed document the lines read so far are returned with a last
line C<error: ...>, the same message L<Steriol::Decoder> gives.

=head1 FUNCTIONS

=head2 dump_steriol

    my $text = dump_steriol($doc);
    my ($text, $error) = dump_steriol($doc);
    my $text = dump_steriol($doc, croak => 1);

=head1 SEE ALSO

L<steriol_dump>, L<Steriol::Spec>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
