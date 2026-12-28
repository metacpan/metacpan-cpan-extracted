use v5.36;
use Test2::V0;

use Test2::Tools::FastCheck::Size qw(get_depth_context_for max_generated_length_from_size);
use Test2::Tools::FastCheck::Util
    qw(INFINITY floor_log2 is_integer ordered_pairs parse_options same_value);

# What the arbitraries share

subtest numbers => sub {
    ok is_integer($_), "$_ is an integer" for 3, -3.0;
    ok !is_integer($_), "$_ is not" for 2.5, INFINITY, -INFINITY(), INFINITY / INFINITY, '3';
    is [ map { floor_log2($_) } 8, 7, 1, 0.5, 0.3 ], [ 3, 2, 0, -1, -2 ], 'floor_log2';

    my ($integer, $double) = (9007199254740991, unpack 'd', pack 'd', 9007199254740991);
    ok same_value($integer, $double), 'same_value: however perl stores the number';
    ok !same_value($integer, $integer - 1), 'same_value: another number';
};

subtest options => sub {
    is parse_options('test', [ qw(a b) ], [ a => undef, b => undef ]), {}, 'undef is no value';
    is parse_options('test', [ qw(a b) ], [ a => undef, b => undef ], { a => 1 }), { a => undef },
       'except where it means something';
    like dies { ordered_pairs('test', $_) },
         qr/^test expects a hash reference or an array reference of pairs/, 'not pairs'
            for [ 'a', 1, 'b' ], 'a';
};

subtest sizes => sub {
    my %expected = (xsmall => 12, small => 30, medium => 210, large => 2010, xlarge => 20010);
    is { map { $_ => max_generated_length_from_size($_, 10, 1_000_000, 0) } sort keys %expected },
       \%expected, 'the maximal length for each size';
};

subtest 'depth contexts' => sub {
    my $context = get_depth_context_for('tree');
    $context->{depth} = 3;
    is get_depth_context_for('tree'), { depth => 3 }, 'shared by the ones with the same name';
    is get_depth_context_for($_), { depth => 0 }, 'but not by the others' for 'list', undef;
};

done_testing;
