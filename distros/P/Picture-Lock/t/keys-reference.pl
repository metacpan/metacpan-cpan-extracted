use strict;
use warnings;

# keys-reference.pl
#
# The Picture-Lock phase 08 contract (the key schedule and the header) written out a
# second time, in plain Perl, from the contract alone and never from the engine. A test
# loads it with
#
#     my $ref = do './keys-reference.pl' or die $@ || $!;
#
# and holds the engine to what it answers. It is meant to be read beside the contract:
# each block quotes the rule it follows, in the contract's order, and it is slow and
# plain on purpose. One thing is out of that order. The contract lays the 307 bytes out
# before the derivation. Here the bytes are laid out where a header is made, after the
# derivation, since a lexical must be written before the code that uses it.
#
# It loads picture-reference.pl, the reading of phase 07, from beside itself, and takes
# the click arithmetic from its enrol and locate. None of that arithmetic is written
# here a second time.
#
# THE PRIMITIVES are not written here either. Every function that needs one is handed
# $prim, a hash of code references, and calls
#
#     $prim->{blake2b}->(message => BYTES, bytes => N, key => BYTES or undef,
#                        personal => BYTES)        the N byte digest
#     $prim->{argon2id}->(password => BYTES, salt => BYTES, secret => BYTES,
#                         data => BYTES, memory => KIB, passes => N, lanes => N,
#                         bytes => N)              the tag. It dies when the memory
#                                                  cannot be had.
#     $prim->{seal}->($key, $nonce, $plain, $data)     ciphertext then the 16 byte tag
#     $prim->{open}->($key, $nonce, $sealed, $data)    the plaintext, or undef when the
#                                                      tag does not match
#
# A primitive is looked for only when it is about to be called. INFO and the stream key
# need blake2b alone. BUILD needs blake2b, argon2id and seal. OPENING needs blake2b,
# argon2id and open. REKEY needs all four. A personalisation is always handed over as
# its 16 bytes, the text and then zero bytes, as the parameter block holds it.
#
# WHAT COMES BACK is a hash of code references.
#
#     $ref->{answer}->($prim, $kind, \%fields)
#         The one entry point for a line of a vector file. $kind is header-build,
#         header-read, header-open, header-rekey or stream-key. %fields holds the
#         vector's input keys exactly as the line spells them. It returns a hash
#         reference holding every want key of that vector, spelt as the file spells it:
#         want, want_error and (for B1 alone) want_inner for a refusal, want and the
#         kind's own want_ keys when it answers. A key of %fields that the kind does
#         not list is not looked at, and %fields is left as it was. It dies where the
#         contract has no answer: see the list below.
#
# The pieces answer is built from take values, not their spelling. Bytes are byte
# strings. A number is a whole number, as a perl integer or as its digits. Clicks are
# [[x, y], ...]. A passphrase is a byte string, or undef when none is given. Limits are
# the seven numbers [least m, most m, least t, most t, least p, most p, G], or undef
# when the caller gives none. Each piece that can refuse returns a hash reference. A
# refusal has rule (F1 to F6, A0, B0, B1, B2, O0, O2 to O5, K1), error (the PICLOCK_E_
# name), why (words for a person), and with B1 it has inner (E1, E2 or E3). An answer
# has rule 'ok' and the values named here.
#
#     $ref->{limits_fault}->($limits)
#         The test of the limits. What is wrong with them as words, or '' when nothing
#         is.
#     $ref->{default_limits}->()
#         The seven numbers for a locked file, used when the caller gives none.
#     $ref->{new_file_cost}->()
#         [m, t, p] of a new locked file when the owner names none.
#     $ref->{one_of_the_eleven}->($r)      1 when r is a radius the header may hold.
#     $ref->{side_is_a_power_of_3}->($r)   the same test in the words of F5.
#     $ref->{public_fields}->($prim, $header)
#         F1 to F5. An answer has flags, m, t, p, r, n, salt, offsets ([[dx, dy], ...]
#         for slots 0 to n-1), slots (the 128 bytes), prefix, nonce, key_check (K as
#         stored) and sealed (the encrypted master key then its tag).
#     $ref->{reader_accepts}->($prim, $header, $limits)
#         F1 to F6: what a reader accepts. The same answer as public_fields.
#     $ref->{info}->($prim, $header, $limits)
#         INFO. An answer has passphrase, m, t, p, r, n, prefix and affordable.
#     $ref->{derive}->($prim, \%with)
#         THE DERIVATION as far as Kw. %with has c, passphrase, salt, image_hash, m, t
#         and p. It returns (\%keys) with p (the Argon2 password), x (the associated
#         data), u and kw, or (undef, $why) when Argon2 could not get its memory.
#     $ref->{lay_out}->($prim, \%with)
#         The 307 bytes from every value in them. %with has image_hash, passphrase, c,
#         m, t, p, r, n, salt, slots, prefix, nonce and master. It returns (\%made)
#         with header, p, x, u, kw and k, or (undef, $why) as derive does.
#     $ref->{build}->($prim, \%given)
#         BUILD. %given has image_hash, clicks, passphrase, r, w, h, m, t, p, limits,
#         salt, nonce, prefix and master. An answer has header, offsets, c, p, x, u,
#         kw, k and ks.
#     $ref->{open}->($prim, \%given)
#         OPENING. %given has header, image_hash, clicks, passphrase, longer and
#         limits. An answer has master, prefix and c (the C that opened it).
#     $ref->{rekey}->($prim, \%given)
#         REKEY. %given has what open takes for the old header, and new_image_hash,
#         new_clicks, new_passphrase, new_r, new_w, new_h, new_m, new_t, new_p,
#         new_salt and new_nonce. An answer has header and kept.
#     $ref->{stream_key}->($prim, $master)
#         Ks, 32 bytes.
#
# WHERE IT DIES. Where the contract does not say what happens this file does not make
# an answer up. It dies with a message that begins "keys-reference:". That covers:
#     an input key that is missing, a value that is not of the vector format, a kind
#     that is not one of the five
#     a limit below 0 or above 4294967295
#     a click coordinate outside -9007199254740992 to 9007199254740992
#     a master key handed to stream-key that is not 32 bytes
#     a new salt that is not 16 bytes or a new nonce that is not 24, handed to REKEY
#     INFO on a header whose m, t and p are inside the limits while m < 8 * p: the
#     contract says "whether the cost is inside the limits" and does not say whether
#     the other half of F6 is part of that
#     REKEY when Argon2 cannot get its memory for the NEW header: the contract names
#     O4 for the old header and no rule for the new one
#
# PICLOCK_E_MEMORY. "Argon2 cannot get its memory, or 1024 * m does not fit the
# machine's size type." This file has no machine and no size type. It asks the
# primitive, which "dies when the memory cannot be had", and a death of argon2id is B2
# when a header is made and O4 when one is opened.
#
# Three things about the way it is written.
#
# Nothing here is a named sub. A do FILE is compiled into the namespace of whoever
# called it, so a named sub would land beside the caller's own. Every function is a
# code reference held in a lexical.
#
# It is written for perl 5.10 and for a perl whose integers are 32 bits. No number is
# worked out past 2**53. A number that is handed in is first held to its range by its
# digits, and only then worked with.
#
# What is secret is not wiped. The contract's wiping is about memory a process holds,
# and nothing a test can see depends on it.

require File::Basename;
require File::Spec;

my $NAME = 'keys-reference';

my $picture = do File::Spec->catfile(
    File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'picture-reference.pl');
die "$NAME: cannot load picture-reference.pl from beside this file: " . ($@ || $!) . "\n"
    if ref($picture) ne 'HASH';

