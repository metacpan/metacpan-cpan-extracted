#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock;

# A second reading of the same rules, in Perl, written from the contract and
# not from the code under test.
my $reference = do './t/picture-reference.pl'
    or die 'cannot load t/picture-reference.pl: ' . ($@ || $!);
my ($ref_enrol, $ref_locate, $ref_radius) = @{$reference}{qw(enrol locate default_radius)};

# No clicks at all are a lone hyphen in the vectors.
sub pairs    { $_[0] eq '-' ? [] : [ map { [ split /,/ ] } split / /, $_[0] ] }
sub unpairs  { join ' ', map { "$_->[0],$_->[1]" } @{ $_[0] } }

my %message = (
    E0 => qr/\Ainvalid argument at /,
    E1 => qr/\Aa picture takes 4 to 16 clicks at /,
    E2 => qr/\Aa click is outside the image at /,
    E3 => qr/\Aat least three clicks must be in different places at /,
    L0 => qr/\Ainvalid argument at /,
    L1 => qr/\Aa picture takes 4 to 16 clicks at /,
    L2 => qr/\Ainvalid argument at /,
);

# The same numbers on a 32 bit perl as on a 64 bit one.
my $state = 7;
sub roll {
    my ($below) = @_;
    use integer;
    $state = ($state * 1103515245 + 12345) & 0x7fffffff;
    return ($state >> 8) % $below;
}

# ---- the vectors --------------------------------------------------------- #

{
    open my $fh, '<', 't/data/clicks.txt' or die "cannot read t/data/clicks.txt: $!";
    my (%rows, %rules, @file, @wrong);
    while (my $line = <$fh>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($kind, $name, $width, $height, $r, $clicks, $offsets, $expected) = split /\t/, $line;
        $rows{$kind}++;
        my $given = pairs($clicks);

        if ($kind eq 'enrol') {
            my ($their_offsets, $theirs) = $ref_enrol->($given, $width, $height, $r);
            push @file, $name unless defined $their_offsets && unpairs($their_offsets) eq $offsets && unpack('H*', $theirs) eq $expected;
            my ($our_offsets, $ours) = eval { Picture::Lock::_clicks_enrol($given, $width, $height, $r) };
            push @wrong, "$name: " . ($@ || unpairs($our_offsets) . ' ' . unpack('H*', $ours))
                unless defined $ours && unpairs($our_offsets) eq $offsets && unpack('H*', $ours) eq $expected;
        }
        elsif ($kind eq 'locate') {
            my ($theirs) = $ref_locate->($given, $width, $height, $r, pairs($offsets));
            push @file, $name unless defined $theirs && unpack('H*', $theirs) eq $expected;
            my $ours = eval { Picture::Lock::_clicks_locate($given, $width, $height, $r, pairs($offsets)) };
            push @wrong, "$name: " . ($@ || unpack('H*', $ours)) unless defined $ours && unpack('H*', $ours) eq $expected;
        }
        elsif ($kind eq 'refuse-enrol') {
            $rules{$expected}++;
            my ($nothing, $rule) = $ref_enrol->($given, $width, $height, $r);
            push @file, $name unless !defined $nothing && defined $rule && $rule =~ /\A\Q$expected\E:/;
            my $lived = eval { Picture::Lock::_clicks_enrol($given, $width, $height, $r); 1 };
            push @wrong, "$name: " . ($lived ? 'not refused' : $@) if $lived || $@ !~ $message{$expected};
        }
        elsif ($kind eq 'refuse-locate') {
            $rules{$expected}++;
            my ($nothing, $rule) = $ref_locate->($given, $width, $height, $r, pairs($offsets));
            push @file, $name unless !defined $nothing && defined $rule && $rule =~ /\A\Q$expected\E:/;
            my $lived = eval { Picture::Lock::_clicks_locate($given, $width, $height, $r, pairs($offsets)); 1 };
            push @wrong, "$name: " . ($lived ? 'not refused' : $@) if $lived || $@ !~ $message{$expected};
        }
        else {
            push @file, "$name: a kind of line this test does not know";
        }
    }
    close $fh;

    cmp_ok($rows{enrol} || 0, '>=', 8, 'the enrolment vectors are there');
    cmp_ok($rows{locate} || 0, '>=', 12, 'the vectors for finding clicks again are there');
    is_deeply([ grep { !$rules{$_} } qw(E0 E1 E2 E3 L0 L1 L2) ], [], 'every refusal has a vector');
    is_deeply(\@file, [], 'the reference agrees with every line of the file');
    is_deeply(\@wrong, [], 'and so does the engine: every offset, every encoding and every refusal');
}

