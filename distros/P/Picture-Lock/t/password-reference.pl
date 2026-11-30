use strict;
use warnings;

# password-reference.pl
#
# The Picture-Lock phase 09 contract (the picture as a password) written out in plain
# Perl, from the contract alone and never from the engine. A test loads it with
#
#     my $ref = do './password-reference.pl' or die $@ || $!;
#
# and holds the engine to what it answers. It is meant to be read beside the contract:
# each block quotes the rule it follows, in the contract's order, and it is slow and
# plain on purpose. The click arithmetic is not written a second time here. Enrolment
# and locating are those of picture-reference.pl, the reading of phase 07, which is
# loaded from beside this file.
#
# What comes back is a hash of code references.
#
# THE ONE ENTRY POINT
#
#     $ref->{answer}->($prim, $kind, \%fields)
#         $kind is one of the phase 09 kinds of the vector format: password-build,
#         password-read, password-validate, password-stale, password-rehash,
#         password-dummy, clicks-text, base64, base64-decode. %fields holds the input
#         keys of one vector, spelt as a line of a vector file spells them. It returns a
#         hash reference that holds every want key of that vector and nothing else:
#             a refusal        want (the rule), want_error, and want_inner under G1
#             an answer        want => 'ok' and the kind's own want_ keys
#             password-stale   want => 1 or want => 0, alone
#             base64-decode    want => 'refused', alone, for text that is not the one
#                              spelling. The contract gives that no rule and no error.
#         A text that must be written as bytes comes back under the key with _hex on
#         its name, as the format has it. The only one that can is the base64 of no
#         bytes at all: want_text_hex => '-'.
#         It dies where the contract has no answer: an input key that is missing, a
#         value that is not of the format, and the cases listed at the foot of this
#         header. A key it does not know is passed over, and so is every key whose name
#         begins with want. It never reads one of those.
#         Two things about the values. A text key (stored, text) is taken under its
#         own name or with _hex on the end, never both. Under its own name the value
#         must be one the format lets stand there: not empty, printable ASCII, no space
#         at either end. The word none is "no stored string" under stored, and under
#         limits it is "the caller gives none", which the contract answers with the
#         limits for a password. The format says every vector gives its limits, so a
#         vector file has no need of that word there.
#
# $prim is a hash of code references for the primitives. This file uses one of them,
#
#     $prim->{argon2id}->(password => BYTES, salt => BYTES, secret => BYTES, data => BYTES,
#                         memory => KIB, passes => N, lanes => N, bytes => N)
#
# and looks at no other key. A death of that call is read as "Argon2 cannot get its
# memory", since that is the one reason the call is given to die. The kinds that derive
# nothing (password-read, password-stale, clicks-text and the two base64 kinds) never
# look at $prim at all.
#
# THE PIECES
#
# A piece that can refuse returns two things: ($answer, undef) when it answers and
# (undef, $refusal) when it refuses. $refusal is a hash reference with
#     rule    the name of the rule that refused first: S1 to S4, A0, G0 to G2, V0, V2,
#             V3, R0, R2, D0, T0
#     error   the PICLOCK_E_ name the contract gives it
#     inner   under G1 only: E1, E2 or E3, the rule of enrolment
#     why     a sentence for a person
# Bytes are byte strings. Clicks are [[x, y], ...]. Limits are [seven numbers] in the
# order of the contract (least and most M, least and most T, least and most P, G), or
# undef for "the caller gives none". A number may be handed over as a Perl number or as
# its digits.
#
#     $ref->{read_number}->($string, $at)
#         A NUMBER as a reader reads it at a position. Returns ($value, $next), where
#         $next is the position after its last digit, or the empty list when NO NUMBER
#         is read.
#     $ref->{write_number}->($value)
#         A NUMBER as a writer writes it.
#     $ref->{base64_encode}->($bytes)
#         The one spelling of a byte string.
#     $ref->{base64_decode}->($text, $length)
#         The byte string of $length bytes whose one spelling $text is, or undef.
#     $ref->{base64_characters}->($length)
#         How many characters spell that many bytes.
#     $ref->{limits_fault}->($limits)
#         '' when the limits are good, otherwise what makes them bad.
#     $ref->{read_stored}->($stored, $limits)
#         WHAT A READER ACCEPTS. $stored is undef when there is no string. The answer is
#         a hash with m, t, p, r, n (as their digits), salt, offsets (the 8n bytes as
#         stored), pairs ([[dx, dy], ...]) and tag. Refuses A0, S1, S2, S3, S4.
#     $ref->{write_stored}->($m, $t, $p, $r, $n, $salt, $offsets, $tag)
#         THE STORED STRING for values that are already known to be right. It derives
#         nothing.
#     $ref->{clicks_text}->($text)
#         CLICKS AS TEXT. The answer is the clicks. Refuses T0.
#     $ref->{build}->($prim, $hash, $clicks, $r, $w, $h, $m, $t, $p, $limits, $salt)
#         MAKING A STORED STRING. The answer is a hash with stored, offsets (pairs), c,
#         x and tag. Refuses G0, G1, G2.
#     $ref->{validate}->($prim, $stored, $hash, $clicks, $longer, $limits)
#         VALIDATING. The answer is 1. Refuses V0, S1 to S4, V2, V3.
#     $ref->{needs_rehash}->($stored, $m, $t, $p, $limits)
#         NEEDS A REHASH. 1 or 0, and never a refusal. $p plays no part and may be undef.
#     $ref->{rehash}->($prim, $stored, $hash, $clicks, $longer, $limits, $m, $t, $p, $salt)
#         REHASHING, with the new salt handed in where the engine draws one. The answer
#         is a hash with stored. Refuses R0, S1 to S4, V2, V3, R2. R2 is the name it
#         gives PICLOCK_E_MEMORY from the second derivation, after the contract. The
#         list of rule names in the vector format does not have it.
#     $ref->{dummy_inputs}->()
#         The fixed inputs of A DUMMY VALIDATION: a hash with password, salt, secret and
#         data.
#     $ref->{dummy}->($prim, $m, $t, $p, $limits)
#         A DUMMY VALIDATION. The answer is the tag that the engine throws away.
#         Refuses D0.
#     $ref->{password_limits}->()    the seven limits for a password
#     $ref->{password_cost}->()      the cost of a new password: M, T, P
#
# HOW IT IS WRITTEN
#
# Nothing here is a named sub and nothing is imported. A do FILE is compiled into the
# namespace of whoever called it, so a named sub would land beside the caller's own.
# Every function is a code reference held in a lexical. The lexicals are declared
# together below so that the blocks can stand in the contract's order, where a reader
# (S4) leans on the limits that the contract gives after it.
#
# It runs on perl 5.10 and on a perl whose integers are 32 bits. Every number that is
# worked with is under 2**53, and all but (2R + 1) * G and 8 * P are under 2**32. A
# number that could be larger (a cost, a size or a radius handed in by a caller) is
# tested on its digits before anything is worked out from it. There is no "use integer"
# and no bit operator.
#
# WIPING is not written here. "C, the tag computed, and every other temporary that held a
# click, a corner or a key are wiped before any of these returns, on every path" is a
# rule about memory that a Perl reading cannot show and a vector cannot see.
#
# GENERATE is not written here either. It is BUILD with a salt from the system's random
# source, and BUILD is here with the salt handed in. PICLOCK_E_RANDOM is therefore never
# answered by this file.
#
# WHERE THE CONTRACT HAS NO ANSWER this file does not make one up. It dies with a
# message that begins "password-reference:". That covers:
#     a limit that is not a whole number from 0 to 4294967295
#     a dummy validation whose cost is inside the limits with M < 8 * P. The contract
#         says "inside the limits, or PICLOCK_E_ARGUMENT" and does not say "as G0 has
#         it" there, and Argon2 cannot run such a cost.
#     a dummy validation whose Argon2 cannot get its memory
#     a rehash whose new salt is not 16 bytes, whatever else is true of it. The engine
#         draws its own salt, so the contract has no rule for one of another length and
#         no place in R0 to R2 where such a rule would stand.
#     a click coordinate outside -9007199254740992 to 9007199254740992, which phase 07
#         says is not a click coordinate
#     a cost, a size, a radius or a length that is not a whole number, a hash or a salt
#         that is not a byte string, clicks that are not a list of pairs
#     a length below 0 for base64_decode
#     an argon2id that answers with something other than 32 bytes
#
# A whole number that is only out of range is not one of these. The contract's own words
# refuse it: a cost below 0 or past 4294967295 is "outside the limits", a width of -1 is
# "not from 1 to 16777216", a radius of -1 is "not one of the eleven". The cost wanted
# of NEEDS A REHASH is held to nothing and is only compared.