my $SQUARE          = 16777216;              # the side of the picture C is worked on
my $MOST_RADIUS     = 29524;
my @THE_ELEVEN      = (0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524);
my $MOST_FOUR_BYTES = 4294967295;
my $MOST_COORDINATE = '9007199254740992';    # 2**53, kept as its digits

# ------------------------------------------------------------------------------------
# VALUES
# ------------------------------------------------------------------------------------

my $refuse = sub {
    my ($rule, $error, $why) = @_;
    return { rule => $rule, error => $error, why => $why };
};

my $bytes_given = sub {
    my ($what, $value) = @_;
    die "$NAME: $what must be a byte string\n" if !defined($value) || ref($value);
    die "$NAME: $what holds characters past 255, which are not bytes\n"
        if $value =~ /[^\x00-\xFF]/;
    return $value;
};

my $whole = sub {
    my ($what, $value) = @_;
    die "$NAME: $what is not a whole number\n"
        if !defined($value) || ref($value) || $value !~ /\A-?[0-9]+\z/;
    return $value;
};

# True when a whole number is from $low to $high. Every bound in this file is under
# 2**32. A number of more than 15 digits is outside all of them, and that is told from
# its digits, so that nothing here is worked out past 53 bits.
my $from_to = sub {
    my ($value, $low, $high) = @_;
    my $digits = "$value";
    $digits =~ s/\A-//;
    $digits =~ s/\A0+(?=[0-9])//;
    return 0 if length($digits) > 15;
    return ($value >= $low && $value <= $high) ? 1 : 0;
};

# "LE32(v) is v as 4 bytes, low byte first."
my $le32 = sub {
    my ($number) = @_;
    die "$NAME: $number does not fit 4 bytes\n" if !$from_to->($number, 0, $MOST_FOUR_BYTES);
    return pack('V', $number);
};

my $le32_at = sub {
    my ($bytes, $at) = @_;
    die "$NAME: a read of 4 bytes at $at, outside the " . length($bytes) . " bytes given\n"
        if $at < 0 || $at + 4 > length($bytes);
    return unpack('V', substr($bytes, $at, 4));
};

# "clicks      n clicks, each a pixel (x, y) of the picture as stored. Whole numbers in
#              Phase 07's range. Nothing is rounded."
# Phase 07: "A CLICK COORDINATE is any whole number from -9007199254740992 to
# 9007199254740992." Neither contract has a rule for one outside that.
my $clicks_given = sub {
    my ($what, $clicks) = @_;
    die "$NAME: $what must be an array of [x, y] pairs\n" if ref($clicks) ne 'ARRAY';
    for my $click (@$clicks) {
        die "$NAME: each of $what must be an [x, y] pair\n"
            if ref($click) ne 'ARRAY' || @$click != 2;
        for my $coordinate (@$click) {
            $whole->("a coordinate of $what", $coordinate);
            my $digits = "$coordinate";
            $digits =~ s/\A-//;
            $digits =~ s/\A0+(?=[0-9])//;
            die "$NAME: the coordinate $coordinate of $what is not from -$MOST_COORDINATE "
                . "to $MOST_COORDINATE, and phase 07 has no rule for it\n"
                if length($digits) > length($MOST_COORDINATE)
                || (length($digits) == length($MOST_COORDINATE) && $digits gt $MOST_COORDINATE);
        }
    }
    return $clicks;
};

# The named values a piece is given. One that is not there at all is a call the
# contract has no answer for.
my $given_values = sub {
    my ($what, $given, @names) = @_;
    die "$NAME: $what takes a hash reference of what it is given\n" if ref($given) ne 'HASH';
    my %value;
    for my $name (@names) {
        die "$NAME: $what was not given $name\n" if !exists $given->{$name};
        $value{$name} = $given->{$name};
    }
    return %value;
};

# ------------------------------------------------------------------------------------
# THE PRIMITIVES, said exactly
# ------------------------------------------------------------------------------------

my $primitive = sub {
    my ($prim, $name) = @_;
    die "$NAME: the primitives must be a hash of code references\n" if ref($prim) ne 'HASH';
    die "$NAME: this call needs the primitive $name\n" if ref($prim->{$name}) ne 'CODE';
    return $prim->{$name};
};

# "the personalisation, the ASCII text padded with zero bytes to 16: "piclock wrap",
#  "piclock check" or "piclock stream"."
my $personalisation = sub {
    my ($text) = @_;
    die "$NAME: the personalisation '$text' is over 16 bytes\n" if length($text) > 16;
    return $text . ("\0" x (16 - length($text)));
};

my $PERSONAL_WRAP   = $personalisation->('piclock wrap');
my $PERSONAL_CHECK  = $personalisation->('piclock check');
my $PERSONAL_STREAM = $personalisation->('piclock stream');
my $PERSONAL_HEADER = $personalisation->('piclock header');

# The contract writes this one out byte by byte:
# "70 69 63 6c 6f 63 6b 20 68 65 61 64 65 72 00 00 ("piclock header")"
die "$NAME: the personalisation of the header check is not the contract's 16 bytes\n"
    if $PERSONAL_HEADER ne pack('H*', '7069636c6f636b20686561646572' . '0000');

# "a key from a key   20 20 01 01, 28 zero bytes, 16 zero bytes of salt, then the
#                     personalisation ... 32 bytes out, a 32 byte key."
my $key_from_key = sub {
    my ($prim, $key, $personal, $message) = @_;
    die "$NAME: a key from a key takes a 32 byte key\n" if length($key) != 32;
    my $out = $primitive->($prim, 'blake2b')->(
        message => $message, bytes => 32, key => $key, personal => $personal);
    die "$NAME: the primitive blake2b did not give 32 bytes\n"
        if !defined($out) || length($out) != 32;
    return $out;
};

# "the header check   08 00 01 01, 28 zero bytes, 16 zero bytes of salt, then
#                     70 69 63 6c 6f 63 6b 20 68 65 61 64 65 72 00 00
#                     ("piclock header"). 8 bytes out, no key."
# "header check: the BLAKE2b "header check" above over header[0..299)"
# "The digest length is in the block: none of them is a longer digest cut short."
my $header_check = sub {
    my ($prim, $first_299) = @_;
    die "$NAME: the header check is over 299 bytes\n" if length($first_299) != 299;
    my $out = $primitive->($prim, 'blake2b')->(
        message => $first_299, bytes => 8, key => undef, personal => $PERSONAL_HEADER);
    die "$NAME: the primitive blake2b did not give 8 bytes\n"
        if !defined($out) || length($out) != 8;
    return $out;
};

# ------------------------------------------------------------------------------------
# THE SECRET OF AN ATTEMPT
# ------------------------------------------------------------------------------------

# "passphrase  optional. Not given is a null pointer (undef in Perl). If given it is 1
#              to 1024 bytes, used exactly as given ... A length of 0 is refused."
# What is wrong with the passphrase as words, or '' when nothing is.
my $passphrase_fault = sub {
    my ($passphrase) = @_;
    return '' if !defined($passphrase);
    return 'a passphrase of 0 bytes' if length($passphrase) == 0;
    return 'a passphrase of ' . length($passphrase) . ' bytes is more than 1024'
        if length($passphrase) > 1024;
    return '';
};

# ------------------------------------------------------------------------------------
# WHAT IS PUBLIC
# ------------------------------------------------------------------------------------

# "r       the radius of the click tolerance. The side of a cell is s = 2r + 1, and s
#          MUST BE A POWER OF 3: r is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280,
#          9841, 29524."
my $one_of_the_eleven = sub {
    my ($r) = @_;
    return 0 if !$from_to->($r, 0, $MOST_RADIUS);
    return scalar(grep { $r == $_ } @THE_ELEVEN) ? 1 : 0;
};

