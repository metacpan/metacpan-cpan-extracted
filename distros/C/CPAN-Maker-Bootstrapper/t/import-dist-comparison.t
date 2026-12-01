#!/usr/bin/env perl
use strict;
use warnings;
use CPAN::Maker::Bootstrapper::Role::DistImporter;
use File::Spec;
use File::Temp qw(tempdir);
use Role::Tiny;
use Test::More;

{
  package Local::Comparison;
  Role::Tiny->apply_roles_to_package(__PACKAGE__, 'CPAN::Maker::Bootstrapper::Role::DistImporter');
}

my $obj = bless {}, 'Local::Comparison';
my $dir = tempdir(CLEANUP => 1);
my $plan = { dependency_files => {
  requires => { 'Foo::Old' => '1', 'Foo::Version' => '2' },
  'test-requires' => {}, recommends => {}, suggests => {},
} };
for my $file (qw(requires test-requires recommends suggests)) {
  open my $fh, '>', File::Spec->catfile($dir, $file) or die $!;
  if ($file eq 'requires') {
    print {$fh} "Foo::New 0\nFoo::Version 3\n";
  }
  close $fh or die $!;
}
my $output = $obj->_compare_distribution_dependencies($plan, $dir);
like $output, qr/\+ Foo::New 0/, 'added CMB dependency';
like $output, qr/- Foo::Old 1/, 'CPAN only dependency';
like $output, qr/~ Foo::Version: CPAN 2; CMB 3/, 'version mismatch';
like $output, qr/No discrepancies/, 'empty generated and declared manifests match';
unlink File::Spec->catfile($dir, 'suggests');
$output = $obj->_compare_distribution_dependencies($plan, $dir);
like $output, qr/INCOMPLETE: missing generated manifest: suggests/, 'missing file is not empty manifest';
like $output, qr/Comparison incomplete/, 'reports incomplete comparison';
open my $fh, '>', File::Spec->catfile($dir, 'suggests') or die $!;
print {$fh} "?bad-entry 1\n";
close $fh;
$output = $obj->_compare_distribution_dependencies($plan, $dir);
like $output, qr/INCOMPLETE: unrecognized dependency entry/, 'invalid format not treated as missing dependency';

done_testing;
