#!/usr/bin/env perl
# write_table's "wrote <file>" confirmation line.
#
# The contract under test:
#   * every format announces the file it wrote -- delimited, LaTeX and .xlsx
#     alike, not just the two that used to;
#   * the file name is wrapped in the same SGR codes throughout (black on
#     cyan, then reset), so the line looks identical whatever was written;
#   * nothing is announced when no file was produced.
#
# The line goes to fd 1 through PerlIO_stdout(), not through Perl's STDOUT
# glob, so `local *STDOUT; open STDOUT, '>', \$buf` does not see it. Every
# check therefore runs write_table in a child perl and reads its real stdout.
require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp qw(tempdir);
use Test::More;

my $dir = tempdir(CLEANUP => 1);

# Run $code in a child perl that has this build of Stats::LikeR loaded, and
# return everything it printed to fd 1.
#
# The program goes in a file rather than in -e. Windows has no argv: the list
# form of open flattens to a single command line, and perl's quoting there
# neither escapes embedded double quotes nor protects | & > from the shell.
# Snippets below need all of those, and on -e they arrive at the child torn
# apart at the spaces. A file name survives quoting intact.
my $child_no = 0;
sub child_stdout {
	my ($code) = @_;
	my $script = "$dir/child_" . ++$child_no . ".pl";
	open my $fh, '>', $script or die "cannot write $script: $!";
	print {$fh} "use Stats::LikeR qw(:all);\n", $code, "\n";
	close $fh or die "cannot write $script: $!";

	my @inc = map { "-I$_" } grep { !ref $_ } @INC;
	open my $ph, '-|', $^X, @inc, $script
		or die "cannot run a child perl: $!";
	my $out = do { local $/; <$ph> };
	close $ph;
	return defined $out ? $out : '';
}

# The exact bytes write_table emits for $file: black fg (30) on cyan bg (46),
# the name, then a reset (0).
sub announcement {
	my ($file) = @_;
	return "wrote \033[30;46m" . $file . "\033[0m\n";
}

# A tiny AoH is enough for every writer.
sub write_code {
	my ($file, @opts) = @_;
	my $opts = join ', ', map { "'$_'" } @opts;
	$opts = ", $opts" if length $opts;
	return "write_table([{ gene => 'TP53', n => 12 }], '$file'$opts);";
}

# every format announces itself, in the same shape
my %by_format = (
	'csv'  => "$dir/a.csv",
	'tsv'  => "$dir/a.tsv",
	'tex'  => "$dir/a.tex",
	'xlsx' => "$dir/a.xlsx",
);

for my $fmt (sort keys %by_format) {
	my $file = $by_format{$fmt};
	my $out  = child_stdout(write_code($file));
	is($out, announcement($file),
		"$fmt: announces the file it wrote, and nothing else");
	ok(-e $file, "$fmt: the file really was written");
}

