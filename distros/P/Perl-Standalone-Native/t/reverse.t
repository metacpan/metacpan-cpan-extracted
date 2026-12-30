use v5.24;
use warnings;
use Test::More;
use Perl::Standalone::Native;
use lib 't/lib';

my $target = eval { Perl::Standalone::Native::target() };
if (!$target) {
    die $@ if $ENV{PSN_REQUIRE_BRIDGE};
    plan skip_all => $@;
}

my $lib = Perl::Standalone::Native->load('My::App::Images');
my $reverse = $lib->function('reverse');
is $reverse->('hello'), 'olleh', "call reverse on $target";

for my $prefix (qw(My/App/Images Perl/Standalone/Native/Bridge)) {
    is_deeply [grep { m{^\Q$prefix\E/} } keys %INC], ["$prefix/$target.pm"], "only $target from $prefix";
}
done_testing;
