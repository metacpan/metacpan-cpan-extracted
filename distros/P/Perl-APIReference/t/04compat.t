use strict;
use warnings;
use File::Temp qw(tempfile);
use Test::More tests => 17;
use Perl::APIReference;

# Direct subclass instantiation (backward compatibility)
Perl::APIReference::Data::clear_cache() if defined &Perl::APIReference::Data::clear_cache;
my $v544 = Perl::APIReference->new(perl_version => '5.44.0');
ok(!Perl::APIReference::Data::is_history_loaded(),
  'loading newest version does not load history frame');
my $v540 = Perl::APIReference->new(perl_version => '5.40.2');
ok(Perl::APIReference::Data::is_history_loaded(),
  'loading older version lazily loads history frame');
Perl::APIReference::Data::clear_cache();
ok(!Perl::APIReference::Data::is_history_loaded(),
  'clear_cache resets loaded state');

for my $cls (qw(Perl::APIReference::V5_044_000 Perl::APIReference::V5_006_000)) {
  (my $path = "$cls.pm") =~ s{::}{/}g;
  require $path;
  my $obj = $cls->new();
  isa_ok($obj, $cls, "$cls->new()");
  isa_ok($obj, 'Perl::APIReference', "$cls isa Perl::APIReference");
  ok(defined $obj->index->{newRV_inc}, "$cls has newRV_inc");
}

# Mutation isolation: mutating one instance's index must not affect subsequent calls
my $a = Perl::APIReference->new(perl_version => '5.44.0');
$a->index->{newRV_inc} = { name => 'mutated', text => 'broken' };
my $b = Perl::APIReference->new(perl_version => '5.44.0');
is($b->index->{newRV_inc}{name}, 'newRV_inc', 'mutating one index does not leak to next instance');

# as_yaml_calltips smoke test
SKIP: {
  skip 'YAML::Tiny not installed', 1 unless eval { require YAML::Tiny; 1 };
  my $yaml = $b->as_yaml_calltips;
  like($yaml, qr/newRV_inc:/, 'as_yaml_calltips outputs YAML with newRV_inc');
}

# Load-time warning check in subprocess (temp script avoids Win32 -e quoting issues)
my ($tfh, $tmp_script) = tempfile(UNLINK => 1, SUFFIX => '.pl');
print {$tfh} <<'END_PL';
use strict;
use warnings;
my @warns;
local $SIG{__WARN__} = sub { push @warns, @_ };
require Perl::APIReference;
require Perl::APIReference::Data;
require Perl::APIReference::V5_044_000;
if (@warns) {
  print join('', @warns);
  exit 1;
}
print "OK\n";
END_PL
close $tfh or die "Cannot close $tmp_script: $!";

my @inc_flags = (-d 'blib/lib' ? ('-Iblib/lib') : (), '-Ilib');
open my $fh, '-|', $^X, '-w', @inc_flags, $tmp_script
  or die "Cannot spawn $^X: $!";
my $out = do { local $/; <$fh> };
close $fh;
$out =~ s/\r\n/\n/g if defined $out;
is($out, "OK\n", 'require Perl::APIReference emits no warnings under -w');

# Guard against unintentional Sereal protocol upgrades in Data.pm blobs
my $data_pm = $INC{'Perl/APIReference/Data.pm'};
ok(defined $data_pm && -e $data_pm, 'located loaded Perl/APIReference/Data.pm');
open my $dfh, '<', $data_pm or die "Cannot open $data_pm: $!";
binmode $dfh;
local $/;
my $raw_pm = <$dfh>;
close $dfh;
my ($payload) = $raw_pm =~ /\n__DATA__\r?\n(.+)\z/s;
my ($f1_len, $f2_len) = unpack('NN', substr($payload, 0, 8));
my @frames = (
  [ 'frame1 (newest)',  substr($payload, 8, $f1_len) ],
  [ 'frame2 (history)', substr($payload, 8 + $f1_len, $f2_len) ],
);
for my $pair (@frames) {
  my ($label, $blob) = @$pair;
  my $magic = substr($blob, 0, 4);
  is($magic, "=\xf3rl", "$label has Sereal v3+ magic");
  my $proto = ord(substr($blob, 4, 1)) & 0x0f;
  cmp_ok($proto, '<=', 4,
    "$label Sereal protocol v$proto <= 4 (update Makefile.PL Sereal::Decoder prereq if intentionally bumped)");
}