# the delimited formats are the ones this used to skip -- pin them explicitly
{
	my $file = "$dir/explicit.csv";
	my $out  = child_stdout(write_code($file));
	like($out, qr/\Awrote \e\[30;46m/,
		'delimited output is coloured, not plain');
	like($out, qr/\e\[0m\n\z/,
		'delimited output resets the colour and ends the line');
	like($out, qr/\Q$file\E/, 'delimited output names the file');
}

# the LaTeX and .xlsx lines are byte-identical in form to the delimited one
{
	my ($csv, $tex) = ("$dir/same.csv", "$dir/same.tex");
	my $c = child_stdout(write_code($csv));
	my $t = child_stdout(write_code($tex));
	(my $c_norm = $c) =~ s/\Q$csv\E/FILE/;
	(my $t_norm = $t) =~ s/\Q$tex\E/FILE/;
	is($c_norm, $t_norm, 'delimited and LaTeX announce in exactly the same form');
}

# tex => 1 / xlsx => 1 on a name that does not carry the extension
{
	my $file = "$dir/forced_tex.out";
	my $out  = child_stdout(write_code($file, 'tex', 1));
	is($out, announcement($file), 'tex => 1 announces the name it was given');
}
{
	my $file = "$dir/forced_xlsx.out";
	my $out  = child_stdout(write_code($file, 'xlsx', 1));
	is($out, announcement($file), 'xlsx => 1 announces the name it was given');
}

# A write that fails announces nothing: a full disk shows only when the buffer
# goes out at the close, which is now checked before the line is printed.  The
# check is guarded as R's own tests/reg-tests-1d.R (PR#17243) guards its test.
SKIP: {
	skip 'no writable /dev/full here', 2 unless -e '/dev/full' && -w '/dev/full';
	my $out = child_stdout("eval { write_table([{ a => 1 }], '/dev/full', sep => ',') }; print STDERR \$\@;");
	is($out, '', 'a write to a full disk announces nothing');
	$out = child_stdout("eval { write_table([{ a => 1 }], '/dev/full', xlsx => 1) }; print STDERR \$\@;");
	is($out, '', 'an .xlsx write to a full disk announces nothing');
}

# An empty frame is a table with no rows: it writes its file, and so announces
# it.  Up to 0.3212 it returned before a file was opened, and said nothing.
{
	my $file = "$dir/empty.csv";
	my $out  = child_stdout("write_table([], '$file');");
	is($out, announcement($file), 'an empty frame announces the file it wrote');
	ok(-e $file, 'an empty frame writes its file');

	my $ehash = "$dir/empty2.csv";
	my $out2  = child_stdout("write_table({}, '$ehash');");
	is($out2, announcement($ehash), 'an empty hash announces the file it wrote');
}

{
	# A path that cannot be opened croaks before anything is announced.
	my $bad = "$dir/no_such_dir/x.csv";
	# the croak goes to stderr; silence it so it does not litter the suite
	my $out = child_stdout(
		"close STDERR; eval { write_table([{ a => 1 }], '$bad') };");
	is($out, '', 'a write that croaks announces nothing');
}

# The announcement is flushed as it is made.
#
# PerlIO_stdout() has its own buffer. When fd 1 is a pipe that buffer is block
# buffered, so an unflushed announcement waits there until exit -- and its
# eventual flush lands wherever the program happens to be, in the middle of
# another writer's line if that writer holds a separate handle on fd 1.
# Test::More is exactly such a writer: it prints TAP through a dup of STDOUT
# with autoflush on. That is how a smoker saw write_table.t emit spliced,
# out-of-sequence TAP while every assertion in it passed.
#
# Each check below runs in a child whose stdout is a pipe, and prints its
# markers through a dup with autoflush on, mirroring Test::More. The dup is
# unbuffered through select and $|, not $fh->autoflush: IO::Handle is not
# autoloaded for handle method calls before 5.14.
{
	my $file = "$dir/flushed.csv";
	my $out  = child_stdout(
		  q{open my $d, '>&', \*STDOUT or die; my $o = select $d; $| = 1; select $o;}
		. qq{print \$d "BEFORE\\n";}
		. qq{write_table([{ a => 1 }], '$file');}
		. q{print $d "AFTER\n";}
	);
	is($out, "BEFORE\n" . announcement($file) . "AFTER\n",
		'the announcement is flushed where it is made, not held until exit');
}

{
	# Many announcements: unflushed, these overrun the buffer and the flush
	# cuts one in half around another handle's line. Every line must arrive
	# whole, and the two streams must stay in step.
	my @files = map { "$dir/interleave_$_.csv" } 1 .. 40;
	my $writes = join '', map {
		qq{write_table([{ a => 1 }], '$files[$_]'); print \$d "MARK $_\\n";}
	} 0 .. $#files;
	my $out = child_stdout(
		q{open my $d, '>&', \*STDOUT or die; my $o = select $d; $| = 1; select $o;} . $writes);
	my $expected = join '', map {
		announcement($files[$_]) . "MARK $_\n"
	} 0 .. $#files;
	is($out, $expected,
		'40 announcements stay whole and in step with a second handle on fd 1');
}

{
	# quiet => 1 suppresses the line entirely.  The colour is deliberately
	# unconditional (it goes out whatever fd 1 is), so a script writing to a
	# pipe or a data file needs a way to turn the announcement off rather than
	# a way to decolour it; before 0.315 the documentation's only advice was
	# to capture the output and strip the escapes.
	for my $suffix (qw(csv tsv tex xlsx)) {
		my $file = "$dir/quiet.$suffix";
		my $out  = child_stdout(write_code($file, 'quiet', 1));
		is($out, '', "quiet => 1 silences the .$suffix announcement");
		ok(-s $file, "quiet => 1 still wrote the .$suffix file");
	}
	# A false quiet is the same as not passing it at all.
	my $loud = "$dir/quiet_off.csv";
	is(child_stdout(write_code($loud, 'quiet', 0)), announcement($loud),
		'quiet => 0 leaves the announcement exactly as it was');
}

# A path too long for write_table_announce()'s 512-byte buffer is written in
# three pieces instead of one, and must come out the same.  Up to 0.3507 no
# test had a path that long, so a mutation that dropped the "wrote " or the
# reset from that branch went unnoticed.  Each component stays under 255 bytes
# (NAME_MAX); a system that refuses the whole path skips.
SKIP: {
	my $deep = "$dir/" . ('d' x 200) . '/' . ('e' x 200);
	my $file = "$deep/" . ('f' x 120) . '.csv';
	skip 'cannot make a path of ' . length($file) . ' bytes here', 2
		unless eval { require File::Path; File::Path::mkpath($deep); 1 } && -d $deep;
	cmp_ok(length announcement($file), '>', 512, 'the long path does not fit the one-write buffer');
	is(child_stdout(write_code($file)), announcement($file),
		'a path longer than the buffer is announced whole and in the same form');
}

done_testing();
