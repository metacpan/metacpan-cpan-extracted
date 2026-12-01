#!/usr/bin/env perl
use strict;
use warnings;
use CPAN::Maker::Bootstrapper::Role::DistImporter;
use Role::Tiny;
use Test::More;

{
  package Local::DistDeps;
  Role::Tiny->apply_roles_to_package(__PACKAGE__, 'CPAN::Maker::Bootstrapper::Role::DistImporter');
}

my $importer = bless {}, 'Local::DistDeps';
my $prerequisites = {
  runtime => {
    requires => { 'Foo::Bar' => '>= 1.0, != 1.3' },
    recommends => { 'Foo::Optional' => '2.0' },
    suggests => { 'Foo::Bonus' => '0' },
  },
  test => { requires => { 'Test::More' => '1.3' }, recommends => { 'Test::Deep' => '0' } },
  build => { requires => { 'ExtUtils::MakeMaker' => '7' } },
  configure => { requires => { 'JSON::PP' => '4' } },
};
my ($mapped, $warnings) = $importer->_map_distribution_prerequisites($prerequisites);
is $mapped->{requires}{'Foo::Bar'}, '>= 1.0, != 1.3', 'compound version preserved';
is $mapped->{recommends}{'Foo::Optional'}, '2.0', 'runtime recommends mapped';
is $mapped->{suggests}{'Foo::Bonus'}, '0', 'runtime suggests mapped';
is $mapped->{'test-requires'}{'Test::More'}, '1.3', 'test requires mapped';
is scalar @{$warnings}, 3, 'unmapped categories warned explicitly';
like join('\n', @{$warnings}), qr/build\.requires/, 'build phase recorded';
like join('\n', @{$warnings}), qr/configure\.requires/, 'configure phase recorded';
like join('\n', @{$warnings}), qr/test\.recommends/, 'test recommendations recorded';
is $prerequisites->{build}{requires}{'ExtUtils::MakeMaker'}, '7', 'original prerequisites preserved';
done_testing;