# The same eleven in the words of F5: "s = 2r + 1 is ... a power of 3 with r at most
# 29524".
my $side_is_a_power_of_3 = sub {
    my ($r) = @_;
    return 0 if !$from_to->($r, 0, $MOST_RADIUS);
    my $side = 2 * $r + 1;
    $side = $side / 3 while $side % 3 == 0;
    return $side == 1 ? 1 : 0;
};

# ------------------------------------------------------------------------------------
# LIMITS
# ------------------------------------------------------------------------------------

# "The limits for a locked file, used when the caller gives none:
#    m from 8192 to 4194304 (8 MiB to 4 GiB), t from 1 to 64, p from 1 to 16, G = 16"
my $default_limits = sub {
    return [8192, 4194304, 1, 64, 1, 16, 16];
};

# "THE COST of a new locked file, when the owner names none: m 262144 (256 MiB), t 3,
#  p 1. MAKE itself has no default: it writes the cost it is given."
my $new_file_cost = sub {
    return [262144, 3, 1];
};

# "LIMITS are seven numbers from the caller, given whole or not at all: the least and
#  most m, the least and most t, the least and most p, and G, the least number of cells
#  along the longer side of a picture."
# The seven by name. The contract has no rule for a limit below 0, or for one that the
# four bytes of a header field could never hold.
my $limits_named = sub {
    my ($limits) = @_;
    $limits = $default_limits->() if !defined($limits);
    die "$NAME: limits are seven numbers, or undef for none\n"
        if ref($limits) ne 'ARRAY' || @$limits != 7;

    my @names = qw(least_m most_m least_t most_t least_p most_p cells);
    my %named;
    for my $index (0 .. 6) {
        my $number = $whole->("the limit $names[$index]", $limits->[$index]);
        die "$NAME: the limit $names[$index] is $number, and the contract has no rule for a "
            . "limit below 0 or above $MOST_FOUR_BYTES\n"
            if !$from_to->($number, 0, $MOST_FOUR_BYTES);
        $named{ $names[$index] } = $number + 0;
    }
    return \%named;
};

# "Limits with a least above its most, a least t or p of 0, a least m under 8, a most p
#  above 16777215 or a G of 0 are PICLOCK_E_ARGUMENT, tested before anything else."
# What is wrong with the limits as words, or '' when nothing is.
my $limits_fault = sub {
    my ($limits) = @_;
    my $limit = $limits_named->($limits);

    return "the least m $limit->{least_m} is above the most m $limit->{most_m}"
        if $limit->{least_m} > $limit->{most_m};
    return "the least t $limit->{least_t} is above the most t $limit->{most_t}"
        if $limit->{least_t} > $limit->{most_t};
    return "the least p $limit->{least_p} is above the most p $limit->{most_p}"
        if $limit->{least_p} > $limit->{most_p};
    return 'the least t is 0' if $limit->{least_t} == 0;
    return 'the least p is 0' if $limit->{least_p} == 0;
    return "the least m $limit->{least_m} is under 8" if $limit->{least_m} < 8;
    return "the most p $limit->{most_p} is above 16777215" if $limit->{most_p} > 16777215;
    return 'G is 0' if $limit->{cells} == 0;
    return '';
};

# "m, t or p is outside the limits". What is outside as words, or '' when nothing is.
my $outside_the_limits = sub {
    my ($m, $t, $p, $limits) = @_;
    my $limit = $limits_named->($limits);

    return "m $m is not from $limit->{least_m} to $limit->{most_m}"
        if !$from_to->($m, $limit->{least_m}, $limit->{most_m});
    return "t $t is not from $limit->{least_t} to $limit->{most_t}"
        if !$from_to->($t, $limit->{least_t}, $limit->{most_t});
    return "p $p is not from $limit->{least_p} to $limit->{most_p}"
        if !$from_to->($p, $limit->{least_p}, $limit->{most_p});
    return '';
};

# "or m < 8 * p". It is asked only of a cost that is inside the limits, so the numbers
# are small.
my $under_8_a_lane = sub {
    my ($m, $p) = @_;
    return $m < 8 * $p ? "m $m is under 8 * p, which is " . (8 * $p) : '';
};

# The whole of F6, and the same words in B0: "m, t or p is outside the limits, or
# m < 8 * p".
my $cost_fault = sub {
    my ($m, $t, $p, $limits) = @_;
    my $outside = $outside_the_limits->($m, $t, $p, $limits);
    return $outside if $outside ne '';
    return $under_8_a_lane->($m, $p);
};

# THE CELLS RULE, as B0 has it and as O5 has it: "(2r + 1) * G is more than the longer
# of w and h", "(2r + 1) * G is more than L". r is at most 29524 and G at most
# 4294967295 here, so the product is under 2**48 and exact.
my $cells_fault = sub {
    my ($r, $limits, $longer) = @_;
    my $limit  = $limits_named->($limits);
    my $needed = (2 * $r + 1) * $limit->{cells};
    return $needed > $longer
        ? "(2r + 1) * G is $needed, which is more than the longer side $longer"
        : '';
};

# ------------------------------------------------------------------------------------
# WHAT A READER ACCEPTS
# ------------------------------------------------------------------------------------

# "WHAT A READER ACCEPTS (public checks, on the header's bytes and the caller's limits
#  alone). Tested in this order, and the first that fails is the answer"
# This is F1 to F5, which need no limits. The fields of the header come back when none
# of them refuses.
my $public_fields = sub {
    my ($prim, $header) = @_;
    $bytes_given->('the header', $header);
    my $length = length($header);

    # "F1  fewer than 8 bytes, or bytes 0 to 6 are not PICLOCK     PICLOCK_E_FORMAT"
    return $refuse->('F1', 'PICLOCK_E_FORMAT', "$length bytes is fewer than 8")
        if $length < 8;
    return $refuse->('F1', 'PICLOCK_E_FORMAT', 'bytes 0 to 6 are not PICLOCK')
        if substr($header, 0, 7) ne 'PICLOCK';

    # "F2  byte 7 is not 01                                        PICLOCK_E_VERSION"
    return $refuse->('F2', 'PICLOCK_E_VERSION',
        'byte 7 is ' . unpack('H2', substr($header, 7, 1)) . ', not 01')
        if substr($header, 7, 1) ne "\x01";

    # "F3  the length is not exactly 307, or the header check
    #      at 299 is not the one worked out                        PICLOCK_E_DAMAGED"
    return $refuse->('F3', 'PICLOCK_E_DAMAGED', "the length is $length, not 307")
        if $length != 307;
    return $refuse->('F3', 'PICLOCK_E_DAMAGED',
        'the header check at 299 is not the one worked out')
        if substr($header, 299, 8) ne $header_check->($prim, substr($header, 0, 299));

    # "F4  flags is neither 0 nor 1                                PICLOCK_E_VERSION"
    my $flags = $le32_at->($header, 8);
    return $refuse->('F4', 'PICLOCK_E_VERSION', "flags is $flags, neither 0 nor 1")
        if $flags != 0 && $flags != 1;

    # "F5  s = 2r + 1 is not a power of 3 with r at most 29524.
    #      n is not from 4 to 16. One of the 2n offset numbers
    #      of slots 0 to n-1 is not less than s. A byte of
    #      slots n to 15 is not zero                               PICLOCK_E_FORMAT"
    my $r = $le32_at->($header, 24);
    my $n = $le32_at->($header, 28);
    return $refuse->('F5', 'PICLOCK_E_FORMAT',
        "with r $r the side 2r + 1 is not a power of 3 with r at most 29524")
        if !$side_is_a_power_of_3->($r);
    return $refuse->('F5', 'PICLOCK_E_FORMAT', "n is $n, not from 4 to 16")
        if $n < 4 || $n > 16;

    my $side = 2 * $r + 1;
    my @offsets;
    for my $slot (0 .. $n - 1) {
        # "Slot i is at 48 + 8i: LE32 offset of x, then LE32 offset of y."
        my $offset_x = $le32_at->($header, 48 + 8 * $slot);
        my $offset_y = $le32_at->($header, 48 + 8 * $slot + 4);
        return $refuse->('F5', 'PICLOCK_E_FORMAT',
            "the offset of x in slot $slot is $offset_x, not less than s = $side")
            if $offset_x >= $side;
        return $refuse->('F5', 'PICLOCK_E_FORMAT',
            "the offset of y in slot $slot is $offset_y, not less than s = $side")
            if $offset_y >= $side;
        push @offsets, [$offset_x, $offset_y];
    }
    return $refuse->('F5', 'PICLOCK_E_FORMAT', "a byte of slots $n to 15 is not zero")
        if substr($header, 48 + 8 * $n, 8 * (16 - $n)) =~ /[^\x00]/;

    # "THE HEADER, 307 bytes"
    return {
        rule      => 'ok',
        flags     => $flags,
        m         => $le32_at->($header, 12),
        t         => $le32_at->($header, 16),
        p         => $le32_at->($header, 20),
        r         => $r,
        n         => $n,
        salt      => substr($header, 32, 16),
        offsets   => \@offsets,
        slots     => substr($header, 48, 128),
        prefix    => substr($header, 176, 19),
        nonce     => substr($header, 195, 24),
        key_check => substr($header, 219, 32),
        sealed    => substr($header, 251, 48),
    };
};

