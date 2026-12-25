package Test2::Tools::FastCheck::Arbitrary::String;

use v5.36;

# Ported from src/arbitrary/{string,base64String}.ts,
# src/arbitrary/_internals/StringUnitArbitrary.ts,
# src/arbitrary/_internals/helpers/{GraphemeRangesHelpers,SlicesForStringBuilder,TokenizeString}.ts,
# src/arbitrary/_internals/mappers/{PatternsToString,IndexToCodePointRanges,StringToBase64}.ts

use Exporter 'import';
use Hash::Util::FieldHash qw(fieldhash);
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Arbitrary::Array qw(array_with_slices);
use Test2::Tools::FastCheck::Arbitrary::Constant
    qw(index_to_mapped_constant_mapper_for map_to_constant);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer nat);
use Test2::Tools::FastCheck::GraphemeRanges
    qw(autonomous_grapheme_ranges autonomous_decomposable_grapheme_ranges);
use Test2::Tools::FastCheck::Size qw(MAX_LENGTH_UPPER_BOUND);
use Test2::Tools::FastCheck::Util qw(assert_unmappable fail is_string max min parse_options);
use Unicode::Normalize ();

our @EXPORT_OK =
    qw(string base64_string string_unit ranges_to_arbitrary tokenize_string set_dangerous_strings);

# Strings having a special meaning somewhere, generated more often than others.
# The original list targets JavaScript ("__proto__", "constructor"...).
#<<<
my @dangerous_strings = (
    # looks like numbers, or like booleans
    '0', '00', '0.0', '-0', '0E0', '0 but true', '1e1000', '0x10', '0b11', '1_000', ' 1', '1 ',
    'nan', 'NaN', 'inf', '-inf', 'Infinity', 'undef', 'true', 'false',
    # symbols and methods of any package
    'main', 'main::', '::', 'import', 'can', 'isa', 'DOES', 'VERSION', 'AUTOLOAD', 'DESTROY',
    '__PACKAGE__',
    # interpolation, stringified references, common hash keys
    '$_', '@_', '$0', '%s', '%n', 'ARRAY(0x0)', 'HASH(0x0)', 'key', 'value', 'length',
);
#>>>

fieldhash my %slices_of;

sub set_dangerous_strings (@strings) {
    my @previous = @dangerous_strings;
    @dangerous_strings = @strings;
    %slices_of         = ();
    return @previous;
}

# Splits the string into chunks acceptable for $patterns_arb, or returns undef
sub tokenize_string ($patterns_arb, $value, $min_length, $max_length) {
    my $length = length $value;
    return $min_length > 0 ? undef : [] if $length == 0;
    return undef if $max_length <= 0;

    my @stack = ([ 0, 1, [] ]);    # end index of the chunks, next start index, chunks
    my %visited;

    while (my $last = pop @stack) {
        my ($end_index_chunks, $next_start_index, $chunks) = @$last;

        for my $index ($next_start_index .. $length) {
            my $chunk = substr $value, $end_index_chunks, $index - $end_index_chunks;
            next unless $patterns_arb->can_shrink_without_context($chunk);

            my @new_chunks = (@$chunks, $chunk);

            if ($index == $length) {
                last if @new_chunks < $min_length;
                return \@new_chunks;
            }

            push @stack, [ $end_index_chunks, $index + 1, $chunks ];

            if (@new_chunks < $max_length && !$visited{$index}{ scalar @new_chunks }++) {
                push @stack, [ $index, $index + 1, \@new_chunks ];
            }

            last;
        }
    }

    return undef;
}

sub _slices_for_string ($char_arb, $min_length, $max_length) {
    my $slices = $slices_of{$char_arb} //= [
        grep { defined }
            map { tokenize_string($char_arb, $_, 0, MAX_LENGTH_UPPER_BOUND) } @dangerous_strings
    ];

    return [ grep { $min_length <= @$_ && @$_ <= $max_length } @$slices ];
}

sub _intersect_ranges ($ranges_a, $ranges_b) {
    my @merged;
    my ($a, $b) = (0, 0);

    while ($a < @$ranges_a && $b < @$ranges_b) {
        my ($a_min, $a_max) = @{ $ranges_a->[$a] };
        my ($b_min, $b_max) = @{ $ranges_b->[$b] };

        if ($a_max < $b_min) {
            ++$a;
        } elsif ($b_max < $a_min) {
            ++$b;
        } else {
            my $min = max($a_min, $b_min);
            my $max = min($a_max, $b_max);

            $min = (pop @merged)->[0] if @merged && $merged[-1][1] + 1 == $min;
            push @merged, [ $min, $max ];
            ++$a if $a_max <= $max;
            ++$b if $b_max <= $max;
        }
    }

    return \@merged;
}

sub _range_to_entry ($range) {
    my ($start, $end) = @$range;
    return { num => $end - $start + 1, build => sub ($index) { _chr($start + $index) } };
}

sub _chr ($code_point) {
    no warnings qw(surrogate nonchar non_unicode);
    return chr $code_point;
}

