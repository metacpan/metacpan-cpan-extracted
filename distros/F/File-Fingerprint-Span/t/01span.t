use strict;

use Test::More;
use Digest::MD5 qw(md5_hex);
use File::Temp qw(tempfile);
use File::Fingerprint::Span;

sub write_bytes {
	my ($bytes) = @_;
	my ($fh, $path) = tempfile('span-XXXX', DIR => '/tmp', UNLINK => 1);
	binmode $fh;
	print $fh $bytes;
	close $fh;
	return $path;
}

sub slurp {
	my ($path) = @_;
	open my $fh, '<:raw', $path or die $!;
	local $/;
	my $buf = <$fh>;
	close $fh;
	return defined $buf ? $buf : '';
}

sub poke {
	my ($path, $off, $byte) = @_;
	open my $fh, '+<:raw', $path or die $!;
	seek $fh, $off, 0 or die $!;
	print $fh $byte;
	close $fh;
}

sub size_word {
	my ($size) = @_;
	return pack('V2', $size % 4294967296, int($size / 4294967296));
}

# First hole in a plan, or undef when the plan reads every byte.
sub gap_at {
	my ($plan) = @_;
	my $cursor = 0;
	for my $read (@{ $plan->{reads} }){
		return $cursor if $read->[0] > $cursor;
		my $end = $read->[0] + $read->[1];
		$cursor = $end if $end > $cursor;
	}
	return $cursor if $cursor < $plan->{size};
	return;
}

sub covered {
	my ($plan, $off) = @_;
	for my $read (@{ $plan->{reads} }){
		return 1 if $off >= $read->[0] && $off < $read->[0] + $read->[1];
	}
	return 0;
}

my $missing = File::Fingerprint::Span->new('/tmp/span-does-not-exist');
ok(!defined $missing->fp_md5hex, 'a missing file has no fingerprint');
ok(!defined $missing->fp_plan, 'a missing file has no plan');

eval { File::Fingerprint::Span->new('/tmp/x', { window => 0 }); };
like($@, qr/window must be a positive integer/, 'a zero window is rejected');

my $empty = write_bytes('');
my $empty_fp = File::Fingerprint::Span->new($empty);
is($empty_fp->fp_plan->{mode}, 'full', 'an empty file is hashed in full');
is($empty_fp->fp_md5hex, md5_hex(size_word(0)), 'an empty file hashes its size word');
is($empty_fp->fp_md5hex, File::Fingerprint::Span->new($empty)->fp_md5hex, 'an empty file is stable');

my $small = write_bytes('A' x 8 . 'B' x 8);
my $small_tail = write_bytes('A' x 8 . 'C' x 8);
my $span_small = File::Fingerprint::Span->new($small)->fp_md5hex;
my $span_tail = File::Fingerprint::Span->new($small_tail)->fp_md5hex;
isnt($span_small, $span_tail, 'Span tells 16-byte files apart when the tail differs');
is($span_small, md5_hex(size_word(16) . slurp($small)), 'a short file hashes its size and every byte');

my $z64 = write_bytes("\0" x 64);
my $z128 = write_bytes("\0" x 128);
isnt(File::Fingerprint::Span->new($z64)->fp_md5hex, File::Fingerprint::Span->new($z128)->fp_md5hex, 'different lengths of zeros differ');

SKIP: {
	skip 'File::Fingerprint::Huge is not installed', 2 unless eval { require File::Fingerprint::Huge; 1 };
	is(File::Fingerprint::Huge->new($small)->fp_md5hex, File::Fingerprint::Huge->new($small_tail)->fp_md5hex, 'Huge ignores the last 8 bytes of a 16-byte file');
	is(File::Fingerprint::Huge->new($z64)->fp_md5hex, File::Fingerprint::Huge->new($z128)->fp_md5hex, 'Huge gives every zero file one fingerprint');
}

my $opt = { full_limit => 2000, head => 100, tail => 100, window => 50, windows => 3 };
my $body = '';
for(my $i = 0; $i < 5000; $i++){
	$body .= chr($i % 251);
}
my $big = write_bytes($body);
my $big_fp = File::Fingerprint::Span->new($big, $opt);
my $plan = $big_fp->fp_plan;
is($plan->{mode}, 'sample', 'a file over the limit is sampled');
ok(@{ $plan->{reads} } >= 3, 'a sample plan has a head, windows, and a tail');
is($plan->{reads}[0][0], 0, 'the head starts at the first byte');
is($plan->{reads}[0][1], 100, 'the head is the requested length');
is($plan->{reads}[-1][0] + $plan->{reads}[-1][1], 5000, 'the tail reaches the last byte');

my $gap = gap_at($plan);
ok(defined $gap, 'a sparse sample leaves a gap');
ok(!covered($plan, $gap), 'the gap offset is not read');
my $win = $plan->{reads}[1];
ok(covered($plan, $win->[0]), 'the first middle window is read');

my $base = $big_fp->fp_md5hex;
is($base, File::Fingerprint::Span->new($big, $opt)->fp_md5hex, 'a sampled file is stable');

poke($big, 0, 'Z');
isnt(File::Fingerprint::Span->new($big, $opt)->fp_md5hex, $base, 'a changed head byte changes the fingerprint');
poke($big, 0, substr($body, 0, 1));

