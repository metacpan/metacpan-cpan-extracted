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

# auto => 0 by default, so that the methods below do the creating
sub cache_for {
   my ($table, %args) = @_;
   return MojoX::Authentication::Model::SAML2::Db->new(
      @ttls, auto => 0, %args, wmdb => $wmdb, table => $table);
}

sub has_table {
   my ($table) = @_;
   return eval { $wmdb->db->select($table)->hash; 1 };
}

# query generation, engine taken from the wrapped object or explicit
my $cache = cache_for('logged_in');
like $cache->create_table_query,
   qr{\ACREATE \s+ TABLE \s+ "logged_in" \s+ \(}mxs,
   'query for the wrapped engine (SQLite)';
like $cache->create_table_query('postgresql'), qr{expire \s+ BIGINT}mxs,
   'Pg query uses BIGINT for expire';
like cache_for('main.dotted')->create_table_query,
   qr{\ACREATE \s+ TABLE \s+ "main"\."dotted" \s+ \(}mxs,
   'schema-qualified table name quoted part by part';
is $cache->create_table_query('mysql'), undef, 'unknown engine: undef';

# creation, twice to check IF NOT EXISTS, then a round trip with upsert
for my $table (qw< logged_in main.dotted >) {
   my $cache = cache_for($table);
   for my $round (1, 2) {
      eval { $cache->create_table_if_not_exists; 1 };
      is $@, '', "$table: create_table_if_not_exists round $round";
   }
   $cache->set({ v => 1 }, 'k', time() + 60);
   $cache->set({ v => 2 }, 'k', time() + 60);
   is_deeply $cache->get('k'), { v => 2 }, "$table: set twice, get last";
}

# explicit queries, with and without IF NOT EXISTS; column "extra" shows
# that the table comes from the explicit query
for my $query (
   'CREATE TABLE explicit1 '
      . '(k TEXT UNIQUE NOT NULL, created INTEGER, expire INTEGER, '
      . 'data TEXT, extra TEXT)',
   'create table if not exists explicit2 '
      . '(k TEXT UNIQUE NOT NULL, created INTEGER, expire INTEGER, '
      . 'data TEXT, extra TEXT)',
) {
   my ($table) = $query =~ m{(explicit\d)}mxs;
   my $cache = cache_for($table);
   for my $round (1, 2) {
      eval { $cache->create_table_if_not_exists($query); 1 };
      is $@, '', "$table: explicit query round $round";
   }
   $cache->set({ v => 3 }, 'k', time() + 60);
   is_deeply $cache->get('k'), { v => 3 }, "$table: round trip";
   ok eval { $wmdb->db->select($table, ['extra'])->hash; 1 },
      "$table: created by the explicit query";
}

eval { $cache->create_table_if_not_exists('DROP TABLE logged_in') };
like "$@", qr{unsupported table creation query},
   'query that does not create a table is refused';
ok has_table('logged_in'), 'table still there';

# automatic creation at construction time
ok !has_table('auto_off'), 'auto_off: not there before';
cache_for('auto_off');
ok !has_table('auto_off'), 'auto => 0: no table created';

ok !has_table('auto_default'), 'auto_default: not there before';
my $auto = MojoX::Authentication::Model::SAML2::Db->new(
   @ttls, wmdb => $wmdb, table => 'auto_default');
ok has_table('auto_default'), 'auto by default: table created';
$auto->set({ v => 4 }, 'k', time() + 60);
is_deeply $auto->get('k'), { v => 4 }, 'auto by default: round trip';
eval { MojoX::Authentication::Model::SAML2::Db->new(
   @ttls, wmdb => $wmdb, table => 'auto_default') };
is $@, '', 'auto by default: table already there is fine';

cache_for(auto_query => auto => 'CREATE TABLE auto_query '
   . '(k TEXT UNIQUE NOT NULL, created INTEGER, expire INTEGER, '
   . 'data TEXT, extra TEXT)');
ok eval { $wmdb->db->select(auto_query => ['extra'])->hash; 1 },
   'auto => query: table created by that query';

# an engine create_table_query does not know: no default query
{
   package My::SQLite;
   our @ISA = ('Mojo::SQLite');
}
my $odd = MojoX::MojoDbWrap->new(db_url => "sqlite:$path",
   wrappers => [
      { class => 'My::SQLite', create => sub { My::SQLite->new($_[1]) } },
   ]);
is ref($odd->mdb), 'My::SQLite', 'wrapper with an unknown engine';
eval { MojoX::Authentication::Model::SAML2::Db->new(
   @ttls, wmdb => $odd, table => 'odd') };
like "$@", qr{unsupported engine}, 'auto, unknown engine: exception';
eval { MojoX::Authentication::Model::SAML2::Db->new(
   @ttls, wmdb => $odd, table => 'odd', auto => 0) };
is $@, '', 'auto => 0, unknown engine: fine';

done_testing();
