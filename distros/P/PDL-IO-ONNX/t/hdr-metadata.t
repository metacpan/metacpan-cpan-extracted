use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::LiteF;
use PDL::IO::ONNX qw(ronnx wonnx);

my $dir  = tempdir(CLEANUP => 1);
my $file = "$dir/meta.onnx";
wonnx($file, {
  ir_version     => 9,
  producer_name  => 'pdl-test',
  metadata_props => { author => 'pdl', version => '1' },
  graph_name     => 'g',
  nodes          => [],
  initializers   => { W => float([1, 2, 3]), B => float([4, 5]) },
});

my $m = ronnx($file);
my $w = $m->{initializers}{W};
my $b = $m->{initializers}{B};
is($w->hdr->{name},                  'W',        'W hdr->{name}');
is($w->hdr->{format},                'onnx',     'W hdr->{format}');
is($w->hdr->{meta}{ir_version},      9,          'W hdr->{meta}{ir_version}');
is($w->hdr->{meta}{producer_name},   'pdl-test', 'W hdr->{meta}{producer_name}');
is($w->hdr->{meta}{author},          'pdl',      'W hdr->{meta}{author} round-trips');

# Sibling isolation
$w->hdr->{meta}{author} = 'mutated';
is($b->hdr->{meta}{author}, 'pdl', 'sibling meta is isolated');

# Conflict detection on write
my $bad = eval { wonnx("$dir/bad.onnx", { initializers => { W => $w, B => $b } }); 1 };
ok(!$bad, 'wonnx croaks on conflicting harvested metadata_props');

# Explicit override resolves conflict
ok(wonnx("$dir/ov.onnx", { initializers => { W => $w, B => $b }, metadata_props => { author => 'override' } }),
  'explicit metadata_props overrides conflict');
my $m2 = ronnx("$dir/ov.onnx");
is($m2->{initializers}{W}->hdr->{meta}{author}, 'override', 'override persisted');

done_testing;