# F1 to F6. "what a reader refuses, F1 to F6, each with its own error."
my $reader_accepts = sub {
    my ($prim, $header, $limits) = @_;
    my $fields = $public_fields->($prim, $header);
    return $fields if $fields->{rule} ne 'ok';

    # "F6  m, t or p is outside the limits, or m < 8 * p           PICLOCK_E_COST"
    my $fault = $cost_fault->($fields->{m}, $fields->{t}, $fields->{p}, $limits);
    return $refuse->('F6', 'PICLOCK_E_COST', $fault) if $fault ne '';

    return $fields;
};

# ------------------------------------------------------------------------------------
# THE DERIVATION
# ------------------------------------------------------------------------------------

# "X  the Argon2 associated data: the ASCII text    piclock 1 container    (19 bytes, no
#     terminator)."
my $CONTEXT = 'piclock 1 container';
die "$NAME: the context text is not 19 bytes\n" if length($CONTEXT) != 19;

# P, X, U and Kw, from C and everything else that goes into Argon2.
my $derive = sub {
    my ($prim, $with) = @_;
    my %with = $given_values->('the derivation', $with,
        qw(c passphrase salt image_hash m t p));

    # "P  the Argon2 password.
    #       No passphrase:   P = C
    #       A passphrase:    P = C || LE32(length of the passphrase in bytes) || the
    #                        passphrase"
    my $password = $with{c};
    if (defined $with{passphrase}) {
        $password = $with{c} . $le32->(length($with{passphrase})) . $with{passphrase};
    }

    # "U  the unlock key, 32 bytes:
    #       U = Argon2id(password P, salt S, secret H, associated data X,
    #                    memory m KiB, passes t, lanes p, tag length 32)"
    # "Argon2 cannot get its memory, or 1024 * m does not fit the machine's size type"
    # is the primitive dying. m, t and p have been held to the limits by now, and are
    # handed over as numbers and not as their digits.
    my $argon2id = $primitive->($prim, 'argon2id');
    my $unlock;
    my $had_memory = eval {
        $unlock = $argon2id->(
            password => $password,
            salt     => $with{salt},
            secret   => $with{image_hash},
            data     => $CONTEXT,
            memory   => $with{m} + 0,
            passes   => $with{t} + 0,
            lanes    => $with{p} + 0,
            bytes    => 32,
        );
        1;
    };
    if (!$had_memory) {
        my $why = defined($@) ? "$@" : '';
        $why =~ s/\s+\z//;
        return (undef, "Argon2 could not get its memory at m $with{m}: $why");
    }
    die "$NAME: the primitive argon2id did not give 32 bytes\n"
        if !defined($unlock) || length($unlock) != 32;

    # "Kw = BLAKE2b "a key from a key", key U, personalisation piclock wrap,  message:
    #  empty"
    my $wrap = $key_from_key->($prim, $unlock, $PERSONAL_WRAP, '');

    return { p => $password, x => $CONTEXT, u => $unlock, kw => $wrap };
};

# "K  = BLAKE2b "a key from a key", key U, personalisation piclock check, message:
#  header[0..219)"
my $key_check = sub {
    my ($prim, $unlock, $first_219) = @_;
    die "$NAME: K is over 219 bytes\n" if length($first_219) != 219;
    return $key_from_key->($prim, $unlock, $PERSONAL_CHECK, $first_219);
};

# "Ks = BLAKE2b "a key from a key", key M, personalisation piclock stream, message:
#  empty"
# A key from a key has a 32 byte key in its parameter block. The contract has no rule
# for a master key of another length.
my $stream_key = sub {
    my ($prim, $master) = @_;
    $bytes_given->('the master key', $master);
    die "$NAME: the stream key is asked of a master key of " . length($master)
        . " bytes, and the contract has no rule for one that is not 32\n"
        if length($master) != 32;
    return $key_from_key->($prim, $master, $PERSONAL_STREAM, '');
};

# ------------------------------------------------------------------------------------
# THE HEADER, 307 bytes
# ------------------------------------------------------------------------------------

# "offsets: 16 slots. Slot i is at 48 + 8i: LE32 offset of x, then LE32 offset of y.
#  Slots n to 15 are all zero bytes."
my $slots_of = sub {
    my ($offsets) = @_;
    my $slots = '';
    for my $pair (@$offsets) {
        $slots .= $le32->($pair->[0]) . $le32->($pair->[1]);
    }
    die "$NAME: more than 16 offset pairs\n" if length($slots) > 128;
    return $slots . ("\0" x (128 - length($slots)));
};

# Every byte of a header, from the values that go into it. BUILD and REKEY both end
# here. Nothing is refused: what is handed in has been held to its rules already.
my $lay_out = sub {
    my ($prim, $with) = @_;
    my %with = $given_values->('the layout', $with,
        qw(image_hash passphrase c m t p r n salt slots prefix nonce master));

    die "$NAME: the layout takes 16 bytes of salt\n"       if length($with{salt}) != 16;
    die "$NAME: the layout takes 128 bytes of slots\n"     if length($with{slots}) != 128;
    die "$NAME: the layout takes 19 bytes of prefix\n"     if length($with{prefix}) != 19;
    die "$NAME: the layout takes 24 bytes of nonce\n"      if length($with{nonce}) != 24;
    die "$NAME: the layout takes 32 bytes of master key\n" if length($with{master}) != 32;

    # "flags   the number 1 when a passphrase is expected, else 0."
    my $flags = defined($with{passphrase}) ? 1 : 0;

    #   at    bytes  field
    #   0     7      the ASCII text PICLOCK
    #   7     1      the version, the byte 01
    #   8     4      flags: bytes 01 00 00 00 or 00 00 00 00
    #   12    4      m
    #   16    4      t
    #   20    4      p
    #   24    4      r
    #   28    4      n
    #   32    16     salt S
    #   48    128    offsets
    #   176   19     stream prefix
    #   195   24     wrap nonce N
    my $first_219 = 'PICLOCK' . "\x01"
        . $le32->($flags)
        . $le32->($with{m})
        . $le32->($with{t})
        . $le32->($with{p})
        . $le32->($with{r})
        . $le32->($with{n})
        . $with{salt}
        . $with{slots}
        . $with{prefix}
        . $with{nonce};
    die "$NAME: the header before K is not 219 bytes\n" if length($first_219) != 219;

    my ($keys, $why) = $derive->($prim, {
        c          => $with{c},
        passphrase => $with{passphrase},
        salt       => $with{salt},
        image_hash => $with{image_hash},
        m          => $with{m},
        t          => $with{t},
        p          => $with{p},
    });
    return (undef, $why) if !defined($keys);

    #   219   32     key check K
    my $k         = $key_check->($prim, $keys->{u}, $first_219);
    my $first_251 = $first_219 . $k;

    # "The master key M is 32 random bytes, sealed with the seal above:
    #    key Kw, nonce N, plaintext M, associated data header[0..251)
    #    the 32 bytes of ciphertext go at 251 and the 16 byte tag at 283"
    my $sealed = $primitive->($prim, 'seal')->(
        $keys->{kw}, $with{nonce}, $with{master}, $first_251);
    die "$NAME: the primitive seal did not give 32 bytes and a 16 byte tag\n"
        if !defined($sealed) || length($sealed) != 48;
    my $first_299 = $first_251 . $sealed;

    #   299   8      header check: the BLAKE2b "header check" above over header[0..299)
    my $header = $first_299 . $header_check->($prim, $first_299);
    die "$NAME: the header is not 307 bytes\n" if length($header) != 307;

    return {
        header => $header,
        p      => $keys->{p},
        x      => $keys->{x},
        u      => $keys->{u},
        kw     => $keys->{kw},
        k      => $k,
    };
};

