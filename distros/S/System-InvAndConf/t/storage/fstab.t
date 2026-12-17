#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf::Storage::Fstab;

my $F = 'System::InvAndConf::Storage::Fstab';

my $fstab = <<'END';
# Device	Mountpoint	FStype	Options	Dump	Pass#
/dev/ada0p2	/	ufs	rw	1	1
/dev/ada0p3.eli	none	swap	sw	0	0
nas:/old	/old	nfs	ro	0	0
tmpfs	/mnt/my\040files	tmpfs	rw,size=1g

nas:/old	/old	nfs	rw	0	0
END

my @entries = $F->can('parse')->($fstab);
is( scalar(@entries), 5, 'comments and blanks left out' );
is_deeply( $entries[0],
	{ device => '/dev/ada0p2', mountpoint => '/', fstype => 'ufs', options => 'rw', dump => 1, pass => 1 },
	'fields' );
is( $entries[3]{mountpoint},         '/mnt/my files',        'escapes undone' );
is( $entries[3]{dump},               undef,                  'dump and pass may be left out' );
is( $F->can('key')->( $entries[1] ), 'swap:/dev/ada0p3.eli', 'swap keyed by device' );
is( $F->can('key')->( $entries[2] ), 'mount:/old',           'mounts by mount point' );

is(
	$F->can('line')
		->( { device => 'tmpfs', mountpoint => '/mnt/my files', fstype => 'tmpfs', options => 'size=2g' } ),
	"tmpfs\t/mnt/my\\040files\ttmpfs\tsize=2g\t0\t0",
	'line escaped, dump and pass defaulted'
);

my $new = $F->can('edit')->(
	$fstab,
	set => {
		'mount:/old' => { device => 'nas:/new', mountpoint => '/old', fstype => 'nfs', options => 'ro,soft' },
		'mount:/srv' => { device => 'nas:/srv', mountpoint => '/srv', fstype => 'nfs', options => 'ro' },
	},
	absent => ['swap:/dev/ada0p3.eli'],
);
is( $new, <<"END", 'edited a key at a time, the rest as it was' );
# Device	Mountpoint	FStype	Options	Dump	Pass#
/dev/ada0p2	/	ufs	rw	1	1
nas:/new	/old	nfs	ro,soft	0	0
tmpfs	/mnt/my\\040files	tmpfs	rw,size=1g

nas:/srv	/srv	nfs	ro	0	0
END
is(
	$F->can('edit')->(
		undef,
		set => { 'mount:/a' => { device => 'tmpfs', mountpoint => '/a', fstype => 'tmpfs', options => 'rw' } }
	),
	"tmpfs\t/a\ttmpfs\trw\t0\t0\n",
	'from nothing'
);
is( $F->can('edit')->( "x /a nfs ro\n", absent => ['mount:/a'] ), '', 'down to nothing' );

ok( $F->can('has_option')->( 'rw,size=2g',    'size' ),   'option with a value' );
ok( !$F->can('has_option')->( 'rw,noautofoo', 'noauto' ), 'whole names only' );

foreach my $good (qw(/ /srv/nfs /mnt/a.b)) {
	ok( $F->can('valid_mountpoint')->($good), 'mount point ' . $good );
}
foreach my $bad ( 'srv', '/srv/', '/a/../b', '/a b', '/a#b', '//a', undef ) {
	ok( !$F->can('valid_mountpoint')->($bad), 'bad mount point ' . ( $bad // 'undef' ) );
}
foreach my $good ( 'nas:/export', 'UUID=3f1c', '//host/share', 'tmpfs', '/dev/ada0p3' ) {
	ok( $F->can('valid_device')->($good), 'device ' . $good );
}
foreach my $bad ( '', '-o', 'a b', 'a#b' ) {
	ok( !$F->can('valid_device')->($bad), 'bad device "' . $bad . '"' );
}
ok( $F->can('valid_fstype')->('fuse.sshfs'),                   'fstype' );
ok( !$F->can('valid_fstype')->('NFS'),                         'bad fstype' );
ok( $F->can('valid_options')->('ro,soft,x-systemd.automount'), 'options' );
ok( !$F->can('valid_options')->('ro,,soft'),                   'bad options' );

done_testing();
