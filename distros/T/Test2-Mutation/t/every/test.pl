use v5.38;
use Test2::V0;
use Every;

# Far from complete, on purpose: some of the mutants have to survive
is Every::numbers(1, 2), '0,1,1,1,0,0', 'numbers';
is Every::strings('a', 'a'), '1,0,0,1,0,1', 'strings';
is Every::arithmetic(8, 2), 8 + 4 - 2 + 2 + 64, 'arithmetic';
is Every::assignments(2, 0), 6.25 % 7, 'assignments';
is Every::logic(1, 1, 0), 'some', 'logic';
is Every::logic(0, 0, 0), 'none', 'logic';
is Every::mixed(0, 1, 2), '2/2/0', 'mixed';
is Every::powers(3, 2), '-9,512,10,9,9', 'powers';
is Every::chains(0, 1, 2), '1,0,2,0,2,0,signs', 'chains';
is Every::chains(1, 1, 0), '1,0,1,1,1,0,and', 'chains';
is Every::chains(3, 0, 5), '3,0,3,3,3,0,signs', 'chains';
is Every::words(1, 1), 'x', 'words';
is Every::defaults(0, 5), '5,0,0', 'defaults';
is [map { Every::branches($_) } -1, 0, 50, 150], ['negative', 'zero', 'other', 'big'], 'branches';
is Every::loops(3), 3 + 3 + 6, 'loops';
is Every::prints(2, 0), '4 0 3 0 1', 'prints';
is Every::reads('a line'), 'a line', 'reads';
is Every::reads("one\ntwo"), "one\ntwo", 'reads';
is Every::names('abc'), 'short,long,0,1', 'names';
is Every::negated(1, 1), 0, 'negated';
is Every::negated(0, 1), 7, 'negated';
is Every::whole(-7, 2), '-5,-14,-3,-1,1,0', 'whole numbers';
ok !Every::ends_with_a_condition(1, 0), 'the last value';
is [map { $_->(3) } Every::closures(10)], [13, 16], 'closures';

done_testing;