# Characters belonging to a sorted list of ranges of code points
sub ranges_to_arbitrary ($ranges) {
    my @from;
    my $total = 0;

    for my $range (@$ranges) {
        push @from, $total;
        $total += $range->[1] - $range->[0] + 1;
    }

    return nat($total - 1)->map(
        index_to_mapped_constant_mapper_for(map { _range_to_entry($_) } @$ranges),
        sub ($value) {
            assert_unmappable(is_string($value) && length $value == 1);
            my $code_point = ord $value;
            my ($min, $max) = (0, scalar @$ranges);

            while ($max - $min > 1) {
                my $mid = ($min + $max) >> 1;

                if ($code_point < $ranges->[$mid][0]) {
                    $max = $mid;
                } else {
                    $min = $mid;
                }
            }

            my $range = $ranges->[$min];
            assert_unmappable($range->[0] <= $code_point && $code_point <= $range->[1]);

            return $from[$min] + $code_point - $range->[0];
        },
    );
}

my %ALPHABETS = (
    full  => [ [ 0, 0xd7ff ], [ 0xe000, 0x10ffff ] ],
    ascii => [ [ 0, 0x7f ] ],
);

my %registered_units;

# $type: grapheme, composite or binary - $alphabet: full or ascii
sub string_unit ($type, $alphabet) {
    return $registered_units{"$type:$alphabet"} //= do {
        my $alphabet_ranges = $ALPHABETS{$alphabet};
        my $ranges          =
            $type eq 'binary'
            ? $alphabet_ranges
            : _intersect_ranges($alphabet_ranges, autonomous_grapheme_ranges());

        if ($type eq 'grapheme') {
            my @entries = map { _range_to_entry($_) } @$ranges;

            for my $range (
                @{
                    _intersect_ranges(
                        $alphabet_ranges,
                        autonomous_decomposable_grapheme_ranges()
                    )
                }
            ) {
                my $start = $range->[0];

                push @entries, {
                    num   => $range->[1] - $start + 1,
                    build => sub ($index) { Unicode::Normalize::NFD(_chr($start + $index)) },
                };
            }

            map_to_constant(@entries);
        } else {
            ranges_to_arbitrary($ranges);
        }
    };
}

my %UNITS = (
    'grapheme'           => [ 'grapheme', 'full' ],
    'grapheme-composite' => [ 'composite', 'full' ],
    'grapheme-ascii'     => [ 'grapheme', 'ascii' ],
    'binary'             => [ 'binary', 'full' ],
    'binary-ascii'       => [ 'binary', 'ascii' ],
);

sub string (@args) {
    my $c        = parse_options('fc->string', [ qw(unit min_length max_length size) ], \@args);
    my $unit     = delete $c->{unit} // 'grapheme-ascii';
    my $char_arb =
        is_arbitrary($unit) ? $unit
        : $UNITS{$unit} ? string_unit(@{ $UNITS{$unit} })
        : fail("fc->string received an unknown unit '$unit'");

    my $min_length = $c->{min_length} // 0;
    my $max_length = $c->{max_length} // MAX_LENGTH_UPPER_BOUND;

    return array_with_slices($char_arb, _slices_for_string($char_arb, $min_length, $max_length), $c)
        ->map(
            sub ($tab) { join '', @$tab },
            sub ($value) {
                assert_unmappable(is_string($value));
                my $tokens = tokenize_string($char_arb, $value, $min_length, $max_length);
                assert_unmappable(defined $tokens);
                return $tokens;
            },
        );
}

my @BASE64       = ('A' .. 'Z', 'a' .. 'z', (map { "$_" } 0 .. 9), '+', '/');
my %BASE64_INDEX = map { $BASE64[$_] => $_ } 0 .. $#BASE64;

sub base64_string (@args) {
    my $c          = parse_options('fc->base64_string', [ qw(min_length max_length size) ], \@args);
    my $min_length = ($c->{min_length} // 0) + 3;

    $min_length -= $min_length % 4;
    my $max_length = $c->{max_length} // MAX_LENGTH_UPPER_BOUND;
    $max_length -= $max_length % 4;

    my $size = !defined $c->{max_length} && !defined $c->{size} ? '=' : $c->{size};
    fail('fc->base64_string: minimal length should be inferior or equal to maximal length')
        if $min_length > $max_length;

    my $char_arb = integer(min => 0, max => 63)->map(
        sub ($v) { $BASE64[$v] },
        sub ($s) {
            assert_unmappable(is_string($s) && exists $BASE64_INDEX{$s});
            $BASE64_INDEX{$s};
        },
    );

    my @slices = grep {
        my $slice = $_;
        !grep { !$char_arb->can_shrink_without_context($_) } @$slice;
    } map { [ split //, $_ ] } @dangerous_strings;

    return array_with_slices(
        $char_arb,
        \@slices,
        min_length => $min_length,
        max_length => $max_length,
        size       => $size
    )
        ->map(
            sub ($tab) { join '', @$tab },
            sub ($value) {
                assert_unmappable(is_string($value));
                [ split //, $value ];
            }
        )
        ->map(
            sub ($s) {
                my $rest = length($s) % 4;
                return $rest == 0 ? $s : $rest == 3 ? "$s=" : $rest == 2 ? "$s==" : substr $s, 1;
            },
            sub ($value) {
                assert_unmappable(is_string($value) && length($value) % 4 == 0);
                assert_unmappable($value =~ /\A([^=]*)={0,2}\z/s);
                return $1;
            },
        );
}

1;
