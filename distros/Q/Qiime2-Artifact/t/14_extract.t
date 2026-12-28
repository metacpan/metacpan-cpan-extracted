use strict;
use warnings;
use Qiime2::Artifact;
use Test::More;
use File::Temp qw(tempdir);
use FindBin qw($Bin);

my $file = "$Bin/../data/table.qza";

SKIP: {
	skip "missing input file" unless (-e "$file");
	my $artifact = Qiime2::Artifact->new({ filename => "$file" });
	ok($artifact->{loaded} == 1, 'Artifact was loaded');

	my $dir = tempdir(CLEANUP => 1);
	my $out = "$dir/feature-table.biom";
	ok($artifact->extract_file('feature-table.biom', $out), 'Data file extracted');
	ok(-s $out == 125071, 'Extracted file has expected size');

	eval {
		$artifact->extract_file('missing-file.txt', "$dir/missing.txt");
	};
	ok($@, 'Extracting a missing file fails');
}

done_testing();