# ---- the worked example --------------------------------------------------- #

{
    my @clicks = ([412, 96], [1310, 540], [88, 901], [960, 333], [1702, 77]);
    my ($offsets, $encoded) = Picture::Lock::_clicks_enrol(\@clicks, 1920, 1080, 19);
    is(unpairs($offsets), '3,38 4,14 30,24 5,2 6,19', 'five clicks on a 1920 by 1080 image at a radius of 19 give these offsets');
    is(unpack('H*', $encoded),
        '01000000' . '13000000' . '80070000' . '38040000' . '05000000'
      . '890100004d000000' . '0b05000009020000' . '4500000072030000' . 'ad0300003a010000' . '930600003a000000',
        'and these 60 bytes: a 1, the radius, the size, the count, then the corner of each cell');
    is(length $encoded, 20 + 8 * 5, 'twenty bytes and eight a click');
    ok(!utf8::is_utf8($encoded), 'of bytes');
    is(Picture::Lock::_clicks_locate(\@clicks, 1920, 1080, 19, $offsets), $encoded, 'the same clicks are found again');
    is(Picture::Lock::_clicks_locate([ reverse @clicks ], 1920, 1080, 19, $offsets) eq $encoded, '',
        'the same clicks backwards are not');
    is(Picture::Lock::_clicks_locate(\@clicks, 1920, 1080, 19, [ @$offsets, [0, 0], [38, 38] ]), $encoded,
        'offsets past the last click are not looked at');
}

# ---- every pixel, both ways ---------------------------------------------- #

{
    my (@differ, @inexact, $cases);
    for my $axis (0, 1) {
        for my $side (1, 2, 3, 20) {
            for my $r (0 .. 9) {
                for my $x (0 .. $side - 1) {
                    my @clicks = map { $axis ? [ 200 * $_, $x ] : [ $x, 200 * $_ ] } 0 .. 3;
                    my @size   = $axis ? (1000, $side) : ($side, 1000);
                    my ($offsets, $enrolled) = Picture::Lock::_clicks_enrol(\@clicks, @size, $r);
                    my ($their_offsets, $theirs) = $ref_enrol->(\@clicks, @size, $r);
                    push @differ, "enrol $x of $side at $r" unless unpairs($offsets) eq unpairs($their_offsets) && $enrolled eq $theirs;
                    for my $near ($x - $r - 2 .. $x + $r + 2) {
                        my @moved = map { [ @$_ ] } @clicks;
                        $moved[0][$axis] = $near;
                        my $found = Picture::Lock::_clicks_locate(\@moved, @size, $r, $offsets);
                        my ($their_found) = $ref_locate->(\@moved, @size, $r, $offsets);
                        $cases++;
                        push @differ, "locate $near for $x of $side at $r" if $found ne $their_found;
                        my $inside = $near >= 0 && $near < $side;
                        my $should = $inside && abs($near - $x) <= $r;
                        push @inexact, "$near for $x of $side at $r" if ($found eq $enrolled) != $should;
                        push @inexact, "$near outside $side at $r is not written as nowhere"
                            if !$inside && substr($found, 20, 8) ne "\0\0\0\x80\0\0\0\x80";
                    }
                }
            }
        }
    }
    is_deeply(\@differ, [], "$cases clicks placed around an enrolled one: the engine and the reference agree on every byte");
    is_deeply(\@inexact, [], 'within the radius is the same click, one pixel further is not, and off the image is nowhere');
}

