use 5.016;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp qw(tempdir);
use PDL::ML::Registry;

my $dir = tempdir(CLEANUP => 1);
my $art1 = File::Spec->catfile($dir, 'm_v1.bin');
my $art2 = File::Spec->catfile($dir, 'm_v2.bin');
for my $pair ([$art1, 'weights-v1'], [$art2, 'weights-v2']) {
    open my $fh, '>:raw', $pair->[0] or die "open: $!";
    print {$fh} $pair->[1];
    close $fh;
}

my $reg_dir = File::Spec->catdir($dir, 'reg');
my $reg = PDL::ML::Registry->new(root => $reg_dir);
is_deeply([ $reg->list_models ], [], 'empty registry lists no models');

my $r1 = $reg->register('fraud', 'v1', artifact => $art1, metadata => { auc => 0.91 });
is($r1->{version}, 'v1', 'registered v1');
like($r1->{sha256}, qr/\A[0-9a-f]{64}\z/, 'computed SHA-256 digest');
is_deeply([ $reg->list_models ], ['fraud'], 'list_models returns registered model');

ok(!eval { $reg->register('fraud', 'v1', artifact => $art1); 1 },
    'duplicate version registration croaks');
ok(!eval { $reg->register('../bad', 'v1', artifact => $art1); 1 },
    'invalid model name croaks');
ok(!eval { $reg->register('fraud', '..', artifact => $art1); 1 },
    'dot-dot version croaks');
ok(!eval { $reg->register('fraud', 'v3', artifact => File::Spec->catfile($dir, 'missing.bin')); 1 },
    'missing artifact croaks');

my $r2 = $reg->register('fraud', 'v2', artifact => $art2);
is($reg->get_version('fraud', 'v2')->{sha256}, $r2->{sha256}, 'get_version retrieves v2');

$reg->promote('fraud', 'v1');
is($reg->resolve('fraud')->{version}, 'v1', 'promote sets production alias to v1');

# Idempotent alias set should not push duplicate history
$reg->promote('fraud', 'v1');
ok(!eval { $reg->rollback('fraud'); 1 }, 'rollback croaks when no prior distinct target');

$reg->promote('fraud', 'v2');
is($reg->resolve('fraud', 'production')->{version}, 'v2', 'production updated to v2');

my $rb = $reg->rollback('fraud');
is($rb->{version}, 'v1', 'rollback restores v1');
is($reg->resolve('fraud')->{version}, 'v1', 'resolve confirms rollback to v1');

# Corrupt / 0-byte registry.json must croak rather than silently reset
my $empty_dir = File::Spec->catdir($dir, 'empty_reg');
mkdir $empty_dir or die "mkdir: $!";
my $empty_json = File::Spec->catfile($empty_dir, 'registry.json');
open my $efh, '>:raw', $empty_json or die "open: $!";
close $efh;
my $bad_reg = PDL::ML::Registry->new(root => $empty_dir);
ok(!eval { $bad_reg->list_models; 1 }, '0-byte registry.json croaks');

done_testing;
