#!/usr/bin/env perl
# The provenance line of write_table()'s .tex and .xlsx output names the script
# that wrote the file: "%written by <path>" as the first line of a .tex, and
# "written by <path>" as the first line of an .xlsx's document comments
# (dc:description in docProps/core.xml).  The path is
# Stats::LikeR::_script_path(): $FindBin::RealBin and $FindBin::RealScript when
# FindBin is loaded, otherwise $0 made absolute against the working directory.
#
# Up to 0.3507 it was the working directory joined to the base name of the
# script, so "perl sub/s.pl" named <cwd>/s.pl, which does not exist, and a
# Windows $0 such as C:\x\y.pl, split only at '/', came out as
# <cwd>/C:\x\y.pl.  The child-perl case below is that report.
#
# Hand-written: R's write.table() and pandas' to_csv()/to_excel() write no
# provenance, so neither suite has a case to take.

require 5.010;
use strict;
use warnings FATAL => 'all';
use Cwd ();
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use Stats::LikeR qw(write_table);

my $have_unzip = eval { require IO::Uncompress::Unzip; 1 };
my $dir = tempdir(CLEANUP => 1);
my $start = Cwd::getcwd();

sub slurp {
	my $f = shift;
	open my $fh, '<:raw', $f or die "cannot read $f: $!";
	local $/;
	return <$fh>;
}
sub tex_banner {
	my $f = shift;
	my ($line) = slurp($f) =~ /\A([^\n]*)\n/;
	$line =~ s/\r\z// if defined $line;    # a CRLF shop's line end
	return $line;
}
sub xlsx_banner {
	my $f = shift;
	my $z = IO::Uncompress::Unzip->new($f, Name => 'docProps/core.xml') or die "no core.xml in $f";
	my ($xml, $buf) = ('', '');
	$xml .= $buf while $z->read($buf) > 0;
	$z->close;
	my ($desc) = $xml =~ m{<dc:description>(.*?)</dc:description>}s or return undef;
	my ($line) = $desc =~ /\A([^\n]*)/;
	$line =~ s/&lt;/</g; $line =~ s/&gt;/>/g; $line =~ s/&quot;/"/g; $line =~ s/&apos;/'/g; $line =~ s/&amp;/&/g;
	return $line;
}

# ---- _script_path(), from each kind of $0 ------------------------------------
{
	no warnings 'once';
	local ($FindBin::RealBin, $FindBin::RealScript);
	my $cwd = Cwd::getcwd();
	{
		local $0 = File::Spec->catfile('sub', 'x.pl');
		is(Stats::LikeR::_script_path(), File::Spec->catfile($cwd, 'sub', 'x.pl'),
			'a relative $0 in a subdirectory keeps its directory');
	}
	{
		local $0 = File::Spec->catfile(File::Spec->curdir, 'x.pl');
		is(Stats::LikeR::_script_path(), File::Spec->catfile($cwd, 'x.pl'),
			'a $0 of ./x.pl is the script in the working directory');
	}
	{
		my $abs = File::Spec->catfile($dir, 'abs.pl');
		local $0 = $abs;
		is(Stats::LikeR::_script_path(), $abs, 'an absolute $0 is the path as it stands');
	}
	{
		local $0 = '-e';
		is(Stats::LikeR::_script_path(), File::Spec->catfile($cwd, '-e'), 'perl -e names <cwd>/-e');
	}
	{
		local $0 = '';
		is(Stats::LikeR::_script_path(), $cwd, 'an empty $0 leaves the working directory');
	}
	{
		local ($FindBin::RealBin, $FindBin::RealScript) = ($dir, 'real.pl');
		local $0 = 'elsewhere.pl';
		is(Stats::LikeR::_script_path(), File::Spec->catfile($dir, 'real.pl'),
			"FindBin's RealBin and RealScript win over \$0 when FindBin has set them");
	}
	{
		local ($FindBin::RealBin, $FindBin::RealScript) = ('', 'real.pl');
		local $0 = File::Spec->catfile($dir, 'zero.pl');
		is(Stats::LikeR::_script_path(), File::Spec->catfile($dir, 'zero.pl'),
			'an empty RealBin falls back to $0');
	}
	{
		no warnings 'redefine';
		local *Cwd::getcwd = sub { undef };
		local $0 = 'rel.pl';
		is(Stats::LikeR::_script_path(), 'rel.pl', 'with no working directory a relative $0 is left as it is');
		local $0 = '';
		is(Stats::LikeR::_script_path(), undef, 'with neither, there is no path');
	}
	{
		no warnings 'redefine';
		local *Cwd::getcwd = sub { '' };
		local $0 = 'rel.pl';
		is(Stats::LikeR::_script_path(), 'rel.pl', 'an empty working directory is no directory: $0 is not made /rel.pl');
	}
	SKIP: {
		skip 'a drive-letter path is absolute only on Windows', 1 unless $^O eq 'MSWin32';
		local $0 = 'C:\\x\\y.pl';
		is(Stats::LikeR::_script_path(), 'C:\\x\\y.pl', 'a Windows $0 with backslashes is absolute');
	}
}

