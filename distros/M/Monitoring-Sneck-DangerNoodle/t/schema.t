#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English    qw(-no_match_vars);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Test::More;

# Result classes left behind by older installs, at the end of @INC as
# site_perl would be, one a retired static inventory table class and one
# of another name.
my $old_install;
my @warnings;

BEGIN {
	$old_install = tempdir( CLEANUP => 1 );
	my $result_dir = $old_install . '/Monitoring/Sneck/DangerNoodle/Schema/Result';
	make_path($result_dir);
	my %stale = (
		InventoryAgentSettingHistory => 'inventory_agent_settings_history',
		RetiredWidget                => 'retired_widgets',
	);
	foreach my $class ( sort( keys(%stale) ) ) {
		open( my $fh, '>', $result_dir . '/' . $class . '.pm' ) or die($OS_ERROR);
		print $fh 'package Monitoring::Sneck::DangerNoodle::Schema::Result::'
			. $class . ";\n"
			. "use base 'DBIx::Class::Core';\n"
			. "__PACKAGE__->table('"
			. $stale{$class} . "');\n"
			. "__PACKAGE__->add_columns('id');\n"
			. "__PACKAGE__->set_primary_key('id');\n1;\n";
		close($fh);
	} ## end foreach my $class ( sort( keys(%stale) ) )
	push( @INC, $old_install );
	$SIG{__WARN__} = sub { push( @warnings, $_[0] ) };
} ## end BEGIN

use Monitoring::Sneck::DangerNoodle::Schema;

my $S       = 'Monitoring::Sneck::DangerNoodle::Schema';
my %sources = map { $_ => 1 } $S->sources;

ok( !$sources{InventoryAgentSettingHistory}, 'retired inventory table class from a old install dropped' );
ok( !$sources{RetiredWidget},                'other class from a old install dropped' );
ok( $sources{Slug} && $sources{SlugHistory}, 'current classes kept' );
ok(
	$sources{InventoryAreaRow}
		&& $sources{InventoryAreaRowHistory}
		&& $sources{InventoryAreaSection}
		&& $sources{InventoryTable},
	'current Inventory classes kept'
);
ok( ( grep { /\AInvArea/ } keys(%sources) ), 'generated inventory classes registered' );
# A real older install in @INC adds its own stale classes to the two here.
my @stale_warnings = grep { /ignoring [0-9]+ stale DangerNoodle result classes/ } @warnings;
is( scalar(@stale_warnings), 1, 'warned once' );
my ($stale_count) = ( $stale_warnings[0] // '' ) =~ /ignoring ([0-9]+) stale/;
cmp_ok( $stale_count // 0, '>=', 2, 'counting those of the old install' );

my $dir = 'lib/Monitoring/Sneck/DangerNoodle/Schema/Result/';
is( $S->can('stale_class')->( 'Slug',                $dir . 'Slug.pm', $dir ), 0, 'beside the schema, current' );
is( $S->can('stale_class')->( 'InventoryBmcHistory', $dir . 'InventoryBmcHistory.pm', $dir ),
	1, 'retired inventory table class beside the schema, stale' );
is( $S->can('stale_class')->( 'InventoryTable', $dir . 'InventoryTable.pm', $dir ), 0, 'InventoryTable current' );
is( $S->can('stale_class')->( 'InventoryTableHistory', $dir . 'InventoryTableHistory.pm', $dir ),
	1, 'only InventoryTable itself' );
is( $S->can('stale_class')->( 'InventoryAreaRowHistory', $dir . 'InventoryAreaRowHistory.pm', $dir ),
	0, 'InventoryArea ones current' );
is(
	$S->can('stale_class')
		->( 'Slug', '/usr/local/lib/perl5/site_perl/Monitoring/Sneck/DangerNoodle/Schema/Result/Slug.pm', $dir ),
	1,
	'from another dir, stale'
);

done_testing;