# ------------------------------------------------------------------------------------
# MAKING A HEADER
# ------------------------------------------------------------------------------------

# B0 as far as it is the same for BUILD and for the new arguments of REKEY. What is
# wrong as words, or '' when nothing is. Every part of it is the one rule with the one
# error, so the order they are asked in here cannot be seen.
my $new_arguments_fault = sub {
    my ($image_hash, $passphrase, $m, $t, $p, $r, $w, $h, $limits) = @_;

    # "B0  PICLOCK_E_ARGUMENT   bad limits."
    my $fault = $limits_fault->($limits);
    return $fault if $fault ne '';

    # "H is not 64 bytes."
    return 'H is ' . length($image_hash) . ' bytes, not 64' if length($image_hash) != 64;

    # "A passphrase of 0 bytes or of more than 1024."
    $fault = $passphrase_fault->($passphrase);
    return $fault if $fault ne '';

    # "m, t or p outside the limits, or m < 8 * p."
    $fault = $cost_fault->($m, $t, $p, $limits);
    return $fault if $fault ne '';

    # "r is not one of the eleven."
    return "r $r is not one of the eleven" if !$one_of_the_eleven->($r);

    # "w or h is not from 1 to 16777216."
    return "w $w is not from 1 to $SQUARE" if !$from_to->($w, 1, $SQUARE);
    return "h $h is not from 1 to $SQUARE" if !$from_to->($h, 1, $SQUARE);

    # "(2r + 1) * G is more than the longer of w and h."
    my $longer = $w > $h ? $w : $h;
    return $cells_fault->($r, $limits, $longer);
};

# "B1  the refusals of enrolment on the w by h picture, in its own order with its own
#      errors:
#        n not from 4 to 16                               PICLOCK_E_CLICK_COUNT
#        a click outside the picture                      PICLOCK_E_CLICK_OUTSIDE
#        no three clicks in three different places        PICLOCK_E_CLICK_PLACES"
# Those are E1, E2 and E3 of phase 07. E0 cannot be met here: B0 has held w, h and r.
my %ERROR_OF_ENROLMENT = (
    E1 => 'PICLOCK_E_CLICK_COUNT',
    E2 => 'PICLOCK_E_CLICK_OUTSIDE',
    E3 => 'PICLOCK_E_CLICK_PLACES',
);

# Enrolment for a header: the refusals on the real picture, then the offsets and C.
my $enrol_for_a_header = sub {
    my ($clicks, $r, $w, $h) = @_;

    my ($on_the_picture, $said) = $picture->{enrol}->($clicks, $w, $h, $r);
    if (!defined $on_the_picture) {
        my ($inner) = $said =~ /\A(E[123]):/;
        die "$NAME: enrolment refused with '$said', which B0 should have refused first\n"
            if !defined($inner);
        return {
            rule => 'B1', inner => $inner, error => $ERROR_OF_ENROLMENT{$inner}, why => $said,
        };
    }

    # "C  the click encoding of Phase 07, 20 + 8n bytes, ALWAYS WORKED ON A PICTURE
    #     16777216 BY 16777216 (so its width and height words are 00 00 00 01 each).
    #       When a header is MADE:   enrolment of the n clicks at radius r gives n offset
    #                                pairs (slots 0 to n-1) and C."
    my ($offsets, $c) = $picture->{enrol}->($clicks, $SQUARE, $SQUARE, $r);
    die "$NAME: enrolment on the $SQUARE square refused with '$c' what it took on the picture\n"
        if !defined($offsets);
    die "$NAME: C is not 20 + 8n bytes\n" if length($c) != 20 + 8 * scalar(@$clicks);

    return { rule => 'ok', offsets => $offsets, c => $c };
};

# "MAKING A HEADER (deterministic form, called BUILD ...)"
# "Given: H, the clicks, an optional passphrase, r, the picture's real width w and height
#  h (used here to check the clicks and for nothing else), the cost m, t, p, the limits,
#  and S (16 bytes), N (24 bytes), the stream prefix (19 bytes) and M (32 bytes)."
my $build = sub {
    my ($prim, $given) = @_;
    my %given = $given_values->('BUILD', $given,
        qw(image_hash clicks passphrase r w h m t p limits salt nonce prefix master));

    $bytes_given->("BUILD's $_", $given{$_}) for qw(image_hash salt nonce prefix master);
    $bytes_given->("BUILD's passphrase", $given{passphrase}) if defined $given{passphrase};
    $whole->("BUILD's $_", $given{$_}) for qw(r w h m t p);
    $clicks_given->("BUILD's clicks", $given{clicks});

    # "It refuses, in this order:"
    # "B0  PICLOCK_E_ARGUMENT   bad limits. H is not 64 bytes. A passphrase of 0 bytes or
    #                           of more than 1024. m, t or p outside the limits, or
    #                           m < 8 * p. r is not one of the eleven. w or h is not from
    #                           1 to 16777216. (2r + 1) * G is more than the longer of w
    #                           and h. S, N, prefix or M of the wrong length."
    my $fault = $new_arguments_fault->(
        $given{image_hash}, $given{passphrase}, $given{m}, $given{t}, $given{p},
        $given{r}, $given{w}, $given{h}, $given{limits});
    return $refuse->('B0', 'PICLOCK_E_ARGUMENT', $fault) if $fault ne '';

    for my $sized (['salt', 'S', 16], ['nonce', 'N', 24], ['prefix', 'the prefix', 19],
        ['master', 'M', 32])
    {
        my ($key, $name, $bytes) = @$sized;
        return $refuse->('B0', 'PICLOCK_E_ARGUMENT',
            "$name is " . length($given{$key}) . " bytes, not $bytes")
            if length($given{$key}) != $bytes;
    }

    # B1
    my $enrolled = $enrol_for_a_header->($given{clicks}, $given{r}, $given{w}, $given{h});
    return $enrolled if $enrolled->{rule} ne 'ok';

    # "B2  PICLOCK_E_MEMORY     Argon2 cannot get its memory, or 1024 * m does not fit
    #                           the machine's size type."
    # "Then the header is exactly the 307 bytes laid out above."
    my ($made, $why) = $lay_out->($prim, {
        image_hash => $given{image_hash},
        passphrase => $given{passphrase},
        c          => $enrolled->{c},
        m          => $given{m},
        t          => $given{t},
        p          => $given{p},
        r          => $given{r},
        n          => scalar(@{ $given{clicks} }),
        salt       => $given{salt},
        slots      => $slots_of->($enrolled->{offsets}),
        prefix     => $given{prefix},
        nonce      => $given{nonce},
        master     => $given{master},
    });
    return $refuse->('B2', 'PICLOCK_E_MEMORY', $why) if !defined($made);

    return {
        rule    => 'ok',
        header  => $made->{header},
        offsets => $enrolled->{offsets},
        c       => $enrolled->{c},
        p       => $made->{p},
        x       => $made->{x},
        u       => $made->{u},
        kw      => $made->{kw},
        k       => $made->{k},
        ks      => $stream_key->($prim, $given{master}),
    };
};

