package Steriol::Encoder::PP;

use v5.36;
use strict;
use warnings;
no warnings qw(recursion experimental::builtin);
use B ();
use Carp ();
use POSIX ();
use Scalar::Util qw(blessed reftype refaddr isweak);
use Hash::Util ();
use overload ();
use Math::BigInt ();
use Math::BigRat ();
use Steriol::Registry qw(:all);
use Steriol::Writer;

our $VERSION = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;

my %OPTION = map { $_ => 1 } qw(
    plugin croak_on_bless refuse_objects no_bless_objects freeze_callbacks
    max_recursion_depth canonical no_shared_hashkeys sort_keys canonical_refs
    dedupe_strings aliased_dedupe_strings undef_unknown stringify_unknown warn_unknown
    threads chunk_size format
);

# Sereal's compression options: under format => 'sereal' compression is
# refused (not built); the thresholds and the level change nothing then.
my %COMPRESS = map { $_ => 1 } qw(compress snappy snappy_incr compress_threshold compress_level snappy_threshold);

# The immortals: a reference to one of them is written as such.
my $UNDEF_ADDR = refaddr(\undef);
my $YES_ADDR   = refaddr(\!!1);
my $NO_ADDR    = refaddr(\!!0);

sub new ($class, $opt = undef) {
    $opt //= {};
    Carp::croak('Steriol: the options are a hash reference') unless ref $opt eq 'HASH';
    for my $k (sort keys %$opt) {
        Carp::croak("Steriol: unknown encoder option '$k'") unless $OPTION{$k} || $COMPRESS{$k} && ($opt->{format} // '') eq 'sereal';
    }
    my %self = (max_recursion_depth => 10000, %$opt);
    my $format = delete($self{format}) // 'steriol';
    Carp::croak(q(Steriol: format is 'steriol' or 'sereal')) unless $format eq 'steriol' || $format eq 'sereal';
    if ($format eq 'sereal') {
        my @on = grep { $self{$_} } qw(compress snappy snappy_incr);
        Carp::croak("Steriol: Sereal document compression is not built (option '$on[0]')") if @on;
        delete @self{ keys %COMPRESS };
        my $p = $self{plugin} // 'perl';
        Carp::croak("Steriol: a Sereal document has only the Perl page (plugin '$p')")
            unless $p eq 'perl' || $p eq '0';
        # Sereal refuses the two together (found by testing Sereal::Encoder 7.012)
        Carp::croak(q(Steriol: no_bless_objects and freeze_callbacks are mutually exclusive under format => 'sereal'))
            if $self{no_bless_objects} && $self{freeze_callbacks};
        $self{sereal} = 1;
    }
    my $plugin = $self{plugin} // 'perl';
    if ($plugin eq 'perl' || $plugin eq '0') { $self{page} = PAGE_PERL }
    elsif ($plugin eq 'rud1' || $plugin eq '4') { $self{page} = PAGE_RUD1 }
    else {
        require Steriol::Plugin;
        my $p = Steriol::Plugin->by_name($plugin)
            // ($plugin =~ /\A[0-9]+\z/ && !($plugin & PAGE_BITS) ? Steriol::Plugin->by_offset($plugin) : undef)
            // Carp::croak("Steriol: unknown plugin '$plugin'");
        $self{page} = $p->offset;
    }
    Carp::croak('Steriol: max_recursion_depth is a positive whole number')
        unless $self{max_recursion_depth} =~ /\A[1-9][0-9]*\z/;
    Carp::croak('Steriol: undef_unknown and stringify_unknown are mutually exclusive')
        if $self{undef_unknown} && $self{stringify_unknown};
    $self{sort_keys} //= $self{canonical} ? 1 : 0;
    $self{canonical_refs} //= $self{canonical} ? 1 : 0;
    Carp::croak('Steriol: sort_keys is 0, 1, 2 or 3') unless $self{sort_keys} =~ /\A[0-3]\z/;
    $self{warn_unknown} //= 0;
    Carp::croak('Steriol: warn_unknown is an integer') unless $self{warn_unknown} =~ /\A-?[0-9]+\z/;
    $self{chunk_size} //= 1048576;
    Carp::croak(q(Steriol: chunk_size is 0 or a whole number of at least 4))
        unless $self{chunk_size} =~ /\A(?:0|[4-9]|[1-9][0-9]+)\z/;
    Steriol::Registry::check_threads(\%self);
    return bless \%self, $class;
}

sub page ($self) { $self->{page} }

sub encode_to_file {    # no signature: see encode
    my ($self, $file, undef, $append) = @_;
    $self = $self->new unless ref $self;
    my $doc = $self->encode($_[2]);
    my $mode = $append ? '>>' : '>';
    open(my $fh, $mode, $file)
        or Carp::croak("Steriol: cannot open '$file' for " . ($append ? 'appending' : 'writing') . ": $!");
    binmode $fh;
    print {$fh} $doc or Carp::croak("Steriol: cannot write to '$file': $!");
    close $fh or Carp::croak("Steriol: cannot close '$file': $!");
    return;
}

# The reference counts that decide between the short and the long form of
# a reference are measured on the caller's values themselves, before any
# copy is made: hence no signature here.
sub encode {
    my $self = shift;
    my $rc  = _rc($_[0]);
    my $hrc = _rc($_[1]);
    local $self->{_bits} = 0;
    my $suffix = defined $_[1] ? "\x01" . $self->_body($_[1], $hrc) : '';
    my $body   = $self->_body($_[0], $rc);
    return SEREAL_MAGIC_V3 . chr(SEREAL_PROTOCOL_MAX) . varint(length $suffix) . $suffix . $body if $self->{sereal};
    return MAGIC . chr(PROTOCOL_VERSION) . chr($self->{page} | $self->{_bits})
        . varint(length $suffix) . $suffix . $body;
}

# The reference count of what $_[0] refers to (0 for a non-reference).
sub _rc { ref $_[0] ? _refcnt(B::svref_2object($_[0])) : 0 }

# An immortal (undef, yes, no) counts as held once: it is never tracked.
sub _refcnt ($b) { $b->isa('B::SPECIAL') ? 1 : $b->REFCNT }

# The reference count of the scalar $_[0] itself: its slot.
sub _slot_rc { _refcnt(B::svref_2object(\$_[0])) - 1 }

sub _body ($self, $data, $rc) {
    my $page = $self->{page};
    if ($page == PAGE_PERL) {
        my $s = $self->_state;
        _weak_targets($s, $data, {});
        _emit($s, $data, undef, 0, $rc, 0, 0);
        if ($self->{sereal}) {
            # Sereal: the last weak reference to what nothing holds strongly
            # becomes strong (its WEAKEN a PAD), so that it survives
            for my $w (reverse @{ $s->{pending} }) {
                next if $s->{strong}{ $w->[0] }++;
                substr($s->{buf}, $w->[2], 1) = chr(PAD);
            }
        }
        else {
            for my $w (@{ $s->{pending} }) {
                Carp::croak($w->[1]) unless $s->{strong}{ $w->[0] };
            }
        }
        return $s->{buf};
    }
    if ($page == PAGE_RUD1) {
        my $s = $self->_state;
        _r_emit($s, $data, 0, 0, $rc);
        return $s->{buf};
    }
    my $w = Steriol::Writer->new;
    $w->page_bits($self->{_bits});
    Steriol::Plugin->by_offset($page)->encode_body($w, $data);
    $self->{_bits} = $w->page_bits;
    return $w->buffer;
}

sub _state ($self) {
    return {
        o       => $self,
        page    => $self->{page},
        buf     => '',
        weak    => {},    # address => 1: a weak reference to it is in the data
        strong  => {},    # address => 1: a strong reference to it was written
        off     => {},    # address => offset of its tag, tracked once referred to again
        frozen  => {},    # address => [ FREEZE results ]
        thawing => {},    # address => 1 while its FREEZE results are written
        keys    => {},    # string => offset of its string tag (keys, dedupe_strings)
        soff    => {},    # string => offset of its tag (aliased_dedupe_strings)
        classes => {},    # class name => offset of its string tag
        pending => [],    # [ address, message, where its WEAKEN is ]: weak references to check at the end
        keep    => [],    # copies of tied values, alive to the end
        path    => [],
        maxd    => $self->{max_recursion_depth},
    };
}

sub _where ($s) { '$data' . join('', @{ $s->{path} }) }

# Carp is kept from formatting the arguments on the stack: a malformed
# string among them (one decoded without validate_utf8) kills its match.
sub _fail ($s, $msg) { local $Carp::MaxArgNums = -1; Carp::croak("Steriol: $msg at " . _where($s)) }

sub _depth ($s, $depth) {
    _fail($s, "nesting deeper than max_recursion_depth ($s->{maxd})") if $depth > $s->{maxd};
    return;
}

sub _pos ($s) { length($s->{buf}) + 1 }    # the offset the next tag will have

# Sets the track flag of the tag at offset $o.
sub _track ($s, $o) { vec($s->{buf}, $o - 1, 8) |= TRACK_FLAG; return }

# --- the entries of arrays and hashes --------------------------------------

# An entry: [ value, slot address, slot may repeat, reference count of the
# value's referent, weak ]. A tied container's values are copies: they
# have no slot, and what they refer to is held twice.

sub _array_entries ($s, $a) {
    my @e;
    if (tied @$a) {
        for my $i (0 .. $#$a) {
            my $v = $a->[$i];
            push @{ $s->{keep} }, \$v;
            push @e, [ $v, undef, 0, ref $v ? 2 : 0, 0 ];
        }
        return @e;
    }
    for my $i (0 .. $#$a) {
        if (!exists $a->[$i]) { push @e, undef; next }
        my $rc   = _rc($a->[$i]);
        my $addr = refaddr(\$a->[$i]);
        my $rep  = _slot_rc($a->[$i]) > 1 || $s->{weak}{$addr};
        push @e, [ $a->[$i], $addr, $rep, $rc, isweak($a->[$i]) ];
    }
    return @e;
}

# The entries of a hash, with their keys: [ key, value, slot, may repeat,
# reference count, weak ].
sub _hash_entries ($s, $h) {
    my @e;
    if (my $t = tied %$h) {
        if (ref $t eq 'Steriol::Hash::Ordered') {
            my $v = $t->{v};
            for my $k ($t->keys_in_order) {
                my $rc   = _rc($v->{$k});
                my $addr = refaddr(\$v->{$k});
                my $rep  = _slot_rc($v->{$k}) > 1 || $s->{weak}{$addr};
                push @e, [ $k, $v->{$k}, $addr, $rep, $rc, isweak($v->{$k}) ];
            }
            return @e;
        }
        for my $k (_iter_keys($h)) {
            my $v = $h->{$k};
            push @{ $s->{keep} }, \$v;
            push @e, [ $k, $v, undef, 0, ref $v ? 2 : 0, 0 ];
        }
        return @e;
    }
    for my $k (_bucket_keys($h)) {
        my $rc   = _rc($h->{$k});
        my $addr = refaddr(\$h->{$k});
        my $rep  = _slot_rc($h->{$k}) > 1 || $s->{weak}{$addr};
        push @e, [ $k, $h->{$k}, $addr, $rep, $rc, isweak($h->{$k}) ];
    }
    return @e;
}

# The keys of a hash as the XS code and Sereal write them: a plain hash in
# the order of Perl's buckets (independent of PERL_PERTURB_KEYS), read
# without the hash's iterator, so a caller's each() goes on undisturbed; a
# magical hash (%ENV) or one with placeholders (a restricted hash with
# deleted keys) in keys()' order. Hash::Util::bucket_array gives a key that
# Perl stored as Latin-1 from text as bytes; only keys() spells it as text,
# so a hash with a byte key above ASCII is read with keys() too, then put
# in bucket order. Both go through _iter_keys, which puts the iterator back.
sub _bucket_keys ($h) {
    my $q = _quiet_keys($h);
    return @$q if $q && !grep { !utf8::is_utf8($_) && /[\x80-\xff]/ } @$q;
    my @k = _iter_keys($h);
    return @k unless $q;
    my (%at, $i);
    $at{$_} = $i++ for @$q;
    return sort { $at{$a} <=> $at{$b} } @k;
}

# The keys of a hash read through its iterator (keys(), which resets it),
# with a caller's each() put back where it was. Pure Perl cannot read the
# iterator's place, so it is found: the keys each() has still to give are
# counted first (to the end, which resets it too), then after keys() the
# iterator is moved on past the others again. A hash not changed meanwhile
# gives its keys in the same order each time (Perl keeps the traversal
# order of an iteration until a key is added), so each() goes on with the
# key it would have given; one whose current entry was deleted, with the
# next. Used for magical hashes (%ENV, tied), hashes with placeholders, the
# Latin-1 key case of _bucket_keys. The C code keeps the iterator itself,
# and replays it in the same way only for a tied hash.
sub _iter_keys ($h) {
    my $left = 0;
    $left++ while defined scalar each %$h;
    my @k = keys %$h;
    scalar each %$h for 1 .. @k - $left;
    return @k;
}

# The keys of a plain hash in bucket order, good for fetching, without
# its iterator; undef for a hash bucket_array does not show (magical, with
# placeholders, or empty).
sub _quiet_keys ($h) {
    my ($buckets) = Hash::Util::bucket_array($h);
    return undef unless ref $buckets;
    my @k = map { ref ? @$_ : () } @$buckets;
    return @k == scalar(%$h) ? \@k : undef;
}

# The hash entries in the order of sort_keys ($sk): 0 as stored, 1 by the
# length of the key's bytes (UTF-8 for a text key), then its bytes, then
# text after bytes; 2 in Perl's cmp order; 3 in reverse cmp order. Ordered
# hashes keep their order.
sub _sorted_entries ($s, $h, $sk) {
    my @e = _hash_entries($s, $h);
    my $t = tied %$h;
    return @e if !$sk || (ref $t && ref $t eq 'Steriol::Hash::Ordered');
    return sort { $a->[0] cmp $b->[0] } @e if $sk == 2;
    return sort { $b->[0] cmp $a->[0] } @e if $sk == 3;
    return map { $_->[1] }
        sort { length($a->[0]) <=> length($b->[0]) || $a->[0] cmp $b->[0] || $a->[2] <=> $b->[2] }
        map { my $k = $_->[0]; my $u = utf8::is_utf8($k) ? 1 : 0; utf8::encode($k) if $u; [ $k, $_, $u ] } @e;
}

# A plain string value: what _emit_scalar writes as a string.
sub _plain_string ($v) {
    return 0 if !defined $v || ref $v || builtin::is_bool($v);
    my $rt = ref \$v;
    return 0 if $rt eq 'GLOB' || $rt eq 'VSTRING';
    return !builtin::created_as_number($v);
}

# The classes written as values, not as objects: Math::BigInt on both
# pages; Math::BigRat on the rud1 page only (the Perl page keeps to
# Sereal's tags, so there a Math::BigRat is an object like any other).
sub _is_value_class ($v, $rud1 = 0) {
    return $v->isa('Math::BigInt') && !$v->isa('Math::BigFloat') || $rud1 && $v->isa('Math::BigRat');
}

# --- the Perl page ---------------------------------------------------------
#
# One pass: a value is written the first time it is met. Whatever may be
# met again (held by more than one reference, or weakly referred to) is
# written in the long form and its offset kept; a second meeting writes a
# REFP or an ALIAS to it and sets the track flag of its tag in place.

# The addresses weak references in the data refer to: these may be met
# twice even when only one strong reference holds them.
sub _weak_targets ($s, $v, $seen) {
    return unless ref $v;
    return if $seen->{ refaddr $v }++;
    return if blessed $v && !$s->{o}{sereal} && (_is_value_class($v) || re::is_regexp($v));
    my $type = reftype $v;
    if ($type eq 'ARRAY') {
        return if tied @$v;
        for my $i (0 .. $#$v) {
            next unless exists $v->[$i];
            $s->{weak}{ refaddr $v->[$i] } = 1 if isweak($v->[$i]);
            _weak_targets($s, $v->[$i], $seen);
        }
    }
    elsif ($type eq 'HASH') {
        my $t = tied %$v;
        return if $t && ref $t ne 'Steriol::Hash::Ordered';
        my $h = $t ? $t->{v} : $v;
        for my $k (@{ _quiet_keys($h) // [ _iter_keys($h) ] }) {
            $s->{weak}{ refaddr $h->{$k} } = 1 if isweak($h->{$k});
            _weak_targets($s, $h->{$k}, $seen);
        }
    }
    elsif ($type eq 'SCALAR' || $type eq 'REF') {
        $s->{weak}{ refaddr $$v } = 1 if isweak($$v);
        _weak_targets($s, $$v, $seen);
    }
    return;
}

# A value; in a slot (an array element or hash value) $slot is its address
# and $srep whether the slot may be met again.
sub _emit ($s, $v, $slot, $srep, $rc, $weak, $depth) {
    if (defined $slot) {
        if ($srep) {
            if (defined(my $o = $s->{off}{$slot})) {
                $s->{buf} .= chr(ALIAS) . varint($o);
                _track($s, $o);
                return;
            }
            $s->{strong}{$slot} = 1;
            $s->{off}{$slot} = _pos($s);
            _emit_value($s, $v, $rc, $weak, $depth);
            return;
        }
        if ($s->{o}{aliased_dedupe_strings} && _plain_string($v) && length($v) > 3) {
            my $id = (utf8::is_utf8($v) ? 'u' : 'b') . $v;
            if (defined(my $o = $s->{soff}{$id})) {
                $s->{buf} .= chr(ALIAS) . varint($o);
                _track($s, $o);
                return;
            }
            $s->{soff}{$id} = _pos($s);
            _emit_value_string($s, $v);
            return;
        }
    }
    _emit_value($s, $v, $rc, $weak, $depth);
    return;
}

# A value that has no form on the Perl page (code, globs, I/O handles and
# the like): an error, or undef or a string by undef_unknown and
# stringify_unknown, with a warning by warn_unknown.
sub _unknown ($s, $v, $what) {
    my $o = $s->{o};
    _fail($s, "cannot encode $what") unless $o->{undef_unknown} || $o->{stringify_unknown};
    my $w = $o->{warn_unknown};
    if ($w && !($w < 0 && blessed($v) && overload::Method($v, '""'))) {
        Carp::carp("Steriol: cannot encode $what at " . _where($s) . ', written as '
            . ($o->{undef_unknown} ? 'undef' : 'a string'));
    }
    if ($o->{undef_unknown}) { $s->{buf} .= chr(UNDEF); return }
    _emit_string($s, "$v");
    return;
}

my %REF_KIND = (ARRAY => 1, HASH => 2, SCALAR => 3, REF => 3, VSTRING => 3, REGEXP => 4);

sub _emit_value ($s, $v, $rc, $weak, $depth) {
    return _emit_scalar($s, $v) unless ref $v;
    my $o     = $s->{o};
    my $class = blessed $v;
    if (defined $class && !$o->{sereal}) {    # Sereal: both are objects
        if (_is_value_class($v)) {
            _fail($s, "a weak reference to a $class value cannot stay weak") if $weak;
            $s->{buf} .= _big_item($v, 0);
            return;
        }
        if (re::is_regexp($v)) {
            _fail($s, 'a weak reference to a regexp cannot stay weak') if $weak;
            if ($class ne 'Regexp' && !$o->{no_bless_objects}) {
                _depth($s, $depth + 1);
                _emit_class($s, OBJECT, OBJECTV, $class);
            }
            my ($pat, $mods) = re::regexp_pattern($v);
            $s->{buf} .= chr(REGEXP);
            _emit_string($s, $pat);
            _emit_string($s, $mods);
            return;
        }
    }
    my $ra   = refaddr $v;
    my $kind = $REF_KIND{ reftype $v } // 0;
    $kind = 0 if $kind == 4 && !$o->{sereal};
    if ($kind == 3 && ($ra == $UNDEF_ADDR || $ra == $YES_ADDR || $ra == $NO_ADDR)) {
        _depth($s, $depth + ($weak ? 2 : 1));
        $s->{buf} .= chr(WEAKEN) if $weak;
        $s->{buf} .= chr(REFN) . chr($ra == $UNDEF_ADDR ? CANONICAL_UNDEF : $ra == $YES_ADDR ? TRUE : FALSE);
        return;
    }
    my $rep = $rc > 1 || $s->{weak}{$ra};
    my $frozen;
    if (!($rep && defined $s->{off}{$ra}) && defined $class) {
        _fail($s, "found an object of class '$class' and croak_on_bless is set") if $o->{croak_on_bless};
        _fail($s, "found an object of class '$class' and refuse_objects is set") if $o->{refuse_objects};
        if ($o->{freeze_callbacks} && !$o->{no_bless_objects} && $v->can('FREEZE')) {
            $frozen = [ $v->FREEZE($o->{sereal} ? 'Sereal' : 'Steriol') ];
            $s->{frozen}{$ra} = $frozen if $rep;
        }
    }
    elsif ($rep && $s->{frozen}{$ra} && defined $class && !$o->{no_bless_objects}) {
        $frozen = $s->{frozen}{$ra};
    }
    if (!$kind && ($o->{undef_unknown} || $o->{stringify_unknown}) && !(defined $class && $frozen)) {
        return _unknown($s, $v, 'a ' . reftype($v) . ' reference');
    }
    if ($weak) {
        $s->{buf} .= chr(WEAKEN);
        $rep = 1;
        push @{ $s->{pending} }, [ $ra, 'Steriol: a weak reference to data that nothing in the data holds'
            . ' strongly: it would decode as undef at ' . _where($s), length($s->{buf}) - 1 ] unless $s->{strong}{$ra};
        _depth($s, ++$depth);
    }
    elsif ($rep) {
        $s->{strong}{$ra} = 1;
    }
    if ($rep && defined(my $off = $s->{off}{$ra})) {
        _fail($s, 'a FREEZE result refers back to its own object') if $s->{thawing}{$ra};
        $s->{buf} .= chr(REFP) . varint($off);
        _track($s, $off);
        return;
    }
    if (defined $class && !$o->{no_bless_objects}) {
        if ($frozen) {
            _emit_class($s, OBJECT_FREEZE, OBJECTV_FREEZE, $class);
            push @{ $s->{path} }, '->FREEZE';
            my @e = _array_entries($s, $frozen);
            my $short = @e < 16 && !$o->{canonical_refs} && !$rep && !$o->{sereal};    # Sereal: always REFN ARRAY
            # OBJECT_FREEZE, then ARRAYREF_n or REFN ARRAY
            _depth($s, $depth += $short ? 2 : 3);
            # met again: the object is the array of its FREEZE results, as
            # in Sereal; the OBJECT_FREEZE tag is the slot holding it
            local $s->{thawing}{$ra} = 1 if $rep;
            if ($short) { $s->{buf} .= chr(ARRAYREF_0 + @e) }
            else {
                $s->{buf} .= chr(REFN);
                $s->{off}{$ra} = _pos($s) if $rep;
                $s->{buf} .= chr(ARRAY) . varint(scalar @e);
            }
            _emit_elements($s, \@e, $depth);
            pop @{ $s->{path} };
            return;
        }
        _emit_class($s, OBJECT, OBJECTV, $class);
        $depth++;    # checked with what follows
    }
    my $long = $rep || $o->{canonical_refs};
    if ($kind == 1) {
        my @e = _array_entries($s, $v);
        # the decoder enters ARRAYREF_n once, REFN and ARRAY twice
        if (!$long && @e < 16) {
            _depth($s, ++$depth);
            $s->{buf} .= chr(ARRAYREF_0 + @e);
        }
        else {
            _depth($s, $depth += 2);
            $s->{buf} .= chr(REFN);
            $s->{off}{$ra} = _pos($s) if $rep;
            $s->{buf} .= chr(ARRAY) . varint(scalar @e);
        }
        _emit_elements($s, \@e, $depth);
        return;
    }
    if ($kind == 2) {
        my @e = _sorted_entries($s, $v, $o->{sort_keys});
        if (!$long && @e < 16) {
            _depth($s, ++$depth);
            $s->{buf} .= chr(HASHREF_0 + @e);
        }
        else {
            _depth($s, $depth += 2);
            $s->{buf} .= chr(REFN);
            $s->{off}{$ra} = _pos($s) if $rep;
            $s->{buf} .= chr(HASH) . varint(scalar @e);
        }
        for my $e (@e) {
            push @{ $s->{path} }, "->{$e->[0]}";
            _emit_key($s, $e->[0]);
            _emit($s, @$e[ 1 .. 5 ], $depth);
            pop @{ $s->{path} };
        }
        return;
    }
    if ($kind == 4) {    # Sereal: a REGEXP behind a REFN
        _depth($s, $depth + 1);
        $s->{buf} .= chr(REFN);
        $s->{off}{$ra} = _pos($s) if $rep;
        my ($pat, $mods) = re::regexp_pattern($v);
        $s->{buf} .= chr(REGEXP);
        _emit_string($s, $pat);
        _emit_string($s, $mods);
        return;
    }
    if ($kind == 3) {
        _depth($s, $depth + 1);
        $s->{buf} .= chr(REFN);
        $s->{off}{$ra} = _pos($s) if $rep;
        push @{ $s->{path} }, '->$*';
        _emit($s, $$v, undef, 0, _rc($$v), isweak($$v), $depth + 1);
        pop @{ $s->{path} };
        return;
    }
    _fail($s, 'cannot encode a ' . reftype($v) . ' reference');
}

# The elements of an array, at the decoder's depth inside the array.
sub _emit_elements ($s, $e, $depth) {
    for my $i (0 .. $#$e) {
        push @{ $s->{path} }, "->[$i]";
        if ($e->[$i]) { _emit($s, @{ $e->[$i] }, $depth) }
        else          { $s->{buf} .= chr(UNDEF) }
        pop @{ $s->{path} };
    }
    return;
}

sub _emit_class ($s, $tag, $vtag, $class) {
    if (defined(my $o = $s->{classes}{$class})) {
        $s->{buf} .= chr($vtag) . varint($o);
        return;
    }
    $s->{buf} .= chr($tag);
    $s->{classes}{$class} = _pos($s);
    _emit_string($s, $class);
    return;
}

sub _emit_key ($s, $k) {
    if ($s->{o}{no_shared_hashkeys}) { _emit_string($s, $k); return }
    _emit_shared_string($s, $k, 1);
    return;
}

# A string through the string table: a COPY of an equal earlier one, or
# the string, entered in the table. A string value takes part when it is
# longer than 3 characters; a hash key always (as Sereal does).
sub _emit_shared_string ($s, $str, $key) {
    if ($key || length($str) > 3) {
        my $u  = utf8::is_utf8($str);
        my $id = ($u ? 'u' : 'b') . $str;
        if (defined(my $o = $s->{keys}{$id})) {
            $s->{buf} .= chr(COPY) . varint($o);
            return;
        }
        $s->{keys}{$id} = _pos($s);
    }
    _emit_string($s, $str);
    return;
}

# Perl's UTF-8 is taken as well formed (as in the C code): only its
# surrogates and code points above U+10FFFF are no UTF-8. Looked for in the
# bytes, so that a malformed string (one decoded without validate_utf8)
# is written as the C code writes it instead of killing the match.
sub _check_text ($s, $str) {
    utf8::encode(my $b = $str);
    _fail($s, 'a string with a surrogate or a code point above U+10FFFF is not UTF-8')
        if $b =~ /\xED[\xA0-\xFF]|\xF4[\x90-\xFF]|[\xF5-\xFF]/;
    return;
}

sub _emit_string ($s, $str) {
    if (utf8::is_utf8($str)) {
        _check_text($s, $str);
        utf8::encode($str);
        $s->{buf} .= chr(STR_UTF8) . varint(length $str) . $str;
        return;
    }
    my $n = length $str;
    $s->{buf} .= $n < 32 ? chr(SHORT_BINARY_0 + $n) . $str : chr(BINARY) . varint($n) . $str;
    return;
}

sub _iv_flags ($v) { B::svref_2object(\$v)->FLAGS }

sub _int_item ($n) {
    return $n < 16 ? chr($n) : chr(VARINT) . varint($n) if $n >= 0;
    return $n >= -16 ? chr(32 + $n) : chr(NEG_VARINT) . varint(~$n + 1);
}

sub _emit_int ($s, $n) { $s->{buf} .= _int_item($n); return }

sub _bigint_item ($n) {
    return _int_item(0 + $n->bstr) if $n->bcmp(~0) <= 0 && $n->bcmp(-(~0 >> 1) - 1) >= 0;
    return $n->is_neg ? chr(NEG_VARINT) . varint($n->copy->babs) : chr(VARINT) . varint($n);
}

# A double: FLOAT when it is a float exactly (bit for bit through a float
# and back), else DOUBLE.
sub _float_item ($x) {
    my $f = pack('f<', $x);
    return chr(FLOAT) . $f if pack('d<', unpack('f<', $f)) eq pack('d<', $x);
    return chr(DOUBLE) . pack('d<', $x);
}

# The item of a Math::BigInt (or on the rud1 page a Math::BigRat) value;
# undef for a NaN on the rud1 page, which has none.
sub _big_item ($v, $rud1) {
    if ($v->is_nan) {
        return undef if $rud1;
        return _float_item(9**9**9 / 9**9**9);
    }
    if ($v->is_inf) {
        return chr($v->is_neg ? R_NEG_INF : R_POS_INF) if $rud1;
        return _float_item($v->is_neg ? -9**9**9 : 9**9**9);
    }
    if ($v->isa('Math::BigRat')) {
        return _bigint_item($v->numerator) if $v->is_int;
        return chr(R_RATIONAL) . _bigint_item($v->numerator) . _bigint_item($v->denominator);
    }
    return _bigint_item($v);
}

# Sereal's choice for a string that is also a number (found by testing
# Sereal::Encoder 7.012 as a black box): 1 the integer, 2 the float, 0 the
# string. With an integer alone it looks only at the ends of the string, so
# a dualvar whose faces differ may give its number.
sub _sereal_numeric ($f, $v) {
    my $str = "$v";
    my $n = length $str;
    if ($f & B::SVf_IOK) {
        return !($f & B::SVf_IVisUV) && $str =~ /\A(?:0|-?[1-9][0-9]*)\z/ ? 1 : 0 if $f & B::SVf_NOK;    # an integer text only
        my $sign = $f & B::SVf_IVisUV ? -1 : (0 + $v) <=> 0;    # the IV as signed
        return $str eq '0' ? 1 : 0 unless $sign;
        return $str =~ /\A[1-9]/ && $str =~ /[0-9]\z/ ? 1 : 0 if $sign > 0;
        return $str =~ /\A-[1-9]/ && $str =~ /[0-9]\z/ ? 1 : 0;
    }
    return 0 unless $f & B::SVf_NOK;
    return $n >= 9 && 0 + $v > 0 && $str =~ /[1-9]\z/ && $str =~ /\A(?:[1-9]|0\.)/ ? 2 : 0;
}

sub _emit_scalar ($s, $v) {
    if (!defined $v) { $s->{buf} .= chr(UNDEF); return }
    if (builtin::is_bool($v)) { $s->{buf} .= chr($v ? YES : NO); return }
    my $rt = ref \$v;
    return _unknown($s, $v, 'a glob') if $rt eq 'GLOB';
    if ($rt eq 'VSTRING') {
        my $spelling = _vstring_spelling($v);
        my $id = $v =~ /[^\x00-\x7f]/ ? EXT_VSTRING_UTF8 : EXT_VSTRING_BINARY;
        $s->{buf} .= chr(EXTEND) . chr($id) . varint(length $spelling) . $spelling;
        return;
    }
    if (builtin::created_as_number($v)) {
        return _emit_int($s, $v) if _iv_flags($v) & B::SVf_IOK;
        $s->{buf} .= _float_item($v);
        return;
    }
    # Both a string and a number, as Sereal writes it: the integer when the
    # string is exactly its decimal text (Perl gives the string back from
    # it), else the string. A float with a string, and an integer above
    # IV_MAX with one, are their strings.
    my $f = _iv_flags($v);
    if ($s->{o}{sereal} && ($f & B::SVf_POK)) {
        my $k = _sereal_numeric($f, $v);
        return _emit_int($s, 0 + $v) if $k == 1;
        if ($k == 2) { $s->{buf} .= _float_item(0 + $v); return }
        _emit_value_string($s, $v);
        return;
    }
    if (($f & B::SVf_IOK) && ($f & B::SVf_POK) && !($f & B::SVf_IVisUV)) {
        my $iv = 0 + $v;
        return _emit_int($s, $iv) if $v eq "$iv";
    }
    _emit_value_string($s, $v);
    return;
}

# A string value: on the rud1 page in chunks above chunk_size; else a COPY
# of an equal earlier string under dedupe_strings (and
# aliased_dedupe_strings, where no ALIAS is possible).
sub _emit_value_string ($s, $str) {
    my $o  = $s->{o};
    my $cs = $o->{chunk_size};
    if ($cs && $s->{page} == PAGE_RUD1) {
        my $text  = utf8::is_utf8($str);
        my $bytes = $str;
        if ($text) { _check_text($s, $str); utf8::encode($bytes) }
        my $n = length $bytes;
        if ($n > $cs) {
            my @chunks;
            my $at = 0;
            while ($at < $n) {
                my $k = $n - $at > $cs ? $cs : $n - $at;
                if ($text && $at + $k < $n) {
                    $k-- while (ord(substr($bytes, $at + $k, 1)) & 0xC0) == 0x80;
                }
                push @chunks, substr($bytes, $at, $k);
                $at += $k;
            }
            $s->{buf} .= chr($text ? R_CHUNKED_STR_UTF8 : R_CHUNKED_BINARY) . varint(scalar @chunks);
            $s->{buf} .= chr($text ? STR_UTF8 : BINARY) . varint(length $_) . $_ for @chunks;
            return;
        }
    }
    if ($o->{dedupe_strings} || $o->{aliased_dedupe_strings}) { _emit_shared_string($s, $str, 0); return }
    _emit_string($s, $str);
    return;
}

sub _vstring_spelling ($v) {
    my $mg = B::svref_2object(\$v)->MAGIC;
    while ($mg) {
        return $mg->PTR if $mg->TYPE eq 'V';
        $mg = $mg->MOREMAGIC;
    }
    Carp::croak('Steriol: internal: a v-string without its spelling');
}

# --- the rud1 page -------------------------------------------------------

sub _r_fail ($s, $what) {
    _fail($s, "the rud1 page has no form for $what");
}

sub _r_emit ($s, $v, $depth, $weak, $rc) {
    if (!ref $v) {
        if (!defined $v) { $s->{buf} .= chr(UNDEF); return }
        if (builtin::is_bool($v)) { $s->{buf} .= chr($v ? YES : NO); return }
        my $rt = ref \$v;
        _r_fail($s, 'a glob') if $rt eq 'GLOB';
        _r_fail($s, 'a v-string') if $rt eq 'VSTRING';
        if (builtin::created_as_number($v)) {
            return _emit_int($s, $v) if _iv_flags($v) & B::SVf_IOK;
            return _r_float($s, $v, $depth);
        }
        utf8::upgrade($v);
        return _emit_value_string($s, $v);
    }
    _r_fail($s, 'a weak reference') if $weak;
    my $ra = refaddr $v;
    _r_fail($s, 'a cycle: rud1 values are trees of values') if $s->{onstack}{$ra};
    local $s->{onstack}{$ra} = 1;
    my $class = blessed $v;
    if (defined $class) {
        if (_is_value_class($v, 1)) {
            $s->{buf} .= _big_item($v, 1) // _r_fail($s, 'NaN');
            return;
        }
        if ($class eq 'Steriol::Exact') {
            my @a = $v->args;
            _depth($s, $depth + 1);
            $s->{buf} .= chr(R_EXACT) . varint($v->op_id) . varint(scalar @a);
            for my $i (0 .. $#a) {
                push @{ $s->{path} }, "->args($i)";
                _r_emit($s, $a[$i], $depth + 1, 0, 0);
                pop @{ $s->{path} };
            }
            return;
        }
        if ($class eq 'Steriol::Typed') {
            _depth($s, $depth + 1);
            $s->{buf} .= chr(R_TYPED);
            _r_str($s, $v->type);
            push @{ $s->{path} }, '->value';
            _r_emit($s, $v->value, $depth + 1, 0, 0);
            pop @{ $s->{path} };
            return;
        }
        if ($class eq 'Steriol::State') {
            _depth($s, $depth + 1);
            $s->{buf} .= chr(R_STATE);
            _r_str($s, $v->name);
            if (my $o = $v->origin) {
                _depth($s, $depth + 2);    # the origin array in the STATE
                $s->{buf} .= chr(ARRAYREF_0 + 3);
                _r_str($s, $o->[0]);
                _emit_int($s, 0 + $o->[1]);
                _emit_int($s, 0 + $o->[2]);
            }
            else { $s->{buf} .= chr(UNDEF) }
            defined $v->message_id ? _r_str($s, $v->message_id) : ($s->{buf} .= chr(UNDEF));
            push @{ $s->{path} }, '->data';
            _r_emit($s, $v->data, $depth + 1, 0, 0);
            pop @{ $s->{path} };
            return;
        }
        if ($class eq 'Steriol::Packed') {
            $s->{buf} .= chr(R_PACKED);
            _r_str($s, $v->type);
            $s->{buf} .= varint($v->count) . $v->bytes;
            return;
        }
        if ($class eq 'Steriol::Bytes') {
            my $b = $v->bytes;
            utf8::downgrade($b);
            _emit_value_string($s, $b);
            return;
        }
        if ($class eq 'Steriol::Sint') {
            $s->{buf} .= chr(ZIGZAG) . zigzag($v->value);
            return;
        }
        _r_fail($s, "an object of class '$class'");
    }
    my $type = reftype $v;
    if ($type eq 'ARRAY') {
        my @e = _array_entries($s, $v);
        _depth($s, $depth + 1);
        $s->{buf} .= @e < 16 ? chr(ARRAYREF_0 + @e) : chr(ARRAY) . varint(scalar @e);
        for my $i (0 .. $#e) {
            push @{ $s->{path} }, "->[$i]";
            if ($e[$i]) { _r_emit($s, $e[$i][0], $depth + 1, $e[$i][4], 0) }
            else        { $s->{buf} .= chr(UNDEF) }
            pop @{ $s->{path} };
        }
        return;
    }
    if ($type eq 'HASH') {
        my @e = _sorted_entries($s, $v, 2);
        _depth($s, $depth + 1);
        $s->{buf} .= @e < 16 ? chr(HASHREF_0 + @e) : chr(HASH) . varint(scalar @e);
        for my $e (@e) {
            push @{ $s->{path} }, "->{$e->[0]}";
            my $k = $e->[0];
            utf8::upgrade($k);
            _emit_key($s, $k);
            _r_emit($s, $e->[1], $depth + 1, $e->[5], 0);
            pop @{ $s->{path} };
        }
        return;
    }
    _r_fail($s, $type eq 'SCALAR' || $type eq 'REF' ? 'a scalar reference: rud1 has no references' : "a $type reference");
}

sub _r_str ($s, $str) {
    utf8::upgrade($str);
    _emit_string($s, $str);
    return;
}

# A finite double as rud1's typed f64: its exact rational. A -0.0 has no
# rational: it is a DOUBLE, with its sign (dropping the sign is the rud1
# reader's business).
sub _r_float ($s, $x, $depth) {
    _r_fail($s, 'NaN') if $x != $x;
    if ($x == 9**9**9)  { $s->{buf} .= chr(R_POS_INF); return }
    if ($x == -9**9**9) { $s->{buf} .= chr(R_NEG_INF); return }
    if ($x == 0 && sprintf('%g', $x) eq '-0') { $s->{buf} .= chr(DOUBLE) . pack('d<', $x); return }
    _depth($s, $depth + 1);    # TYPED
    $s->{buf} .= chr(R_TYPED);
    _r_str($s, 'f64');
    $s->{buf} .= _big_item(_exact_of_double($x), 1);
    return;
}

sub _exact_of_double ($x) {
    return Math::BigRat->bzero if $x == 0;
    my ($m, $e) = POSIX::frexp($x);    # x = m * 2**e, 0.5 <= |m| < 1
    my $mant = Math::BigInt->new(sprintf('%.0f', $m * 2**53));
    $e -= 53;
    return Math::BigRat->new($mant->blsft($e)) if $e >= 0;
    return Math::BigRat->new($mant, Math::BigInt->new(2)->bpow(-$e));
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Encoder::PP - the pure-Perl reference encoder of Steriol

=head1 SYNOPSIS

    use Steriol::Encoder::PP;

    my $enc = Steriol::Encoder::PP->new({ canonical => 1 });
    my $doc = $enc->encode($data);

=head1 DESCRIPTION

The reference implementation behind L<Steriol::Encoder>: every rule of
L<Steriol::Spec> as plain Perl, written to be read. L<Steriol::Encoder>
uses it when no XS backend is loaded, or when C<STERIOL_PP=1> is set in
the environment. Its interface and its output are those of
L<Steriol::Encoder>; see there for the options.

=head1 METHODS

=head2 new

    my $enc = Steriol::Encoder::PP->new(\%options);

=head2 encode

    my $doc = $enc->encode($data);
    my $doc = $enc->encode($data, $header_data);

=head2 page

The page offset the encoder writes: 0 (Perl), 1 (rud1) or a registered
L<Steriol::Plugin>'s.

=head2 encode_to_file

See L<Steriol::Encoder>.

=head1 SEE ALSO

L<Steriol::Encoder>, L<Steriol::Decoder::PP>, L<Steriol::Spec>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