# ---- at random ------------------------------------------------------------ #

{
    my (@differ, $same, $other);
    for my $round (1 .. 400) {
        my ($width, $height) = (1 + roll(3000), 1 + roll(3000));
        my $r = roll(4) ? roll(40) : roll(700);
        my $n = 1 + roll(18);
        my @clicks = map { [ roll($width + 3) - 1, roll($height + 3) - 1 ] } 1 .. $n;

        my ($their_offsets, $theirs) = $ref_enrol->(\@clicks, $width, $height, $r);
        my ($offsets, $ours) = eval { Picture::Lock::_clicks_enrol(\@clicks, $width, $height, $r) };
        if (!defined $their_offsets) {
            my ($rule) = $theirs =~ /\A(E\d)/;
            push @differ, "round $round: the reference refuses with $theirs and the engine " . (defined $ours ? 'does not' : "says $@")
                if defined $ours || $@ !~ $message{$rule};
            next;
        }
        if (!defined $ours || unpairs($offsets) ne unpairs($their_offsets) || $ours ne $theirs) {
            push @differ, "round $round: enrolment";
            next;
        }
        for my $try (1 .. 4) {
            my $reach = $try == 1 ? $r : $r + 2;
            my @moved = map { [ $_->[0] + roll(2 * $reach + 1) - $reach, $_->[1] + roll(2 * $reach + 1) - $reach ] } @clicks;
            my $found = Picture::Lock::_clicks_locate(\@moved, $width, $height, $r, $offsets);
            my ($their_found) = $ref_locate->(\@moved, $width, $height, $r, $offsets);
            push @differ, "round $round: locating, try $try" if $found ne $their_found;
            $found eq $ours ? $same++ : $other++;
        }
    }
    is_deeply(\@differ, [], '400 random sets of clicks, enrolled and found again four times each, agree with the reference');
    cmp_ok($same, '>', 50, "some of those were found as the same clicks ($same)");
    cmp_ok($other, '>', 50, "and some as different ones ($other)");
}

# ---- three places, in any order ------------------------------------------ #

{
    # Whether some three of the clicks are, pair by pair, further apart than
    # the radius on one axis or the other: every three are tried.
    my $three = sub {
        my ($r, @c) = @_;
        my $apart = sub { abs($_[0][0] - $_[1][0]) > $r || abs($_[0][1] - $_[1][1]) > $r };
        for my $i (0 .. $#c) {
            for my $j ($i + 1 .. $#c) {
                next unless $apart->($c[$i], $c[$j]);
                for my $k ($j + 1 .. $#c) {
                    return 1 if $apart->($c[$i], $c[$k]) && $apart->($c[$j], $c[$k]);
                }
            }
        }
        return 0;
    };
    my (@wrong, @order, @theirs, %seen);
    for my $round (1 .. 3000) {
        my $r = roll(6);
        my $n = 4 + roll(4);
        my @clicks = map { [ roll(2 * $r + 4), roll(2) ? roll(2 * $r + 4) : 0 ] } 1 .. $n;
        my $want = $three->($r, @clicks);
        $seen{$want}++;
        my $lived = eval { Picture::Lock::_clicks_enrol(\@clicks, 64, 64, $r); 1 } ? 1 : 0;
        push @wrong, "round $round: a radius of $r, " . unpairs(\@clicks)
            if $lived != $want || (!$lived && $@ !~ $message{E3});
        my ($their_offsets) = $ref_enrol->(\@clicks, 64, 64, $r);
        push @theirs, "round $round" if (defined $their_offsets ? 1 : 0) != $want;
        for my $turn (1 .. 6) {
            my @shuffled = @clicks;
            for my $i (reverse 1 .. $#shuffled) {
                my $j = roll($i + 1);
                @shuffled[$i, $j] = @shuffled[$j, $i];
            }
            my $again = eval { Picture::Lock::_clicks_enrol(\@shuffled, 64, 64, $r); 1 } ? 1 : 0;
            next if $again == $lived;
            push @order, "round $round: " . unpairs(\@shuffled);
            last;
        }
    }
    is_deeply(\@wrong, [], '3000 crowded sets of clicks are refused exactly when no three of them are three places');
    is_deeply(\@order, [], 'and each is answered the same way in six other orders');
    is_deeply(\@theirs, [], 'as the reference answers them');
    cmp_ok($seen{1} || 0, '>', 300, "many of them had three places ($seen{1})");
    cmp_ok($seen{0} || 0, '>', 300, "and many had not ($seen{0})");
}

