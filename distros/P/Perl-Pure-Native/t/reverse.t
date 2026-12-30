use v5.24;
use warnings;
use Test::More;
use Perl::Pure::Native;
use lib 't/lib';

my $target = eval { Perl::Pure::Native::target() };
if (!$target) {
    die $@ if $ENV{PPN_REQUIRE_BRIDGE};
    plan skip_all => $@;
}

require My::App::Images;
my $lib = Perl::Pure::Native->load(My::App::Images::images());
my $reverse = $lib->function('reverse');
is $reverse->('hello'), 'olleh', "call reverse on $target";

done_testing;
