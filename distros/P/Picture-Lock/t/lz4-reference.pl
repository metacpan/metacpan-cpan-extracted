use strict;
use warnings;

# A strict decoder for one LZ4 block, and the means to build blocks by hand.
# It is written from the format and the rules below, a byte at a time with no
# shortcuts, so that it can judge the C decoder wherever the tests run.
#
#     my $lz4 = do './t/lz4-reference.pl' or die;
#     my ($bytes, $rule) = $lz4->{decode}->($block, $out_len);
#
# decode gives back the bytes and undef, or undef and the first rule the block
# breaks as it is read from left to right, 'D6: offset 0' for one. Call it in
# list context.
#
#   D1   A block has at least one byte. For out_len 0 it is the one byte 00.
#   D3   Nothing is written past out_len.
#   D4   The input ends after the literals of a sequence and nowhere else.
#   D5   When it ends there, exactly out_len bytes have been written.
#   D6   An offset is not 0 and does not reach back before the first byte.
#   D7   A match starts at least 12 bytes before the end of the output.
#   D8   A match ends at least 5 bytes before the end of the output.
#   D9   The low half of the last token is ignored.
#   D10  out_len is at most 0x7E000000.
#
# D2, that nothing is read past the input, is never named. A block that would
# need such a read is one whose input ends in the wrong place, which is D4,
# or one with no input at all, which is D1.
#
# A rule is judged at the bytes it speaks of. D1 and D10 come before anything
# is read. Then in each sequence: D4 wherever a byte is missing, D3 at each
# byte written, D5 when the input ends after the literals, D7 as soon as more
# input shows that a match follows, D6 when its offset has been read and D8
# when it has been copied.
#
# A third argument to decode, an array reference, is filled with the
# sequences that were read whole, in the form block takes.
#
# block(@sequences) writes sequences one after another. Each is a hash
# reference: literals (bytes), then offset and match (its length) unless it
# is the last. nibble sets the unused low half of a token that has no match.
# A length is written the one way the format allows. Nothing is judged, so a
# block that breaks the rules can be built on purpose.
#
# bound and plausible are the sums of the same names in lz4.h, and max_input
# is its PICLOCK_LZ4_MAX_INPUT. to_hex and from_hex write and read the hex of
# the vectors file, where - stands for no bytes.

my $MAX_INPUT = 0x7E000000;

my $max_input = sub { return $MAX_INPUT };

my $bound = sub {
    my ($len) = @_;
    return 0 if $len > $MAX_INPUT;
    return $len + int($len / 255) + 16;
};

my $plausible = sub {
    my ($len, $out_len) = @_;
    return 0 if $len < 1;
    return 0 if $out_len > $MAX_INPUT;
    return 0 if $len > $bound->($out_len);
    return 0 if int($out_len / 255) >= $len;
    return 1;
};

my $to_hex = sub {
    my ($bytes) = @_;
    return length($bytes) ? unpack('H*', $bytes) : '-';
};

my $from_hex = sub {
    my ($hex) = @_;
    return '' if $hex eq '-';
    die "from_hex: not hex\n" if $hex !~ /\A(?:[0-9a-fA-F][0-9a-fA-F])+\z/;
    return pack 'H*', $hex;
};

# What follows a length nibble of 15: a byte of 255 for as long as that much
# is still owed, then a byte of what is left, which may be 0.
my $extension = sub {
    my ($owed) = @_;
    my $bytes = '';
    while ($owed >= 255) {
        $bytes .= "\xff";
        $owed -= 255;
    }
    return $bytes . chr $owed;
};

my $block = sub {
    my (@sequences) = @_;
    my $bytes = '';
    for my $sequence (@sequences) {
        my $literals = defined $sequence->{literals} ? $sequence->{literals} : '';
        my $run      = length $literals;
        my $offset   = $sequence->{offset};
        my $match    = $sequence->{match};
        die "block: a match needs both offset and match\n"
            if (defined $offset xor defined $match);

        my $high = $run < 15 ? $run : 15;
        my $low  = 0;
        if (defined $match) {
            die "block: a match is 4 bytes or more\n" if $match < 4;
            die "block: an offset is 0 to 65535\n" if $offset < 0 || $offset > 65535;
            $low = $match - 4 < 15 ? $match - 4 : 15;
        }
        elsif (defined $sequence->{nibble}) {
            $low = $sequence->{nibble};
            die "block: a nibble is 0 to 15\n" if $low < 0 || $low > 15;
        }

        $bytes .= chr($high * 16 + $low);
        $bytes .= $extension->($run - 15) if $high == 15;
        $bytes .= $literals;
        if (defined $match) {
            $bytes .= chr($offset % 256) . chr(int($offset / 256));
            $bytes .= $extension->($match - 19) if $low == 15;
        }
    }
    return $bytes;
};

