use strict;
use warnings;

use Test::More tests => 69;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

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

# 7. High-byte key at index 4n+3 (MurmurHashNeutral2 unsigned byte shift)
{
  package HighByteKeyTest;
  Class::XSAccessor->import(
    constructor => 'new',
    accessors   => { hb => "abc\xffdef\x80" },
  );
  my $o = HighByteKeyTest->new();
  ::is($o->hb('val'), 'val', 'high-byte key at 4n+3 setter works');
  ::is($o->hb, 'val', 'high-byte key at 4n+3 getter works');
}

# 8. UTF-8 subroutine & package names (Perl 5.16+)
SKIP: {
  skip 'Perl < 5.16 does not support UTF-8 stash/subroutine names', 33 if $] < 5.016;

  my $m_pi    = "\x{3c0}";
  my $m_snow  = "\x{2603}";
  my $m_set   = "set_\x{3c0}";
  my $m_acc   = "acc_\x{3c0}";
  my $m_lv    = "lv_\x{3c0}";
  my $m_clr   = "clr_\x{3c0}";
  my $m_ex    = "ex_\x{3c0}";
  my $m_def   = "def_\x{3c0}";
  my $m_weak  = "weak_\x{3c0}";
  my $m_lzd   = "lzd_\x{3c0}";
  my $m_lzb   = "lzb_\x{3c0}";
  my $m_ctor  = "new_\x{3c0}";
  my $m_true  = "yes_\x{3c0}";
  my $m_false = "no_\x{3c0}";

  Class::XSAccessor->import(
    class              => 'UTF8SubHash',
    constructor        => $m_ctor,
    getters            => {
      $m_pi  => 'pi',
      $m_lzd => { key => 'lzd', default => 'def_pi' },
      $m_lzb => { key => 'lzb', builder => "_bld_\x{3c0}" },
    },
    setters            => { $m_set => 'pi', $m_weak => { key => 'wk', weak_ref => 1 } },
    accessors          => { $m_acc => 'acc' },
    lvalue_accessors   => { $m_lv  => 'lv' },
    clearers           => { $m_clr => 'acc' },
    exists_predicates  => { $m_ex  => 'acc' },
    defined_predicates => { $m_def => 'acc' },
    true               => [ $m_true ],
    false              => [ $m_false ],
  );
  {
    no strict 'refs';
    *{"UTF8SubHash::_bld_\x{3c0}"} = sub { 'built_pi' };
  }

  my $uh = UTF8SubHash->$m_ctor(pi => 314);
  isa_ok($uh, 'UTF8SubHash', 'UTF-8 constructor works');
  is($uh->$m_pi, 314, 'UTF-8 hash getter works');
  is($uh->$m_set(628), 628, 'UTF-8 hash setter works');
  is($uh->$m_pi, 628, 'UTF-8 hash setter stored value');
  is($uh->$m_acc('a1'), 'a1', 'UTF-8 hash accessor write works');
  is($uh->$m_acc, 'a1', 'UTF-8 hash accessor read works');
  $uh->$m_lv = 'lv_ok';
  is($uh->{lv}, 'lv_ok', 'UTF-8 hash lvalue_accessor works');
  ok($uh->$m_ex && $uh->$m_def, 'UTF-8 hash exists/defined predicates work');
  is($uh->$m_clr, 'a1', 'UTF-8 hash clearer returns deleted value');
  ok(!$uh->$m_ex, 'UTF-8 hash clearer deleted key');
  {
    my $ref = { ok => 1 };
    $uh->$m_weak($ref);
    is($uh->{wk}, $ref, 'UTF-8 hash weak setter holds ref');
    undef $ref;
    is($uh->{wk}, undef, 'UTF-8 hash weak setter cleared on ref drop');
  }
  is($uh->$m_lzd, 'def_pi', 'UTF-8 hash lazy default works');
  is($uh->$m_lzb, 'built_pi', 'UTF-8 hash lazy builder works');
  ok($uh->$m_true && !$uh->$m_false, 'UTF-8 hash true/false constants work');

  # Class::XSAccessor::Array with UTF-8 method names
  Class::XSAccessor::Array->import(
    class     => 'UTF8SubArr',
    getters   => { $m_pi => 0, $m_lzd => { index => 2, default => 'arr_def' } },
    accessors => { $m_acc => 1 },
    clearers  => { $m_clr => 1 },
  );
  my $ua = bless [ 99 ], 'UTF8SubArr';
  is($ua->$m_pi, 99, 'UTF-8 array getter works');
  is($ua->$m_acc('x'), 'x', 'UTF-8 array accessor write works');
  is($ua->$m_acc, 'x', 'UTF-8 array accessor read works');
  is($ua->$m_clr, 'x', 'UTF-8 array clearer works');
  is($ua->$m_lzd, 'arr_def', 'UTF-8 array lazy default works');

  # Wide Unicode package name + Unicode method name
  my $upkg = "UTF8Pkg_\x{3c0}";
  Class::XSAccessor->import(
    class   => $upkg,
    getters => { $m_snow => 's' },
  );
  my $up = bless { s => 'snow_ok' }, $upkg;
  ok($upkg->can($m_snow), 'Unicode package + Unicode method is discoverable via can()');
  is($up->$m_snow, 'snow_ok', 'Unicode package + Unicode method dispatch works');

  # Latin-1-upgraded UTF-8 method name (no double-encoding)
  my $lat_bytes = "caf\xE9";
  my $lat_up    = "caf\xE9";
  utf8::upgrade($lat_up);
  Class::XSAccessor->import(
    class   => 'UTF8Lat1Method',
    getters => { $lat_up => 'drink' },
  );
  my $ul = bless { drink => 'espresso' }, 'UTF8Lat1Method';
  is($ul->$lat_up, 'espresso', 'upgraded Latin-1 method works via upgraded name');
  is($ul->$lat_bytes, 'espresso', 'upgraded Latin-1 method works via byte Latin-1 name');

  # replace => 0 / replace => 1, redefine warnings, and lazy closure cleanup
  {
    package UTF8ReplaceTrack;
    our $LIVE = 0;
    sub new { $LIVE++; bless {}, $_[0] }
    sub DESTROY { $LIVE-- }
  }
  local $UTF8ReplaceTrack::LIVE = 0;
  my $t = UTF8ReplaceTrack->new();
  my $csub = do { my $x = $t; sub { my $y = $x; 'v' } };
  Class::XSAccessor->import(
    class   => 'UTF8ReplacePkg',
    getters => { $m_pi => { key => 'k', default => $csub } },
  );
  undef $csub;
  undef $t;
  is($UTF8ReplaceTrack::LIVE, 1, 'UTF-8 lazy closure alive before replace');

  my $ok_norep = eval {
    Class::XSAccessor->import(class => 'UTF8ReplacePkg', getters => { $m_pi => 'k' });
    1;
  };
  ok(!$ok_norep && $@ =~ /Cannot replace existing subroutine/, 'replace => 0 rejects existing UTF-8 sub');

  my @warns;
  {
    local $SIG{__WARN__} = sub { push @warns, $_[0] };
    Class::XSAccessor->import(
      class   => 'UTF8ReplacePkg',
      replace => 1,
      getters => { $m_pi => 'k' },
    );
  }
  is_deeply(\@warns, [], 'replace => 1 on UTF-8 sub emits zero redefine warnings');
  is($UTF8ReplaceTrack::LIVE, 0, 'replace => 1 on UTF-8 sub frees prior lazy closure');

  # Sub::Util::subname / croak_xs_usage on Perl >= 5.22
  SKIP: {
    skip 'Sub::Util not in core on Perl < 5.22', 2 if $] < 5.022;
    require Sub::Util;
    my $sname = Sub::Util::subname(UTF8SubHash->can($m_pi));
    utf8::decode($sname) if !utf8::is_utf8($sname);
    is($sname, "UTF8SubHash::$m_pi", 'Sub::Util::subname reports UTF-8 sub name');
    eval { UTF8SubHash->can($m_pi)->() };
    my $err = $@;
    utf8::decode($err) if !utf8::is_utf8($err);
    like($err, qr/Usage: UTF8SubHash::\Q$m_pi\E/, 'croak_xs_usage reports UTF-8 sub name');
  }

  # Warmed-up entersub loop
  my ($g_sum, $s_last, $a_last) = (0, 0, 0);
  for (1 .. 5) {
    $g_sum += $uh->$m_pi;
    $s_last = $uh->$m_set($_);
    $a_last = $uh->$m_acc($_ + 10);
  }
  is($s_last, 5, 'warmed-up entersub UTF-8 setter works');
  is($a_last, 15, 'warmed-up entersub UTF-8 accessor works');
  is($uh->$m_acc, 15, 'warmed-up entersub UTF-8 accessor read works');
}
