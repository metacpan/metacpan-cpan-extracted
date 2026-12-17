#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Memory::Inventory::Hugepages;

my $H = 'System::InvAndConf::Memory::Inventory::Hugepages';

my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

{
	my $root = tempdir( CLEANUP => 1 );
	my $dir  = '/sys/kernel/mm/hugepages';
	$put_in->( $root, $dir . '/hugepages-1048576kB/nr_hugepages',      "2\n" );
	$put_in->( $root, $dir . '/hugepages-1048576kB/free_hugepages',    "1\n" );
	$put_in->( $root, $dir . '/hugepages-1048576kB/resv_hugepages',    "0\n" );
	$put_in->( $root, $dir . '/hugepages-1048576kB/surplus_hugepages', "0\n" );
	$put_in->( $root, $dir . '/hugepages-2048kB/nr_hugepages',         "512\n" );
	$put_in->( $root, $dir . '/hugepages-2048kB/free_hugepages',       "500\n" );
	$put_in->( $root, $dir . '/hugepages-2048kB/resv_hugepages',       "4\n" );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		$H->collect( os => 'linux' ),
		[
			{ size => 2097152,    total => 512, free => 500, reserved => 4, surplus => undef },
			{ size => 1073741824, total => 2,   free => 1,   reserved => 0, surplus => 0 },
		],
		'sizes sorted, a count not there undef'
	);
}
{
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	is_deeply( $H->collect( os => 'linux' ), [], 'no hugepages dir' );
}
is( $H->collect( os => 'freebsd' ), undef, 'only of Linux, so undef on FreeBSD' );

done_testing;
