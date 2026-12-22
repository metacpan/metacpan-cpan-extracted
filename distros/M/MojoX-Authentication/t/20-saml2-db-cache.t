use v5.24;
use warnings;
use Test::More;
use File::Temp qw< tempdir >;

for my $module (qw< MojoX::MojoDbWrap Mojo::SQLite >) {
   eval "require $module; 1" or plan skip_all => "$module not available";
}

# SAML2::Db::set relies on upsert with "conflicting", available since 0.100
plan skip_all => 'MojoX::MojoDbWrap 0.100 or later needed'
   unless eval { MojoX::MojoDbWrap->VERSION('0.100'); 1 };

use MojoX::Authentication::Model::SAML2::Db;

# the caches need the lifetimes from their caller (SAML2.pm passes its own)
my @ttls = (user_ttl => 3600, user_ttl_max => 4 * 3600);

my $path = tempdir(CLEANUP => 1) . '/cache.sqlite';
my $wmdb = MojoX::MojoDbWrap->new(db_url => "sqlite:$path");
my $cache =
   MojoX::Authentication::Model::SAML2::Db->new(@ttls, wmdb => $wmdb);

my $got = eval { $cache->get('missing') };
is $@, '', 'get on a missing key does not die';
is $got, undef, 'get on a missing key returns nothing';

$cache->set({ foo => 'bar' }, 'present', time() + 60);
$got = eval { $cache->get('present') };
is $@, '', 'get on a present key does not die';
is_deeply $got, { foo => 'bar' }, 'get on a present key returns the data';

done_testing();
