use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $provider = Fixture::provider_dist();
my $consumer = Fixture::consumer_dist();

my $old = Fixture::dist(
    'Prov/Thing.pm'                 => Fixture::module('Prov::Thing', '0.04'),
    'Prov/Thing/Install/prov_abi.h' => Fixture::read_file("$provider/include/prov_abi.h"),
);
Fixture::write_file("$old/Prov/Thing/Install/Files.pm",
    Fixture::files_pm('Prov::Thing', inc => "-I. -Iinclude -I$provider/gone/include"));

{
    local @INC = ($old, @INC);
    Fixture::configure($consumer,
        NAME         => 'Cons::Thing',
        VERSION_FROM => 'lib/Cons/Thing.pm',
        uses         => [ { name => 'Prov::Thing', version => '0.04', header => 'prov_abi.h' } ],
    );
    is(ExtUtils::Configure->answer('Prov::Thing')->{from}, 'files', 'the provider is found through its Files.pm');
}
my ($inc) = Fixture::macro(Fixture::read_file("$consumer/Makefile"), 'INC');
is($inc, "-I$old/Prov/Thing/Install", "the consumer's INC is the directory the Files.pm is in, and none of what it recorded");

my ($exit, $said) = Fixture::make($consumer);
is($exit, 0, 'the consumer builds against a provider installed with only a Files.pm') or diag $said;

Fixture::configure($provider, NAME => 'Prov::Thing', VERSION_FROM => 'lib/Prov/Thing.pm', INC => '-Iinclude');
($exit, $said) = Fixture::make($provider);
is($exit, 0, 'the provider itself builds, to be loaded') or diag $said;
my $ran = Fixture::in_dir($consumer, sub {
    return scalar `"$^X" -Mblib "-Mblib=$provider/blib" -MProv::Thing -MCons::Thing -e "print Cons::Thing::through(Prov::Thing::_abi_ptr())" 2>&1`;
});
is($ran, '42', 'and its XS calls through the table');

done_testing;
