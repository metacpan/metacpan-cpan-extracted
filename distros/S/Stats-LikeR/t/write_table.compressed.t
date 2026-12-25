#!/usr/bin/env perl
# write_table() to a .gz or .bz2 name: what t/write_table.compressed.pandas.t
# leaves out -- a table larger than one bzip2 block, and each way the
# compressing layer can fail.
#
# The mutation analysis of 2026-12-19 found these untested, and three of them
# wrong:
#   * a compressor that could not start (NEW dying) made PUSHED return -1, and
#     PerlIO::via then called CLOSE and POPPED on the class name, which died
#     "Can't use string ("Stats::LikeR::_Gzip") as a HASH ref" in place of
#     write_table's "could not write 'x.gz' compressed: <reason>";
#   * a compressor that failed partway (DEFLATE false) was reported with
#     whatever errno held, "Inappropriate ioctl for device";
#   * a stream whose end could not be written (FINISH false) left the file
#     without its end, and write_table() returned as if it had written it.
# Each failure is made here by replacing the layer's method for one call.
#
# bzip2 writes nothing until 900 KB of input fill a block (bzip2(1),
# blockSize100k 9, which Stats::LikeR::_Bzip2 uses), so a table smaller than
# that never exercises the output bzdeflate() makes on its own; the table here
# is about 1.4 MB.
#
# Hand-written: pandas' to_csv() and R's gzfile()/bzfile() tests cover reading
# what they write, not a codec that fails.

require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp qw(tempdir);
use Test::More;
use Stats::LikeR qw(write_table read_table);

my $dir = tempdir(CLEANUP => 1);

# The row end a write_table file gets: "\r\n" where perl is a CRLF shop
# (Windows), which is where a '>' open gets :crlf, and "\n" elsewhere; a
# compressed file holds the same text.  Literals below are written with \n and
# put through nl(), as in t/write_table.compressed.pandas.t.
my $NL = do {
	open my $fh, '>', "$dir/nl.probe" or die "cannot write a probe: $!\n";
	my $crlf = grep { $_ eq 'crlf' } PerlIO::get_layers($fh);
	close $fh;
	$crlf ? "\r\n" : "\n";
};
sub nl { (my $s = shift) =~ s/\n/$NL/g; $s }
my %magic = (gz => "\x1f\x8b", bz2 => 'BZh');
my %class = (gz => 'Stats::LikeR::_Gzip', bz2 => 'Stats::LikeR::_Bzip2');

sub inflate {
	my ($ext, $file) = @_;
	my $text;
	if ($ext eq 'gz') {
		require IO::Uncompress::Gunzip;
		IO::Uncompress::Gunzip::gunzip($file => \$text, MultiStream => 1) or die "gunzip $file failed";
	} else {
		require IO::Uncompress::Bunzip2;
		IO::Uncompress::Bunzip2::bunzip2($file => \$text, MultiStream => 1) or die "bunzip2 $file failed";
	}
	return $text;
}

# ---- a table larger than a bzip2 block ----------------------------------------
{
	my @rows = ([qw(id label value)]);
	push @rows, [ $_, 'label-' . ($_ % 977) . '-' . ('x' x ($_ % 13)), $_ * 7 % 1009 ] for 1 .. 50000;
	my $want = nl(join '', map { join(',', @$_) . "\n" } @rows);
	cmp_ok(length $want, '>', 1_000_000, 'the table is more than one 900 KB bzip2 block of text');
	for my $ext (qw(gz bz2)) {
		my $f = "$dir/big.csv.$ext";
		write_table(\@rows, $f, quiet => 1);
		is(inflate($ext, $f), $want, "$ext: a table of several blocks inflates to the text written");
		if ($ext eq 'bz2') {
			# "BZh9": a 900 KB block, bzip2's default and R's bzfile()'s level 9
			open my $fh, '<:raw', $f or die "cannot read $f: $!";
			read $fh, my $head, 4;
			is($head, 'BZh9', 'bz2: written at block size 9');
		}
		my $back = read_table($f, output_type => 'aoa');
		is(scalar @$back, scalar @rows, "$ext: read_table() reads every row back");
		is_deeply($back->[-1], [ 50000, 'label-' . (50000 % 977) . '-' . ('x' x (50000 % 13)), 50000 * 7 % 1009 ],
			"$ext: the last row reads back as written");
	}
}

