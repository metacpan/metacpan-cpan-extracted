use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::LiteF;
use PDL::IO::GGUF qw(rgguf wgguf);

my $dir  = tempdir(CLEANUP => 1);
my $file = "$dir/meta.gguf";

wgguf($file, {
  a => float([1, 2, 3]),
  b => float([4, 5]),
}, { 'general.name' => 'demo-gguf' });

my $t = rgguf($file);
is($t->{a}->hdr->{name},   'a',         'a hdr->{name}');
is($t->{a}->hdr->{format}, 'gguf',      'a hdr->{format}');
is($t->{a}->hdr->{meta}{'general.name'}, 'demo-gguf', 'a hdr->{meta} populated');

# Sibling isolation
$t->{a}->hdr->{meta}{'general.name'} = 'mutated';
is($t->{b}->hdr->{meta}{'general.name'}, 'demo-gguf', 'sibling meta is isolated');

# Conflict detection on write
my $bad = "$dir/conflict.gguf";
my $ok  = eval { wgguf($bad, $t); 1 };
ok(!$ok, 'wgguf croaks on conflicting harvested metadata');

# Explicit override resolves conflict
my $ov = "$dir/override.gguf";
ok(wgguf($ov, $t, { 'general.name' => 'winner' }), 'explicit metadata overrides conflict');
my $t2 = rgguf($ov);
is($t2->{a}->hdr->{meta}{'general.name'}, 'winner', 'override persisted');

done_testing;
