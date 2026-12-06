use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

my $prefix = Fixture::dist();
my $one = Fixture::installed_record($prefix, 'One::Lib', version => '0.3', headers => [ 'one.h', 'two.h' ], requires => { 'Two::Lib' => '0.1' });
my $two = Fixture::installed_record($prefix, 'Two::Lib', version => '0.2', headers => ['base.h'], libs => '-lz');
my $spaced = Fixture::dist();
mkdir "$spaced/has space" or die $!;
my $three = Fixture::installed_record("$spaced/has space", 'Three::Lib', headers => ['three.h']);

local @INC = ($prefix, "$spaced/has space");

my $found = ExtUtils::Configure->provider('One::Lib');
is_deeply(
    { map { $_ => $found->{$_} } qw(name version dir headers requires link libs from) },
    { name => 'One::Lib', version => '0.3', dir => $one, headers => [ 'one.h', 'two.h' ],
      requires => { 'Two::Lib' => '0.1' }, link => 0, libs => '', from => 'record' },
    'provider gives the name, version, directory, headers, dependencies, link, libs and where it was read');

my %flags = ExtUtils::Configure->flags('One::Lib');
is($flags{INC}, "-I$one -I$two", 'flags gives the directories of a provider and of what it requires');
is($flags{LIBS}, '-lz', 'and the libs');
ok(!exists $flags{LDFROM}, 'and no LDFROM where nothing is linked against');
is_deeply($flags{link}, [], 'and an empty list of libraries to link');

%flags = ExtUtils::Configure->flags('Two::Lib', 'One::Lib', 'Three::Lib');
is($flags{INC}, qq{-I$two -I$one -I"$three"}, 'for several, in the order named, each once, and quoted where a directory holds a space');

done_testing;