# ------------------------------------------------------------------------------------
# OPENING A HEADER
# ------------------------------------------------------------------------------------

# O0 to O3: everything that is refused before the work. The fields of the header come
# back when none of them refuses. REKEY puts B0 for its new arguments between this and
# the work.
my $before_the_work = sub {
    my ($prim, $given) = @_;
    my %given = %$given;

    # "It refuses, in this order:"
    # "O0  PICLOCK_E_ARGUMENT      bad limits. H is not 64 bytes. A passphrase of 0
    #                              bytes or of more than 1024. L out of range."
    # "L is from 1 to 16777216 and is always given: there is no opening without it."
    my $fault = $limits_fault->($given{limits});
    return $refuse->('O0', 'PICLOCK_E_ARGUMENT', $fault) if $fault ne '';
    return $refuse->('O0', 'PICLOCK_E_ARGUMENT',
        'H is ' . length($given{image_hash}) . ' bytes, not 64')
        if length($given{image_hash}) != 64;
    $fault = $passphrase_fault->($given{passphrase});
    return $refuse->('O0', 'PICLOCK_E_ARGUMENT', $fault) if $fault ne '';
    return $refuse->('O0', 'PICLOCK_E_ARGUMENT', "L $given{longer} is not from 1 to $SQUARE")
        if !$from_to->($given{longer}, 1, $SQUARE);

    # "O1  what a reader refuses, F1 to F6, each with its own error."
    my $fields = $reader_accepts->($prim, $given{header}, $given{limits});
    return $fields if $fields->{rule} ne 'ok';

    # "O2  PICLOCK_E_CLICK_NUMBER  the count of clicks given is not the header's n."
    my $count = scalar(@{ $given{clicks} });
    return $refuse->('O2', 'PICLOCK_E_CLICK_NUMBER',
        "$count clicks were given and the header's n is $fields->{n}")
        if $count != $fields->{n};

    # "O3  PICLOCK_E_PASSPHRASE    flags says a passphrase is expected and none was
    #                              given, or says none is expected and one was given."
    return $refuse->('O3', 'PICLOCK_E_PASSPHRASE',
        'flags says a passphrase is expected and none was given')
        if $fields->{flags} == 1 && !defined($given{passphrase});
    return $refuse->('O3', 'PICLOCK_E_PASSPHRASE',
        'flags says no passphrase is expected and one was given')
        if $fields->{flags} == 0 && defined($given{passphrase});

    return $fields;
};

# O4 and O5: the work, and the one answer that depends on the secret.
my $the_work = sub {
    my ($prim, $given, $fields) = @_;
    my %given = %$given;

    # "C  ... ALWAYS WORKED ON A PICTURE 16777216 BY 16777216 ...
    #       When a header is OPENED: locating the n clicks given, with r and the offset
    #                                pairs of slots 0 to n-1 from the header, gives C."
    # "A click given that is outside the 16777216 square (x or y below 0 or above
    #  16777215) is not refused by a rule of its own. Locating writes its corner as a
    #  value no enrolment gives (Phase 07)"
    # "Opening holds a click to that square and not to the picture, whose width and
    #  height it is not given"
    # Locating cannot refuse here: F5 has held r, n and every offset, and O2 the count.
    my ($c, $said) = $picture->{locate}->(
        $given{clicks}, $SQUARE, $SQUARE, $fields->{r}, $fields->{offsets});
    die "$NAME: locating refused with '$said' what F5 and O2 accepted\n" if !defined($c);

    # "O4  PICLOCK_E_MEMORY        Argon2 cannot get its memory, or 1024 * m does not
    #                              fit the machine's size type."
    my ($keys, $why) = $derive->($prim, {
        c          => $c,
        passphrase => $given{passphrase},
        salt       => $fields->{salt},
        image_hash => $given{image_hash},
        m          => $fields->{m},
        t          => $fields->{t},
        p          => $fields->{p},
    });
    return $refuse->('O4', 'PICLOCK_E_MEMORY', $why) if !defined($keys);

    # "O5  PICLOCK_E_UNLOCK        ("cannot unlock") after the whole derivation: C by
    #                              locating, P, U, Kw and K as above, and the seal
    #                              opened. It is refused when ANY of these holds, and
    #                              all of them are worked out before any is looked at:
    #        the K computed is not the K stored (compared over all 32 bytes in constant
    #        time)
    #        the tag does not match
    #        (2r + 1) * G is more than L                              THE CELLS RULE"
    my $k = $key_check->($prim, $keys->{u}, substr($given{header}, 0, 219));

    # "key Kw, nonce N, plaintext M, associated data header[0..251)"
    my $master = $primitive->($prim, 'open')->(
        $keys->{kw}, $fields->{nonce}, $fields->{sealed}, substr($given{header}, 0, 251));

    my $cells = $cells_fault->($fields->{r}, $given{limits}, $given{longer});

    my @causes;
    push @causes, 'the K computed is not the K stored' if $k ne $fields->{key_check};
    push @causes, 'the tag does not match'             if !defined($master);
    push @causes, $cells                               if $cells ne '';
    return {
        rule   => 'O5',
        error  => 'PICLOCK_E_UNLOCK',
        why    => join(', and ', @causes),
        causes => \@causes,
    } if @causes;

    # "Otherwise the answer is M, the 32 bytes decrypted, and the stream prefix, both
    #  from the bytes that were opened."
    die "$NAME: the primitive open did not give 32 bytes\n" if length($master) != 32;
    return { rule => 'ok', master => $master, prefix => $fields->{prefix}, c => $c };
};

# What OPENING and the old half of REKEY are given, held to being values at all.
my $opening_values = sub {
    my ($what, $given) = @_;
    my %given = $given_values->($what, $given,
        qw(header image_hash clicks passphrase longer limits));
    $bytes_given->("$what\'s $_", $given{$_}) for qw(header image_hash);
    $bytes_given->("$what\'s passphrase", $given{passphrase}) if defined $given{passphrase};
    $whole->("$what\'s longer side", $given{longer});
    $clicks_given->("$what\'s clicks", $given{clicks});
    return %given;
};

# "OPENING A HEADER"
# "Given: the header bytes, H, n clicks, an optional passphrase, the limits, and L: the
#  longer side in pixels of the picture now offered"
my $open = sub {
    my ($prim, $given) = @_;
    my %given = $opening_values->('OPENING', $given);

    my $fields = $before_the_work->($prim, \%given);
    return $fields if $fields->{rule} ne 'ok';

    return $the_work->($prim, \%given, $fields);
};

# ------------------------------------------------------------------------------------
# REKEY
# ------------------------------------------------------------------------------------

