use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Provider ();

my $prefix = Fixture::dist(
    'Old/Thing.pm'                => Fixture::module('Old::Thing', '0.44'),
    'Old/Thing/Install/old_abi.h' => "\n",
    'Old/Thing/Install/second.h'  => "\n",
    'real/include/x.h'            => "\n",
);
Fixture::write_file("$prefix/Old/Thing/Install/Files.pm", Fixture::files_pm('Old::Thing',
    inc  => qq{-I. -Iinclude -I/no/such/dir/euc -I$prefix/real/include -I"$prefix/real/include" -I$prefix/Old/Thing/Install},
    deps => [ 'Dep::One', 'Dep::Two' ],
));

my $found = ExtUtils::Configure::Provider::find('Old::Thing', inc => [$prefix], no_sibling => 1);
ok($found, 'a provider with only a Files.pm is found');
is($found->{from}, 'files', 'and said to be from one');
is($found->{dir}, "$prefix/Old/Thing/Install", "its directory is the file's own");
is_deeply($found->{dirs}, [ "$prefix/Old/Thing/Install", "$prefix/real/include" ],
    'of its -I flags the one that is absolute and exists is kept, once, and -I. and -Iinclude and the one that is not there are dropped');
is($found->{version}, '0.44', "the version is the module's");
is_deeply($found->{headers}, [ 'old_abi.h', 'second.h' ], 'the headers are the .h files beside it');
is_deeply($found->{requires}, { 'Dep::One' => 0, 'Dep::Two' => 0 }, 'its dependencies');
is($found->{link}, 0, 'with no libs it is not linked against');
is($found->{libs}, '', 'and has none');

my $linked = Fixture::dist('Lib/Thing.pm' => Fixture::module('Lib::Thing', '1'));
Fixture::write_file("$linked/Lib/Thing/Install/Files.pm", Fixture::files_pm('Lib::Thing', libs => '-lz'));
my $lib = ExtUtils::Configure::Provider::find('Lib::Thing', inc => [$linked], no_sibling => 1);
is($lib->{libs}, '-lz', 'libs are read');
is($lib->{link}, 1, 'and a provider with libs is one a consumer links against');

my $older = Fixture::dist('Var/Thing.pm' => Fixture::module('Var::Thing', '2'));
Fixture::write_file("$older/Var/Thing/Install/Files.pm",
    "package Var::Thing::Install::Files;\n\@deps = ('Dep::Three');\n\$inc = '-I$prefix/real/include';\n\$libs = '-lm';\n1;\n");
my $var = ExtUtils::Configure::Provider::find('Var::Thing', inc => [$older], no_sibling => 1);
is_deeply($var->{requires}, { 'Dep::Three' => 0 }, 'a Files.pm with no deps sub is read from its @deps');
is_deeply($var->{dirs}, [ "$older/Var/Thing/Install", "$prefix/real/include" ], 'and its $inc');
is($var->{libs}, '-lm', 'and its $libs');

is(ExtUtils::Configure::Provider::find('Not::There', inc => [ $prefix, $linked ], no_sibling => 1), undef,
    'a provider that is nowhere is not found');

done_testing;
