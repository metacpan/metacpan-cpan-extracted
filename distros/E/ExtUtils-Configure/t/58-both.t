use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Provider ();

my $prefix = Fixture::dist();
my $dir = Fixture::installed_record($prefix, 'Both::Thing', version => '0.09', headers => ['both.h'], requires => { 'New::Dep' => 1 });
Fixture::write_file("$dir/Files.pm", Fixture::files_pm('Both::Thing', deps => ['Old::Dep'], libs => '-lold'));

my $found = ExtUtils::Configure::Provider::find('Both::Thing', inc => [$prefix], no_sibling => 1);
is($found->{from}, 'record', 'a directory that holds a record and an older Files.pm: the record is the one read');
is_deeply($found->{requires}, { 'New::Dep' => 1 }, "its dependencies are the record's");
is($found->{libs}, '', "and its libs are the record's");

my $later = Fixture::dist();
Fixture::write_file("$later/Both/Thing.pm", Fixture::module('Both::Thing', '0.01'));
Fixture::write_file("$later/Both/Thing/Install/Files.pm", Fixture::files_pm('Both::Thing', deps => ['Old::Dep']));
$found = ExtUtils::Configure::Provider::find('Both::Thing', inc => [ $later, $prefix ], no_sibling => 1);
is($found->{from}, 'record', 'a record anywhere on @INC is read before a Files.pm anywhere on it');
is($found->{dir}, $dir, 'so the directory is the one the record is in');

done_testing;