# ---- the radius to start from -------------------------------------------- #

{
    my @rungs = (0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524);
    my @differ = grep { Picture::Lock::_clicks_default_radius(@$_) != $ref_radius->(@$_) }
        [1920, 1080], [1080, 1920], [1, 1], [15, 15], [16, 1], [47, 3], [48, 3], [143, 143], [144, 1], [721, 9],
        [722, 9], [2280, 1], [2281, 1], [4000, 3000], [6957, 1], [6958, 1], [1, 20986], [20987, 1],
        [16777216, 16777216], [1, 16777216],
        (map { [ 1 + roll(9000), 1 + roll(9000) ] } 1 .. 50),
        (map { [ 1 + roll(16777216), 1 + roll(16777216) ] } 1 .. 50);
    is_deeply(\@differ, [], 'the radius to start from is the reference\'s for every size tried');
    # Worked by hand from the rule: up a rung where the longer side squared
    # reaches ten thousand times this rung times the next, then down again
    # while sixteen cells do not fit.
    my %by_hand = (1 => 0, 15 => 0, 16 => 0, 47 => 0, 48 => 1, 143 => 1, 144 => 4, 721 => 4, 722 => 13, 1920 => 13,
        2280 => 13, 2281 => 40, 4032 => 40, 6957 => 40, 6958 => 121, 20986 => 121, 20987 => 364, 16777216 => 29524);
    is_deeply({ map { $_ => Picture::Lock::_clicks_default_radius($_, 1) } keys %by_hand }, \%by_hand,
        'it is the rung nearest a hundredth of the longer side, lowered until sixteen cells fit: 13 for 1920 pixels');
    is_deeply({ map { $_ => Picture::Lock::_clicks_default_radius(7, $_) } keys %by_hand }, \%by_hand,
        'and the same whichever side is the longer');
    my (@off, @falls, @crowded);
    my $last = 0;
    for (my $side = 1; $side <= 16777216; $side += $side < 30000 ? 1 : 1009) {
        my $got = Picture::Lock::_clicks_default_radius($side, 1 + $side % 5);
        push @off, $side unless grep { $_ == $got } @rungs;
        push @falls, $side if $got < $last;
        push @crowded, $side if $side >= 16 && (2 * $got + 1) * 16 > $side;
        $last = $got;
    }
    is_deeply(\@off, [], 'it is one of the eleven radii a header can hold, for every size');
    is_deeply(\@falls, [], 'it never falls as the picture grows');
    is_deeply(\@crowded, [], 'and sixteen cells of it fit along any side of 16 pixels or more');
}

# ---- what is not a click -------------------------------------------------- #

