use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

plan skip_all => "an exporting provider and its consumer have not been built on $^O yet"
    if $^O =~ /\A(?:MSWin32|cygwin|msys|android)\z/;
Fixture::compiler_or_skip();

my $prefix = Fixture::dist();
my @site   = ("$prefix/lib/perl5/$Config{archname}", "$prefix/lib/perl5");

my $provider = Fixture::dist(
    'lib/Expo/Thing.pm' => "package Expo::Thing;\nuse strict;\nuse warnings;\nour \$VERSION = '0.02';\n"
        . "require DynaLoader;\nour \@ISA = ('DynaLoader');\nsub dl_load_flags { 0x01 }\n"
        . "__PACKAGE__->bootstrap(\$VERSION);\n1;\n",
    'Thing.xs' => "#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n#include \"expo.h\"\n\n"
        . "int expo_named(void) { return 42; }\n\n"
        . "MODULE = Expo::Thing  PACKAGE = Expo::Thing\n\nint\nown()\n    CODE:\n        RETVAL = expo_named();\n    OUTPUT:\n        RETVAL\n",
    'include/expo.h' => "#ifndef EXPO_H\n#define EXPO_H\nint expo_named(void);\n#endif\n",
    'MANIFEST'       => "MANIFEST\n",
    'Makefile.PL'    => "1;\n",
);
my $consumer = Fixture::dist(
    'lib/Uses/Expo.pm' => "package Uses::Expo;\nuse strict;\nuse warnings;\nour \$VERSION = '0.01';\n"
        . "use Expo::Thing ();\nrequire XSLoader;\nXSLoader::load('Uses::Expo', \$VERSION);\n1;\n",
    'Expo.xs' => "#include \"EXTERN.h\"\n#include \"perl.h\"\n#include \"XSUB.h\"\n#include \"expo.h\"\n\n"
        . "MODULE = Uses::Expo  PACKAGE = Uses::Expo\n\nint\nnamed()\n    CODE:\n        RETVAL = expo_named();\n    OUTPUT:\n        RETVAL\n",
    'MANIFEST'    => "MANIFEST\n",
    'Makefile.PL' => "1;\n",
);

Fixture::configure($provider,
    NAME         => 'Expo::Thing',
    VERSION_FROM => 'lib/Expo/Thing.pm',
    INC          => '-Iinclude',
    exports      => 'all',
    provides     => ['include/expo.h'],
);
my ($exit, $said) = Fixture::make($provider);
is($exit, 0, 'a provider that exports builds') or diag $said;
ok(Fixture::install($provider, $prefix), 'what it built is copied into an empty prefix, as an install would put it');
like(Fixture::read_file("$site[0]/Expo/Thing/Install/Configure.txt"), qr/^link 1$/m, 'its installed record says a consumer links');

{
    local @INC = (@site, @INC);
    Fixture::configure($consumer,
        NAME         => 'Uses::Expo',
        VERSION_FROM => 'lib/Uses/Expo.pm',
        uses         => [ { name => 'Expo::Thing', version => '0.02', header => 'expo.h' } ],
    );
}
my $makefile = Fixture::read_file("$consumer/Makefile");
if ($ExtUtils::Configure::Provider::GNU_LD{$^O}) {
    like($makefile, qr/--allow-shlib-undefined/, 'under GNU ld the consumer is given --allow-shlib-undefined');
}
else {
    unlike($makefile, qr/--allow-shlib-undefined/, "on $^O the consumer's link line gains nothing");
}

($exit, $said) = Fixture::make($consumer);
is($exit, 0, 'the consumer builds against it') or diag $said;

my $ran = Fixture::in_dir($consumer, sub {
    return scalar `"$^X" -Mblib "-I$site[1]" -MUses::Expo -e "print Uses::Expo::named()" 2>&1`;
});
is($ran, '42', "and calls the provider's function by name when it is loaded");

done_testing;
