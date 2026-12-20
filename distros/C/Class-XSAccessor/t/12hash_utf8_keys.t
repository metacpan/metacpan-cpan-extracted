use strict;
use warnings;

use Test::More tests => 34;
use Class::XSAccessor ();

my $wide_key      = "\x{2603}";          # SNOWMAN
my $emoji_key     = "\x{1F600}";         # GRINNING FACE
my $latin1_key    = "\xE9";              # e-acute in Latin-1 (bytes)
my $upgraded_key  = "\xE9";
utf8::upgrade($upgraded_key);            # e-acute upgraded to UTF-8 (same logical key)
my $utf8_bytes    = "\xC3\xA9";          # raw UTF-8 bytes of e-acute (different key in Perl)
my $nul_utf8_key  = "a\0\x{2603}";
my $empty_key     = "";

{
  package UTF8HashTest;
  Class::XSAccessor->import(
    class        => 'UTF8HashTest',
    constructor  => 'new',
    getters      => {
      get_wide     => $wide_key,
      get_emoji    => $emoji_key,
      get_latin1   => $latin1_key,
      get_upgraded => $upgraded_key,
      get_bytes    => $utf8_bytes,
      get_nul_utf8 => $nul_utf8_key,
      get_empty    => $empty_key,
    },
    setters      => {
      set_wide     => $wide_key,
      set_emoji    => $emoji_key,
      set_latin1   => $latin1_key,
      set_upgraded => $upgraded_key,
      set_bytes    => $utf8_bytes,
      set_nul_utf8 => $nul_utf8_key,
      set_empty    => $empty_key,
    },
    accessors    => {
      acc_wide     => $wide_key,
      acc_upgraded => $upgraded_key,
    },
    defined_predicates => {
      def_wide     => $wide_key,
      def_upgraded => $upgraded_key,
    },
    exists_predicates => {
      ex_wide      => $wide_key,
      ex_upgraded  => $upgraded_key,
    },
    lvalue_accessors => {
      lv_wide      => $wide_key,
      lv_empty     => $empty_key,
    },
  );
}

# 1. Empty string key
{
  my $obj = UTF8HashTest->new($empty_key => 'empty_init');
  is($obj->get_empty, 'empty_init', 'empty key: constructor + getter');
  is($obj->set_empty('empty_new'), 'empty_new', 'empty key: setter');
  is($obj->{$empty_key}, 'empty_new', 'empty key: stored in Perl hash');
  $obj->lv_empty = 'empty_lv';
  is($obj->get_empty, 'empty_lv', 'empty key: lvalue_accessor');
}

# 2. Wide Unicode keys (U+2603, U+1F600)
{
  my $obj = UTF8HashTest->new($wide_key => 'snow', $emoji_key => 'grin');
  is($obj->get_wide, 'snow', 'wide key (U+2603): constructor + getter');
  is($obj->get_emoji, 'grin', 'wide key (U+1F600): constructor + getter');
  ok($obj->ex_wide, 'wide key: exists_predicate true');
  ok($obj->def_wide, 'wide key: defined_predicate true');

  $obj->set_wide('blizzard');
  is($obj->{$wide_key}, 'blizzard', 'wide key: setter writes to UTF-8 Perl hash key');
  is($obj->get_wide, 'blizzard', 'wide key: setter + getter roundtrip');

  $obj->acc_wide('flurry');
  is($obj->acc_wide, 'flurry', 'wide key: accessor roundtrip');

  $obj->lv_wide = 'ice';
  is($obj->get_wide, 'ice', 'wide key: lvalue_accessor roundtrip');
  is($obj->{$wide_key}, 'ice', 'wide key: lvalue_accessor writes to UTF-8 Perl hash key');
}

# 3. Latin-1 vs downgraded-equivalent upgraded UTF-8 key vs raw UTF-8 bytes
{
  my $obj = UTF8HashTest->new();
  $obj->{$latin1_key} = 'from_perl_latin1';
  is($obj->get_latin1, 'from_perl_latin1', 'latin1 key: getter reads Perl latin1 key');
  is($obj->get_upgraded, 'from_perl_latin1', 'upgraded latin1 key: getter reads same logical key');
  ok($obj->ex_upgraded, 'upgraded latin1 key: exists_predicate matches latin1 key');
  ok($obj->def_upgraded, 'upgraded latin1 key: defined_predicate matches latin1 key');

  # Set via upgraded accessor, read via Perl latin1 key and raw UTF-8 byte key
  $obj->set_upgraded('via_upgraded');
  $obj->set_bytes('via_raw_bytes');

  is($obj->{$latin1_key}, 'via_upgraded', 'upgraded latin1 setter writes to latin1 Perl key');
  is($obj->{$utf8_bytes}, 'via_raw_bytes', 'raw UTF-8 bytes key stays distinct from upgraded latin1');
  is($obj->get_latin1, 'via_upgraded', 'latin1 getter sees upgraded setter write');
  is($obj->get_bytes, 'via_raw_bytes', 'raw UTF-8 bytes getter sees raw bytes write');

  # Distinctness check via acc_upgraded
  $obj->acc_upgraded('acc_val');
  is($obj->{$latin1_key}, 'acc_val', 'upgraded accessor writes to logical latin1 key');
  isnt($obj->{$utf8_bytes}, 'acc_val', 'raw UTF-8 bytes key is not clobbered by upgraded latin1 accessor');
}

# 4. Embedded NUL + wide UTF-8 key
{
  my $obj = UTF8HashTest->new($nul_utf8_key => 'nul_snow');
  is($obj->get_nul_utf8, 'nul_snow', 'NUL + UTF-8 key: constructor + getter');
  $obj->set_nul_utf8('nul_ice');
  is($obj->get_nul_utf8, 'nul_ice', 'NUL + UTF-8 key: setter + getter roundtrip');
  is($obj->{$nul_utf8_key}, 'nul_ice', 'NUL + UTF-8 key: setter writes to Perl hash key');
}

# 5. Missing wide key returns undef and false predicates
{
  my $obj = UTF8HashTest->new();
  is($obj->get_wide, undef, 'missing wide key getter returns undef');
  ok(!$obj->ex_wide, 'missing wide key exists_predicate is false');
  ok(!$obj->def_wide, 'missing wide key defined_predicate is false');
}

# 6. HVhek_WASUTF8 key-flag handling on write
{
  my $obj = UTF8HashTest->new();
  $obj->{$upgraded_key} = 'was_utf8_val';
  is($obj->get_latin1, 'was_utf8_val', 'WASUTF8: latin1 getter reads upgraded key');
  ok($obj->ex_upgraded, 'WASUTF8: exists_predicate true');
  is($obj->set_latin1('overwritten'), 'overwritten', 'WASUTF8: latin1 setter returns new value');
  is($obj->get_latin1, 'overwritten', 'WASUTF8: latin1 getter sees overwritten value');
  my ($stored_k) = keys %$obj;
  ok(!utf8::is_utf8($stored_k), 'WASUTF8: key flag cleared after non-UTF8 write');
}