require File::Basename;
require File::Spec;

my $HERE = File::Basename::dirname(File::Spec->rel2abs(__FILE__));

my $picture = do File::Spec->catfile($HERE, 'picture-reference.pl');
die 'password-reference: cannot load picture-reference.pl from beside this file: '
    . ($@ || $!) . "\n"
    if ref($picture) ne 'HASH';

my $PREFIX       = '$piclock$v=';             # "the 11 characters $piclock$v="
my $VERSION      = 1;
my $CONTEXT      = 'piclock 1 password';      # "(18 bytes, no terminator)"
my $SQUARE       = 16777216;                  # "A PICTURE 16777216 BY 16777216"
my $MOST_NUMBER  = 4294967295;
my @RADII        = (0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524);
my $LEAST_CLICKS = 4;
my $MOST_CLICKS  = 16;
my $HASH_BYTES   = 64;
my $SALT_BYTES   = 16;
my $TAG_BYTES    = 32;
my $MOST_COORDINATE = '9007199254740992';     # 2**53, kept as its digits

# "the URL-safe alphabet (A to Z, a to z, 0 to 9, - and _)"
my $ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' . 'abcdefghijklmnopqrstuvwxyz' . '0123456789' . '-_';

# "The limits for a password, used when the caller gives none:
#    M from 1024 to 1048576 (1 MiB to 1 GiB), T from 1 to 16, P from 1 to 4, G = 16"
my @PASSWORD_LIMITS = (1024, 1048576, 1, 16, 1, 4, 16);

# "THE COST of a new password, when the caller gives none: M 65536 (64 MiB), T 3, P 1."
my @PASSWORD_COST = (65536, 3, 1);

# Declared together so that the blocks below can stand in the contract's order.
my ($base64_characters, $base64_encode, $base64_decode);
my ($write_number, $read_number);
my ($offset_bytes, $offset_pairs, $derive);
my ($reader, $read_stored, $write_stored);
my ($limits_given, $limits_fault, $cost_outside, $cost_under_eight_lanes);
my ($clicks_text, $build, $validation, $validate, $needs_rehash, $rehash);
my ($dummy_inputs, $dummy, $answer);

# ------------------------------------------------------------------------------------
# What a caller hands in. None of this is a rule of the contract. It is here so that a
# value the contract does not speak of is a death and never a guess.
# ------------------------------------------------------------------------------------

my $refusal = sub {
    my ($rule, $error, $why, $inner) = @_;
    my %refusal = (rule => $rule, error => $error, why => $why);
    $refusal{inner} = $inner if defined($inner);
    return \%refusal;
};