# ---- the layer fails ---------------------------------------------------------
for my $ext (qw(gz bz2)) {
	no strict 'refs';
	no warnings 'redefine';
	my $class = $class{$ext};
	{
		local *{"${class}::NEW"} = sub { die "no codec here\n" };
		my $f = "$dir/new.csv.$ext";
		eval { write_table([ ['a'], [1] ], $f, quiet => 1) };
		is($@, "write_table: could not write '$f' compressed: no codec here\n",
			"$ext: a compressor that cannot start is write_table's own error, with its reason");
		ok(!-e $f, "$ext: and no file is left");
	}
	{
		local *{"${class}::DEFLATE"} = sub { 0 };
		my $f = "$dir/deflate.csv.$ext";
		eval { write_table([ ['a'], [1] ], $f, quiet => 1) };
		is($@, "write_table: could not finish writing '$f'\n",
			"$ext: a compressor that fails is reported with no errno for a reason");
		ok(!-e $f, "$ext: and no file is left");
	}
	{
		local *{"${class}::FINISH"} = sub { 0 };
		my $f = "$dir/finish.csv.$ext";
		eval { write_table([ ['a'], [1] ], $f, quiet => 1) };
		is($@, "write_table: could not finish writing '$f'\n",
			"$ext: a stream whose end cannot be written is an error");
		ok(!-e $f, "$ext: and no file is left");
	}
	# the next write is not marked failed by the last one's $error
	my $f = "$dir/after.csv.$ext";
	write_table([ ['a'], [1] ], $f, quiet => 1);
	is(inflate($ext, $f), nl("a\n1\n"), "$ext: a write after a failed one succeeds");
}

# ---- writing in place, through a symbolic link ----------------------------------
# A symlink is opened in place, not replaced, so what a croak leaves is seen:
# a gzip file cut short at its first write, and a bzip2 file whose first block
# was ended at once (Stats::LikeR::_Bzip2::DEFLATE), which read_table() refuses
# as truncated rather than reading as an empty table.
SKIP: {
	skip 'no symbolic links here', 8 unless eval { symlink('', ''); 1 } || $@ !~ /unimplemented/;
	for my $ext (qw(gz bz2)) {
		my ($real, $link) = ("$dir/real.csv.$ext", "$dir/link.csv.$ext");
		open my $fh, '>', $real or die "cannot write $real: $!";
		close $fh;
		symlink("real.csv.$ext", $link) or skip "cannot make a symbolic link: $!", 8;
		my @rows = ([qw(a b)], map { [ $_, "x$_" ] } 1 .. 10);
		push @rows, [ 11, [1] ];
		eval { write_table(\@rows, $link, quiet => 1) };
		like($@, qr/Cannot write nested reference types to table/, "$ext: the reference croaks partway");
		ok(-l $link, "$ext: the link is still a link");
		cmp_ok(-s $real, '>', 0, "$ext: the target holds the start of the stream");
		eval { read_table($real) };
		like($@, qr/ends in the middle of its \Q@{[ $ext eq 'gz' ? 'gzip' : 'bzip2' ]}\E data; it is truncated/,
			"$ext: read_table() refuses what the croak left");
	}
}

# A full disk, through a link to /dev/full, which opens in place.
SKIP: {
	skip 'no writable /dev/full here', 2 unless -e '/dev/full' && -w '/dev/full';
	for my $ext (qw(gz bz2)) {
		my $link = "$dir/full.csv.$ext";
		symlink('/dev/full', $link) or skip "cannot make a symbolic link: $!", 2;
		eval { write_table([ ['a'], [1] ], $link, quiet => 1) };
		like($@, qr/^write_table: could not finish writing '\Q$link\E': /, "$ext: a full disk is an error");
	}
}

done_testing();
