use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

my (@girls) = Acme::PrettyCure->girls('Healingood');
my $asumi = pop @girls;
is $asumi->apparent_age, 20,    'アスミ looks 20 years old';
is $asumi->age,          undef, 'but was born just now';
ok !$_->can('apparent_age'), $_->human_name . ' looks her age' for @girls;

done_testing;