# A whole number of any size, returned as its digits with no leading zero. It is not
# turned into a Perl number here, since it may be past 2**53.
my $whole = sub {
    my ($what, $value) = @_;
    die "password-reference: $what is not a whole number\n"
        if !defined($value) || ref($value) || $value !~ /\A-?[0-9]+\z/;
    my $digits = "$value";
    my $negative = ($digits =~ s/\A-//) ? 1 : 0;
    $digits =~ s/\A0+(?=[0-9])//;
    return $digits if $digits eq '0' || !$negative;
    return "-$digits";
};

# True when a whole number, given as $whole returns it, is from $least to $most. Both of
# those are ordinary numbers from 0 to 4294967295. More than ten digits is more than any
# of them, and is answered without the number being worked with.
my $from_to = sub {
    my ($digits, $least, $most) = @_;
    return 0 if $digits =~ /\A-/;
    return 0 if length($digits) > 10;
    return ($digits >= $least && $digits <= $most) ? 1 : 0;
};

# True when $number, an ordinary number from 0 to 4294967295, is less than a whole number
# of any size given as its digits.
my $less_than = sub {
    my ($number, $digits) = @_;
    return 0 if $digits =~ /\A-/;
    return 1 if length($digits) > 10;
    return $number < $digits ? 1 : 0;
};

my $bytes_given = sub {
    my ($what, $value) = @_;
    die "password-reference: $what is not a byte string\n"
        if !defined($value) || ref($value) || $value =~ /[^\x00-\xFF]/;
    return $value;
};

# "A CLICK COORDINATE is any whole number from -9007199254740992 to 9007199254740992."
# (phase 07). The test is made on the digits. Returns the clicks as pairs of digits.
my $clicks_given = sub {
    my ($clicks) = @_;
    die "password-reference: the clicks must be an array of pairs\n" if ref($clicks) ne 'ARRAY';
    my @pairs;
    for my $click (@$clicks) {
        die "password-reference: each click must be a pair\n"
            if ref($click) ne 'ARRAY' || @$click != 2;
        my @pair;
        for my $coordinate (@$click) {
            my $digits = $whole->('a click coordinate', $coordinate);
            my $size = $digits;
            $size =~ s/\A-//;
            die "password-reference: the click coordinate $digits is not from "
                . "-$MOST_COORDINATE to $MOST_COORDINATE\n"
                if length($size) > length($MOST_COORDINATE)
                || (length($size) == length($MOST_COORDINATE) && $size gt $MOST_COORDINATE);
            push @pair, $digits;
        }
        push @pairs, \@pair;
    }
    return \@pairs;
};

# ------------------------------------------------------------------------------------
# THE STORED STRING
#
# "ASCII, one line, no spaces, nothing before it and nothing after it:
#
#    $piclock$v=1$m=M,t=T,p=P,r=R,n=N$SALT$OFFSETS$TAG"
# ------------------------------------------------------------------------------------

# "the smallest whole number of characters that holds 8N bytes at 6 bits each"
# Said there of OFFSETS, and it is the same count for SALT (22 for 16 bytes) and for TAG
# (43 for 32 bytes). The first line is only a guess at it. The two loops are what make it
# the smallest that holds the bits: the first ends when one character fewer would not
# hold them, the second when this many do.
$base64_characters = sub {
    my ($length) = @_;
    my $bits       = 8 * $length;
    my $characters = int(($bits + 5) / 6);
    $characters-- while $characters > 0 && 6 * ($characters - 1) >= $bits;
    $characters++ while 6 * $characters < $bits;
    return $characters;
};

# "The three are base64 with the URL-safe alphabet (A to Z, a to z, 0 to 9, - and _), most
#  significant bits first as in RFC 4648 section 5, WITHOUT padding. The bits of the last
#  character that carry no data must be zero, so every byte string has exactly one
#  spelling."
# The bytes are laid out as one row of bits, the first bit of the first byte first. Zero
# bits are put on the end until the row is a whole number of sixes. Each six is one
# character, its first bit worth 32.
$base64_encode = sub {
    my ($bytes) = @_;
    $bytes_given->('what base64 is to spell', $bytes);

    my $bits = unpack('B*', $bytes);
    $bits .= '0' while length($bits) % 6 != 0;

    my $text = '';
    for (my $at = 0; $at < length($bits); $at += 6) {
        $text .= substr($ALPHABET, oct('0b' . substr($bits, $at, 6)), 1);
    }
    return $text;
};

# The other way. $text is the one spelling of some byte string of $length bytes exactly
# when it has the number of characters that length gives, every character is of the
# alphabet, and "the bits of the last character that carry no data" are zero. Padding is
# a character outside the alphabet, and so is anything else.
$base64_decode = sub {
    my ($text, $length) = @_;
    die "password-reference: base64_decode wants text\n" if !defined($text) || ref($text);
    my $digits = $whole->('the length of a byte string', $length);
    die "password-reference: the contract has no byte string of length $digits\n"
        if $digits =~ /\A-/;

    # A length past ten digits is the length of no text that can be handed over.
    return undef if length($digits) > 10;
    return undef if length($text) != $base64_characters->($digits);

    my $bits = '';
    for my $at (0 .. length($text) - 1) {
        my $value = index($ALPHABET, substr($text, $at, 1));
        return undef if $value < 0;
        $bits .= sprintf('%06b', $value);
    }

    my $data  = substr($bits, 0, 8 * $digits);
    my $spare = substr($bits, 8 * $digits);
    return undef if index($spare, '1') >= 0;
    return pack('B*', $data);
};

# "A NUMBER, as a writer writes it: the digits of the value in decimal with no sign, no
#  space and no leading zero (the value 0 is the one digit 0)."
# The digits are found one at a time from the low end. The tenth below is only a guess at
# the whole number of tens, and the two loops are what make it right.
$write_number = sub {
    my ($value) = @_;
    my $digits = $whole->('a number to be written', $value);
    die "password-reference: a stored string holds no number like $digits\n"
        if !$from_to->($digits, 0, $MOST_NUMBER);

    my $rest = $digits + 0;
    return '0' if $rest == 0;

    my $written = '';
    while ($rest > 0) {
        my $tens = int($rest / 10);
        $tens-- while $tens * 10 > $rest;
        $tens++ while ($tens + 1) * 10 <= $rest;
        $written = substr('0123456789', $rest - 10 * $tens, 1) . $written;
        $rest = $tens;
    }
    return $written;
};

# "A NUMBER, as a reader reads it at a position in the string:
#    if the character there is 0, the number is 0 and is that one character
#    if it is 1 to 9, the number is that digit and the digits that follow it, at most 10
#        digits in all: reading stops after the tenth digit or at the first character
#        that is not a digit, whichever comes first. If the value is more than
#        4294967295, NO NUMBER is read.
#    any other character, or the end of the string: NO NUMBER is read."
# Returns the value as its digits and the position after them, or the empty list for NO
# NUMBER. Ten digits are under 2**53, so the one comparison is exact.
$read_number = sub {
    my ($string, $at) = @_;

    # "or the end of the string"
    return if $at >= length($string);
    my $first = substr($string, $at, 1);

    # "if the character there is 0, the number is 0 and is that one character"
    return ('0', $at + 1) if $first eq '0';

    # "any other character"
    return if index('123456789', $first) < 0;

    # "that digit and the digits that follow it, at most 10 digits in all"
    my $digits = $first;
    my $next   = $at + 1;
    while (length($digits) < 10
        && $next < length($string)
        && index('0123456789', substr($string, $next, 1)) >= 0)
    {
        $digits .= substr($string, $next, 1);
        $next++;
    }

    # "If the value is more than 4294967295, NO NUMBER is read."
    return if $digits > $MOST_NUMBER;
    return ($digits, $next);
};

# "OFFSETS       the 8N offset bytes: for each click in order, LE32 offset of x then LE32
#                offset of y."
$offset_bytes = sub {
    my ($pairs) = @_;
    my $bytes = '';
    for my $pair (@$pairs) {
        for my $offset (@$pair) {
            die "password-reference: the offset $offset does not fit 32 bits\n"
                if $offset < 0 || $offset > $MOST_NUMBER;
            $bytes .= pack('V', $offset);
        }
    }
    return $bytes;
};

# The same bytes read back. A number is built from its four bytes by multiplying and
# adding, low byte first.
$offset_pairs = sub {
    my ($bytes) = @_;
    die "password-reference: offset bytes come eight to a click\n" if length($bytes) % 8 != 0;
    my @pairs;
    for (my $at = 0; $at < length($bytes); $at += 8) {
        my @pair;
        for my $axis (0, 1) {
            my $from = $at + 4 * $axis;
            push @pair, ord(substr($bytes, $from, 1))
                + 256      * ord(substr($bytes, $from + 1, 1))
                + 65536    * ord(substr($bytes, $from + 2, 1))
                + 16777216 * ord(substr($bytes, $from + 3, 1));
        }
        push @pairs, \@pair;
    }
    return \@pairs;
};

# The stored string for values that are already right. Every part is checked for its
# length, so that this cannot write a string that a reader would not read.
$write_stored = sub {
    my ($m, $t, $p, $r, $n, $salt, $offsets, $tag) = @_;
    $n = $whole->('the number of clicks', $n);
    die "password-reference: a stored string holds 4 to 16 clicks, not $n\n"
        if !$from_to->($n, $LEAST_CLICKS, $MOST_CLICKS);
    die "password-reference: SALT is 16 bytes\n" if length($bytes_given->('SALT', $salt)) != $SALT_BYTES;
    die "password-reference: OFFSETS is 8 bytes for each of $n clicks\n"
        if length($bytes_given->('OFFSETS', $offsets)) != 8 * $n;
    die "password-reference: TAG is 32 bytes\n" if length($bytes_given->('TAG', $tag)) != $TAG_BYTES;

    return $PREFIX . $write_number->($VERSION)
        . '$m=' . $write_number->($m)
        . ',t=' . $write_number->($t)
        . ',p=' . $write_number->($p)
        . ',r=' . $write_number->($r)
        . ',n=' . $write_number->($n)
        . '$' . $base64_encode->($salt)
        . '$' . $base64_encode->($offsets)
        . '$' . $base64_encode->($tag);
};

# ------------------------------------------------------------------------------------
# THE TAG
#
# "C   the click encoding of Phase 07, 20 + 8N bytes, ALWAYS WORKED ON A PICTURE 16777216
#      BY 16777216, as in Phase 08.
#  X   the ASCII text    piclock 1 password    (18 bytes, no terminator)  ||  the 8N offset
#      bytes, exactly as they are stored
#  tag = Argon2id(password C, salt S, secret H, associated data X,
#                 memory M KiB, passes T, lanes P, tag length 32)"
#
# C is made where the clicks are enrolled (BUILD) or located (VALIDATING). X is made in
# those places too, from the offset bytes of the string itself. This is the one call of
# a primitive in the file. It returns the tag, or undef and what the call said when it
# died, which is "Argon2 cannot get its memory".
# ------------------------------------------------------------------------------------

$derive = sub {
    my ($prim, $c, $salt, $hash, $x, $m, $t, $p) = @_;

    # The one key of $prim that is ever asked for. It is fetched outside the eval below,
    # so that primitives with no argon2id in them are a death and never "Argon2 cannot
    # get its memory".
    my $argon2id = ref($prim) ? eval { $prim->{argon2id} } : undef;
    die "password-reference: the primitives must be a hash with an argon2id in it\n"
        if ref($argon2id) ne 'CODE';

    my $tag;
    my $answered = eval {
        $tag = $argon2id->(
            password => $c,
            salt     => $salt,
            secret   => $hash,
            data     => $x,
            memory   => $m + 0,
            passes   => $t + 0,
            lanes    => $p + 0,
            bytes    => $TAG_BYTES,
        );
        1;
    };
    if (!$answered) {
        my $said = defined($@) ? "$@" : '';
        $said =~ s/\s+\z//;
        return (undef, $said eq '' ? 'the argon2id handed in died' : $said);
    }

    die "password-reference: the argon2id handed in gave something that is not a tag of "
        . "$TAG_BYTES bytes\n"
        if !defined($tag) || ref($tag) || length($tag) != $TAG_BYTES || $tag =~ /[^\x00-\xFF]/;
    return ($tag, undef);
};

# ------------------------------------------------------------------------------------
# WHAT A READER ACCEPTS
#
# "(public checks: the string's characters and the caller's limits alone). Tested in this
#  order, and the first that fails is the answer"
# "A reader allocates nothing and looks at no secret."
#
# $reader is given limits that are already known to be good. $stored is undef when there
# is no string.
# ------------------------------------------------------------------------------------

$reader = sub {
    my ($stored, $limits) = @_;
    die "password-reference: a stored string is text or undef\n" if ref($stored);

    # "S1  there is no string. Or it does not begin with the 11 characters
    #      $piclock$v=    or NO NUMBER is read after them             PICLOCK_E_FORMAT"
    return (undef, $refusal->('S1', 'PICLOCK_E_FORMAT', 'there is no string'))
        if !defined($stored);
    return (undef, $refusal->('S1', 'PICLOCK_E_FORMAT',
            'it does not begin with the 11 characters $piclock$v='))
        if substr($stored, 0, length($PREFIX)) ne $PREFIX;
    my ($version, $at) = $read_number->($stored, length($PREFIX));
    return (undef, $refusal->('S1', 'PICLOCK_E_FORMAT', 'NO NUMBER is read after $piclock$v='))
        if !defined($version);

    # "S2  that number is not 1                                       PICLOCK_E_VERSION"
    return (undef, $refusal->('S2', 'PICLOCK_E_VERSION', "that number is $version and not 1"))
        if $version != $VERSION;

    # "S3  what follows is not, exactly and to the last character:
    #        $m= NUMBER ,t= NUMBER ,p= NUMBER ,r= NUMBER ,n= NUMBER
    #        $ SALT $ OFFSETS $ TAG
    #      with R one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524, with N from 4
    #      to 16, with SALT, OFFSETS and TAG of the lengths N gives and spelt the one way,
    #      and with nothing after TAG. Or one of the 2N offset numbers is not less than
    #      s = 2R + 1                                                 PICLOCK_E_FORMAT"
    my $s3 = sub {
        my ($why) = @_;
        return (undef, $refusal->('S3', 'PICLOCK_E_FORMAT', $why));
    };

    # "They come in exactly this order with exactly these names."
    my @numbers;
    for my $name ('$m=', ',t=', ',p=', ',r=', ',n=') {
        return $s3->("what follows is not $name at character $at")
            if substr($stored, $at, length($name)) ne $name;
        $at += length($name);
        my ($number, $next) = $read_number->($stored, $at);
        return $s3->("NO NUMBER is read after $name") if !defined($number);
        push @numbers, $number;
        $at = $next;
    }
    my ($m, $t, $p, $r, $n) = @numbers;

    # "with R one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524"
    return $s3->("R is $r, which is not one of the eleven")
        if !grep { $r == $_ } @RADII;

    # "with N from 4 to 16"
    return $s3->("N is $n, which is not from $LEAST_CLICKS to $MOST_CLICKS")
        if $n < $LEAST_CLICKS || $n > $MOST_CLICKS;

    # "$ SALT $ OFFSETS $ TAG ... of the lengths N gives and spelt the one way"
    #   "SALT          22 characters: the 16 byte salt S"
    #   "OFFSETS       the 8N offset bytes"
    #   "TAG           43 characters: the 32 byte tag"
    # A part that is a character short takes the $ after it for its last character, and
    # one that is a character long leaves a character where the $ must be. Both are
    # refused here.
    my @parts;
    for my $part (['SALT', $SALT_BYTES], ['OFFSETS', 8 * $n], ['TAG', $TAG_BYTES]) {
        my ($name, $length) = @$part;
        return $s3->("what follows is not \$ before $name at character $at")
            if substr($stored, $at, 1) ne '$';
        $at++;
        my $characters = $base64_characters->($length);
        my $bytes = $base64_decode->(substr($stored, $at, $characters), $length);
        return $s3->("$name is not the one spelling of $length bytes in $characters characters")
            if !defined($bytes);
        push @parts, $bytes;
        $at += $characters;
    }
    my ($salt, $offsets, $tag) = @parts;

    # "and with nothing after TAG"
    return $s3->('there is something after TAG') if $at != length($stored);

    # "Or one of the 2N offset numbers is not less than s = 2R + 1"
    my $side  = 2 * $r + 1;
    my $pairs = $offset_pairs->($offsets);
    for my $pair (@$pairs) {
        for my $offset (@$pair) {
            return $s3->("the offset $offset is not less than s = $side") if $offset >= $side;
        }
    }

    # "S4  M, T or P is outside the limits, or M < 8 * P              PICLOCK_E_COST"
    my $outside = $cost_outside->($m, $t, $p, $limits);
    return (undef, $refusal->('S4', 'PICLOCK_E_COST', $outside)) if $outside ne '';
    my $under = $cost_under_eight_lanes->($m, $p);
    return (undef, $refusal->('S4', 'PICLOCK_E_COST', $under)) if $under ne '';

    return ({
        m => $m, t => $t, p => $p, r => $r, n => $n,
        salt => $salt, offsets => $offsets, pairs => $pairs, tag => $tag,
    }, undef);
};

# ------------------------------------------------------------------------------------
# LIMITS
#
# "LIMITS are seven numbers, as in Phase 08: the least and most M, the least and most T,
#  the least and most P, and G, the least number of cells along the longer side of a
#  picture."
# ------------------------------------------------------------------------------------

# The seven numbers a caller gave, or "the limits for a password, used when the caller
# gives none". The contract has no rule for a limit that is not a number of 32 bits.
$limits_given = sub {
    my ($limits) = @_;
    return [@PASSWORD_LIMITS] if !defined($limits);
    die "password-reference: limits are seven numbers\n"
        if ref($limits) ne 'ARRAY' || @$limits != 7;
    my @seven;
    for my $limit (@$limits) {
        my $digits = $whole->('a limit', $limit);
        die "password-reference: the contract has no rule for a limit of $digits, which is "
            . "not from 0 to $MOST_NUMBER\n"
            if !$from_to->($digits, 0, $MOST_NUMBER);
        push @seven, $digits + 0;
    }
    return \@seven;
};

# "Bad limits (as Phase 08 has them) are PICLOCK_E_ARGUMENT, tested before anything else."
# Phase 08: "Limits with a least above its most, a least t or p of 0, a least m under 8,
#  a most p above 16777215 or a G of 0 are PICLOCK_E_ARGUMENT"
# Returns what makes them bad, or '' when nothing does.
$limits_fault = sub {
    my ($limits) = @_;
    my ($least_m, $most_m, $least_t, $most_t, $least_p, $most_p, $cells) = @{ $limits_given->($limits) };

    # "a least above its most"
    return "the least M, $least_m, is above the most, $most_m" if $least_m > $most_m;
    return "the least T, $least_t, is above the most, $most_t" if $least_t > $most_t;
    return "the least P, $least_p, is above the most, $most_p" if $least_p > $most_p;

    # "a least t or p of 0"
    return 'a least T of 0' if $least_t == 0;
    return 'a least P of 0' if $least_p == 0;

    # "a least m under 8"
    return "a least M of $least_m, which is under 8" if $least_m < 8;

    # "a most p above 16777215"
    return "a most P of $most_p, which is above 16777215" if $most_p > 16777215;

    # "a G of 0"
    return 'a G of 0' if $cells == 0;

    return '';
};

# "M, T or P is outside the limits" (S4, and G0 and R0 in the same words). The cost is
# given as digits and may be any whole number. Returns what is outside, or ''.
$cost_outside = sub {
    my ($m, $t, $p, $limits) = @_;
    my ($least_m, $most_m, $least_t, $most_t, $least_p, $most_p) = @$limits;
    return "M is $m, which is not from $least_m to $most_m" if !$from_to->($m, $least_m, $most_m);
    return "T is $t, which is not from $least_t to $most_t" if !$from_to->($t, $least_t, $most_t);
    return "P is $p, which is not from $least_p to $most_p" if !$from_to->($p, $least_p, $most_p);
    return '';
};

# "or M < 8 * P". Asked only of a cost that is inside the limits, so both numbers are
# under 2**32 and 8 * P is exact.
$cost_under_eight_lanes = sub {
    my ($m, $p) = @_;
    return "M is $m, which is less than 8 * P = " . (8 * $p) if $m < 8 * $p;
    return '';
};

# "A stored string does not get to choose a cost outside the limits: whoever can write the
#  column cannot make a login allocate 4 GiB."
# That is S4 above, which every door below goes through before it derives.

# WHAT A READER ACCEPTS as a call of its own, which is the kind password-read. Bad limits
# are "tested before anything else". The vector format names that refusal A0.
$read_stored = sub {
    my ($stored, $limits) = @_;
    my $seven = $limits_given->($limits);
    my $bad   = $limits_fault->($seven);
    return (undef, $refusal->('A0', 'PICLOCK_E_ARGUMENT', "bad limits: $bad")) if $bad ne '';
    return $reader->($stored, $seven);
};

# "THE LONGEST STORED STRING is 301 characters under any limits there can be, and 283
#  under the limits for a password above. With the cost above, r = 13 and five clicks it
#  is 159."
# Nothing here holds a string to a length. A reader has no need to: S3 fixes the length
# of everything but the five numbers, and those are at most ten digits each. The three
# figures are checked where the vectors are made, and all three are right:
#     95 characters that are not digits and not OFFSETS, then the digits of M, T, P, R
#     and N, then OFFSETS
#     301 = 95 + 10 + 10 + 8 + 5 + 2 + 171    M and T of ten digits, P 16777215
#     283 = 95 +  7 +  2 + 1 + 5 + 2 + 171    M 1048576, T 16, P 4
#     159 = 95 +  5 +  1 + 1 + 2 + 1 +  54    M 65536, T 3, P 1, r 13, five clicks

# ------------------------------------------------------------------------------------
# CLICKS AS TEXT
#
# "pair, then any number of (one space, pair). Nothing before the first pair, nothing
#  after the last. A pair is  number , number  with no space. A number here is the digit
#  0 alone, or a digit 1 to 9 followed by up to 7 more digits. No sign, no decimal point,
#  no leading zero."
# "Text that is not of this form is PICLOCK_E_CLICK_TEXT. The whole text is checked
#  against the form before the pairs are counted. Text of the right form means exactly
#  the clicks it spells, however many there are."
#
# The text is walked a character at a time. The vector format names the refusal T0.
# ------------------------------------------------------------------------------------

$clicks_text = sub {
    my ($text) = @_;
    die "password-reference: clicks as text must be text\n" if !defined($text) || ref($text);

    my $t0 = sub {
        my ($why) = @_;
        return (undef, $refusal->('T0', 'PICLOCK_E_CLICK_TEXT', $why));
    };

    # "the digit 0 alone, or a digit 1 to 9 followed by up to 7 more digits"
    # Returns the position after the number, or -1 when no number stands at $at.
    my $number_ends = sub {
        my ($at) = @_;
        return -1 if $at >= length($text);
        my $first = substr($text, $at, 1);
        return $at + 1 if $first eq '0';
        return -1 if index('123456789', $first) < 0;
        my $next = $at + 1;
        my $more = 0;
        while ($more < 7
            && $next < length($text)
            && index('0123456789', substr($text, $next, 1)) >= 0)
        {
            $next++;
            $more++;
        }
        return $next;
    };

    # "A pair is  number , number  with no space."
    # Returns x, y and the position after the pair, or the empty list.
    my $pair_at = sub {
        my ($at) = @_;
        my $after_x = $number_ends->($at);
        return if $after_x < 0;
        return if substr($text, $after_x, 1) ne ',';
        my $after_y = $number_ends->($after_x + 1);
        return if $after_y < 0;
        return (
            substr($text, $at, $after_x - $at),
            substr($text, $after_x + 1, $after_y - $after_x - 1),
            $after_y,
        );
    };

    # "pair ... Nothing before the first pair"
    my @clicks;
    my ($x, $y, $at) = $pair_at->(0);
    return $t0->('the text does not begin with a pair') if !defined($at);
    push @clicks, [$x, $y];

    # "then any number of (one space, pair) ... nothing after the last"
    while ($at < length($text)) {
        return $t0->("character $at is not the one space between two pairs")
            if substr($text, $at, 1) ne ' ';
        my ($next_x, $next_y, $next) = $pair_at->($at + 1);
        return $t0->('no pair follows the space at character ' . $at) if !defined($next);
        push @clicks, [$next_x, $next_y];
        $at = $next;
    }

    return (\@clicks, undef);
};

# ------------------------------------------------------------------------------------
# MAKING A STORED STRING (deterministic form, called BUILD)
#
# "Given: H, the clicks, r, the picture's real width w and height h (used here to check
#  the clicks and the cell side, and for nothing else), the cost M, T, P, the limits, and
#  S (16 bytes), which is random when a real one is made."
# ------------------------------------------------------------------------------------

$build = sub {
    my ($prim, $hash, $clicks, $r, $w, $h, $m, $t, $p, $limits, $salt) = @_;

    $bytes_given->('H', $hash);
    $bytes_given->('S', $salt);
    $clicks = $clicks_given->($clicks);
    $r = $whole->('r', $r);
    $w = $whole->('w', $w);
    $h = $whole->('h', $h);
    $m = $whole->('M', $m);
    $t = $whole->('T', $t);
    $p = $whole->('P', $p);
    my $seven = $limits_given->($limits);

    # "It refuses, in this order:
    #    G0  PICLOCK_E_ARGUMENT   bad limits. H is not 64 bytes. M, T or P outside the
    #                             limits, or M < 8 * P. r is not one of the eleven. w or h
    #                             is not from 1 to 16777216. (2r + 1) * G is more than the
    #                             longer of w and h. S is not 16 bytes."
    my $g0 = sub {
        my ($why) = @_;
        return (undef, $refusal->('G0', 'PICLOCK_E_ARGUMENT', $why));
    };

    # "bad limits."
    my $bad = $limits_fault->($seven);
    return $g0->("bad limits: $bad") if $bad ne '';

    # "H is not 64 bytes."
    return $g0->('H is ' . length($hash) . " bytes and not $HASH_BYTES")
        if length($hash) != $HASH_BYTES;

    # "M, T or P outside the limits, or M < 8 * P."
    my $outside = $cost_outside->($m, $t, $p, $seven);
    return $g0->($outside) if $outside ne '';
    my $under = $cost_under_eight_lanes->($m, $p);
    return $g0->($under) if $under ne '';

    # "r is not one of the eleven."
    return $g0->("r is $r, which is not one of the eleven") if !grep { $r eq $_ } @RADII;

    # "w or h is not from 1 to 16777216."
    return $g0->("w is $w, which is not from 1 to $SQUARE") if !$from_to->($w, 1, $SQUARE);
    return $g0->("h is $h, which is not from 1 to $SQUARE") if !$from_to->($h, 1, $SQUARE);

    # "(2r + 1) * G is more than the longer of w and h."
    my $longer = $w > $h ? $w : $h;
    my $cells  = (2 * $r + 1) * $seven->[6];
    return $g0->("(2r + 1) * G is $cells, which is more than the longer side, $longer")
        if $cells > $longer;

    # "S is not 16 bytes."
    return $g0->('S is ' . length($salt) . " bytes and not $SALT_BYTES")
        if length($salt) != $SALT_BYTES;

    # "G1  the refusals of enrolment on the w by h picture, in its own order with its own
    #      errors:
    #        the number of clicks is not from 4 to 16         PICLOCK_E_CLICK_COUNT
    #        a click outside the picture                      PICLOCK_E_CLICK_OUTSIDE
    #        no three clicks in three different places        PICLOCK_E_CLICK_PLACES"
    # Those are E1, E2 and E3 of phase 07. E0 cannot refuse here, since G0 has held r, w
    # and h to less than E0 allows.
    my %enrolment_error = (
        E1 => 'PICLOCK_E_CLICK_COUNT',
        E2 => 'PICLOCK_E_CLICK_OUTSIDE',
        E3 => 'PICLOCK_E_CLICK_PLACES',
    );
    my ($offsets, $on_the_picture) = $picture->{enrol}->($clicks, $w, $h, $r);
    if (!defined($offsets)) {
        my ($inner) = $on_the_picture =~ /\A(E[0-9]+):/;
        die "password-reference: enrolment refused where it cannot: $on_the_picture\n"
            if !defined($inner) || !$enrolment_error{$inner};
        return (undef, $refusal->('G1', $enrolment_error{$inner}, $on_the_picture, $inner));
    }

    # "Then: enrolment gives one offset pair for each click (they are the same whatever
    #  picture size they are worked on) and C is worked on the 16777216 square."
    # The clicks are on the w by h picture, so they are on the square, and E3 does not
    # look at a size. Enrolment on the square therefore cannot refuse.
    my ($on_the_square, $c) = $picture->{enrol}->($clicks, $SQUARE, $SQUARE, $r);
    die "password-reference: enrolment on the square refused where it cannot: $c\n"
        if !defined($on_the_square);
    die "password-reference: the offsets are not the same on the square as on the picture\n"
        if join(' ', map { "$_->[0],$_->[1]" } @$on_the_square)
        ne join(' ', map { "$_->[0],$_->[1]" } @$offsets);

    # "X   the ASCII text    piclock 1 password    (18 bytes, no terminator)  ||  the 8N
    #      offset bytes, exactly as they are stored"
    my $stored_offsets = $offset_bytes->($offsets);
    my $x = $CONTEXT . $stored_offsets;

    # "G2  PICLOCK_E_MEMORY     Argon2 cannot get its memory"
    my ($tag, $said) = $derive->($prim, $c, $salt, $hash, $x, $m, $t, $p);
    return (undef, $refusal->('G2', 'PICLOCK_E_MEMORY', "Argon2 cannot get its memory: $said"))
        if !defined($tag);

    # "The answer is the stored string, with N the number of clicks."
    my $stored = $write_stored->($m, $t, $p, $r, scalar(@$clicks), $salt, $stored_offsets, $tag);
    return ({ stored => $stored, offsets => $offsets, c => $c, x => $x, tag => $tag }, undef);
};

# "GENERATE is BUILD with S drawn from the system's random source, after G0 and G1.
#  PICLOCK_E_RANDOM if the source fails."
# Not written here. See the header.

# ------------------------------------------------------------------------------------
# VALIDATING
#
# "Given: a stored string (or none), H, the clicks, the limits, and L: the longer side in
#  pixels of the picture now offered, from 1 to 16777216. L is always given."
#
# $validation is V1 to V3, for a caller that has already answered V0 (or R0). It returns
# what REHASHING needs when the clicks validate: the string as it was read, and C.
# ------------------------------------------------------------------------------------

$validation = sub {
    my ($prim, $stored, $hash, $clicks, $longer, $limits) = @_;

    # "V1  what a reader refuses, S1 to S4, each with its own error."
    my ($read, $refused) = $reader->($stored, $limits);
    return (undef, $refused) if !defined($read);

    # "V3  after ONE WHOLE DERIVATION at the string's cost, whatever the clicks are"
    # "A WRONG NUMBER OF CLICKS IS NOT TOLD APART. ... When the number given is not N the
    #  derivation is still run (over 20 + 8N zero bytes in place of C, with the string's
    #  S, H, X and cost), its result is thrown away, and the answer is PICLOCK_E_UNLOCK.
    #  This holds for any number of clicks at all, 0 and 17 and more among them."
    my $n       = $read->{n};
    my $counted = scalar(@$clicks) == $n ? 1 : 0;
    my $c;
    if ($counted) {
        # "C by locating the clicks with R and the string's offsets on the 16777216 square"
        # "A click outside the 16777216 square is not refused: Phase 07 writes its corner
        #  as a value no enrolment gives, so the tag cannot match."
        # L0, L1 and L2 cannot refuse here: the square is a size L0 allows, and S3 has
        # held R, N and every offset to what they ask.
        ($c, my $rule) = $picture->{locate}->($clicks, $SQUARE, $SQUARE, $read->{r}, $read->{pairs});
        die "password-reference: locating refused where it cannot: $rule\n" if !defined($c);
    }
    else {
        $c = "\x00" x (20 + 8 * $n);
    }

    # "X ... the 8N offset bytes, exactly as they are stored"
    my $x = $CONTEXT . $read->{offsets};

    # "then the Argon2id above with the string's S, M, T, P"
    my ($tag, $said) = $derive->($prim, $c, $read->{salt}, $hash, $x,
        $read->{m}, $read->{t}, $read->{p});

    # "V2  PICLOCK_E_MEMORY     Argon2 cannot get its memory."
    return (undef, $refusal->('V2', 'PICLOCK_E_MEMORY', "Argon2 cannot get its memory: $said"))
        if !defined($tag);

    # "it validates       when the number of clicks given is N, and the tag worked out ...
    #                     equals the tag stored, and (2R + 1) * G is not more than L
    #  PICLOCK_E_UNLOCK   otherwise"
    # "The two tags are compared in a way that takes the same time wherever they differ."
    # That is a rule about time, and this reading only compares them.
    # "THE CELLS RULE, (2R + 1) * G <= L"
    # All three are worked out before any is looked at.
    my $tags_equal = $tag eq $read->{tag} ? 1 : 0;
    my $cells      = (2 * $read->{r} + 1) * $limits->[6];
    my $cells_hold = $cells <= $longer ? 1 : 0;

    return (undef, $refusal->('V3', 'PICLOCK_E_UNLOCK',
            'the number of clicks given is ' . scalar(@$clicks) . " and N is $n"))
        if !$counted;
    return (undef, $refusal->('V3', 'PICLOCK_E_UNLOCK', 'the tag worked out is not the tag stored'))
        if !$tags_equal;
    return (undef, $refusal->('V3', 'PICLOCK_E_UNLOCK',
            "(2R + 1) * G is $cells, which is more than L, $longer"))
        if !$cells_hold;

    return ({ read => $read, c => $c }, undef);
};

$validate = sub {
    my ($prim, $stored, $hash, $clicks, $longer, $limits) = @_;

    $bytes_given->('H', $hash);
    $clicks = $clicks_given->($clicks);
    $longer = $whole->('L', $longer);
    my $seven = $limits_given->($limits);

    # "It answers, in this order:
    #    V0  PICLOCK_E_ARGUMENT   bad limits. H is not 64 bytes. L out of range."
    my $v0 = sub {
        my ($why) = @_;
        return (undef, $refusal->('V0', 'PICLOCK_E_ARGUMENT', $why));
    };
    my $bad = $limits_fault->($seven);
    return $v0->("bad limits: $bad") if $bad ne '';
    return $v0->('H is ' . length($hash) . " bytes and not $HASH_BYTES")
        if length($hash) != $HASH_BYTES;
    return $v0->("L is $longer, which is not from 1 to $SQUARE")
        if !$from_to->($longer, 1, $SQUARE);

    # V1, V2 and V3.
    my ($validated, $refused) = $validation->($prim, $stored, $hash, $clicks, $longer, $seven);
    return (undef, $refused) if !defined($validated);
    return (1, undef);
};

# ------------------------------------------------------------------------------------
# NEEDS A REHASH
#
# "Given a stored string (or none), a cost M, T, P (the cost now wanted) and the limits:
#    true   when there is no stored string or a reader refuses it (S1 to S4)
#    true   when the string's M is less than the M wanted, or its T is less than the T
#           wanted
#    false  otherwise
#  Lanes play no part. With bad limits the answer is true."
#
# The cost wanted is held to nothing. The contract gives no rule that refuses one, so it
# is only compared. $p is taken and never looked at.
# ------------------------------------------------------------------------------------

$needs_rehash = sub {
    my ($stored, $m, $t, $p, $limits) = @_;

    $m = $whole->('the M wanted', $m);
    $t = $whole->('the T wanted', $t);
    my $seven = $limits_given->($limits);

    # "With bad limits the answer is true."
    return 1 if $limits_fault->($seven) ne '';

    # "true   when there is no stored string or a reader refuses it (S1 to S4)"
    my ($read) = $reader->($stored, $seven);
    return 1 if !defined($read);

    # "true   when the string's M is less than the M wanted, or its T is less than the T
    #         wanted"
    return 1 if $less_than->($read->{m}, $m);
    return 1 if $less_than->($read->{t}, $t);

    # "false  otherwise"
    return 0;
};

# ------------------------------------------------------------------------------------
# REHASHING
#
# "Given a stored string, H, the clicks, L, a new cost and the limits."
# The new salt is handed in, as S is handed to BUILD.
# ------------------------------------------------------------------------------------

$rehash = sub {
    my ($prim, $stored, $hash, $clicks, $longer, $limits, $m, $t, $p, $salt) = @_;

    $bytes_given->('H', $hash);
    $bytes_given->('the new salt', $salt);

    # "a new random salt". The engine draws it, at R2, and it is 16 bytes. A salt of any
    # other length is not one the engine could have drawn. R0 does not speak of a salt
    # and nothing says where a door that is handed one would test it, so the contract
    # has no answer for such a call, whatever else is true of it.
    die "password-reference: the contract has no rule for a new salt of " . length($salt)
        . " bytes, since the engine draws its own\n"
        if length($salt) != $SALT_BYTES;

    $clicks = $clicks_given->($clicks);
    $longer = $whole->('L', $longer);
    $m = $whole->('the new M', $m);
    $t = $whole->('the new T', $t);
    $p = $whole->('the new P', $p);
    my $seven = $limits_given->($limits);

    # "It answers, in this order:
    #    R0  PICLOCK_E_ARGUMENT   bad limits. The new cost is outside the limits (as G0
    #                             has it). H is not 64 bytes. L out of range."
    my $r0 = sub {
        my ($why) = @_;
        return (undef, $refusal->('R0', 'PICLOCK_E_ARGUMENT', $why));
    };
    my $bad = $limits_fault->($seven);
    return $r0->("bad limits: $bad") if $bad ne '';

    # "(as G0 has it)" is "M, T or P outside the limits, or M < 8 * P".
    my $outside = $cost_outside->($m, $t, $p, $seven);
    return $r0->("the new cost: $outside") if $outside ne '';
    my $under = $cost_under_eight_lanes->($m, $p);
    return $r0->("the new cost: $under") if $under ne '';

    return $r0->('H is ' . length($hash) . " bytes and not $HASH_BYTES")
        if length($hash) != $HASH_BYTES;
    return $r0->("L is $longer, which is not from 1 to $SQUARE")
        if !$from_to->($longer, 1, $SQUARE);

    # "R1  whatever validating answers when it does not validate (V1 to V3)."
    my ($validated, $refused) = $validation->($prim, $stored, $hash, $clicks, $longer, $seven);
    return (undef, $refused) if !defined($validated);

    # "R2  otherwise a new stored string: the same R and N, THE SAME OFFSET BYTES, a new
    #      random salt, the new cost, and the tag for them. C is the one found by locating
    #      the clicks just given, which is the enrolled C because they validated."
    # "The offsets are never worked out again from the clicks just given."
    # So nothing below looks at the clicks. The offset bytes are the ones that were read
    # out of the old string, and C is the one that validated.
    my $read = $validated->{read};
    my $x    = $CONTEXT . $read->{offsets};

    # "PICLOCK_E_MEMORY if the second derivation cannot get its memory."
    my ($tag, $said) = $derive->($prim, $validated->{c}, $salt, $hash, $x, $m, $t, $p);
    return (undef, $refusal->('R2', 'PICLOCK_E_MEMORY',
            "the second derivation cannot get its memory: $said"))
        if !defined($tag);

    return ({
        stored => $write_stored->($m, $t, $p, $read->{r}, $read->{n}, $salt, $read->{offsets}, $tag),
    }, undef);
};

# ------------------------------------------------------------------------------------
# A DUMMY VALIDATION
#
# "Given a cost (inside the limits, or PICLOCK_E_ARGUMENT): one Argon2id at that cost over
#  fixed inputs (password: 60 zero bytes. salt: 16 zero bytes. secret: 64 zero bytes.
#  associated data: the 18 bytes of  piclock 1 password  then 40 zero bytes). The tag is
#  thrown away."
# The vector format names the refusal D0, and gives it to bad limits as well.
# ------------------------------------------------------------------------------------

$dummy_inputs = sub {
    return {
        password => "\x00" x 60,
        salt     => "\x00" x 16,
        secret   => "\x00" x 64,
        data     => $CONTEXT . ("\x00" x 40),
    };
};

$dummy = sub {
    my ($prim, $m, $t, $p, $limits) = @_;

    $m = $whole->('M', $m);
    $t = $whole->('T', $t);
    $p = $whole->('P', $p);
    my $seven = $limits_given->($limits);

    my $bad = $limits_fault->($seven);
    return (undef, $refusal->('D0', 'PICLOCK_E_ARGUMENT', "bad limits: $bad")) if $bad ne '';

    # "(inside the limits, or PICLOCK_E_ARGUMENT)"
    my $outside = $cost_outside->($m, $t, $p, $seven);
    return (undef, $refusal->('D0', 'PICLOCK_E_ARGUMENT', $outside)) if $outside ne '';

    # A cost inside the limits with M < 8 * P is one Argon2 cannot run. G0, R0 and S4 say
    # "or M < 8 * P" and this rule does not, so the contract has no answer.
    my $under = $cost_under_eight_lanes->($m, $p);
    die "password-reference: the contract has no rule for a dummy validation whose cost is "
        . "inside the limits when $under\n"
        if $under ne '';

    my $fixed = $dummy_inputs->();
    my ($tag, $said) = $derive->($prim, $fixed->{password}, $fixed->{salt}, $fixed->{secret},
        $fixed->{data}, $m, $t, $p);
    die "password-reference: the contract has no rule for a dummy validation whose Argon2 "
        . "cannot get its memory: $said\n"
        if !defined($tag);

    return ($tag, undef);
};

# ------------------------------------------------------------------------------------
# THE ONE ENTRY POINT. This is the vector format and no part of the contract: it turns
# the fields of one vector into a call of a piece above, and the answer into want keys.
# ------------------------------------------------------------------------------------

my %keys_of_kind = (
    'password-build'    => [qw(image_hash clicks r w h m t p limits salt)],
    'password-read'     => [qw(stored limits)],
    'password-validate' => [qw(stored image_hash clicks longer limits)],
    'password-stale'    => [qw(stored m t limits)],
    'password-rehash'   => [qw(stored image_hash clicks longer limits m t p salt)],
    'password-dummy'    => [qw(m t p limits)],
    'clicks-text'       => [qw(text)],
    'base64'            => [qw(bytes)],
    'base64-decode'     => [qw(text length)],
);

# "A reader accepts either form for every text key."
my %is_text_key = (stored => 1, text => 1);

# "number    decimal digits, with a leading - when it is negative. No leading zeros."
my $number_field = sub {
    my ($name, $value) = @_;
    die "password-reference: $name is not a number of the vector format\n"
        if $value !~ /\A(?:0|-?[1-9][0-9]*)\z/;
    return $value;
};

# "bytes     lower case hex, two digits a byte. The empty byte string is a lone hyphen"
my $bytes_field = sub {
    my ($name, $value) = @_;
    return '' if $value eq '-';
    die "password-reference: $name is not bytes of the vector format\n"
        if $value !~ /\A(?:[0-9a-f][0-9a-f])+\z/;
    return pack('H*', $value);
};

# "clicks    x,y pairs separated by single spaces ... A coordinate may be negative. No
#            clicks at all is a lone hyphen"
my $clicks_field = sub {
    my ($name, $value) = @_;
    return [] if $value eq '-';
    my @clicks;
    for my $pair (split(/ /, $value, -1)) {
        my ($x, $y, $more) = split(/,/, $pair, -1);
        die "password-reference: $name is not clicks of the vector format\n"
            if !defined($y) || defined($more);
        push @clicks, [$number_field->($name, $x), $number_field->($name, $y)];
    }
    die "password-reference: $name is not clicks of the vector format\n" if !@clicks;
    return \@clicks;
};

# "limits    seven numbers separated by commas". The word none is "the caller gives none".
my $limits_field = sub {
    my ($name, $value) = @_;
    return undef if $value eq 'none';
    my @seven = split(/,/, $value, -1);
    die "password-reference: $name is not limits of the vector format\n" if @seven != 7;
    return [map { $number_field->($name, $_) } @seven];
};

# The value of every key of the kind, read by the form the format gives it. A text key
# may come under its own name or with _hex on the end. The word none under stored is "no
# stored string", and it means that under stored alone.
my $fields_of = sub {
    my ($kind, $fields) = @_;
    my %value;
    for my $name (@{ $keys_of_kind{$kind} }) {
        if ($is_text_key{$name}) {
            my $plain = exists($fields->{$name})       && defined($fields->{$name});
            my $hex   = exists($fields->{"${name}_hex"}) && defined($fields->{"${name}_hex"});
            die "password-reference: a $kind vector needs $name or ${name}_hex\n" if !$plain && !$hex;
            die "password-reference: a $kind vector has both $name and ${name}_hex\n" if $plain && $hex;
            if ($hex) {
                die "password-reference: ${name}_hex is not text\n" if ref($fields->{"${name}_hex"});
                $value{$name} = $bytes_field->("${name}_hex", $fields->{"${name}_hex"});
            }
            else {
                # "Where a text value must hold a byte that is not printable ASCII, or a
                #  TAB, or a space at either end, or is empty, give the key with _hex on
                #  the end of its name and the value as bytes."
                my $text = $fields->{$name};
                die "password-reference: $name is not text\n" if ref($text);
                die "password-reference: an empty $name is written ${name}_hex=- in the vector format\n"
                    if $text eq '';
                die "password-reference: this $name is written as ${name}_hex in the vector "
                    . "format, since it holds a byte that is not printable ASCII or has a "
                    . "space at either end\n"
                    if $text =~ /[^\x20-\x7E]/ || $text =~ /\A / || $text =~ / \z/;
                $value{$name} = ($name eq 'stored' && $text eq 'none') ? undef : $text;
            }
            next;
        }

        die "password-reference: a $kind vector needs $name\n"
            if !exists($fields->{$name}) || !defined($fields->{$name});
        my $given = $fields->{$name};
        die "password-reference: $name is not text\n" if ref($given);

        if    ($name eq 'image_hash' || $name eq 'salt' || $name eq 'bytes') { $value{$name} = $bytes_field->($name, $given) }
        elsif ($name eq 'clicks')                                            { $value{$name} = $clicks_field->($name, $given) }
        elsif ($name eq 'limits')                                            { $value{$name} = $limits_field->($name, $given) }
        else                                                                 { $value{$name} = $number_field->($name, $given) }
    }
    return \%value;
};

my $hex_of = sub {
    my ($bytes) = @_;
    return $bytes eq '' ? '-' : unpack('H*', $bytes);
};

my $pairs_of = sub {
    my ($pairs) = @_;
    return '-' if !@$pairs;
    return join(' ', map { "$_->[0],$_->[1]" } @$pairs);
};

# "Where a text value must hold a byte that is not printable ASCII, or a TAB, or a space
#  at either end, or is empty, give the key with _hex on the end of its name and the
#  value as bytes."
my $text_key = sub {
    my ($name, $text) = @_;
    return ("${name}_hex" => $hex_of->($text))
        if $text eq '' || $text =~ /[^\x20-\x7E]/ || $text =~ /\A / || $text =~ / \z/;
    return ($name => $text);
};

my $refused = sub {
    my ($refusal) = @_;
    my %want = (want => $refusal->{rule}, want_error => $refusal->{error});
    $want{want_inner} = $refusal->{inner} if defined($refusal->{inner});
    return \%want;
};

$answer = sub {
    my ($prim, $kind, $fields) = @_;
    die "password-reference: answer wants a kind\n" if !defined($kind) || ref($kind);
    die "password-reference: $kind is not a kind of phase 09\n" if !$keys_of_kind{$kind};
    die "password-reference: answer wants the fields of a vector as a hash\n"
        if ref($fields) ne 'HASH';
    my $value = $fields_of->($kind, $fields);

    if ($kind eq 'password-build') {
        my ($built, $refusal) = $build->($prim, @$value{qw(image_hash clicks r w h m t p limits salt)});
        return $refused->($refusal) if !defined($built);
        return {
            want         => 'ok',
            $text_key->('want_stored', $built->{stored}),
            want_offsets => $pairs_of->($built->{offsets}),
            want_c       => $hex_of->($built->{c}),
            want_x       => $hex_of->($built->{x}),
            want_tag     => $hex_of->($built->{tag}),
        };
    }

    if ($kind eq 'password-read') {
        my ($read, $refusal) = $read_stored->(@$value{qw(stored limits)});
        return $refused->($refusal) if !defined($read);
        return {
            want   => 'ok',
            want_m => $write_number->($read->{m}),
            want_t => $write_number->($read->{t}),
            want_p => $write_number->($read->{p}),
            want_r => $write_number->($read->{r}),
            want_n => $write_number->($read->{n}),
        };
    }

    if ($kind eq 'password-validate') {
        my ($validated, $refusal) = $validate->($prim, @$value{qw(stored image_hash clicks longer limits)});
        return $refused->($refusal) if !defined($validated);
        return { want => 'ok' };
    }

    if ($kind eq 'password-stale') {
        # The kind has no lanes wanted, since "lanes play no part". None are handed on.
        return { want => $needs_rehash->(@$value{qw(stored m t)}, undef, $value->{limits}) ? 1 : 0 };
    }

    if ($kind eq 'password-rehash') {
        my ($made, $refusal) = $rehash->($prim,
            @$value{qw(stored image_hash clicks longer limits m t p salt)});
        return $refused->($refusal) if !defined($made);
        return { want => 'ok', $text_key->('want_stored', $made->{stored}) };
    }

    if ($kind eq 'password-dummy') {
        my ($tag, $refusal) = $dummy->($prim, @$value{qw(m t p limits)});
        return $refused->($refusal) if !defined($tag);
        return { want => 'ok', want_tag => $hex_of->($tag) };
    }

    if ($kind eq 'clicks-text') {
        my ($clicks, $refusal) = $clicks_text->($value->{text});
        return $refused->($refusal) if !defined($clicks);
        return {
            want        => 'ok',
            want_clicks => $pairs_of->($clicks),
            want_count  => scalar(@$clicks),
        };
    }

    if ($kind eq 'base64') {
        return { want => 'ok', $text_key->('want_text', $base64_encode->($value->{bytes})) };
    }

    # base64-decode. "want=refused when the text is not the one spelling of some byte
    # string of that length." A length below 0 is the length of no byte string, and the
    # format gives it no answer.
    die "password-reference: a length is a whole number from 0 up\n" if $value->{length} =~ /\A-/;
    my $bytes = $base64_decode->($value->{text}, $value->{length});
    return { want => 'refused' } if !defined($bytes);
    return { want => 'ok', want_bytes => $hex_of->($bytes) };
};

return {
    answer            => $answer,
    read_number       => $read_number,
    write_number      => $write_number,
    base64_encode     => $base64_encode,
    base64_decode     => $base64_decode,
    base64_characters => $base64_characters,
    limits_fault      => $limits_fault,
    read_stored       => $read_stored,
    write_stored      => $write_stored,
    clicks_text       => $clicks_text,
    build             => $build,
    validate          => $validate,
    needs_rehash      => $needs_rehash,
    rehash            => $rehash,
    dummy_inputs      => $dummy_inputs,
    dummy             => $dummy,
    password_limits   => sub { return @PASSWORD_LIMITS },
    password_cost     => sub { return @PASSWORD_COST },
};
