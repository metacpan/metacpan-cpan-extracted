use strict;
use warnings;
use Test::More;
use Finance::Tax::Aruba::StayTax;

my $tax = Finance::Tax::Aruba::StayTax->new;

subtest 'a room for a night owes Afl. 5.37' => sub {
    is($tax->per_night, 5.37, 'the amount for a night');
    is($tax->tax(1), 5.37, 'one room night');
    is($tax->tax(7), 37.59, 'a week in one room, 7 x 5.37');
    is($tax->tax(0), 0, 'no nights, nothing owed');
};

subtest 'a timeshare owner owes by the stay' => sub {
    is($tax->timeshare_owner_tax('studio'), 17.9, 'a studio, USD 10');
    is($tax->timeshare_owner_tax('one_bedroom'), 26.85, 'a one-bedroom, USD 15');
    is($tax->timeshare_owner_tax('other', 2), 89.5, 'any other, USD 25, two stays');
    eval { $tax->timeshare_owner_tax('castle') };
    like($@, qr/Unknown timeshare accommodation: castle/, 'a kind that is not one');
};

subtest 'the amounts can be given' => sub {
    my $other = Finance::Tax::Aruba::StayTax->new(per_night => 8);
    is($other->tax(2), 16, 'by whoever knows different ones');
};

done_testing;