# "Given: an old header, the old secret (H, clicks, passphrase), L for the old picture,
#  the limits (one set, used for the old header and the new cost), and a new secret (H',
#  clicks', optional passphrase'), a new r', the new picture's real w' and h', and a new
#  cost."
# new_salt and new_nonce are what the random source gives: "a new random S and then a
# new random N".
my $rekey = sub {
    my ($prim, $given) = @_;
    my %old = $opening_values->('REKEY', $given);
    my %new = $given_values->('REKEY', $given,
        qw(new_image_hash new_clicks new_passphrase new_r new_w new_h new_m new_t new_p
           new_salt new_nonce));

    $bytes_given->("REKEY's $_", $new{$_}) for qw(new_image_hash new_salt new_nonce);
    $bytes_given->("REKEY's new passphrase", $new{new_passphrase})
        if defined $new{new_passphrase};
    $whole->("REKEY's $_", $new{$_}) for qw(new_r new_w new_h new_m new_t new_p);
    $clicks_given->("REKEY's new clicks", $new{new_clicks});

    # The random source gives 16 bytes and then 24. The contract has no rule for REKEY
    # being handed any other.
    die "$NAME: REKEY was handed a new salt of " . length($new{new_salt})
        . " bytes, and the contract has no rule for one that is not 16\n"
        if length($new{new_salt}) != 16;
    die "$NAME: REKEY was handed a new nonce of " . length($new{new_nonce})
        . " bytes, and the contract has no rule for one that is not 24\n"
        if length($new{new_nonce}) != 24;

    # "It refuses, in this order: O0 to O3 for the old header and secret."
    my $fields = $before_the_work->($prim, \%old);
    return $fields if $fields->{rule} ne 'ok';

    # "Then B0 for the new arguments."
    # S and N are held above. The prefix and M are the old header's own.
    my $fault = $new_arguments_fault->(
        $new{new_image_hash}, $new{new_passphrase}, $new{new_m}, $new{new_t}, $new{new_p},
        $new{new_r}, $new{new_w}, $new{new_h}, $old{limits});
    return $refuse->('B0', 'PICLOCK_E_ARGUMENT', $fault) if $fault ne '';

    # "Then O4 and O5 for the old."
    my $opened = $the_work->($prim, \%old, $fields);
    return $opened if $opened->{rule} ne 'ok';

    # "Then:
    #    WHEN THE NEW CLICKS ARE THE OLD ONES (n' = n, r' = r, and locating the new
    #    clicks under the old header's offsets gives the C that opened it)"
    my $kept = 0;
    if (scalar(@{ $new{new_clicks} }) == $fields->{n} && $new{new_r} == $fields->{r}) {
        my ($located, $said) = $picture->{locate}->(
            $new{new_clicks}, $SQUARE, $SQUARE, $fields->{r}, $fields->{offsets});
        die "$NAME: locating the new clicks refused with '$said'\n" if !defined($located);
        $kept = 1 if $located eq $opened->{c};
    }

    my ($r, $n, $slots, $c);
    if ($kept) {
        # "nothing is enrolled again. The new header keeps r, n and all sixteen offset
        #  slots byte for byte, and its C is the C that opened the old one."
        ($r, $n, $slots, $c) = ($fields->{r}, $fields->{n}, $fields->{slots}, $opened->{c});

        # "The new clicks are still held to the new picture: one with x < 0, x >= w',
        #  y < 0 or y >= h' is PICLOCK_E_CLICK_OUTSIDE (rule K1) ... No other rule of
        #  enrolment is applied to them"
        for my $click (@{ $new{new_clicks} }) {
            my ($x, $y) = @$click;
            return $refuse->('K1', 'PICLOCK_E_CLICK_OUTSIDE',
                "the kept click at $x,$y is outside the new $new{new_w} by $new{new_h} picture")
                if $x < 0 || $x >= $new{new_w} || $y < 0 || $y >= $new{new_h};
        }
    }
    else {
        # "OTHERWISE the new clicks are enrolled at r' on the w' by h' picture (B1's
        #  refusals)."
        my $enrolled = $enrol_for_a_header->(
            $new{new_clicks}, $new{new_r}, $new{new_w}, $new{new_h});
        return $enrolled if $enrolled->{rule} ne 'ok';
        ($r, $n, $slots, $c) = ($new{new_r}, scalar(@{ $new{new_clicks} }),
            $slots_of->($enrolled->{offsets}), $enrolled->{c});
    }

    # "The new header has the SAME M and the SAME stream prefix, a new random S and then
    #  a new random N, the new cost, the new flags, and K, the seal and the header check
    #  worked out afresh."
    my ($made, $why) = $lay_out->($prim, {
        image_hash => $new{new_image_hash},
        passphrase => $new{new_passphrase},
        c          => $c,
        m          => $new{new_m},
        t          => $new{new_t},
        p          => $new{new_p},
        r          => $r,
        n          => $n,
        salt       => $new{new_salt},
        slots      => $slots,
        prefix     => $opened->{prefix},
        nonce      => $new{new_nonce},
        master     => $opened->{master},
    });
    die "$NAME: REKEY: $why. The contract names O4 for the old header and no rule for "
        . "the new one\n"
        if !defined($made);

    return { rule => 'ok', header => $made->{header}, kept => $kept };
};

# ------------------------------------------------------------------------------------
# INFO
# ------------------------------------------------------------------------------------

# "Given a header and limits: the refusals F1 to F5 (not F6), or the public fields:
#  whether a passphrase is expected, m, t, p, r, n, the stream prefix, and whether the
#  cost is inside the limits. So a file that asks for more than a reader allows can
#  still be described."
my $info = sub {
    my ($prim, $header, $limits) = @_;

    # Bad limits "are PICLOCK_E_ARGUMENT, tested before anything else". The contract
    # gives that refusal no name here. The vector format calls it A0.
    my $fault = $limits_fault->($limits);
    return $refuse->('A0', 'PICLOCK_E_ARGUMENT', $fault) if $fault ne '';

    my $fields = $public_fields->($prim, $header);
    return $fields if $fields->{rule} ne 'ok';

    # "whether the cost is inside the limits". A cost with m, t or p outside them is
    # not. A cost with all three inside them and m at least 8 * p is. For one with all
    # three inside them and m < 8 * p the contract does not say: F6 refuses it, and F6
    # names that as a thing apart from being outside the limits.
    my $affordable;
    if ($outside_the_limits->($fields->{m}, $fields->{t}, $fields->{p}, $limits) ne '') {
        $affordable = 0;
    }
    elsif ($under_8_a_lane->($fields->{m}, $fields->{p}) ne '') {
        die "$NAME: INFO on a header whose m $fields->{m}, t $fields->{t} and p $fields->{p} "
            . "are inside the limits while m < 8 * p: the contract says \"whether the cost is "
            . "inside the limits\" and does not say whether m < 8 * p is part of that\n";
    }
    else {
        $affordable = 1;
    }

    return {
        rule       => 'ok',
        passphrase => $fields->{flags},
        m          => $fields->{m},
        t          => $fields->{t},
        p          => $fields->{p},
        r          => $fields->{r},
        n          => $fields->{n},
        prefix     => $fields->{prefix},
        affordable => $affordable,
    };
};

# ------------------------------------------------------------------------------------
# A LINE OF A VECTOR FILE
# ------------------------------------------------------------------------------------

# The input keys of each kind, as VECTOR-FORMAT.md lists them.
my %INPUTS_OF = (
    'header-build' => [qw(image_hash clicks passphrase r w h m t p limits salt nonce prefix
                          master)],
    'header-read'  => [qw(header limits)],
    'header-open'  => [qw(header image_hash clicks passphrase longer limits)],
    'header-rekey' => [qw(header image_hash clicks passphrase longer limits
                          new_image_hash new_clicks new_passphrase new_r new_w new_h
                          new_m new_t new_p new_salt new_nonce)],
    'stream-key'   => [qw(master)],
);

