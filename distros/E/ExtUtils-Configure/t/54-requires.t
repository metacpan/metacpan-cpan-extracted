use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

my $prefix = Fixture::dist();
my $b = Fixture::installed_record($prefix, 'Bee::Lib', headers => ['b.h'], requires => { 'Cee::Lib' => '0.5', 'Dee::Lib' => 0 });
my $c = Fixture::installed_record($prefix, 'Cee::Lib', headers => ['c.h'], requires => { 'Dee::Lib' => 0 }, libs => '-lcee');
my $d = Fixture::installed_record($prefix, 'Dee::Lib', headers => ['d.h'], libs => '-ldee -lcee');
my $dir = Fixture::dist('lib/Aye/Lib.pm' => Fixture::module('Aye::Lib', '0.01'));

sub args {
    my (@more) = @_;
    local @INC = ($prefix, @INC);
    return Fixture::in_dir($dir, sub {
        return Fixture::as_new_makemaker(sub { ExtUtils::Configure::arguments(NAME => 'Aye::Lib', @more) });
    });
}

{
    my $args = args(uses => { 'Bee::Lib' => '1.00' });
    is($args->{INC}, "-I$b -I$c -I$d", "A uses B, B's record requires C and D, C requires D: each directory once");
    is_deeply($args->{LIBS}, ['-lcee -ldee'], 'and each library once');
    is_deeply([ sort keys %{ $args->{CONFIGURE_REQUIRES} } ], [ 'Bee::Lib', 'ExtUtils::Configure', 'ExtUtils::MakeMaker' ],
        'CONFIGURE_REQUIRES gains the provider that was named and not the ones it requires');
    is($args->{CONFIGURE_REQUIRES}{'Bee::Lib'}, '1.00', 'at its floor');
    is($args->{PREREQ_PM}{'Bee::Lib'}, '1.00', 'and PREREQ_PM gains it too');
}

{
    my $args = args(uses => { 'Bee::Lib' => 0, 'Dee::Lib' => 0 }, PREREQ_PM => { 'Bee::Lib' => '0.5', 'Other' => 1 });
    is($args->{INC}, "-I$b -I$d -I$c", 'a provider named and also required is taken once, where it was named');
    is($args->{PREREQ_PM}{'Bee::Lib'}, '0.5', 'a higher floor the file wrote in PREREQ_PM is kept');
    is($args->{PREREQ_PM}{'Other'}, 1, 'with the rest of it');
}

{
    my $args = args(uses => { 'Bee::Lib' => '1.00' },
        CONFIGURE_REQUIRES => { 'Bee::Lib' => '1.50', 'Some::Tool' => '2' });
    is($args->{CONFIGURE_REQUIRES}{'Bee::Lib'}, '1.50', 'a higher floor the file wrote in CONFIGURE_REQUIRES is kept');
    is($args->{CONFIGURE_REQUIRES}{'Some::Tool'}, '2', 'with the rest of it');
}

{
    my $args = args(uses => [ { name => 'Dee::Lib', version => '0.9', runtime => 0 } ]);
    ok(!exists $args->{PREREQ_PM}{'Dee::Lib'}, 'runtime 0 keeps a provider out of PREREQ_PM');
    is($args->{CONFIGURE_REQUIRES}{'Dee::Lib'}, '0.9', 'and it is still needed to configure');
}

{
    my $provider = Fixture::dist('lib/Aye/Lib.pm' => Fixture::module('Aye::Lib', '0.01'), 'include/a.h' => "\n");
    local @INC = ($prefix, @INC);
    Fixture::in_dir($provider, sub {
        ExtUtils::Configure::arguments(NAME => 'Aye::Lib', VERSION_FROM => 'lib/Aye/Lib.pm', provides => ['include/a.h'],
            uses => [ { name => 'Bee::Lib', version => '1.00' }, { name => 'Dee::Lib', private => 1 } ]);
    });
    like(Fixture::read_file("$provider/Install/Configure.txt"), qr/^requires Bee::Lib 1\.00$/m,
        "a provider's record lists what it uses");
    unlike(Fixture::read_file("$provider/Install/Configure.txt"), qr/Dee::Lib|Cee::Lib/,
        'and not what is private, nor what those require in turn');
}

done_testing;