poke($big, 4999, 'Z');
isnt(File::Fingerprint::Span->new($big, $opt)->fp_md5hex, $base, 'a changed tail byte changes the fingerprint');
poke($big, 4999, substr($body, 4999, 1));

poke($big, $win->[0], 'Z');
isnt(File::Fingerprint::Span->new($big, $opt)->fp_md5hex, $base, 'a changed sampled window changes the fingerprint');
poke($big, $win->[0], substr($body, $win->[0], 1));

poke($big, $gap, 'Z');
is(File::Fingerprint::Span->new($big, $opt)->fp_md5hex, $base, 'a changed unread middle byte keeps the fingerprint');
poke($big, $gap, substr($body, $gap, 1));

my $moved = write_bytes('moved');
my $switch = File::Fingerprint::Span->new($small);
ok($switch->fp_file($moved), 'fp_file accepts the new path');
is($switch->fp_md5hex, File::Fingerprint::Span->new($moved)->fp_md5hex, 'fp_file fingerprints the new path');

my $cover_opt = { full_limit => 400, head => 100, tail => 100, window => 50, windows => 100 };
my $cover = write_bytes($body);
my $cover_fp = File::Fingerprint::Span->new($cover, $cover_opt);
is($cover_fp->fp_plan->{mode}, 'sample', 'a file just over the limit can still be sampled');
ok(!defined gap_at($cover_fp->fp_plan), 'taking every window covers the file');
my $cover_base = $cover_fp->fp_md5hex;
poke($cover, 250, 'Z');
isnt(File::Fingerprint::Span->new($cover, $cover_opt)->fp_md5hex, $cover_base, 'full window coverage sees a middle byte');

is(File::Fingerprint::Span::_size_word(4294967296 + 7), pack('V2', 7, 1), 'the size word keeps the high 32 bits');
my @pick = File::Fingerprint::Span::_pick_indexes(5000, 1000, 8);
my @pick_again = File::Fingerprint::Span::_pick_indexes(5000, 1000, 8);
my @pick_hi = File::Fingerprint::Span::_pick_indexes(5000 + 4294967296, 1000, 8);
is(join(',', @pick), join(',', @pick_again), 'window choice is stable');
isnt(join(',', @pick), join(',', @pick_hi), 'a size 4 GiB larger picks different windows');
is(scalar(@pick), 8, 'the requested number of windows is drawn');
my %pick_seen;
$pick_seen{$_}++ for @pick;
is(scalar(keys %pick_seen), 8, 'drawn windows are distinct');
ok((grep { $_ < 0 || $_ >= 1000 } @pick) == 0, 'drawn windows are in range');

my ($sparse_fh, $sparse) = tempfile('span-sparse-XXXX', DIR => '/tmp', UNLINK => 1);
binmode $sparse_fh;
my $over = File::Fingerprint::Span::FULL_LIMIT + 1024 * 1024;
truncate($sparse_fh, $over) or die $!;
close $sparse_fh;
my $sparse_fp = File::Fingerprint::Span->new($sparse);
my $sparse_plan = $sparse_fp->fp_plan;
is(File::Fingerprint::Span::FULL_LIMIT, File::Fingerprint::Span::HEAD + File::Fingerprint::Span::TAIL, 'the full read stops where the two ends meet');
is($sparse_plan->{mode}, 'sample', 'a file past the full-read cutoff is sampled');
is($sparse_plan->{reads}[0][1], File::Fingerprint::Span::HEAD, 'the default head is 256 KiB');
is($sparse_plan->{reads}[-1][0] + $sparse_plan->{reads}[-1][1], $over, 'the default tail reaches the last byte');
my $sparse_base = $sparse_fp->fp_md5hex;
ok(defined $sparse_base && length($sparse_base) == 32, 'a large sparse file has a 32-character fingerprint');
poke($sparse, 0, 'X');
isnt(File::Fingerprint::Span->new($sparse)->fp_md5hex, $sparse_base, 'the default head read sees the first byte');
poke($sparse, 0, "\0");
my $sparse_gap = gap_at($sparse_plan);
ok(defined $sparse_gap, 'the default sample leaves a gap');
poke($sparse, $sparse_gap, 'X');
is(File::Fingerprint::Span->new($sparse)->fp_md5hex, $sparse_base, 'the default sample misses a byte in a gap');

my ($other_fh, $other) = tempfile('span-sparse-XXXX', DIR => '/tmp', UNLINK => 1);
binmode $other_fh;
truncate($other_fh, $over + File::Fingerprint::Span::WINDOW) or die $!;
close $other_fh;
isnt(File::Fingerprint::Span->new($other)->fp_md5hex, $sparse_base, 'two large zero files of different sizes differ');

my $crc_a = File::Fingerprint::Span->new($small);
my $crc_b = File::Fingerprint::Span->new($small_tail);
ok(defined $crc_a->fp_crc32 && defined $crc_a->fp_crc64, 'crc32 and crc64 are defined for a readable file');
isnt($crc_a->fp_crc32, $crc_b->fp_crc32, 'crc32 separates the 16-byte pair');

my $sample = $crc_a->fp_sample;
is(substr($sample, 0, 8), size_word(16), 'fp_sample starts with the size word');
is(substr($sample, 8), slurp($small), 'fp_sample for a short file is the whole file');

done_testing;
