use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure 0.01;

sub args {
    my (@more) = @_;
    return Fixture::as_new_makemaker(sub { ExtUtils::Configure::arguments(NAME => 'Some::Dist', @more) });
}

is(args()->{CONFIGURE_REQUIRES}{'ExtUtils::Configure'}, '0.01',
    'the version on the use line is the floor');
is(args()->{CONFIGURE_REQUIRES}{'ExtUtils::MakeMaker'}, '0', 'MakeMaker is asked for at 0');
is(args(XSMULTI => 1)->{CONFIGURE_REQUIRES}{'ExtUtils::MakeMaker'}, '7.12',
    'and at 7.12 where XSMULTI is set');

{
    my $got = args(CONFIGURE_REQUIRES => {
        'ExtUtils::Configure' => '0.05',
        'ExtUtils::MakeMaker' => '7.30',
        'Other::Thing'        => '1',
    }, XSMULTI => 1);
    is($got->{CONFIGURE_REQUIRES}{'ExtUtils::Configure'}, '0.05', 'a higher floor in the file wins');
    is($got->{CONFIGURE_REQUIRES}{'ExtUtils::MakeMaker'}, '7.30', 'for MakeMaker too');
    is($got->{CONFIGURE_REQUIRES}{'Other::Thing'}, '1', 'and what else the file asked for stays');
}

ok(!exists Fixture::as_new_makemaker(sub { ExtUtils::Configure::arguments(NAME => 'ExtUtils::Configure') })
        ->{CONFIGURE_REQUIRES}{'ExtUtils::Configure'},
    'the module does not ask for itself');

{
    local $ExtUtils::Configure::WANTED;
    is(args()->{CONFIGURE_REQUIRES}{'ExtUtils::Configure'}, '0', 'no version on the use line, 0');
}

ok(eval { ExtUtils::Configure->VERSION('0.01'); 1 }, 'VERSION still checks');
ok(!eval { ExtUtils::Configure->VERSION('999'); 1 }, 'and still refuses');
is(ExtUtils::Configure->VERSION, $ExtUtils::Configure::VERSION, 'and still answers');

done_testing;