# How each input key is spelt.
my %SPELT_AS = (
    (map { $_ => 'bytes' } qw(image_hash salt nonce prefix master header new_image_hash
                              new_salt new_nonce)),
    (map { $_ => 'bytes or none' } qw(passphrase new_passphrase)),
    (map { $_ => 'number' } qw(r w h m t p longer new_r new_w new_h new_m new_t new_p)),
    (map { $_ => 'clicks' } qw(clicks new_clicks)),
    limits => 'limits',
);

# "number    decimal digits, with a leading - when it is negative. No leading zeros."
my $NUMBER = qr/(?:0|-?[1-9][0-9]*)/;

my %READ_AS = (
    # "bytes     lower case hex, two digits a byte. The empty byte string is a lone
    #            hyphen:  -"
    'bytes' => sub {
        my ($key, $text) = @_;
        return '' if $text eq '-';
        die "$NAME: $key is not lower case hex, two digits a byte\n"
            if $text !~ /\A(?:[0-9a-f]{2})+\z/;
        return pack('H*', $text);
    },

    'number' => sub {
        my ($key, $text) = @_;
        die "$NAME: $key is not a number of the vector format\n" if $text !~ /\A$NUMBER\z/;
        return $text;
    },

    # "clicks    x,y pairs separated by single spaces:   412,96 1310,540 88,901 960,333
    #            A coordinate may be negative. No clicks at all is a lone hyphen:  -"
    'clicks' => sub {
        my ($key, $text) = @_;
        return [] if $text eq '-';
        die "$NAME: $key is empty, and no clicks at all is a lone hyphen\n" if $text eq '';
        my @clicks;
        for my $pair (split(/ /, $text, -1)) {
            my ($x, $y) = $pair =~ /\A($NUMBER),($NUMBER)\z/;
            die "$NAME: $key holds '$pair', which is not an x,y pair of the vector format\n"
                if !defined($y);
            push @clicks, [$x, $y];
        }
        return \@clicks;
    },

    # "limits    seven numbers separated by commas: least m, most m, least t, most t,
    #            least p, most p, G."
    # Limits are "given whole or not at all", and a thing left out altogether is the
    # word none: those are the limits for a locked file.
    'limits' => sub {
        my ($key, $text) = @_;
        return undef if $text eq 'none';
        my @numbers = split(/,/, $text, -1);
        die "$NAME: $key is not seven numbers separated by commas\n"
            if @numbers != 7 || grep { $_ !~ /\A$NUMBER\z/ } @numbers;
        return \@numbers;
    },
);

# "absent    where a thing may be left out altogether (a passphrase, a stored string)
#            the value is the word  none . That is not the same as the empty byte
#            string."
$READ_AS{'bytes or none'} = sub {
    my ($key, $text) = @_;
    return undef if $text eq 'none';
    return $READ_AS{'bytes'}->($key, $text);
};

my $hex = sub {
    my ($bytes) = @_;
    return length($bytes) ? unpack('H*', $bytes) : '-';
};

# "want=RULE              the call refuses. RULE is the name the contract gives the rule
#                         that refuses first"
# "want_error=NAME        with every refusal: the PICLOCK_E_ name the contract gives it."
# "a refusal of enrolment inside BUILD is       want=B1  (or G1)
#  with the enrolment rule in  want_inner=E1 , E2 or E3"
my $spell_refusal = sub {
    my ($refusal) = @_;
    my %want = (want => $refusal->{rule}, want_error => $refusal->{error});
    $want{want_inner} = $refusal->{inner} if defined $refusal->{inner};
    return \%want;
};

my $answer = sub {
    my ($prim, $kind, $fields) = @_;
    die "$NAME: answer takes a kind\n" if !defined($kind) || ref($kind);
    die "$NAME: '$kind' is not a kind of phase 08\n" if !exists $INPUTS_OF{$kind};
    die "$NAME: answer takes the fields of the vector as a hash reference\n"
        if ref($fields) ne 'HASH';

    my %given;
    for my $key (@{ $INPUTS_OF{$kind} }) {
        die "$NAME: a $kind vector has no $key\n"
            if !exists($fields->{$key}) || !defined($fields->{$key});
        die "$NAME: the $key of a $kind vector is not text\n" if ref($fields->{$key});
        $given{$key} = $READ_AS{ $SPELT_AS{$key} }->($key, $fields->{$key});
    }

    # "header-build    image_hash clicks passphrase r w h m t p limits salt nonce prefix
    #                  master
    #                  want=ok gives  want_header  (the 307 bytes) and the values on the
    #                  way:  want_offsets  want_c  want_p (the Argon2 password)  want_x
    #                  (the associated data)  want_u  want_kw  want_k  want_ks"
    if ($kind eq 'header-build') {
        my $built = $build->($prim, \%given);
        return $spell_refusal->($built) if $built->{rule} ne 'ok';
        return {
            want         => 'ok',
            want_header  => $hex->($built->{header}),
            want_offsets => join(' ', map { "$_->[0],$_->[1]" } @{ $built->{offsets} }),
            want_c       => $hex->($built->{c}),
            want_p       => $hex->($built->{p}),
            want_x       => $hex->($built->{x}),
            want_u       => $hex->($built->{u}),
            want_kw      => $hex->($built->{kw}),
            want_k       => $hex->($built->{k}),
            want_ks      => $hex->($built->{ks}),
        };
    }

    # "header-read     header limits                                      (this is INFO)
    #                  want=ok gives  want_passphrase (0 or 1)  want_m  want_t  want_p
    #                  want_r  want_n  want_prefix  want_affordable (0 or 1)"
    if ($kind eq 'header-read') {
        my $read = $info->($prim, $given{header}, $given{limits});
        return $spell_refusal->($read) if $read->{rule} ne 'ok';
        return {
            want            => 'ok',
            want_passphrase => "$read->{passphrase}",
            want_m          => "$read->{m}",
            want_t          => "$read->{t}",
            want_p          => "$read->{p}",
            want_r          => "$read->{r}",
            want_n          => "$read->{n}",
            want_prefix     => $hex->($read->{prefix}),
            want_affordable => "$read->{affordable}",
        };
    }

    # "header-open     header image_hash clicks passphrase longer limits
    #                  want=ok gives  want_master  want_prefix"
    if ($kind eq 'header-open') {
        my $opened = $open->($prim, \%given);
        return $spell_refusal->($opened) if $opened->{rule} ne 'ok';
        return {
            want        => 'ok',
            want_master => $hex->($opened->{master}),
            want_prefix => $hex->($opened->{prefix}),
        };
    }

    # "header-rekey    header image_hash clicks passphrase longer limits        (the old
    #                  ones) new_image_hash new_clicks new_passphrase new_r new_w new_h
    #                  new_m new_t new_p new_salt new_nonce
    #                  want=ok gives  want_header  and  want_kept  (1 when the old offsets
    #                  were kept, 0 when the new clicks were enrolled)"
    if ($kind eq 'header-rekey') {
        my $rekeyed = $rekey->($prim, \%given);
        return $spell_refusal->($rekeyed) if $rekeyed->{rule} ne 'ok';
        return {
            want        => 'ok',
            want_header => $hex->($rekeyed->{header}),
            want_kept   => "$rekeyed->{kept}",
        };
    }

    # "stream-key      master         want=ok gives  want_ks"
    return { want => 'ok', want_ks => $hex->($stream_key->($prim, $given{master})) };
};

return {
    answer               => $answer,
    limits_fault         => $limits_fault,
    default_limits       => $default_limits,
    new_file_cost        => $new_file_cost,
    one_of_the_eleven    => $one_of_the_eleven,
    side_is_a_power_of_3 => $side_is_a_power_of_3,
    public_fields        => $public_fields,
    reader_accepts       => $reader_accepts,
    info                 => $info,
    derive               => $derive,
    lay_out              => $lay_out,
    build                => $build,
    open                 => $open,
    rekey                => $rekey,
    stream_key           => $stream_key,
};