my $decode = sub {
    my ($block_bytes, $out_len, $sequences) = @_;
    die "decode: the block is not a string of bytes\n"
        if !defined $block_bytes || $block_bytes =~ /[^\x00-\xff]/;
    die "decode: out_len is not a whole number\n"
        if !defined $out_len || $out_len !~ /\A[0-9]+\z/;
    @$sequences = () if $sequences;

    my $len = length $block_bytes;
    return (undef, 'D1: no input') if $len == 0;
    return (undef, 'D10: out_len is over the maximum') if $out_len > $MAX_INPUT;
    if ($out_len == 0) {
        return (undef, 'D1: out_len 0 and a block that is not the byte 00')
            if $block_bytes ne "\x00";
        push @$sequences, { literals => '', nibble => 0 } if $sequences;
        return ('', undef);
    }

    my $pos = 0;
    my $out = '';
    while (1) {
        # The token. The first is there by D1, any other follows a match.
        return (undef, 'D4: input ends after a match') if $pos == $len;
        my $token = ord substr $block_bytes, $pos, 1;
        $pos++;
        my $literals = $token >> 4;
        my $nibble   = $token & 15;

        if ($literals == 15) {
            my $byte = 255;
            while ($byte == 255) {
                return (undef, 'D4: input ends inside a literal length') if $pos == $len;
                $byte = ord substr $block_bytes, $pos, 1;
                $pos++;
                $literals += $byte;
            }
        }

        # Each literal is read and then written.
        for (my $copied = 0; $copied < $literals; $copied++) {
            return (undef, 'D4: input ends inside the literals') if $pos == $len;
            return (undef, 'D3: literals run past out_len') if length($out) == $out_len;
            $out .= substr $block_bytes, $pos, 1;
            $pos++;
        }
        my $run = substr $block_bytes, $pos - $literals, $literals;

        # The input ending here makes this the last sequence. Its nibble is
        # not looked at (D9). D3 has kept the output inside out_len, so a
        # wrong total is a short one.
        if ($pos == $len) {
            return (undef, 'D5: the block ends before out_len bytes are written')
                if length($out) != $out_len;
            push @$sequences, { literals => $run, nibble => $nibble } if $sequences;
            return ($out, undef);
        }

        # More input means a match follows, and this is where it starts.
        my $start = length $out;
        return (undef, 'D7: match starts less than 12 bytes before the end')
            if $start + 12 > $out_len;

        return (undef, 'D4: input ends inside an offset') if $len - $pos < 2;
        my $offset = ord(substr $block_bytes, $pos, 1) + 256 * ord(substr $block_bytes, $pos + 1, 1);
        $pos += 2;
        return (undef, 'D6: offset 0') if $offset == 0;
        return (undef, 'D6: offset reaches back before the first byte') if $offset > $start;

        my $match = $nibble + 4;
        if ($nibble == 15) {
            my $byte = 255;
            while ($byte == 255) {
                return (undef, 'D4: input ends inside a match length') if $pos == $len;
                $byte = ord substr $block_bytes, $pos, 1;
                $pos++;
                $match += $byte;
            }
        }

        # One byte at a time, so that a match overlapping itself repeats.
        for (my $copied = 0; $copied < $match; $copied++) {
            return (undef, 'D3: match runs past out_len') if length($out) == $out_len;
            $out .= substr $out, length($out) - $offset, 1;
        }
        return (undef, 'D8: match ends less than 5 bytes before the end')
            if length($out) + 5 > $out_len;

        push @$sequences, { literals => $run, offset => $offset, match => $match } if $sequences;
    }
};

my %lz4 = (
    decode    => $decode,
    block     => $block,
    bound     => $bound,
    plausible => $plausible,
    max_input => $max_input,
    to_hex    => $to_hex,
    from_hex  => $from_hex,
);

return \%lz4;
