package System::InvAndConf::Users::Inventory::Local;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Users::Type';
use POSIX                    qw(strftime);
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Users::Inventory::Local - reading the local users, groups, and authorized keys of the host or a jail

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The UID and GID local accounts start at, if the system does not say.
our $MIN_ID = 1000;

# Run inside a jail via jexec, printing each authorized_keys file named
# that exists as its path, its size, and its contents, so files with
# any contents can be told apart.
our $JAIL_KEYS_SCRIPT = <<'EOF_SH';
for f; do
	# a symlink or hard link the user made could show them a file they can
	# not read once merged with keys and written back as theirs
	if [ -L "$f" ] || [ -L "${f%/*}" ]; then
		printf '%s\nunsafe\n' "$f"
	elif [ -f "$f" ] && [ "$(stat -f %l "$f")" != 1 ]; then
		printf '%s\nunsafe\n' "$f"
	elif [ -f "$f" ]; then
		n=$(wc -c < "$f") || continue
		printf '%s\n%d\n' "$f" $n
		head -c $n -- "$f"
	fi
done
EOF_SH

=head1 SYNOPSIS

    use System::InvAndConf::Users::Inventory::Local;

    my $facts = System::InvAndConf::Users::Inventory::Local->collect;
    my $jail  = System::InvAndConf::Users::Inventory::Local->collect( target => { jail => 'www' }, keys => 1 );

=head1 DESCRIPTION

Reads the users and groups from the local files, never via NSS, so
users from LDAP or NIS are not taken as local ones. Password hashes are
read too, for L<System::InvAndConf::Users::Config> to tell if one needs setting,
and are never returned by L<System::InvAndConf::Users/collect>.

- Linux :: C</etc/passwd>, C</etc/shadow>, and C</etc/group>, with
C<UID_MIN> and C<GID_MIN> from C</etc/login.defs>.

- FreeBSD :: C</etc/master.passwd> and C</etc/group>, with C<minuid>
and C<mingid> from C</etc/pw.conf>. For a jail, C<pw usershow -a> and
C<pw groupshow -a> run inside it via C<jexec>.

A user's authorized keys are read from C<~/.ssh/authorized_keys>, for
a jail from inside it.

=head1 METHODS

=head2 collect

Returns a hash ref of the below, or undef if the users can not be read,
such as for a jail that is not running.

- users :: Hash ref of names to hash refs of C<name>, C<uid>, C<gid>,
C<home>, C<shell>, C<comment>, C<login_class>, FreeBSD only, C<expire>,
as C<YYYY-MM-DD> or undef for never, C<hash>, the password hash with any
lock marker taken off, C<locked>, 1 if the password is locked, and
C<password_set>, 1 if it has a password hash.

- groups :: Hash ref of names to hash refs of C<name>, C<gid>, and
C<members>, a sorted array ref of the users that have it as a
supplementary group.

- password_known :: 1 if the password hashes could be read, from
C</etc/shadow> or C</etc/master.passwd>, which needs root, else 0, in
which case every user is taken to have no password.

- keys :: Hash ref of user names to the contents of their
authorized_keys, C<''> if there is none, or undef if it could not be
read. As a whole undef if a jail's keys could not be read. Only with the
C<keys> option.

- keys_known :: 1 if the keys were read.

- min_uid, min_gid :: Where local accounts start, below which are
system ones.

Takes C<target>, C<keys>, if true the authorized keys are read, and the
options of L<System::InvAndConf::Type/backend>.

    my $facts = System::InvAndConf::Users::Inventory::Local->collect( keys => 1 );

=head1 FUNCTIONS

=head2 parse_passwd

Parses C</etc/passwd> contents. Returns a hash ref of names to hash
refs as for L</collect>, without the password fields.

    my $users = parse_passwd("root:x:0:0:root:/root:/bin/bash\n");

=cut

sub parse_passwd {
	my ($content) = @_;

	my %users;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		# Comments, blank lines, and NIS +/- lines are skipped.
		next if $line =~ /\A\s*(?:#|\z)/;
		next if $line =~ /\A[+-]/;
		my @fields = split( /:/, $line, -1 );
		next if scalar(@fields) < 7;
		next if $fields[2] !~ /\A[0-9]+\z/;
		next if $fields[3] !~ /\A[0-9]+\z/;
		$users{ $fields[0] } = {
			name         => $fields[0],
			uid          => 0 + $fields[2],
			gid          => 0 + $fields[3],
			comment      => $fields[4],
			home         => $fields[5],
			shell        => $fields[6],
			expire       => undef,
			hash         => undef,
			locked       => 0,
			password_set => 0,
		};
	} ## end foreach my $line ( split( /\n/, $content // '' ...))

	return \%users;
} ## end sub parse_passwd

=head2 parse_shadow

