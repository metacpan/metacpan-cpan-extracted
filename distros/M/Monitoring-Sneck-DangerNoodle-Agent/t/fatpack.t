#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use Monitoring::Sneck::DangerNoodle::Agent::FatPack;

if ( !eval { require App::FatPacker; 1 } ) {
	plan skip_all => 'App::FatPacker not installed';
}

my $build = \&Monitoring::Sneck::DangerNoodle::Agent::FatPack::build;
my $dir   = tempdir( CLEANUP => 1 );

my $missing_error = '';
if ( !eval { $build->( output => $dir . '/missing', include_dirs => [ $dir . '/nope' ] ); 1 } ) {
	$missing_error = $EVAL_ERROR;
}
like( $missing_error, qr/\Q$dir\E\/nope not found/, 'a missing include dir is refused' );

my $output = $dir . '/agent_dangernoodle';
my $built  = $build->( output => $output );
is( $built->{output}, $output, 'output is where it was written' );
ok( -x $output, 'it is executable' );
is( $built->{bytes}, -s $output, 'bytes is its size' );
ok( $built->{packed} > 100, 'the agent, System::InvAndConf, and their deps are packed' );
ok( ( grep { $_ eq 'IO::Socket::SSL' } @{ $built->{host_needs} } ), 'IO::Socket::SSL is left to the host' );
is_deeply( $built->{not_core_at_min}, [], 'nothing packed as core is missing from perl 5.22' );

# min_perl dotted or decimal, Sub::Util not being core until 5.22
foreach my $min_perl ( '5.10.1', 'v5.10.1', '5.010001' ) {
	my $old_built = $build->( output => $dir . '/old_perl', min_perl => $min_perl );
	ok( ( grep { $_ eq 'Sub::Util' } @{ $old_built->{not_core_at_min} } ),
		'Sub::Util not core in min_perl ' . $min_perl );
}
foreach my $min_perl ( '5.22', '5.22.x', 'five' ) {
	my $version_error = '';
	if ( !eval { $build->( output => $dir . '/bad_perl', min_perl => $min_perl ); 1 } ) {
		$version_error = $EVAL_ERROR;
	}
	like( $version_error, qr/"\Q$min_perl\E" is not a perl version/, 'min_perl ' . $min_perl . ' refused' );
}
ok( !-e $dir . '/bad_perl', 'nothing written for one refused' );

open( my $output_fh, '<', $output ) or die( 'opening ' . $output . ' failed: ' . $OS_ERROR );
my $first_line = <$output_fh>;
my $script     = do { local $INPUT_RECORD_SEPARATOR; <$output_fh> };
close($output_fh);
is( $first_line, "#!/usr/bin/env perl\n", 'it starts with a portable #! line' );
like( $script, qr/END_FATPACK_HTML_ENTITIES/, 'Mojo::Util has html_entities.txt inline' );
unlike( $script, qr{\$fatpacked\{"System/InvAndConf/Test\.pm"\}}, 'System::InvAndConf::Test is left out' );

my $help = `$EXECUTABLE_NAME $output help 2>&1`;
is( $CHILD_ERROR, 0, 'help runs' );
like( $help, qr/^\s+fatpack:/m,   'help lists fatpack' );
like( $help, qr/^\s+inventory:/m, 'help lists inventory' );

my $repack = `$EXECUTABLE_NAME $output fatpack -o $dir/again 2>&1`;
isnt( $CHILD_ERROR, 0, 'fatpack from a fatpacked agent fails' );
like( $repack, qr/can not build from a fatpacked agent/, 'and says why' );

done_testing();