my @four = ([10, 10], [300, 10], [10, 300], [300, 300]);
my ($stored) = Picture::Lock::_clicks_enrol(\@four, 400, 400, 5);
my $shape    = qr/\Aclicks are an array of \[x, y\] pairs at /;
my $number   = qr/\Aa click is two whole numbers at /;
my @refusals = (
    [ sub { Picture::Lock::_clicks_enrol('10,10', 400, 400, 5) },                              $shape,  'clicks as a string' ],
    [ sub { Picture::Lock::_clicks_enrol({}, 400, 400, 5) },                                   $shape,  'clicks as a hash' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], 10 ], 400, 400, 5) },                $shape,  'a click that is a bare number' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [10] ], 400, 400, 5) },              $shape,  'a click of one number' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [10, 10, 10] ], 400, 400, 5) },      $shape,  'a click of three numbers' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [10.5, 10] ], 400, 400, 5) },        $number, 'a click with a fraction, which is not rounded' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], ['ten', 10] ], 400, 400, 5) },       $number, 'a click that is a word' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [undef, 10] ], 400, 400, 5) },       $number, 'a click that is undef' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [[], 10] ], 400, 400, 5) },          $number, 'a click that is a reference' ],
    [ sub { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [1e30, 10] ], 400, 400, 5) },        $number, 'a click past all counting' ],
    [ sub { Picture::Lock::_clicks_locate([ @four[0 .. 2], [10.5, 10] ], 400, 400, 5, $stored) }, $number, 'a fraction when finding clicks again' ],
    [ sub { Picture::Lock::_clicks_locate(\@four, 400, 400, 5, [ @$stored[0 .. 2] ]) },
        qr/\Aoffsets are an array of \[x, y\] pairs, one for each click at /, 'three offsets for four clicks' ],
    [ sub { Picture::Lock::_clicks_locate(\@four, 400, 400, 5, 'offsets') },
        qr/\Aoffsets are an array of \[x, y\] pairs, one for each click at /, 'offsets as a string' ],
    [ sub { Picture::Lock::_clicks_locate(\@four, 400, 400, 5, [ @$stored[0 .. 2], [-1, 0] ]) },
        qr/\Aan offset is two whole numbers, zero or more at /, 'an offset below zero' ],
    [ sub { Picture::Lock::_clicks_locate(\@four, 400, 400, 5, [ @$stored[0 .. 2], [0.5, 0] ]) },
        qr/\Aan offset is two whole numbers, zero or more at /, 'an offset with a fraction' ],
    [ sub { Picture::Lock::_clicks_enrol(\@four, 0, 400, 5) },         qr/\Ainvalid argument at /, 'an image with no width' ],
    [ sub { Picture::Lock::_clicks_enrol(\@four, 400, 16777217, 5) },  qr/\Ainvalid argument at /, 'an image too tall' ],
    [ sub { Picture::Lock::_clicks_enrol(\@four, 400, 400, 65536) },   qr/\Ainvalid argument at /, 'a radius past the largest' ],
    [ sub { Picture::Lock::_clicks_enrol(\@four, 2**40, 400, 5) },     qr/\Ainvalid argument at /, 'a width too big for 32 bits' ],
);
for my $case (@refusals) {
    my ($code, $pattern, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

# A number too big for a 32 bit integer is a number all the same, and is off
# the image like any other, so that every perl gives the one answer.
for my $far (3_000_000_000, 2**40, -2**40, 2**53) {
    is(unpack('H*', Picture::Lock::_clicks_locate([ @four[0 .. 2], [$far, 10] ], 400, 400, 5, $stored)),
       unpack('H*', Picture::Lock::_clicks_locate([ @four[0 .. 2], [-1, 10] ], 400, 400, 5, $stored)),
       "a click at $far is off the image when clicks are found again");
    my $lived = eval { Picture::Lock::_clicks_enrol([ @four[0 .. 2], [10, $far] ], 400, 400, 5); 1 };
    ok(!$lived && $@ =~ $message{E2}, "and cannot be enrolled, for being outside it");
}

is(unpairs((Picture::Lock::_clicks_enrol([ map { [ "$_->[0]", "$_->[1].0" ] } @four ], 400, 400, 5))[0]), unpairs($stored),
    'whole numbers given as strings, or as floats with nothing after the point, are whole numbers');

done_testing;
