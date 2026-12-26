#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

BEGIN {
	use_ok('Log::Munger::WhichRuleFile') || print "Bail out!\n";
}

my $tests = 6;

my $worked = 0;
eval {
	my $file_location = Log::Munger::WhichRuleFile->rule_file_location( 'file' => 'postfix' );
	if ( !defined($file_location) ) {
		die(
			'Log::Munger::WhichRuleFile->rule_file_location(file=>"postfix") returned undef instead of the path to share/postfix.yaml'
		);
	}

	if (ref($file_location) ne ''){
		die('$file_location is of ref type "'.ref($file_location).'" and not ""');
	}
	
	if ($file_location !~ /\.yaml$/){
		die('"'.$file_location.'" does not end in .yaml');
	}

	if (! -f $file_location){
		die('"'.$file_location.'" does not exist or is not a file');
	}

	$worked = 1;
};
ok( $worked eq '1', 'rule file locate' ) or diag( "rule file locate test failed ... " . $@ );

$worked = 0;
eval {
	my $file_location
		= Log::Munger::WhichRuleFile->rule_file_location( 'file' => 'definitely_does_not_exist303d01df34' );
	if ( defined($file_location) ) {
		die('Log::Munger::WhichRuleFile->rule_file_location(file=>"definitely_does_not_exist303d01df34") returned "'.$file_location.'" instead of undef');
	}
	$worked = 1;
};
ok( $worked eq '1', 'rule file locate2' ) or diag( "rule file locate2 test failed ... " . $@ );

# a directory with a space in its path, which glob would split in two
{
	my $spaced_dir = tempdir( 'CLEANUP' => 1 ) . '/with space';
	mkdir($spaced_dir) || die( 'mkdir of "' . $spaced_dir . '" failed... ' . $! );
	foreach my $name ( 'spaced_rule.yaml', '.hidden_rule.yaml', 'not_a_rule.txt' ) {
		open( my $fh, '>', $spaced_dir . '/' . $name ) || die( 'open of "' . $name . '" failed... ' . $! );
		print {$fh} "---\nvars: {}\n";
		close($fh);
	}

	local $ENV{'LOG_MUNGER_RULES_DIR'} = $spaced_dir;
	my $available = Log::Munger::WhichRuleFile->available_rule_files;
	is(
		$available->{'spaced_rule'},
		$spaced_dir . '/spaced_rule.yaml',
		'available_rule_files: finds a file in a directory with a space in its path'
	);
	is(
		$available->{'spaced_rule'},
		Log::Munger::WhichRuleFile->rule_file_location( 'file' => 'spaced_rule' ),
		'available_rule_files: agrees with rule_file_location'
	);
	ok( !exists( $available->{'.hidden_rule'} ) && !exists( $available->{'not_a_rule'} ),
		'available_rule_files: skips hidden files and other suffixes' );
}

done_testing($tests);
