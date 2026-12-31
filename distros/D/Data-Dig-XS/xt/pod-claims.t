use strict;
use warnings;

# What the POD says of cases no real code should depend on, so a failure here
# should never block an install

use Test::More tests => 1;

use FindBin ();

use Data::Dig::XS;

use lib "$FindBin::Bin/../t/lib";
use Local::Item;

my @function_names = qw(dig dig_m);

subtest 'a method that leaves by last or next' => sub {
    # In TRIVIA
    my @cases = (
        { steps => [qw(leave_by_last)],        expected_error => 'Label not found for "last ITEM"' },
        { steps => [qw(leave_by_last itself)], expected_error => 'Label not found for "last ITEM"' },
        { steps => [qw(itself leave_by_next)], expected_error => 'Label not found for "next ITEM"' },
    );

    plan tests => @function_names * @cases;

    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        for my $case (@cases) {
            my $steps = $case->{steps};

            my $error = eval {
                ITEM: for my $only_once (1)
                {
                    $function->( Local::Item->new, @$steps );
                }
                1;
            } ? 'left the loop' : $@;

            like( $error, qr/\A \Q$case->{expected_error}\E/x, "$function_name(\$item, qw(@$steps)) dies" );
        }
    }
};