Adds the password fields from C</etc/shadow> contents to the users from
L</parse_passwd>. A hash starting with C<!> is locked, unless what
follows is empty or C<*>, which is no password at all. The expire date
is kept as C<YYYY-MM-DD>.

    parse_shadow( $users, "root:\$6\$...:19000:0:99999:7:::\n" );

=cut

sub parse_shadow {
	my ( $users, $content ) = @_;

	foreach my $line ( split( /\n/, $content // '' ) ) {
		my @fields = split( /:/, $line, -1 );
		next if scalar(@fields) < 8;
		next if !defined( $users->{ $fields[0] } );
		my $user   = $users->{ $fields[0] };
		my $hash   = $fields[1];
		my $marked = 0;
		if ( $hash =~ s/\A!+// ) {
			$marked = 1;
		}
		$user->{hash} = $hash;
		if ( $hash ne '' && $hash ne '*' ) {
			$user->{password_set} = 1;
			$user->{locked}       = $marked;
		}
		if ( $fields[7] =~ /\A[0-9]+\z/ ) {
			$user->{expire} = strftime( '%Y-%m-%d', gmtime( $fields[7] * 86400 ) );
		}
	} ## end foreach my $line ( split( /\n/, $content // '' ...))

	return $users;
} ## end sub parse_shadow

=head2 parse_master_passwd

Parses FreeBSD C</etc/master.passwd> contents, or the output of C<pw
usershow -a>. Returns a hash ref as for L</collect>. A hash starting
with C<*LOCKED*> is locked, and C<*> or empty is no password.

    my $users = parse_master_passwd("root:\$6\$...:0:0::0:0:Charlie &:/root:/bin/sh\n");

=cut

sub parse_master_passwd {
	my ($content) = @_;

	my %users;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		# Comments, blank lines, and NIS +/- lines are skipped.
		next if $line =~ /\A\s*(?:#|\z)/;
		next if $line =~ /\A[+-]/;
		my @fields = split( /:/, $line, -1 );
		next if scalar(@fields) < 10;
		next if $fields[2] !~ /\A[0-9]+\z/;
		next if $fields[3] !~ /\A[0-9]+\z/;
		my $hash   = $fields[1];
		my $locked = 0;

		if ( $hash =~ s/\A\*LOCKED\*// ) {
			$locked = 1;
		}
		my $password_set = 0;
		if ( $hash ne '' && $hash ne '*' ) {
			$password_set = 1;
		}
		my $expire;
		if ( $fields[6] =~ /\A[0-9]+\z/ && $fields[6] > 0 ) {
			$expire = strftime( '%Y-%m-%d', gmtime( $fields[6] ) );
		}
		$users{ $fields[0] } = {
			name         => $fields[0],
			uid          => 0 + $fields[2],
			gid          => 0 + $fields[3],
			login_class  => $fields[4],
			comment      => $fields[7],
			home         => $fields[8],
			shell        => $fields[9],
			expire       => $expire,
			hash         => $hash,
			locked       => $locked,
			password_set => $password_set,
		};
	} ## end foreach my $line ( split( /\n/, $content // '' ...))

	return \%users;
} ## end sub parse_master_passwd

=head2 parse_group

Parses C</etc/group> contents, or the output of C<pw groupshow -a>.
Returns a hash ref of names to hash refs of C<name>, C<gid>, and
C<members>.

    my $groups = parse_group("wheel:*:0:root,jdoe\n");

=cut

sub parse_group {
	my ($content) = @_;

	my %groups;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		# Comments, blank lines, and NIS +/- lines are skipped.
		next if $line =~ /\A\s*(?:#|\z)/;
		next if $line =~ /\A[+-]/;
		my @fields = split( /:/, $line, -1 );
		next if scalar(@fields) < 4;
		next if $fields[2] !~ /\A[0-9]+\z/;
		my %members;
		foreach my $member ( split( /,/, $fields[3] ) ) {
			if ( $member ne '' ) {
				$members{$member} = 1;
			}
		}
		$groups{ $fields[0] } = {
			name    => $fields[0],
			gid     => 0 + $fields[2],
			members => [ sort( keys(%members) ) ],
		};
	} ## end foreach my $line ( split( /\n/, $content // '' ...))

	return \%groups;
} ## end sub parse_group

=head2 parse_min_ids

Finds where local UIDs and GIDs start from C</etc/login.defs> or
C</etc/pw.conf> contents. Returns a list of the min UID and GID,
C<$MIN_ID> for either not given.

    my ( $min_uid, $min_gid ) = parse_min_ids("UID_MIN 1000\nGID_MIN 1000\n");

=cut

sub parse_min_ids {
	my ($content) = @_;

	my %found;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		# login.defs uses UID_MIN and GID_MIN, pw.conf minuid and mingid.
		if ( $line =~ /\A\s*([UG])ID_MIN\s*=?\s*([0-9]+)\s*\z/ ) {
			my $kind = lc($1);
			my $id   = $2;
			$found{$kind} = 0 + $id;
		} elsif ( $line =~ /\A\s*min([ug])id\s*=?\s*([0-9]+)\s*\z/ ) {
			my $kind = $1;
			my $id   = $2;
			$found{$kind} = 0 + $id;
		}
	} ## end foreach my $line ( split( /\n/, $content // '' ...))

	my $min_uid = $found{u} // $MIN_ID;
	my $min_gid = $found{g} // $MIN_ID;

	return ( $min_uid, $min_gid );
} ## end sub parse_min_ids

