use strict;
use warnings;

# palette-reference.pl
#
# The table of colours a GIF is given, and the entry of it each pixel takes,
# worked out a second time, in plain Perl, from the words of the contract
# alone and never from the C. A test loads it with
#
#     my $tabled = do './t/palette-reference.pl' or die $@ || $!;
#
# and holds what is written to what it answers. It is meant to be read beside
# rules F2, F5 and F6 of the contract: each block quotes the rule it follows,
# and it is slow and plain on purpose. Where the C counts colours in a table
# of places and cuts them where they lie in a row, this keeps a hash and
# lists, and sorts.
#
# What comes back is one code reference.
#
#     $tabled->($rgba)
#         The pixels, four bytes each. Returns a hash reference with
#             clear    1 when a pixel is clear, otherwise 0
#             cut      1 when there were more colours than a table holds
#             table    a list of [ red, green, blue ], one for each entry
#             entry    a code reference: the entry a pixel of four bytes takes
#
# Nothing here is a named sub. A do FILE is compiled into the namespace of
# whoever called it, so a named sub would land beside the test's own subs and
# could replace one of the same name without a word. Every function is a code
# reference held in a lexical.

my $MOST = 256;

# "A box is some of the colours, and its weight is theirs together. Its
# length along red, along green and along blue is the greatest value its
# colours have there less the least, and its longest side is the one of the
# three with the greatest length: of two as long, red before green and green
# before blue."
#
# A colour here is [ red, green, blue, weight ].
my $measure = sub {
    my ($colours) = @_;
    my %box = (colours => $colours, weight => 0);
    $box{weight} += $_->[3] for @$colours;
    my ($longest, $length) = (0, -1);
    for my $side (0, 1, 2) {
        my @values = sort { $a <=> $b } map { $_->[$side] } @$colours;
        next unless $values[-1] - $values[0] > $length;
        ($longest, $length) = ($side, $values[-1] - $values[0]);
        @box{qw(least greatest)} = @values[ 0, -1 ];
    }
    @box{qw(side length)} = ($longest, $length);
    return \%box;
};

# "Where they are more, the solid colours are cut to 256 entries, or to 255
# where a pixel is clear. Each colour is as heavy as the number of pixels
# that have it."
my $cut = sub {
    my ($weights, $wanted) = @_;

    # "The first box holds every colour and has the number 0."
    my @boxes = ($measure->([ map { [ split(/,/, $_), $weights->{$_} ] } keys %$weights ]));

    # "While there are fewer boxes than entries wanted, one box is cut in
    # two: the one whose weight times the square of the length of its
    # longest side is greatest, and of two alike the one with the lower
    # number."
    while (@boxes < $wanted) {
        my ($number, $most) = (0, -1);
        for my $n (0 .. $#boxes) {
            my $scored = $boxes[$n]{weight} * $boxes[$n]{length} * $boxes[$n]{length};
            ($number, $most) = ($n, $scored) if $scored > $most;
        }
        my $box  = $boxes[$number];
        my $side = $box->{side};

        # "v is the least value, from the least the box has there to one
        # under the greatest, for which twice the weight of the colours at v
        # or below is the weight of the box or more. Where no value is, v is
        # one under the greatest."
        my @in_order = sort { $a->[$side] <=> $b->[$side] } @{ $box->{colours} };
        my $v = $box->{greatest} - 1;
        my ($below, $next) = (0, 0);
        for my $value ($box->{least} .. $box->{greatest} - 1) {
            $below += $in_order[ $next++ ][3] while $next < @in_order && $in_order[$next][$side] <= $value;
            next unless 2 * $below >= $box->{weight};
            $v = $value;
            last;
        }

        # "Its colours whose value there is v or less stay in it, and the
        # rest are a new box, which takes the next number."
        $boxes[$number] = $measure->([ grep { $_->[$side] <= $v } @in_order ]);
        push @boxes, $measure->([ grep { $_->[$side] > $v } @in_order ]);
    }

    # "An entry is the mean of its box, every pixel counted: for each of
    # red, green and blue, the values of its colours each times its weight,
    # summed, and divided by the weight of the box, a half rounded up."
    return map {
        my $box = $_;
        [ map { my $side = $_; my $sum = 0; $sum += $_->[$side] * $_->[3] for @{ $box->{colours} }; int((2 * $sum + $box->{weight}) / (2 * $box->{weight})) } 0, 1, 2 ]
    } @boxes;
};

return sub {
    my ($rgba) = @_;

    # "A pixel less than half solid, which is under 128, is clear. Every
    # other pixel is solid, and its colour is its red, green and blue."
    my (%weights, @met);
    my $clear = 0;
    for my $pixel (unpack '(a4)*', $rgba) {
        my ($red, $green, $blue, $solid) = unpack 'C4', $pixel;
        if ($solid < 128) {
            $clear = 1;
            next;
        }
        my $colour = "$red,$green,$blue";
        push @met, $colour unless $weights{$colour}++;
    }

    my (@table, %own, $is_cut);
    if (@met + $clear <= $MOST) {
        # "Where the solid colours, and clear as one more where a pixel is
        # clear, are 256 or fewer, each has an entry. Clear is entry 0 where
        # there is one. The colours follow in the order they are first met,
        # reading rows from the top, and every pixel has the entry of its
        # own colour."
        @table = ((map { [ 0, 0, 0 ] } 1 .. $clear), map { [ split /,/ ] } @met);
        $own{ $met[$_] } = $_ + $clear for 0 .. $#met;
        $is_cut = 0;
    } else {
        # "The entries are the boxes in the order of their numbers, after
        # clear where there is one."
        @table = ((map { [ 0, 0, 0 ] } 1 .. $clear), $cut->(\%weights, $MOST - $clear));
        $is_cut = 1;
    }

    # "A solid pixel has the entry nearest its colour by the sum of the three
    # squares, and of two as near the one with the lower number. The clear
    # entry is no solid pixel's, black though it is."
    my $entry = sub {
        my ($red, $green, $blue, $solid) = unpack 'C4', $_[0];
        return 0 if $solid < 128;
        my $colour = "$red,$green,$blue";
        return $own{$colour} if defined $own{$colour};
        my ($nearest, $least);
        for my $n ($clear .. $#table) {
            my $far = ($red - $table[$n][0])**2 + ($green - $table[$n][1])**2 + ($blue - $table[$n][2])**2;
            ($nearest, $least) = ($n, $far) if !defined $least || $far < $least;
        }
        return $own{$colour} = $nearest;
    };

    return { clear => $clear, cut => $is_cut, table => \@table, entry => $entry };
};
