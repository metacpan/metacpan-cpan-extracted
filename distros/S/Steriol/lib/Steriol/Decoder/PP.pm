package Steriol::Decoder::PP;

use v5.36;
use strict;
use warnings;
no warnings qw(recursion experimental::builtin experimental::refaliasing);
use feature 'refaliasing';
use Carp ();
use POSIX ();
use Scalar::Util qw(blessed reftype weaken isweak);
use Math::BigInt ();
use Math::BigRat ();
use Steriol::Registry qw(:all);
use Steriol::Reader;
use Steriol::Hash::Ordered;
use Steriol::Exact;
use Steriol::Typed;
use Steriol::State;
use Steriol::Packed;
use Steriol::Bytes;
use Steriol::Sint;

our $VERSION = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;

my %OPTION = map { $_ => 1 } qw(
    refuse_objects no_bless_objects max_recursion_depth max_num_hash_entries
    max_num_array_entries max_string_length ordered_hashes no_thaw_objects
    set_readonly set_readonly_scalars incremental max_uncompressed_size threads
    validate_utf8
);

sub new ($class, $opt = undef) {
    $opt //= {};
    Carp::croak('Steriol: the options are a hash reference') unless ref $opt eq 'HASH';
    for my $k (sort keys %$opt) {
        Carp::croak("Steriol: unknown decoder option '$k'") unless $OPTION{$k};
    }
    my %self = (max_recursion_depth => 10000, max_num_hash_entries => 0,
        max_num_array_entries => 0, max_string_length => 0, %$opt);
    $self{max_uncompressed_size} //= 0;
    for my $k (qw(max_recursion_depth max_num_hash_entries max_num_array_entries max_string_length
        max_uncompressed_size)) {
        Carp::croak("Steriol: $k is a whole number") unless $self{$k} =~ /\A[0-9]+\z/;
    }
    Steriol::Registry::check_threads(\%self);
    return bless \%self, $class;
}

sub looks_like_steriol ($self_or_class, $blob = undef) {
    $blob = $self_or_class unless ref $self_or_class || defined $blob;
    return '' unless defined $blob && length($blob) >= 8 && substr($blob, 0, 4) eq MAGIC;
    my $vt = ord(substr($blob, 4, 1));
    return '' unless ($vt & 0x0f) == PROTOCOL_VERSION && ($vt >> 4) == 0;
    return PROTOCOL_VERSION;
}

# The Sereal protocol version (1 to 7) of a raw Sereal document; '' else.
sub looks_like_sereal ($self_or_class, $blob = undef) {
    $blob = $self_or_class unless ref $self_or_class || defined $blob;
    return '' unless defined $blob && length($blob) >= 6;
    my $magic = substr($blob, 0, 4);
    my $vt = ord(substr($blob, 4, 1));
    my $v = $vt & 0x0f;
    return '' unless $vt >> 4 == 0 && $v >= 1 && $v <= SEREAL_PROTOCOL_MAX
        && ($v >= 3 ? $magic eq SEREAL_MAGIC_V3 : $magic eq SEREAL_MAGIC_V1);
    return $v;
}

# The public decode methods. The input is $_[1] itself, not a copy, so
# that incremental mode can remove the documents it has read; an optional
# last argument receives the result too ("pass-in" style).

sub decode {
    my $self = shift;
    my ($data, undef, $n) = $self->_decode($_[0], 1, 0, 0, $self->{incremental});
    $self->_consumed($_[0], 0, $n);
    $_[1] = $data if @_ > 1;
    return $data;
}

sub decode_with_header {
    my $self = shift;
    my ($data, $header, $n) = $self->_decode($_[0], 1, 1, 0, $self->{incremental});
    $self->_consumed($_[0], 0, $n);
    $_[1] = $data   if @_ > 1;
    $_[2] = $header if @_ > 2;
    return ($data, $header);
}

sub decode_only_header {
    my $self = shift;
    my (undef, $header) = $self->_decode($_[0], 0, 1, 0, 1);
    $self->{_consumed} = 0;
    $_[1] = $header if @_ > 1;
    return $header;
}

sub decode_with_offset {
    my $self = shift;
    my $off  = _offset($_[0], $_[1]);
    my ($data, undef, $n) = $self->_decode($_[0], 1, 0, $off, 1);
    $self->_consumed($_[0], $off, $n);
    $_[2] = $data if @_ > 2;
    return $data;
}

sub decode_with_header_and_offset {
    my $self = shift;
    my $off  = _offset($_[0], $_[1]);
    my ($data, $header, $n) = $self->_decode($_[0], 1, 1, $off, 1);
    $self->_consumed($_[0], $off, $n);
    $_[2] = $data   if @_ > 2;
    $_[3] = $header if @_ > 3;
    return ($data, $header);
}

sub decode_only_header_with_offset {
    my $self = shift;
    my $off  = _offset($_[0], $_[1]);
    my (undef, $header) = $self->_decode($_[0], 0, 1, $off, 1);
    $self->{_consumed} = 0;
    $_[2] = $header if @_ > 2;
    return $header;
}