=head2 parse_jail_keys

Parses the output of C<$JAIL_KEYS_SCRIPT>. Returns a hash ref of paths
to contents, undef for a path it would not read, a symlink or hard
link, or undef if the output is not as expected, such as a file
changing while being read.

    my $files = parse_jail_keys("/root/.ssh/authorized_keys\n12\nssh-ed25519\n");

=cut

sub parse_jail_keys {
	my ($output) = @_;

	my %files;
	my $offset = 0;
	my $length = length( $output // '' );
	while ( $offset < $length ) {
		my $newline = index( $output, "\n", $offset );
		return undef if $newline < 0;
		my $path     = substr( $output, $offset, $newline - $offset );
		my $size_end = index( $output, "\n", $newline + 1 );
		return undef if $size_end < 0;
		my $size = substr( $output, $newline + 1, $size_end - $newline - 1 );
		if ( $size eq 'unsafe' ) {
			$files{$path} = undef;
			$offset = $size_end + 1;
			next;
		}
		return undef if $size !~ /\A[0-9]+\z/;
		# The contents must fit in what is left of the output.
		return undef if $size_end + 1 + $size > $length;
		$files{$path} = substr( $output, $size_end + 1, $size );
		$offset = $size_end + 1 + $size;
	} ## end while ( $offset < $length )

	return \%files;
} ## end sub parse_jail_keys

=head2 read_host_keys

Reads the authorized keys of each user on the host. Returns a hash ref
of names to the contents, C<''> for a user without the file, or undef
for one whose file is there but can not be read, or is a symlink, a
hard link, or in a C<.ssh> that is a symlink. Users whose home is not an
absolute path are given C<''>.

    my $keys = read_host_keys($users);

=cut

sub read_host_keys {
	my ($users) = @_;

	my %keys;
	foreach my $name ( keys( %{$users} ) ) {
		my $home = $users->{$name}{home} // '';
		$keys{$name} = '';
		next if $home !~ m{\A/};
		$home =~ s{/+\z}{};
		my $ssh_dir = System::InvAndConf::Util::root_path( $home . '/.ssh' );
		my $path    = $ssh_dir . '/authorized_keys';
		my @stat    = lstat($path);
		next if !@stat;
		$keys{$name} = undef;
		# Read as root, so a symlink or hard link the user made could show
		# them a file they can not read, such as /etc/shadow, once it is
		# merged with keys and written back as theirs.
		next if -l _ || !-f _ || $stat[3] != 1 || -l $ssh_dir;
		$keys{$name} = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
	} ## end foreach my $name ( keys( %{$users} ) )

	return \%keys;
} ## end sub read_host_keys

=head2 read_jail_keys

Reads the authorized keys of each user inside a jail, via C<jexec> and
C<$JAIL_KEYS_SCRIPT>. Returns a hash ref of names to the contents, C<''>
for a user without the file, undef for one whose file is a symlink or
hard link, or undef for all if they could not be read.

    my $keys = read_jail_keys( 'www', $users );

=cut

sub read_jail_keys {
	my ( $jail, $users ) = @_;

	my %paths;
	foreach my $name ( keys( %{$users} ) ) {
		my $home = $users->{$name}{home} // '';
		next if $home !~ m{\A/};
		# Homes of /, /nonexistent, and /var/empty are not looked in.
		next if $home =~ /\A\/(?:nonexistent|var\/empty)?\/*\z/;
		$home =~ s{/+\z}{};
		push( @{ $paths{ $home . '/.ssh/authorized_keys' } }, $name );
	}
	my %keys;
	foreach my $name ( keys( %{$users} ) ) {
		$keys{$name} = '';
	}
	return \%keys if !%paths;

	my @sorted_paths = sort( keys(%paths) );
	my @jexec_result
		= System::InvAndConf::Util::run_command_status( 'jexec', $jail, '/bin/sh', '-c', $JAIL_KEYS_SCRIPT, 'sh',
			@sorted_paths );
	my $output = $jexec_result[0];
	my $exit   = $jexec_result[1];
	return undef if !defined($output);
	return undef if $exit != 0;
	my $files = parse_jail_keys($output);
	return undef if !defined($files);

	foreach my $path ( keys(%paths) ) {
		next if !exists( $files->{$path} );
		foreach my $name ( @{ $paths{$path} } ) {
			$keys{$name} = $files->{$path};
		}
	}

	return \%keys;
} ## end sub read_jail_keys

1;
