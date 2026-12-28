#!perl
# which galla the manager spawns... a bare galla_bin is the one beside the
# baphomet script, a service manager's PATH not being one to count on
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use FindBin    ();

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
}

use App::Baphomet ();

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/run', $dir . '/rules', $dir . '/bin', $dir . '/bin/adir' );
my $group = getgrgid( ( split( /\s+/, $) ) )[0] );

# the program a manager with the passed top level config line would exec, run
# as if the baphomet script were in $dir/bin
sub spawned {
	my ($line) = @_;

	open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
	print $config_fh qq{run_base_dir = "$dir/run"\nrules_dir = "$dir/rules"\nsocket_group = "$group"\n$line\n};
	close($config_fh);

	local $FindBin::RealBin = $dir . '/bin';
	my @cmd = App::Baphomet->new( 'config' => $dir . '/config.toml' )->_build_galla_cmd('sshd');
	return $cmd[0];
} ## end sub spawned

is( spawned(''), 'galla', 'with none beside the script the bare name is left to the PATH' );

foreach my $name ( 'galla', 'other', 'plain' ) {
	open( my $bin_fh, '>', $dir . '/bin/' . $name ) || die($!);
	print $bin_fh "#!/bin/sh\n";
	close($bin_fh);
	chmod( $name eq 'plain' ? 0644 : 0755, $dir . '/bin/' . $name ) || die($!);
}

is( spawned(''),                             $dir . '/bin/galla', 'the default is the one beside the script' );
is( spawned('galla_bin = "other"'),          $dir . '/bin/other', 'as is any other bare name' );
is( spawned('galla_bin = "plain"'),          'plain',             'one that can not be run is passed over' );
is( spawned('galla_bin = "adir"'),           'adir',              'and so is a dir' );
is( spawned('galla_bin = "/opt/bin/galla"'), '/opt/bin/galla',    'a full path is taken as it is' );
is( spawned('galla_bin = "./galla"'),        './galla',           'and a relative one' );

done_testing();