# ---- the .tex and .xlsx carry it -------------------------------------------
{
	no warnings 'once';
	local ($FindBin::RealBin, $FindBin::RealScript);
	local $0 = File::Spec->catfile('sub', 'in_process.pl');
	my $want = File::Spec->catfile(Cwd::getcwd(), 'sub', 'in_process.pl');
	my $tex = "$dir/p.tex";
	write_table([ ['a'], [1] ], $tex, quiet => 1);
	is(tex_banner($tex), "%written by $want", '.tex: the banner names the script path');
	SKIP: {
		skip 'IO::Uncompress::Unzip (core) is needed', 1 unless $have_unzip;
		my $x = "$dir/p.xlsx";
		write_table([ ['a'], [1] ], $x, quiet => 1);
		is(xlsx_banner($x), "written by $want", '.xlsx: the description names the script path');
	}
	# No path at all: the generic line of each format.
	no warnings 'redefine';
	local *Stats::LikeR::_script_path = sub { undef };
	write_table([ ['a'], [1] ], $tex, quiet => 1);
	is(tex_banner($tex), '%written by Stats::LikeR write_table', '.tex: no path gives the generic banner');
	SKIP: {
		skip 'IO::Uncompress::Unzip (core) is needed', 1 unless $have_unzip;
		my $x = "$dir/p0.xlsx";
		write_table([ ['a'], [1] ], $x, quiet => 1);
		is(xlsx_banner($x), 'written by Stats::LikeR write_table', '.xlsx: no path gives the generic line');
	}
}

# ---- a real script, run from the directory above it -----------------------
# The program is in a file and every argument goes in @ARGV, through the list
# form of system(), so no shell or cmd.exe parses any of it.
{
	my $sub = File::Spec->catdir($dir, 'sub');
	mkdir $sub or die "cannot make $sub: $!";
	my $script = File::Spec->catfile($sub, 's.pl');
	open my $fh, '>', $script or die "cannot write $script: $!";
	print {$fh} "use Stats::LikeR qw(write_table);\n",
		"write_table([['a'], [1]], \$_, quiet => 1) for \@ARGV;\n";
	close $fh or die "cannot write $script: $!";
	my @inc = map { '-I' . File::Spec->rel2abs($_) } grep { !ref $_ } @INC;
	my $tex = File::Spec->catfile($dir, 'child.tex');
	my @out = ($tex, $have_unzip ? File::Spec->catfile($dir, 'child.xlsx') : ());
	chdir $dir or die "cannot chdir to $dir: $!";
	my $want = File::Spec->catfile(Cwd::getcwd(), 'sub', 's.pl');
	my $rc = system($^X, @inc, File::Spec->catfile('sub', 's.pl'), @out);
	chdir $start or die "cannot chdir back to $start: $!";
	is($rc, 0, 'the child script ran');
	is(tex_banner($tex), "%written by $want",
		'perl sub/s.pl: the .tex names sub/s.pl, not <cwd>/s.pl');
	SKIP: {
		skip 'IO::Uncompress::Unzip (core) is needed', 1 unless $have_unzip;
		is(xlsx_banner($out[1]), "written by $want", 'perl sub/s.pl: the .xlsx names sub/s.pl too');
	}
}

done_testing();
