use strictures 2;
use Test::More;
use Test::Pod;
use Test::Pod::Coverage;
use lib 'lib';

my $module = 'Net::Nostr::RelayStore::Postgres';
my $file = 'lib/Net/Nostr/RelayStore/Postgres.pm';
ok(-e $_, "$_ is shipped") for 'Makefile.PL', 'Changes', 'LICENSE', $file;
pod_file_ok($file);
pod_coverage_ok($module);
require Net::Nostr::RelayStore::Postgres;
require Net::Nostr::Relay;
ok(Net::Nostr::Relay->VERSION >= 1.004000, 'Relay includes transaction and cursor support');
open my $fh, '<', 'Changes' or die $!;
my $version = $module->VERSION;
like(scalar <$fh>, qr/\Q$version\E/, 'Changes tracks the module version');
done_testing;
