use strict;
use warnings;
use Test::More;
use Finance::Tax::Aruba::TouristLevy;

my $levy = Finance::Tax::Aruba::TouristLevy->new;

subtest 'the levy is 9.5% of what was paid' => sub {
    is($levy->rate, 0.095, 'the rate');
    is($levy->levy(100), 9.5, 'a room of 100 owes 9.50');
    is($levy->net(100), 90.5, 'and 90.50 is left');
    is($levy->levy(179), 17, 'the tax office example, Afl. 179 owes Afl. 17');
    is($levy->levy(0), 0, 'nothing paid, nothing owed');
};

subtest 'all inclusive counts for half, with a minimum per day' => sub {
    is($levy->all_inclusive_base(400, 20), 220, 'half of the price plus the charges');
    is($levy->all_inclusive_base(200, 0), 162, 'never under the minimum');
    is($levy->all_inclusive_levy(400, 20), 20.9, 'the levy over it');
    is($levy->all_inclusive_levy(200), 15.39, 'and over the minimum');
};

subtest 'a timeshare pays by the night' => sub {
    is($levy->timeshare_levy(studio => 1), 17, 'a studio');
    is($levy->timeshare_levy(one_bedroom => 2), 36.86, 'a one-bedroom for two nights');
    is($levy->timeshare_levy(other => 3), 63.78, 'any other for three');
    eval { $levy->timeshare_levy(castle => 1) };
    like($@, qr/Unknown timeshare accommodation: castle/, 'a kind that is not one');
};

subtest 'the rate can be given' => sub {
    my $other = Finance::Tax::Aruba::TouristLevy->new(rate => 0.1);
    is($other->levy(100), 10, 'by whoever knows a different one');
};

done_testing;
