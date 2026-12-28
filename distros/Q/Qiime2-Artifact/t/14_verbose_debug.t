use strict;
use warnings;
use Qiime2::Artifact;
use Test::More;
use Data::Dumper;
use FindBin qw($Bin);


my $file = "$Bin/../data/table.qza";
print "Testing:\t$file\n";



SKIP: {
	skip "missing input file" unless (-e "$file");
	my $artifact = Qiime2::Artifact->new({
		filename   => "$file",
		verbose    => 1,
  });
	ok($artifact->{loaded} == 1, 'Artifact was loaded with verbose attribute');

	my $debug = Qiime2::Artifact->new({
		filename   => "$file",
		debug    => 1,
  });
	ok($debug->{loaded} == 1, 'Artifact was loaded with verbose attribute');

	eval {
		my $param_check = Qiime2::Artifact->new({
			filename   => "$file",
			debug      => 1,
			bad_param  => 1,
	  });
	
	};
	ok($@, "Artifact was not loaded because new() had an invalid parameter");
}


done_testing();
