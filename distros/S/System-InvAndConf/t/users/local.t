#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Path   qw(make_path);
use File::Slurp  qw(write_file);
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Users;
use System::InvAndConf::Users::Inventory::Local;

my $L   = 'System::InvAndConf::Users::Inventory::Local';
my $key = 'ssh-ed25519 ' . encode_base64( pack( 'N/a* N/a*', 'ssh-ed25519', 'k' x 32 ), '' ) . ' jdoe@laptop';

# Linux
my $users
	= $L->can('parse_passwd')
	->(   "root:x:0:0:root:/root:/bin/bash\n"
		. "# a comment\n"
		. "+nis\n"
		. "jdoe:x:2001:2001:Jane Doe,,,:/home/jdoe:/bin/sh\n"
		. "locked:x:2002:2002::/home/locked:/bin/sh\n"
		. "nopass:x:2003:2003::/home/nopass:/bin/sh\n"
		. "bad:x:notanumber:1::/:/bin/sh\n" );
is_deeply(
	[ sort( keys( %{$users} ) ) ],
	[qw(jdoe locked nopass root)],
	'passwd users, comments and NIS lines skipped'
);
is( $users->{jdoe}{comment}, 'Jane Doe,,,', 'GECOS kept as is' );
$L->can('parse_shadow')->(
	$users,
	"root:\$6\$salt\$hash:19000:0:99999:7:::\n"
		. "jdoe:\$y\$j9T\$salt\$hash:19000:0:99999:7::20089:\n"
		. "locked:!\$6\$salt\$hash:19000:0:99999:7:::\n"
		. "nopass:!:19000:0:99999:7:::\n"
);
is( $users->{root}{hash},           '$6$salt$hash', 'hash' );
is( $users->{root}{password_set},   1,              'has a password' );
is( $users->{root}{locked},         0,              'not locked' );
is( $users->{jdoe}{expire},         '2025-01-01',   'expire days as a date' );
is( $users->{locked}{locked},       1,              '! locks' );
is( $users->{locked}{hash},         '$6$salt$hash', 'hash without the lock' );
is( $users->{nopass}{locked},       0,              '! alone is no password, not locked' );
is( $users->{nopass}{password_set}, 0,              'no password' );

my $groups = $L->can('parse_group')->("wheel:x:10:jdoe,root,jdoe\nops:x:2000:\n");
is_deeply( $groups->{wheel}, { name => 'wheel', gid => 10, members => [ 'jdoe', 'root' ] }, 'group members sorted' );
is_deeply( $groups->{ops}{members}, [],                                                     'no members' );

is_deeply( [ $L->can('parse_min_ids')->("UID_MIN\t\t\t 500\n#GID_MIN 9\n") ], [ 500,  1000 ], 'login.defs' );
is_deeply( [ $L->can('parse_min_ids')->("minuid = 2000\nmingid = 3000\n") ],  [ 2000, 3000 ], 'pw.conf' );
is_deeply( [ $L->can('parse_min_ids')->(undef) ],                             [ 1000, 1000 ], 'defaults' );

# FreeBSD
my $bsd
	= $L->can('parse_master_passwd')
	->(   "root:\$6\$salt\$hash:0:0::0:0:Charlie &:/root:/bin/sh\n"
		. "jdoe:*LOCKED*\$6\$salt\$hash:2001:2001:staff:0:1798761600:Jane Doe:/home/jdoe:/bin/sh\n"
		. "www:*:80:80::0:0:World Wide Web Owner:/nonexistent:/usr/sbin/nologin\n" );
is( $bsd->{jdoe}{locked},      1,                   '*LOCKED* locks' );
is( $bsd->{jdoe}{hash},        '$6$salt$hash',      'hash without the lock' );
is( $bsd->{jdoe}{login_class}, 'staff',             'login class' );
is( $bsd->{jdoe}{expire},      '2027-01-01',        'expire seconds as a date' );
is( $bsd->{root}{expire},      undef,               '0 is never' );
is( $bsd->{www}{password_set}, 0,                   '* is no password' );
is( $bsd->{www}{shell},        '/usr/sbin/nologin', 'shell' );

# jail keys output
is_deeply(
	$L->can('parse_jail_keys')->("/root/.ssh/authorized_keys\n4\na\nb\n/home/jdoe/.ssh/authorized_keys\n0\n"),
	{ '/root/.ssh/authorized_keys' => "a\nb\n", '/home/jdoe/.ssh/authorized_keys' => '' },
	'jail keys by path, contents with newlines kept'
);
is( $L->can('parse_jail_keys')->("/root/.ssh/authorized_keys\n40\nshort"), undef, 'cut short' );
is( $L->can('parse_jail_keys')->("/x\nnope\n"),                            undef, 'not a size' );
is_deeply( $L->can('parse_jail_keys')->(''), {}, 'nothing' );
is_deeply(
	$L->can('parse_jail_keys')->("/home/jdoe/.ssh/authorized_keys\nunsafe\n/root/.ssh/authorized_keys\n2\na\n"),
	{ '/home/jdoe/.ssh/authorized_keys' => undef, '/root/.ssh/authorized_keys' => "a\n" },
	'a jail file not read is undef'
);

