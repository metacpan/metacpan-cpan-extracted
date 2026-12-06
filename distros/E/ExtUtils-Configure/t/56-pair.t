use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $prefix   = Fixture::dist();
my $provider = Fixture::provider_dist();
my $consumer = Fixture::consumer_dist();
my @site     = ("$prefix/lib/perl5/$Config{archname}", "$prefix/lib/perl5");

Fixture::configure($provider,
    NAME         => 'Prov::Thing',
    VERSION_FROM => 'lib/Prov/Thing.pm',
    INC          => '-Iinclude',
    provides     => ['include/prov_abi.h'],
);
my ($exit, $said) = Fixture::make($provider);
is($exit, 0, 'the provider builds') or diag $said;
ok(Fixture::install($provider, $prefix), 'what it built is copied into an empty prefix, as an install would put it');

my $installed = "$site[0]/Prov/Thing/Install";
ok(-f "$installed/prov_abi.h", 'its header is installed under Prov/Thing/Install/');
ok(-f "$installed/Configure.txt", 'with its record');
ok(!-e "$installed/Files.pm", 'and no Files.pm');
unlike(Fixture::read_file("$installed/Configure.txt"), qr/\Q$provider\E|\Q$prefix\E/, 'and the record holds no path of the build or of the install');

{
    local @INC = (@site, @INC);
    Fixture::configure($consumer,
        NAME         => 'Cons::Thing',
        VERSION_FROM => 'lib/Cons/Thing.pm',
        uses         => [ { name => 'Prov::Thing', version => '0.05', header => 'prov_abi.h' } ],
    );
}
my $makefile = Fixture::read_file("$consumer/Makefile");
my ($inc) = Fixture::macro($makefile, 'INC');
is($inc, "-I$installed", "the consumer's INC is the installed directory");
unlike($makefile, qr/\Q$provider\E/, "and nothing of the provider's build tree is in its Makefile");
SKIP: {
    my $meta = Fixture::mymeta($consumer);
    skip "MakeMaker $ExtUtils::MakeMaker::VERSION writes no MYMETA.json", 1 unless defined $meta;
    like($meta, qr/"Prov::Thing"\s*:\s*"0\.05"/, 'MYMETA asks for the provider');
}

($exit, $said) = Fixture::make($consumer);
is($exit, 0, 'the consumer builds against it') or diag $said;

my $ran = Fixture::in_dir($consumer, sub {
    return scalar `"$^X" -Mblib "-I$site[1]" -MProv::Thing -MCons::Thing -e "print Cons::Thing::through(Prov::Thing::_abi_ptr())" 2>&1`;
});
is($ran, '42', "and its XS calls a function through the provider's table");

{
    local @INC = (@site, @INC);
    my $found = ExtUtils::Configure->provider('Prov::Thing', no_sibling => 1);
    is($found->{dir}, $installed, 'provider gives the installed directory');
    is($found->{version}, '0.05', 'the version');
    is_deeply($found->{headers}, ['prov_abi.h'], 'the headers');
    is($found->{from}, 'record', 'and where it was read from');
    my %flags = Fixture::in_dir($consumer, sub { return ExtUtils::Configure->flags('Prov::Thing') });
    is($flags{INC}, "-I$installed", 'flags gives the INC a consumer would be given');
    is($flags{LIBS}, '', 'and no libs for a provider that hands over a table');
    ok(!exists $flags{LDFROM}, 'and no LDFROM');
}

is(ExtUtils::Configure->provider('Nobody::Has::This'), undef, 'provider gives nothing for one that is not found');
ok(!eval { ExtUtils::Configure->flags('Nobody::Has::This'); 1 }, 'and flags dies');
like($@, qr/needs Nobody::Has::This installed/, 'naming it');

done_testing;
