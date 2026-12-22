use v5.24;
use warnings;
use Test::More;
use File::Temp qw< tempdir >;
use FindBin qw< $Bin >;
use lib "$Bin/lib";

# Expiration in the SAML2 caches: a loose one (user_ttl since the last
# use, pushed forward by get) and a strict one (user_ttl_max since the
# last set, never moved). The clock is faked, so nothing waits.

my $has_db = eval {
   require Mojo::SQLite; require MojoX::MojoDbWrap;
   MojoX::MojoDbWrap->VERSION('0.100');   # upsert with "conflicting"
   1;
};

# fake clock for the caches, compiled after this; loaded modules above
# keep the real one
our $NOW = 1_000_000;
BEGIN { *CORE::GLOBAL::time = sub () { $main::NOW } }
require MojoX::Authentication::Model::SAML2::Hash;
require MojoX::Authentication::Model::SAML2::Db if $has_db;

my $T0 = $NOW;
sub at ($) { $NOW = $T0 + shift }

my %ttls = (user_ttl => 100, user_ttl_max => 400);

my $path = tempdir(CLEANUP => 1) . '/cache.sqlite';
my $wmdb = $has_db ? MojoX::MojoDbWrap->new(db_url => "sqlite:$path") : undef;
sub has_table {
   my ($table) = @_;
   return eval { $wmdb->db->select($table)->hash; 1 };
}

my %factory_for = (
   Hash => sub { MojoX::Authentication::Model::SAML2::Hash->new(@_) },
   $has_db ? (Db => sub {
      MojoX::Authentication::Model::SAML2::Db->new(
         wmdb => $wmdb, min_refresh_s => 10, @_);
   }) : (),
);

for my $type (sort keys %factory_for) {
   my $factory = $factory_for{$type};
   my $cache = $factory->(%ttls);

   at 0;
   $cache->set({ v => 1 }, 'slide');
   at 99;
   ok $cache->get('slide'), "$type: alive just before user_ttl";
   at 198;
   ok $cache->get('slide'), "$type: get pushed the loose expiration";
   at 298;
   ok !$cache->get('slide'), "$type: gone after user_ttl without use";

   at 0;
   $cache->set({ v => 2 }, 'strict');
   for my $t (map { 50 * $_ } 1 .. 7) {
      at $t;
      $cache->get('strict') or last;
   }
   at 399;
   ok $cache->get('strict'), "$type: used regularly, alive before max";
   at 400;
   ok !$cache->get('strict'), "$type: gone at user_ttl_max, used or not";

   at 0;
   $cache->set({ v => 3 }, 'again');
   at 300;
   $cache->set({ v => 4 }, 'again');   # e.g. a new login
   for my $t (350, 400, 450) {
      at $t;
      is_deeply $cache->get('again'), { v => 4 },
         "$type: set again restarts user_ttl_max (t+$t)";
   }

   at 0;
   $cache->set({ v => 5 }, 'short-used', $NOW + 10);
   $cache->set({ v => 6 }, 'short-unused', $NOW + 10);
   at 9;
   ok $cache->get('short-used'), "$type: explicit expiration, still alive";
   at 10;
   ok !$cache->get('short-unused'), "$type: explicit expiration honoured";

   at 0;
   $cache->set({ v => 7 }, 'wiped');
   $cache->wipe('wiped');
   ok !$cache->get('wiped'), "$type: wiped entry is gone";

   # validation of the lifetimes
   for my $case (
      [ 'user_ttl_max equal to user_ttl',
         user_ttl => 100, user_ttl_max => 100 ],
      [ 'user_ttl_max below user_ttl',
         user_ttl => 100, user_ttl_max => 50 ],
   ) {
      my ($label, @args) = $case->@*;
      ok !eval { $factory->(@args) }, "$type: $label is refused";
   }
   ok !eval { $factory->(user_ttl => 100) }, "$type: user_ttl_max required";
   ok !eval { $factory->(user_ttl_max => 100) }, "$type: user_ttl required";
}

SKIP: {
   skip 'MojoX::MojoDbWrap 0.100 and Mojo::SQLite needed', 6 unless $has_db;
   my $class = 'MojoX::Authentication::Model::SAML2::Db';

   for my $min (100, 150) {
      ok !eval { $class->new(wmdb => $wmdb, table => "bad$min",
         %ttls, min_refresh_s => $min) },
         "Db: user_ttl 100 with min_refresh_s $min is refused";
   }
   ok !has_table('bad100') && !has_table('bad150'),
      'Db: refused before creating the table';

   # get writes the new expiration only past min_refresh_s
   my $cache = $class->new(wmdb => $wmdb, table => 'refresh',
      %ttls, min_refresh_s => 10);
   my $expire = sub {
      $wmdb->db->select(refresh => ['expire'], { k => 'k' })->hash->{expire};
   };
   at 0;
   $cache->set({ v => 1 }, 'k');
   at 9;
   $cache->get('k');
   is $expire->(), $T0 + 100, 'Db: no write below min_refresh_s';
   at 10;
   $cache->get('k');
   is $expire->(), $T0 + 110, 'Db: write at min_refresh_s';

   # a logout (wipe) landing between the read and the refresh of get
   # must not be undone by the refresh
   at 0;
   $cache->set({ v => 2 }, 'race');
   at 50;
   {
      no warnings 'redefine';
      my $hash = \&Mojo::SQLite::Results::hash;
      local *Mojo::SQLite::Results::hash = sub {
         my $row = $hash->(@_);
         $_[0]->finish;   # SQLite: no delete while the select is open
         $wmdb->db->delete(refresh => { k => 'race' });
         return $row;
      };
      $cache->get('race');
   }
   ok !$wmdb->db->select(refresh => '*', { k => 'race' })->hash,
      'Db: refresh does not bring back a wiped row';
}

# the provider passes its lifetimes to the cache it creates, and a bad
# configuration fails when the provider is built
SKIP: {
   skip 'Net::SAML2 0.86 needed', 5
      unless eval { require Net::SAML2; Net::SAML2->VERSION(0.86); 1 };
   require TestSAML2;

   my $saml2 = TestSAML2->new(user_ttl => 200, user_ttl_max => 800);
   is $saml2->cache->user_ttl, 200, 'provider: user_ttl passed to cache';
   is $saml2->cache->user_ttl_max, 800,
      'provider: user_ttl_max passed to cache';

   $saml2 = TestSAML2->new(user_ttl => 200, user_ttl_max => 800,
      cache => { class => 'MojoX::Authentication::Model::SAML2::Hash',
                 args  => { user_ttl => 300 } });
   is $saml2->cache->user_ttl, 300, 'provider: cache args override';

   my $own = MojoX::Authentication::Model::SAML2::Hash->new(%ttls);
   $saml2 = TestSAML2->new(user_ttl => 200, user_ttl_max => 800,
      cache => $own);
   is $saml2->cache->user_ttl, 100, 'provider: ready-made cache kept as is';

   ok !eval { TestSAML2->new(user_ttl => 200, user_ttl_max => 100) },
      'provider: bad lifetimes refused at construction';
}

done_testing();