# a fake Linux root
my $root = tempdir( CLEANUP => 1 );
make_path( "$root/etc", "$root/home/jdoe/.ssh", "$root/home/other/.ssh/authorized_keys" );
write_file( "$root/etc/passwd",
	"root:x:0:0:root:/root:/bin/bash\njdoe:x:2001:2001::/home/jdoe:/bin/sh\nother:x:2002:2002::/home/other:/bin/sh\n"
);
write_file( "$root/etc/group",                      "jdoe:x:2001:\nops:x:2000:jdoe\n" );
write_file( "$root/etc/login.defs",                 "UID_MIN 1000\n" );
write_file( "$root/home/jdoe/.ssh/authorized_keys", "# mine\n" . $key . "\n" );
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $facts = $L->collect( os => 'linux', keys => 1 );
	is( $facts->{password_known}, 0,                        'no shadow, passwords not known' );
	is( $facts->{keys}{jdoe},     "# mine\n" . $key . "\n", 'keys read' );
	is( $facts->{keys}{root},     '',                       'no file, no keys' );
	is( $facts->{keys}{other},    undef,                    'not a file, not known' );

	# what root could read that the user could not, never read
	my $secret = "$root/etc/secret";
	write_file( $secret, "root only\n" );
	make_path( "$root/home/linker/.ssh", "$root/home/hardlinker/.ssh", "$root/home/dirlinker" );
	symlink( $secret, "$root/home/linker/.ssh/authorized_keys" )   or die $OS_ERROR;
	link( $secret, "$root/home/hardlinker/.ssh/authorized_keys" )  or die $OS_ERROR;
	symlink( "$root/home/jdoe/.ssh", "$root/home/dirlinker/.ssh" ) or die $OS_ERROR;
	my $linked = $L->can('read_host_keys')->(
		{
			linker     => { home => '/home/linker' },
			hardlinker => { home => '/home/hardlinker' },
			dirlinker  => { home => '/home/dirlinker' },
			jdoe       => { home => '/home/jdoe' },
		}
	);
	is( $linked->{linker},     undef,                    'a symlinked authorized_keys is not read' );
	is( $linked->{hardlinker}, undef,                    'a hard linked authorized_keys is not read' );
	is( $linked->{dirlinker},  undef,                    'a symlinked .ssh is not read' );
	is( $linked->{jdoe},       "# mine\n" . $key . "\n", 'a plain one still is' );

	my $list = System::InvAndConf::Users->collect( os => 'linux' );
	my ($jdoe) = grep { $_->{name} eq 'jdoe' } @{ $list->{users} };
	is( $jdoe->{primary_group}, 'jdoe', 'primary group by name' );
	is_deeply( $jdoe->{groups}, ['ops'], 'supplementary groups' );
	is( $jdoe->{locked},                  undef, 'locked not known without the shadow' );
	is( scalar( @{ $jdoe->{ssh_keys} } ), 1,     'one key' );
	like( $jdoe->{ssh_keys}[0], qr/\Assh-ed25519 SHA256:/, 'as a fingerprint' );
	ok( !grep( { exists( $_->{hash} ) } @{ $list->{users} } ), 'no hashes listed' );
	my ($other) = grep { $_->{name} eq 'other' } @{ $list->{users} };
	is( $other->{ssh_keys}, undef, 'keys not known' );
	is_deeply( [ map { $_->{name} } @{ $list->{groups} } ], [ 'jdoe', 'ops' ], 'groups sorted' );

	write_file( "$root/etc/shadow", "jdoe:!\$6\$s\$h:1::::::\n" );
	$list = System::InvAndConf::Users->collect( os => 'linux', keys => 0 );
	($jdoe) = grep { $_->{name} eq 'jdoe' } @{ $list->{users} };
	is( $jdoe->{locked},   1,     'locked known with the shadow' );
	is( $jdoe->{ssh_keys}, undef, 'keys not read' );

	unlink("$root/etc/passwd");
	is( System::InvAndConf::Users->collect( os => 'linux' ), undef, 'no passwd, nothing' );
}
ok( !eval { $L->collect( os => 'linux', target => { jail => 'www' } ); 1 }, 'no jails on Linux' );

done_testing;