sub bytes_consumed ($self) { $self->{_consumed} // 0 }

sub decode_from_file {
    my ($self, $file) = @_;
    $self = $self->new unless ref $self;
    open(my $fh, '<:raw', $file) or Carp::croak("Steriol: cannot open '$file' for reading: $!");
    my $buf = do { local $/; <$fh> };
    close $fh;
    $buf //= '';
    if (wantarray && $self->{incremental}) {
        my @out;
        push @out, $self->decode($buf) while length $buf;
        return @out;
    }
    my $data = $self->decode($buf);
    $_[2] = $data if @_ > 2;
    return $data;
}

sub _offset ($blob, $off) {
    Carp::croak('Steriol: the offset is a whole number') unless defined $off && $off =~ /\A[0-9]+\z/;
    Carp::croak("Steriol: offset $off is beyond the end of the input")
        if defined $blob && $off > length $blob;
    return 0 + $off;
}

# Records the bytes read; in incremental mode removes them, and the bytes
# before the offset, from the front of the input.
sub _consumed {
    my ($self, undef, $off, $n) = @_;
    $self->{_consumed} = $n;
    return unless $self->{incremental};
    Carp::croak('Steriol: incremental decoding removes what it read from the input, which must be modifiable')
        if Internals::SvREADONLY($_[1]);
    substr($_[1], 0, $off + $n, '');
    return;
}

# Decodes the document at $off. With $stream the document ends where its
# root ends; else it must fill the input. Returns the data, the header and
# the length of the document.
sub _decode ($self, $blob, $want_body, $want_header, $off = 0, $stream = 0) {
    Carp::croak('Steriol: the document is undef') unless defined $blob;
    Carp::croak('Steriol: the document is not a byte string')
        unless utf8::downgrade($blob, 1);
    $blob = substr($blob, $off) if $off;
    my $r = Steriol::Reader->new(buffer => \$blob,
        max_recursion_depth => $self->{max_recursion_depth},
        max_string_length   => $self->{max_string_length});
    my $magic = length($blob) >= 4 ? substr($blob, 0, 4) : '';
    return _decode_sereal($self, $r, \$blob, $want_body, $want_header, $stream)
        if $magic eq SEREAL_MAGIC_V1 || $magic eq SEREAL_MAGIC_V3;
    $r->fail('not a Steriol document (bad magic)', 0) unless $magic eq MAGIC;
    $r->{p} = 4;
    my $vt = $r->byte;
    my ($version, $type) = ($vt & 0x0f, $vt >> 4);
    $r->fail("unsupported Steriol protocol version $version", 4) unless $version == PROTOCOL_VERSION;
    if ($type != 0) {
        my $what = $type >= 2 && $type <= 4 ? ('compressed (' . (qw(x x Snappy zlib Zstandard))[$type] . ')')
                 : $type >= 8 && $type <= 12 ? 'checksummed'
                 : 'reserved';
        $r->fail("document type $type ($what) is not supported by this implementation", 4);
    }
    my $byte = $r->byte;
    my $page = $byte & ~PAGE_BITS & 0xff;
    my $bits = $byte & PAGE_BITS;
    if ($page == PAGE_PERL) {
        $r->fail(sprintf('the Perl plugin defines no flags yet: page byte 0x%02x', $byte), 5) if $bits;
    }
    elsif ($page == PAGE_RUD1) {
        $r->fail('rud1 mode 1 (compressed spans) is not supported by this implementation', 5)
            if $bits == RUD1_MODE_SPANS;
        $r->fail("reserved rud1 mode $bits", 5) if $bits;
    }
    else {
        require Steriol::Plugin;
        $r->fail(sprintf('unknown plugin %d (page byte 0x%02x)', $page >> 2, $byte), 5)
            unless Steriol::Plugin->by_offset($page);
        $r->{page_bits} = $bits;
    }
    my $slen   = $r->count('header suffix size', $r->remaining);
    my $sstart = $r->pos;
    my $header;
    if ($slen) {
        my $bits = $r->byte;
        $r->fail(sprintf('reserved header bits 0x%02x are set', $bits & 0xfe), $sstart) if $bits & 0xfe;
        if ($bits & 1) {
            ($header) = $self->_body($r, $page, $r->pos, $sstart + $slen) if $want_header;
        }
        else {
            $r->fail('header suffix bytes after a bitfield without user data', $sstart + 1) if $slen > 1;
        }
        $r->{p} = $sstart + $slen;
    }
    return (undef, $header, 0) unless $want_body;
    my ($data, $stop) = $self->_body($r, $page, $r->pos, length $blob, $stream);
    return ($data, $header, $stop);
}

# A Sereal document (protocol 1 to 7, raw): no page byte, the Perl page's
# tags, and Sereal's rules where they differ (see _item).
sub _decode_sereal ($self, $r, $blobref, $want_body, $want_header, $stream) {
    my $v3 = substr($$blobref, 0, 4) eq SEREAL_MAGIC_V3;
    $r->fail('not a Sereal document: no version byte', 4) if length($$blobref) < 5;
    $r->{p} = 4;
    my $vt = $r->byte;
    my ($version, $type) = ($vt & 0x0f, $vt >> 4);
    $r->fail("unsupported Sereal protocol version $version", 4)
        unless $version >= 1 && $version <= SEREAL_PROTOCOL_MAX && ($version >= 3) == $v3;
    if ($type != 0) {
        my $base = $type & 7;
        my $what = $type >= 8 && $base <= 4 ? 'a keyed checksum'
                 : $base == 1 && $version == 1 ? 'compressed (Snappy)'
                 : $base >= 2 && $base <= 4 ? ('compressed (' . (qw(x x Snappy zlib Zstandard))[$base] . ')')
                 : 'reserved';
        $r->fail("Sereal document type $type ($what) is not supported by this implementation", 4);
    }
    my $slen   = $r->count('header suffix size', $r->remaining);
    my $sstart = $r->pos;
    my $header;
    if ($slen && $version >= 2 && ($r->byte & 1) && $want_header) {
        ($header) = $self->_body($r, PAGE_PERL, $r->pos, $sstart + $slen, 0, $version);
    }
    $r->{p} = $sstart + $slen;
    return (undef, $header, 0) unless $want_body;
    my ($data, $stop) = $self->_body($r, PAGE_PERL, $r->pos, length $$blobref, $stream, $version);
    return ($data, $header, $stop);
}

# Decodes one body, from $start to $end, and checks that it fills them
# (unless $stream). Returns the value and where it ended.
sub _body ($self, $r, $page, $start, $end, $stream = 0, $sereal = 0) {
    my $sub = Steriol::Reader->new(buffer => $r->{b}, pos => $start, end => $end,
        max_recursion_depth => $self->{max_recursion_depth},
        max_string_length   => $self->{max_string_length},
        page_bits           => $r->{page_bits} // 0);
    $sub->{max64} = 1 if $sereal;
    $sub->fail('empty document body', $start) if $start >= $end;
    if ($page != PAGE_PERL && $page != PAGE_RUD1) {
        my $v = Steriol::Plugin->by_offset($page)->decode_body($sub);
        $sub->fail('bytes after the document body') unless $stream || $sub->at_end;
        return ($v, $sub->pos);
    }
    my $s = {
        o       => $self,
        r       => $sub,
        page    => $page,
        tracked => {},    # offset => slot (a reference)
        tkind   => {},    # offset => slot | agg | value (a thawed object)
        strings => {},    # offset => [ string, is_utf8, offset of invalid UTF-8 ]
        classes => {},    # offset => class name
        weak    => [],
        ordered => $self->{ordered_hashes} // ($page == PAGE_RUD1),
        vutf8   => $page == PAGE_RUD1 || $self->{validate_utf8},    # check text strings
        sereal  => $sereal,    # a Sereal document: its protocol version
    };
    _declarations($s) if $page == PAGE_PERL && (!$sereal || $sereal >= 7);
    # Sereal 1: offsets count from 0 at the start of the document
    $s->{base} = $sereal == 1 ? 1 : $sub->pos;
    my $root;
    my $alias = _item($s, \$root, 0);
    $sub->fail('bytes after the root value') unless $stream || $sub->at_end;
    %{ $s->{tracked} } = ();
    for my $w (@{ $s->{weak} }) {
        my ($slot, $at) = @$w;
        weaken($$slot) unless isweak($$slot);
        $sub->fail('a weak reference whose referent nothing else in the document holds', $at)
            unless defined $$slot || $s->{sereal};    # Sereal leaves undef there

    }
    _readonly($root, !$self->{set_readonly}, {}) if $self->{set_readonly} || $self->{set_readonly_scalars};
    return ($root, $sub->pos);
}

# set_readonly: everything read only, deeply; set_readonly_scalars: the
# non-reference scalars only. Math::BigInt and Math::BigRat are values:
# their insides are left alone.
sub _readonly ($v, $scalars_only, $seen) {
    return unless ref $v;
    my $ra = Scalar::Util::refaddr($v);
    return if $seen->{$ra}++;
    return if Scalar::Util::blessed($v) && ($v->isa('Math::BigInt') || $v->isa('Math::BigRat'));
    my $type = reftype $v;
    my $mark = sub {
        for (@_) {
            _readonly($_, $scalars_only, $seen) if ref $_;
            Internals::SvREADONLY($_, 1) if !$scalars_only || !ref $_;
        }
    };
    if ($type eq 'ARRAY') {
        $mark->(@$v);
        Internals::SvREADONLY(@$v, 1) unless $scalars_only;
    }
    elsif ($type eq 'HASH') {
        if (my $t = tied %$v) {
            _readonly($t, $scalars_only, $seen) if ref $t eq 'Steriol::Hash::Ordered';
            return;
        }
        $mark->(values %$v);
        Internals::SvREADONLY(%$v, 1) unless $scalars_only;
    }
    elsif ($type eq 'SCALAR' || $type eq 'REF' || $type eq 'VSTRING') {
        $mark->($$v);
    }
    return;
}

sub _off ($s, $at) { $at - $s->{base} + 1 }

# --- the declaration prefix (Perl page) ----------------------------------

sub _declarations ($s) {
    my $r = $s->{r};
    while ($r->remaining >= 2 && $r->peek == EXTEND
        && ord(substr(${ $r->{b} }, $r->pos + 1, 1)) == EXT_DECLARE) {
        my $at = $r->pos;
        $r->{p} += 2;
        my $len  = $r->count('declaration length', $r->remaining);
        my $stop = $r->pos + $len;
        my $kind = $r->varint;
        $r->fail("unknown declaration kind $kind", $at) unless !ref $kind && $kind == 1;
        $r->fail('a second LONG_DOUBLE declaration', $at) if $s->{long_double};
        $r->fail('a LONG_DOUBLE declaration is 3 bytes long', $at) unless $len == 3;
        my ($fmt, $size) = ($r->byte, $r->byte);
        $s->{long_double} = [ $fmt, $size, $at ];
        $r->fail('declaration length mismatch', $at) unless $r->pos == $stop;
    }
    return;
}

# --- items ----------------------------------------------------------------

sub _register ($s, $off, $slot, $kind) {
    $s->{tracked}{$off} = $slot;
    $s->{tkind}{$off}   = $kind;
    return;
}

sub _uint_tag ($t) { $t <= 0x0f || $t == VARINT }
sub _int_tag  ($t) { $t <= 0x1f || $t == VARINT || $t == ZIGZAG || $t == NEG_VARINT }

# Decodes the next item into $$slot. In an array or hash slot ($in_slot)
# an ALIAS is returned as [alias => $target] for the caller to bind.
sub _item ($s, $slot, $in_slot, @pads) {
    my $r    = $s->{r};
    my $perl = $s->{page} == PAGE_PERL;
    my $at   = $r->pos;
    my $tag  = $r->byte;
    while (($tag & 0x7f) == PAD) {
        if ($tag & TRACK_FLAG) {
            $r->fail('the rud1 page has no tracked items', $at) unless $perl;
            push @pads, _off($s, $at);
        }
        $at  = $r->pos;
        $tag = $r->byte;
    }
    my $t     = $tag & 0x7f;
    my $track = $tag & TRACK_FLAG;
    $r->fail('the rud1 page has no tracked items', $at) if $track && !$perl;
    my $off = _off($s, $at);
    my @mine = ($track ? ($off) : (), @pads);
    _register($s, $_, $slot, 'slot') for @mine;

    if ($t <= 0x0f) { $$slot = $t; return }
    if ($t <= 0x1f) { $$slot = $t - 32; return }
    if ($t == VARINT) { $$slot = $r->varint; return }
    if ($t == ZIGZAG) {
        $$slot = $perl || $s->{plain} ? $r->zigzag : Steriol::Sint->new($r->zigzag);
        return;
    }
    if ($t == NEG_VARINT) {
        my $m = $r->varint;
        $r->fail('NEG_VARINT of 0', $at) if !ref $m && $m == 0;
        $$slot = ref $m ? $m->bneg
               : $m > (~0 >> 1) ? ($m == (~0 >> 1) + 1 ? -(~0 >> 1) - 1 : Math::BigInt->new("$m")->bneg)
               : -$m;
        return;
    }
    if ($t == FLOAT)     { $$slot = _float($s, unpack('f<', $r->bytes(4, 'FLOAT')), $at); return }
    if ($t == DOUBLE)    { $$slot = _float($s, unpack('d<', $r->bytes(8, 'DOUBLE')), $at); return }
    if ($t == FLOAT_128) { $$slot = _float($s, _binary128($r->bytes(16, 'FLOAT_128')), $at); return }
    if ($t == UNDEF) { $$slot = undef; return }
    if ($t == BINARY || $t == STR_UTF8 || $t >= SHORT_BINARY_0) {
        $$slot = _string_value($s, _string($s, $t, $at, $off));
        return;
    }
    if ($t == COPY) {
        $$slot = _string_value($s, _copy($s, $at));
        return;
    }
    if ($t == NO)  { $$slot = !!0; return }
    if ($t == YES) { $$slot = !!1; return }
    if ($t == ARRAY || $t == HASH) {
        $r->fail("$PERL_TAG_NAME[$t] not after REFN", $at) if $perl;
        $$slot = $t == ARRAY ? _array($s, $r->count('array count', $r->remaining), $at, undef)
                             : _hash($s, _hash_count($s), $at, undef);
        return;
    }
    if ($t >= ARRAYREF_0 && $t < HASHREF_0) { $$slot = _array($s, $t - ARRAYREF_0, $at, undef); return }
    if ($t >= HASHREF_0 && $t < SHORT_BINARY_0) { $$slot = _hash($s, $t - HASHREF_0, $at, undef); return }
    if ($t == EXTEND) {
        $r->fail('no extended tags are defined on the rud1 page', $at) unless $perl;
        my $id = $r->byte;
        if ($id == EXT_UNDEF_DEADLY) { $$slot = undef; return }
        if ($id == EXT_VSTRING_BINARY || $id == EXT_VSTRING_UTF8) { $$slot = _vstring($s, $id, $at); return }
        $r->fail('DECLARE after the declaration prefix', $at) if $id == EXT_DECLARE;
        $r->fail(sprintf('unknown extended tag id 0x%02x', $id), $at);
    }
    if (!$perl) {
        return _rud1_item($s, $t, $at, $slot);
    }
    if ($t == REFN) {
        $r->enter($at);
        _refn($s, $slot, $at);
        $r->leave;
        return;
    }
    if ($t == REFP) {
        my $o = $r->varint;
        my $k = $s->{tkind}{$o} // $r->fail("REFP to offset $o, which holds no tracked item", $at);
        $$slot = $k eq 'value' ? ${ $s->{tracked}{$o} } : $s->{tracked}{$o};
        return;
    }
    if ($t == ALIAS) {
        $r->fail('ALIAS outside an array or hash value', $at) unless $in_slot;
        $r->fail('a tracked ALIAS', $at) if @mine;
        my $o = $r->varint;
        my $k = $s->{tkind}{$o} // $r->fail("ALIAS to offset $o, which holds no tracked item", $at);
        $r->fail("ALIAS to offset $o, which is not a value slot", $at) unless $k eq 'slot';
        return [ alias => $s->{tracked}{$o} ];
    }
    if ($t == WEAKEN) {
        {   # PAD bytes belong to the item after them
            my $q = $r->pos;
            $q++ while $q < $r->end && (ord(substr(${ $r->{b} }, $q, 1)) & 0x7f) == PAD;
            $r->fail(q(WEAKEN of a WEAKEN), $at) if $q < $r->end && (ord(substr(${ $r->{b} }, $q, 1)) & 0x7f) == WEAKEN;
        }
        $r->enter($at);
        my $alias = _item($s, $slot, 0);
        $r->leave;
        $r->fail('WEAKEN of something that is not a reference', $at) unless ref $$slot;
        push @{ $s->{weak} }, [ $slot, $at ];
        return;
    }
    if ($t == OBJECT || $t == OBJECTV) {
        my $class = _class($s, $t == OBJECTV, $at);
        $r->enter($at);
        _item($s, $slot, 0);
        $r->leave;
        $r->fail("OBJECT of class '$class' applied to something that is not a reference", $at)
            unless ref $$slot;
        $r->fail("OBJECT of class '$class' applied to a reference to a read-only value", $at)
            if !$s->{o}{no_bless_objects} && &Internals::SvREADONLY($$slot);
        if (re::is_regexp($$slot)) { bless $$slot, $class unless $s->{o}{no_bless_objects}; return }
        bless $$slot, $class unless $s->{o}{no_bless_objects};
        return;
    }
    if ($t == OBJECT_FREEZE || $t == OBJECTV_FREEZE) {
        my $class = _class($s, $t == OBJECTV_FREEZE, $at);
        # A tracked ARRAY of the FREEZE results is the object (as in Sereal).
        my $aoff = !$r->at_end && ($r->peek & 0x7f) == REFN ? _off($s, $r->pos + 1) : undef;
        my $args;
        $r->enter($at);
        _item($s, \$args, 0);
        $r->leave;
        $r->fail("the frozen data of class '$class' is not an array reference", $at)
            unless ref $args eq 'ARRAY';
        if ($s->{o}{no_bless_objects}) { $$slot = $args }
        elsif ($s->{o}{no_thaw_objects}) {
            push @$args, $class;
            $$slot = bless $args, 'Steriol::Decoder::THAW_args';
        }
        else {
            $r->fail("class '$class' has no THAW method", $at) unless $class->can('THAW');
            my $v = eval { $class->THAW($s->{sereal} ? 'Sereal' : 'Steriol', @$args) };
            unless (defined $v || !$@) {
                my $e = $@ =~ s/\s+\z//r;
                $r->fail("THAW of class '$class' failed: $e", $at);
            }
            $$slot = $v;
        }
        if (defined $aoff && $s->{tkind}{$aoff}) {
            $s->{tkind}{$aoff}   = 'value';
            $s->{tracked}{$aoff} = $slot;
        }
        return;
    }
    if ($t == REGEXP) {
        my $pat  = _string_item($s, 'regexp pattern');
        my $mods = _string_item($s, 'regexp modifiers');
        $$slot = _regexp($s, $pat, $mods, $at);
        return;
    }
    if ($t == CANONICAL_UNDEF) { $$slot = undef; return }
    if ($t == TRUE)  { $$slot = !!1; return }
    if ($t == FALSE) { $$slot = !!0; return }
    if ($t == LONG_DOUBLE) {
        my $d = $s->{long_double} // $r->fail('LONG_DOUBLE without a LONG_DOUBLE declaration', $at);
        $r->fail(sprintf('LONG_DOUBLE of format 0x%02x and %d bytes does not match this perl (IEEE binary64, 8 bytes, little endian)',
            $d->[0], $d->[1]), $at) unless $d->[0] == 1 && $d->[1] == 8;
        $$slot = unpack('d<', $r->bytes(8, 'LONG_DOUBLE'));
        return;
    }
    $r->fail("reserved tag $PERL_TAG_NAME[$t]", $at);
}

sub _float ($s, $x, $at) {
    if ($s->{page} == PAGE_RUD1 && ($x != $x || $x == 9**9**9 || $x == -9**9**9)) {
        $s->{r}->fail('the rud1 page carries no NaN, and its infinities as POS_INF and NEG_INF', $at);
    }
    return $x;
}

# IEEE binary128, rounded to the nearest double (ties to even).
sub _binary128 ($bytes) {
    my ($lo, $hi) = unpack('Q< Q<', $bytes);
    my $neg  = $hi >> 63;
    my $e    = ($hi >> 48) & 0x7fff;
    my $frac = Math::BigInt->new($hi & ((1 << 48) - 1))->blsft(64)->badd(Math::BigInt->new("$lo"));
    my $sign = $neg ? -1 : 1;
    if ($e == 0x7fff) { return _nv($frac->is_zero ? $sign * 9**9**9 : 9**9**9 / 9**9**9) }
    my $sig = $e ? $frac->copy->badd(Math::BigInt->new(1)->blsft(112)) : $frac;
    return _nv($neg ? -0.0 : 0.0) if $sig->is_zero;
    my $k    = ($e || 1) - 16383 - 112;
    my $bits = length($sig->as_bin) - 2;
    my $drop = $bits - 53;
    $drop = -1074 - $k if -1074 - $k > $drop;
    $drop = 0 if $drop < 0;
    if ($drop) {
        my $q    = $sig->copy->brsft($drop);
        my $rem  = $sig->copy->bsub($q->copy->blsft($drop));
        my $half = Math::BigInt->new(1)->blsft($drop - 1);
        my $c    = $rem->bcmp($half);
        $q->binc if $c > 0 || ($c == 0 && $q->is_odd);
        $sig = $q;
        $k += $drop;
    }
    return _nv($sign * POSIX::ldexp(0 + $sig->bstr, $k));
}

sub _string ($s, $t, $at, $off) {
    my $r = $s->{r};
    my ($n, $utf8);
    if ($t >= SHORT_BINARY_0) { $n = $t - SHORT_BINARY_0 }
    else {
        $n = $r->count('string length', $r->remaining);
        $r->check_string_length($n, $at);
        $utf8 = $t == STR_UTF8;
    }
    my $v = $utf8 ? [ $r->utf8($n, !$s->{vutf8}), 1, $r->{utf8_bad} ] : [ $r->bytes($n), $utf8 ];
    $s->{strings}{$off} = $v;
    return $v;
}

sub _copy ($s, $at) {
    my $o = $s->{r}->varint;
    return $s->{strings}{$o} // $s->{r}->fail("COPY of offset $o, which holds no string", $at);
}

# A string, binary or text: on the rud1 page binary is a Steriol::Bytes.
sub _string_value ($s, $v) {
    return $v->[0] if $v->[1] || $s->{page} == PAGE_PERL;
    return Steriol::Bytes->new($v->[0]);
}

# A string item where a name or key is expected: a string tag or a COPY.
# $utf8_only: only STR_UTF8 will do; $text: text whose UTF-8 is checked
# only when text strings are (a hash key). A name (a class, a regexp's
# pattern or modifiers) is always checked: Perl compiles or looks it up.
sub _string_item ($s, $what, $utf8_only = 0, $text = 0) {
    my $r   = $s->{r};
    my $at  = $r->pos;
    my $tag = $r->byte;
    # the track flag is allowed and has no effect (as in Sereal): REFP and
    # ALIAS cannot refer to a name or key, COPY and OBJECTV need no flag
    if ($tag & TRACK_FLAG) {
        $r->fail('the rud1 page has no tracked items', $at) if $s->{page} != PAGE_PERL;
        $tag &= 0x7f;
    }
    my $v = $tag == COPY ? _copy($s, $at)
          : ($tag == BINARY || $tag == STR_UTF8 || $tag >= SHORT_BINARY_0) ? _string($s, $tag, $at, _off($s, $at))
          : $r->fail("the $what is not a string", $at);
    $r->fail("the $what is not a STR_UTF8 string", $at) if $utf8_only && !$v->[1];
    $r->fail('invalid UTF-8', $v->[2]) if defined $v->[2] && !$text;
    return $v->[0];
}

sub _class ($s, $is_v, $at) {
    my $r = $s->{r};
    $r->fail('found an object and refuse_objects is set', $at) if $s->{o}{refuse_objects};
    if ($is_v) {
        my $o = $r->varint;
        return $s->{classes}{$o} // $r->fail("OBJECTV to offset $o, which holds no class name", $at);
    }
    my $cat   = $r->pos;
    my $class = _string_item($s, 'class name');
    $r->fail('an empty class name', $cat) unless length $class;
    $s->{classes}{ _off($s, $cat) } = $class;
    return $class;
}

sub _refn ($s, $slot, $at) {
    my $r = $s->{r};
    my @pads;
    while (($r->peek & 0x7f) == PAD) {
        push @pads, _off($s, $r->pos) if $r->peek & TRACK_FLAG;
        $r->{p}++;
    }
    my $nat  = $r->pos;
    my $next = $r->peek;
    my $nt   = $next & 0x7f;
    if ($nt == ARRAY || $nt == HASH) {
        $r->{p}++;
        my @mine = (($next & TRACK_FLAG) ? (_off($s, $nat)) : (), @pads);
        my $reg  = sub ($agg) { _register($s, $_, $agg, 'agg') for @mine };
        $$slot = $nt == ARRAY ? _array($s, $r->count('array count', $r->remaining), $nat, $reg)
                              : _hash($s, _hash_count($s), $nat, $reg);
        return;
    }
    if ($nt == REGEXP && $s->{sereal}) {    # Sereal: the REGEXP is the referent
        $r->{p}++;
        my $pat  = _string_item($s, 'regexp pattern');
        my $mods = _string_item($s, 'regexp modifiers');
        $$slot = _regexp($s, $pat, $mods, $nat);
        my @mine = (($next & TRACK_FLAG) ? (_off($s, $nat)) : (), @pads);
        _register($s, $_, $slot, 'value') for @mine;
        return;
    }
    if ($nt == CANONICAL_UNDEF || $nt == TRUE || $nt == FALSE) {
        $r->fail('a tracked immortal', $nat) if ($next & TRACK_FLAG) || @pads;
        $r->{p}++;
        $$slot = $nt == CANONICAL_UNDEF ? \undef : $nt == TRUE ? \!!1 : \!!0;
        return;
    }
    my $sv;
    _item($s, \$sv, 0, @pads);
    $$slot = \$sv;
    return;
}

sub _hash_count ($s) {
    my $r = $s->{r};
    return $r->count('hash count', int($r->remaining / 2));
}

sub _array ($s, $n, $at, $register) {
    my $r   = $s->{r};
    my $max = $s->{o}{max_num_array_entries};
    $r->fail("array of $n entries is larger than max_num_array_entries ($max)", $at) if $max && $n > $max;
    $r->fail("array of $n entries does not fit in the " . $r->remaining . ($r->remaining == 1 ? " byte left" : " bytes left"), $at) if $n > $r->remaining;
    my @a;
    $register->(\@a) if $register;
    $#a = $n - 1;
    $r->enter($at);
    for my $i (0 .. $n - 1) {
        my $alias = _item($s, \$a[$i], 1);
        \$a[$i] = $alias->[1] if $alias;
    }
    $r->leave;
    return \@a;
}

sub _hash ($s, $n, $at, $register) {
    my $r   = $s->{r};
    my $max = $s->{o}{max_num_hash_entries};
    $r->fail("hash of $n entries is larger than max_num_hash_entries ($max)", $at) if $max && $n > $max;
    my %h;
    my $t = $s->{ordered} ? tie(%h, 'Steriol::Hash::Ordered') : undef;
    $register->(\%h) if $register;
    $r->enter($at);
    for (1 .. $n) {
        my $kat = $r->pos;
        my $k   = _string_item($s, 'hash key', $s->{page} == PAGE_RUD1, 1);
        $r->fail('a duplicate hash key ' . _show($k), $kat) if exists $h{$k};
        if ($t) {
            my $slot  = $t->_slot($k);
            my $alias = _item($s, $slot, 1);
            \$t->{v}{$k} = $alias->[1] if $alias;
        }
        else {
            $h{$k} = undef;
            my $alias = _item($s, \$h{$k}, 1);
            \$h{$k} = $alias->[1] if $alias;
        }
    }
    $r->leave;
    return \%h;
}

sub _show ($k) {
    my $q = $k =~ s/([^\x20-\x7e])/sprintf('\\x{%x}', ord $1)/ger;
    return "'$q'";
}

sub _rational ($s, $at) {
    my $r = $s->{r};
    local $s->{plain} = 1;
    my ($n, $d);
    my $nt = $r->peek & 0x7f;
    $r->fail('the numerator of a RATIONAL is not an integer', $r->pos) unless _int_tag($nt) && !($r->peek & TRACK_FLAG);
    _item($s, \$n, 0);
    my $dt = $r->peek;
    $r->fail('the denominator of a RATIONAL is not an unsigned integer', $r->pos) unless _uint_tag($dt);
    _item($s, \$d, 0);
    my ($q, $e) = _rational_of($n, $d);
    $r->fail($e, $at) if defined $e;
    return $q;
}

# The pure helpers below make a value from what was read, or give
# (undef, the message); the XS decoder calls them too.

sub _rational_of ($n, $d) {
    return (undef, "the denominator $d of a RATIONAL is not at least 2") unless $d >= 2;
    my ($bn, $bd) = (Math::BigInt->new("$n"), Math::BigInt->new("$d"));
    return (undef, "the RATIONAL $n/$d is not in lowest terms")
        unless Math::BigInt::bgcd($bn->copy->babs, $bd)->is_one;
    return Math::BigRat->new($bn, $bd);
}

# The integer of the bytes of a varint: as it is (mode 0), negated (1) or
# zigzag decoded (2).
sub _big_varint ($bytes, $mode) {
    my $v = Math::BigInt->bzero;
    $v->blsft(7)->badd($_ & 0x7f) for reverse unpack('C*', $bytes);
    return $v->bneg if $mode == 1;
    return $v->is_odd ? $v->binc->brsft(1)->bneg : $v->brsft(1) if $mode == 2;
    return $v;
}

my %RE_CACHE;

sub _regexp ($s, $pat, $mods, $at) {
    my ($re, $e) = _regexp_of($pat, $mods);
    $s->{r}->fail($e, $at) if defined $e;
    return $re;
}

sub _regexp_of ($pat, $mods) {
    my %c;
    $c{$_}++ for split //, $mods;
    my $bad = $mods =~ /[^msixpndlua]/
        || grep({ ($c{$_} // 0) > 1 } qw(m s i p n d l u)) || ($c{x} // 0) > 2 || ($c{a} // 0) > 2
        || (grep { $c{$_} } qw(d l u a)) > 1;
    return (undef, "invalid regexp modifiers '$mods'") if $bad;
    $mods .= 'd' unless grep { $c{$_} } qw(d l u a);
    my $make = $RE_CACHE{$mods} //= eval "no warnings; sub { qr/\$_[0]/$mods }";    # the pattern is data: Perl's opinions on it are not the caller's warnings    ## no critic (ProhibitStringyEval)
    my $re = eval { $make->($pat) };
    unless ($re) {
        my $e = $@ =~ s/\s+at \(eval \d+\) line \d+.*//sr =~ s/\s+at \S+ line \d+.*//sr;
        return (undef, "invalid regexp pattern: $e");
    }
    return $re;
}

my $VSTRING_RE = qr/\A(?:v[0-9][0-9_]*(?:\.[0-9][0-9_]*)*|[0-9][0-9_]*(?:\.[0-9][0-9_]*){2,})\z/;

sub _vstring ($s, $id, $at) {
    my $r = $s->{r};
    my $n = $r->count('v-string length', $r->remaining);
    my ($v, $e) = _vstring_of($id, $r->bytes($n));
    $r->fail($e, $at) if defined $e;
    return $v;
}

sub _vstring_of ($id, $spelling) {
    return (undef, 'a v-string spelling that is not a Perl v-string literal') unless $spelling =~ $VSTRING_RE;
    my $wide = 0;
    for my $c (split /\./, $spelling =~ s/\Av//r) {
        my $digits = $c =~ tr/_//dr;
        return (undef, "a v-string component above 0x10FFFF in '$spelling'")
            if length($digits) > 7 || $digits > 0x10ffff;
        $wide = 1 if $digits > 127;
    }
    return (undef, 'the v-string id does not match its components')
        unless $wide == ($id == EXT_VSTRING_UTF8);
    my $v = do { no strict; no warnings; eval $spelling };    ## no critic (ProhibitStringyEval)
    return $v;
}

# --- the rud1 page --------------------------------------------------------

sub _child ($s, $what) {
    my $r  = $s->{r};
    my $at = $r->pos;
    my $t  = $r->peek & 0x7f;
    my $v;
    _item($s, \$v, 0);
    return ($v, $t, $at);
}

sub _rud1_item ($s, $t, $at, $slot) {
    my $r = $s->{r};
    if ($t == R_RATIONAL) { $$slot = _rational($s, $at); return }
    if ($t == R_SPAN) { $r->fail('SPAN outside a compressed-spans (mode 1) document', $at) }
    if ($t == R_POS_INF) { $$slot = 9**9**9;  return }
    if ($t == R_NEG_INF) { $$slot = -9**9**9; return }
    if ($t == R_EXACT) {
        my $op = $r->varint;
        my $o  = (!ref $op && $Steriol::Exact::OP_BY_ID{$op}) || $r->fail("unknown EXACT operation id $op", $at);
        my $n  = $r->count('EXACT argument count', $r->remaining);
        my @args;
        local $s->{plain} = 1;
        $r->enter($at);
        for my $i (1 .. $n) {
            my ($v, $k, $aat) = _child($s, 'argument');
            $r->fail("argument $i of $o->{name} is $RUD1_TAG_NAME[$k], not an integer, RATIONAL or EXACT", $aat)
                unless _int_tag($k) || $k == R_RATIONAL || $k == R_EXACT;
            push @args, $v;
        }
        $r->leave;
        my ($x, $e) = _exact_of($op, @args);
        $r->fail($e, $at) if defined $e;
        $$slot = $x;
        return;
    }
    if ($t == R_TYPED) {
        my $name = _string_item($s, 'type name', 1);
        $r->fail('an empty type name', $at) unless length $name;
        $r->enter($at);
        my ($v, $k) = _child($s, 'value');
        $r->leave;
        if ($name eq 'f64' && (_int_tag($k) || $k == R_RATIONAL)) {
            my $x = _double_of_exact(ref $v eq 'Steriol::Sint' ? $v->value : $v);
            if (defined $x) { $$slot = $x; return }
        }
        $$slot = Steriol::Typed->new($name, $v);
        return;
    }
    if ($t == R_STATE) {
        my $name = _string_item($s, 'state name', 1);
        $r->enter($at);
        my ($origin, $ok) = _child($s, 'origin');
        $r->fail('the origin of a STATE is not UNDEF or [file, line, column]', $at)
            unless !defined $origin || $ok == ARRAYREF_0 + 3;
        my ($mid, $mk) = _child($s, 'message id');
        $r->fail('the message id of a STATE is not UNDEF or STR_UTF8', $at)
            unless $mk == UNDEF || ($mk == STR_UTF8 && !ref $mid);
        my ($data) = _child($s, 'data');
        $r->leave;
        my ($st, $e) = _state_of($name, $origin, $mid, $data);
        $r->fail($e, $at) if defined $e;
        $$slot = $st;
        return;
    }
    if ($t == R_PACKED) {
        my $type = _string_item($s, 'packed element type', 1);
        my $ty   = $Steriol::Packed::TYPES{$type} // $r->fail("unknown packed element type '$type'", $at);
        my $n    = $r->count('packed count', int($r->remaining / $ty->[1]));
        $$slot = Steriol::Packed->from_bytes($type, $r->bytes($n * $ty->[1], 'packed block'));
        return;
    }
    if ($t == R_CHUNKED_BINARY || $t == R_CHUNKED_STR_UTF8) {
        my $want = $t == R_CHUNKED_STR_UTF8 ? STR_UTF8 : BINARY;
        my $n = $r->count('chunk count', int($r->remaining / 2));
        my ($str, $total) = ('', 0);
        for my $i (1 .. $n) {
            my $cat = $r->pos;
            my $tag = $r->byte;
            $r->fail("chunk $i of $RUD1_TAG_NAME[$t] is not $RUD1_TAG_NAME[$want]", $cat) unless $tag == $want;
            my $v = _string($s, $tag, $cat, _off($s, $cat));
            $str .= $v->[0];
            $total += $v->[1] ? do { my $b = $v->[0]; utf8::encode($b); length $b } : length $v->[0];
        }
        $r->check_string_length($total, $at);
        utf8::upgrade($str) if $want == STR_UTF8;
        $$slot = _string_value($s, [ $str, $want == STR_UTF8 ]);
        return;
    }
    my $name = $RUD1_TAG_NAME[$t];
    $r->fail("$name: the rud1 page has no references", $at) if $t == REFN || $t == REFP || $t == ALIAS;
    $r->fail("reserved tag $name on the rud1 page", $at);
}

sub _exact_of ($op, @args) {
    my $x = eval { Steriol::Exact->new($op, @args) };
    return $x if $x;
    return (undef, $@ =~ s/\ASteriol::Exact: //r =~ s/ at \S+ line \d+.*//sr);
}

sub _state_of ($name, $origin, $mid, $data) {
    my $st = eval { Steriol::State->new(name => $name, origin => $origin, message_id => $mid, data => $data) };
    return $st if $st;
    return (undef, 'an invalid STATE: ' . ($@ =~ s/\ASteriol::State: //r =~ s/ at \S+ line \d+.*//sr));
}

# The double a rational is exactly, or undef.
sub _double_of_exact ($v) {
    my $q = ref $v ? Math::BigRat->new($v) : Math::BigRat->new("$v");
    my ($n, $d) = ($q->numerator, $q->denominator);
    my $x;
    if ($d->is_one) {
        $x = 0.0 + $n->bstr;
    }
    else {
        my $k = length($d->as_bin) - 3;    # d = 2**k, or not a double
        return undef unless $d->bcmp(Math::BigInt->new(1)->blsft($k)) == 0;
        return undef if $n->copy->babs->bcmp(Math::BigInt->new(1)->blsft(53)) > 0;
        $x = POSIX::ldexp(0.0 + $n->bstr, -$k);
    }
    return undef unless $x == $x && $x != 9**9**9 && $x != -9**9**9;
    return undef if $x == 0 && !$n->is_zero;
    require Steriol::Encoder::PP;
    my $back = Steriol::Encoder::PP::_exact_of_double($x);
    return $back->bcmp($q) == 0 ? _nv($x) : undef;
}

# A pure NV, without the integer flags arithmetic may give it.
sub _nv ($x) {
    return unpack(q(d<), pack(q(d<), $x));
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Decoder::PP - the pure-Perl reference decoder of Steriol

=head1 SYNOPSIS

    use Steriol::Decoder::PP;

    my $dec  = Steriol::Decoder::PP->new({ max_recursion_depth => 100 });
    my $data = $dec->decode($doc);

=head1 DESCRIPTION

The reference implementation behind L<Steriol::Decoder>: every rule of
L<Steriol::Spec> as plain Perl, written to be read, and strict: every
length is checked before it is used, every offset before it is followed.
L<Steriol::Decoder> uses it when no XS backend is loaded, or when
C<STERIOL_PP=1> is set in the environment. Its interface and its results
are those of L<Steriol::Decoder>; see there for the options.

=head1 METHODS

=head2 new, decode, decode_with_header, decode_only_header, decode_with_offset, decode_with_header_and_offset, decode_only_header_with_offset, bytes_consumed, decode_from_file, looks_like_steriol, looks_like_sereal

See L<Steriol::Decoder>.

=head1 SEE ALSO

L<Steriol::Decoder>, L<Steriol::Encoder::PP>, L<Steriol::Spec>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
