# perl -MDevel::Pinpoint eg/order.pl
use v5.38;

my $user  = { name => 'Kay' };
my $order = { price => 1200, count => '3 pieces' };

say "Hello $user->{name}, your plan is $user->{plan}.";
my $total = $order->{price} * $order->{count};
say 'Ship to ', $user->{address}->city;
