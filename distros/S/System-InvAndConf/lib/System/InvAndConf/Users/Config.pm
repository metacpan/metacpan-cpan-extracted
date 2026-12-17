package System::InvAndConf::Users::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English    qw(-no_match_vars);
use List::Util qw(first);
use parent 'System::InvAndConf::Users::Type';
use System::InvAndConf::Steps                   qw();
use Time::Local                                 qw(timegm);
use System::InvAndConf::Util                    qw();
use System::InvAndConf::Target                  qw();
use System::InvAndConf::Users::Inventory::Local qw();
use System::InvAndConf::Users::Keys             qw();

=head1 NAME

System::InvAndConf::Users::Config - adding, changing, locking, and removing local users and groups

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What a user or group may be wanted as.
our %USER_STATES = (
	present => 1,
	locked  => 1,
	absent  => 1,
);
our %GROUP_STATES = (
	present => 1,
	absent  => 1,
);

# What password_update may be.
our %PASSWORD_UPDATES = (
	always    => 1,
	on_create => 1,
);

# The keys a user or group entry may have.
our %USER_KEYS = (
	state                => 1,
	uid                  => 1,
	group                => 1,
	groups               => 1,
	groups_exclusive     => 1,
	shell                => 1,
	home                 => 1,
	move_home            => 1,
	create_home          => 1,
	comment              => 1,
	expire               => 1,
	login_class          => 1,
	password_hash        => 1,
	password_hash_secret => 1,
	password_update      => 1,
	ssh_keys             => 1,
	ssh_keys_exclusive   => 1,
);
our %GROUP_KEYS = (
	state => 1,
	gid   => 1,
);

# The flags a target config may have, see Config.
our @FLAGS = qw(force allow_remove remove_home allow_move_home);

# Users and groups only removed or locked with force, besides those with
# ID 0 or an ID below where local ones start.
our @PROTECT        = qw(root toor);
our @PROTECT_GROUPS = qw(root wheel);

# Run as the user, from their home, writing ~/.ssh/authorized_keys from
# stdin. Running as the user means a symlink they own can never get
# anything written as root.
our $KEYS_SCRIPT = <<'EOF_SH';
umask 077
cd || exit 1
if [ -L .ssh ]; then echo "$HOME/.ssh is a symlink"; exit 1; fi
if [ ! -d .ssh ]; then mkdir .ssh || exit 1; fi
tmp=".ssh/authorized_keys.new.$$"
if ! cat > "$tmp"; then rm -f "$tmp"; exit 1; fi
mv -f "$tmp" .ssh/authorized_keys
EOF_SH

# Run as root, inside the jail for a jail, moving a home dir to a new
# path, given as $1, $2, and the user as $3. Refuses what a plain mv can
# not do safely.
our $MOVE_HOME_SCRIPT = <<'EOF_SH';
old=$1
new=$2
user=$3
if [ ! -e "$old" ]; then echo "$old is not there, nothing to move"; exit 0; fi
if [ -L "$old" ]; then echo "$old is a symlink"; exit 1; fi
if [ -e "$new" ]; then echo "$new is already there"; exit 1; fi
mount=$(df -P "$old" | awk 'NR == 2 { print $6 }')
if [ "$mount" = "$old" ]; then echo "$old is its own mountpoint"; exit 1; fi
if command -v pgrep > /dev/null 2>&1 && pgrep -U "$user" > /dev/null 2>&1; then
	echo "$user has processes running"
	exit 1
fi
mkdir -p -- "$(dirname -- "$new")" || exit 1
mv -- "$old" "$new"
EOF_SH

=head1 SYNOPSIS

    use System::InvAndConf::Users::Config;

    my @errors = System::InvAndConf::Users::Config->check_config($config);
    my $plan   = System::InvAndConf::Users::Config->plan( config => { %{$config}, allow_remove => 1 } );
    my $result = System::InvAndConf::Users::Config->apply($plan);

    # the host, and inside a FreeBSD jail, in one plan
    my $plan = System::InvAndConf::Users::Config->plan(
        config => { users => { ... }, jails => { www => { users => { ... } } } } );

=head1 DESCRIPTION

Sets up local users and groups as a config says, in two steps, so what
will be run can be looked at or logged first:

- L</plan> :: Works out the commands from what is there now. Nothing is
run.

- L</apply> :: Runs them.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Password hashes and keys go in on stdin, never as args,
so they are not in the process list or the plan's commands. Anything
but a dry-run plan needs root.

The targets are the host and, on FreeBSD, each running jail named under
C<jails> in the config, changed from inside it via C<jexec>, all in one
plan.

=head2 Config

A hash ref of...

- groups :: Hash ref of group names to hash refs of...

=over 4

- state :: C<present> or C<absent>. Default :: present

- gid :: The GID.

=back

- users :: Hash ref of user names to hash refs of...

=over 4

- state :: C<present>, C<locked>, or C<absent>. Default :: present

- uid :: The UID.

- group :: The primary group's name.

- groups :: Array ref of supplementary group names.

- groups_exclusive :: If true, the user is also taken out of groups not
in C<groups>, else they are only added to them. Default :: 0

- home :: The home dir. An existing user's home is only changed in the
passwd file, unless C<move_home> is set.

- move_home :: When an existing user's home changes, move what is in it,
if the plan has C<allow_move_home>. Without that, the home is left as
it is, skipped saying so without failing. See L</Moving Homes>.
Default :: 0

- create_home :: For a new user, create the home dir. Default :: 1

- shell, comment :: The login shell and comment, or GECOS.

- expire :: C<YYYY-MM-DD> the account expires on, or C<never>.

- login_class :: FreeBSD only, the login class, C<''> for the default.

- password_hash :: The password as a crypt hash, such as C<$6$...>,
C<$2b$...>, or C<$y$...>, or C<*> for none.

- password_hash_secret :: Not taken here. It names a secret for
whatever hands the config out to fill in as C<password_hash>, so a
config still having it is refused.

- password_update :: C<always>, setting the hash whenever it differs,
or C<on_create>, only for a new user, so a password changed by the user
is left alone. Default :: always

- ssh_keys :: Array ref of C<authorized_keys> lines.

- ssh_keys_exclusive :: If true, keys not in C<ssh_keys> are removed,
else they are kept and the ones given added. A key already there with
other options or another comment is replaced by the one given.
Default :: 0

=back

- force :: Do what is otherwise refused, see L</Refused Without force>.

- allow_remove :: Remove users and groups wanted absent. Without it,
each is skipped saying so.

- remove_home :: When removing a user, remove their home dir too.

- allow_move_home :: Move the homes of users with C<move_home> whose
home changes.

- jails :: FreeBSD only. Jail names to hash refs of their own
C<groups>, C<users>, and flags, as above, for inside each. The host's
flags are not used there.

Keys left out are left alone. A target given neither C<groups> nor
C<users> is left alone, so a config of only C<jails> does not touch the
host.

C<locked> locks the password, so it can not be used to log in. On
Linux, a user without a password has nothing to lock. Key logins still
work, so to stop those too, set C<expire> to a past date or remove the
keys.

=head2 Order

For each target, in this order...

- groups :: Groups wanted that are not there are added, and those with
another GID changed.

- users :: Users wanted that are not there are added, and those that
differ changed, then passwords set, keys written, and passwords locked
or unlocked.

- remove users :: Only with C<allow_remove>. With C<remove_home>, their
home dirs go too.

- remove groups :: Only with C<allow_remove>.

=head2 Moving Homes

A home is moved by a shell run as root, inside the jail for a jail,
before the passwd file is changed. It refuses, failing the plan's steps,
if the new path is there, the old one is a symlink or its own
mountpoint, such as a ZFS dataset, or the user has processes running,
where C<pgrep> is installed. An old home that is not there is not moved,
only changed in the passwd file. Moving a protected user's home needs
C<force>.

=head2 Refused Without force

So a config can not lock out the host by mistake, these are skipped and
fail the plan unless C<force> is given...

- Removing or locking C<root>, C<toor>, those given in C<protect>, such
as the user the caller runs as, and users with UID 0 or a UID below
where local ones start. The same goes for removing C<root>, C<wheel>,
and groups with a GID below where local ones start.

- Changing a UID or GID, as files keep the old one.

- A user or group not in the local files, but by that name from NSS,
such as LDAP, so a local one would shadow it. Only checked for the host.

- C<ssh_keys_exclusive> with no keys, which would remove every key a
user has.

=head2 Per OS

- FreeBSD :: C<pw useradd>, C<usermod>, C<userdel>, C<groupadd>,
C<groupmod>, C<groupdel>, C<lock>, and C<unlock>, and C<pw usermod -H 0>
for the hash. In a jail, each via C<jexec>.

- Linux :: C<useradd>, C<usermod>, C<userdel>, C<groupadd>,
C<groupmod>, C<groupdel>, C<usermod -L> and C<-U> to lock and unlock,
and C<chpasswd -e> for the hash.

Keys are written by C</bin/sh> running as the user, into
C<~/.ssh/authorized_keys> via a temp file, C<~/.ssh> made 0700 if it is
not there. In a jail via C<jexec -l -U>.

=head1 METHODS

=head2 check_config

Checks a whole config, the host's C<groups>, C<users>, and flags, plus
C<jails>, a hash ref of jail names to hash refs of their own C<groups>,
C<users>, and flags. Returns a list of what is wrong, empty if it is fine. A
C<password_hash_secret> is refused, as that is for whatever hands the
config out to fill in as a C<password_hash>.

    my @errors = System::InvAndConf::Users::Config->check_config( { users => { jdoe => { state => 'gone' } } } );
    # ( 'state of user jdoe "gone" is not absent, locked, or present' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors = System::InvAndConf::Util::unknown_keys( $config, undef, qw(groups users jails), @FLAGS );
	my %host;
	foreach my $key ( qw(groups users), @FLAGS ) {
		if ( exists( $config->{$key} ) ) {
			$host{$key} = $config->{$key};
		}
	}
	push( @errors, check_target_config( \%host, '' ) );

	my $jails = $config->{jails} // {};
	if ( ref($jails) ne 'HASH' ) {
		push( @errors, 'jails is not a hash of jail names to hashes of groups and users' );
		return @errors;
	}
	foreach my $jail ( sort( keys( %{$jails} ) ) ) {
		if ( !System::InvAndConf::Util::valid_jail_name($jail) ) {
			push( @errors, 'jail name "' . $jail . '" is not valid' );
			next;
		}
		push( @errors, check_target_config( $jails->{$jail}, ' in jail ' . $jail ) );
	}

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs about the host, the hash ref from
L<System::InvAndConf::Users::Inventory::Local/collect> with the keys,
plus...

- jails :: On FreeBSD, each jail named under C<jails> of C<config> to
the same for it, or undef if its users can not be read, such as one not
running. Empty elsewhere.

- root :: True if running as root.

Dies if the host's users can not be read. Takes C<config> and the
options of L<System::InvAndConf::Type/backend>.

    my $facts = System::InvAndConf::Users::Config->facts( config => { jails => { www => {} } } );
    # { users => { ... }, groups => { ... }, ..., jails => { www => { users => { ... }, ... } }, root => 1 }

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $local = 'System::InvAndConf::Users::Inventory::Local';
	my $facts = $local->collect( %opts, target => {}, keys => 1 );
	die("the users could not be read\n") if !defined($facts);

	# Each jail the config names, on FreeBSD, undef for one whose users can
	# not be read, such as one not running, so plan can skip only it.
	$facts->{jails} = {};
	my $config = ref( $opts{config} ) eq 'HASH'    ? $opts{config}    : {};
	my $jails  = ref( $config->{jails} ) eq 'HASH' ? $config->{jails} : {};
	if ( ( $opts{os} // $OSNAME ) eq 'freebsd' ) {
		foreach my $jail ( sort( keys( %{$jails} ) ) ) {
			$facts->{jails}{$jail} = eval { $local->collect( %opts, target => { jail => $jail }, keys => 1 ) };
		}
	}

	# 1 if running as root, as changes need it.
	$facts->{root} = $EUID == 0 ? 1 : 0;

	return $facts;
} ## end sub facts

=head2 plan

Works out how to set the host and each jail up as a config says, the
host first, then each jail by name. Nothing is run. Dies saying why if
it can not be done at all, such as a config that is not valid, jails
off FreeBSD, or a C<target> given, as a jail goes in the config. A jail
whose users can not be read, or that has no tools to change them, is
skipped, failing the plan, and the rest still planned.

- config :: The config, see L</Config>. Required.

- protect :: Array ref of more user names only removed or locked with
force, such as the one running this.

- dry_run :: Only say what would be done. The steps are put in
C<not_run> instead, as none of the tools can show what they would do.
Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given. May have
C<nss>, a hash ref of C<users> and C<groups>, hash refs of names that
NSS knows but the local files do not, for tests, as may each of its
C<jails>.

- the options of L</facts> :: Such as C<os> and C<family>, which also pick
the backend. Used to find the facts when C<facts> is not given.

Returns a hash ref of...

- dry_run :: As given.

- skipped :: See L<System::InvAndConf::Steps/DESCRIPTION>.
C<kind> is C<user> or C<group>, or C<jail> for a jail skipped whole. A
refused change fails the plan. One in a jail has C<jail>, its name.

- steps :: See L<System::InvAndConf::Steps/DESCRIPTION>.
All are commands, the host's in the C<users> group, and a jail's in
C<users jail NAME>, so a failure stops only the rest of its target's.
A jail's also have C<jail>, its name, and their C<summary> ends in
C<in jail NAME>. Their C<item> is
the user or group name, and their C<name> one of C<group_add>,
C<group_mod>, C<user_add>, C<move_home>, C<user_mod>, C<password>,
C<ssh_keys>, C<lock>, C<unlock>, C<user_del>, or C<group_del>. Some
have C<stdin> or C<run_as>, see L<System::InvAndConf::Steps/run_step>.

- not_run :: For a dry run, the steps, as above.

    # on Linux, with jdoe already in ops
    my $plan = System::InvAndConf::Users::Config->plan(
        config => { users => { jdoe => { groups => ['wheel'], shell => '/bin/sh' }, olduser => { state => 'absent' } } } );
    # { dry_run => 0, not_run => [],
    #   skipped => [ { kind => 'user', name => 'olduser', why => 'not removed, removing is not allowed', fail => 0 } ],
    #   steps => [ { name => 'user_mod', kind => 'user', item => 'jdoe', summary => 'change groups, shell of user jdoe',
    #                group => 'users', command => [ 'usermod', '-G', 'ops,wheel', '-s', '/bin/sh', 'jdoe' ],
    #                env => { LC_ALL => 'C', PATH => '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' } } ] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	die("a jail's users are planned via jails in the config, not a target\n") if defined( $opts{target} );
	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'user', %opts );
	my $config = $opts{config};
	my $os     = $opts{os}        // $OSNAME;
	my $jails  = $config->{jails} // {};
	die("jails are only managed on FreeBSD\n") if %{$jails} && $os ne 'freebsd';

	# The default protected users, with those given added.
	my %protect;
	foreach my $name (@PROTECT) {
		$protect{$name} = 1;
	}
	if ( defined( $opts{protect} ) ) {
		foreach my $name ( @{ $opts{protect} } ) {
			$protect{$name} = 1;
		}
	}

	# The host, then each jail, each an array ref of its target, config,
	# and facts. The host's config is all but jails, a jail's its own,
	# flags included.
	my %host_config = %{$config};
	delete( $host_config{jails} );
	my @targets = ( [ {}, \%host_config, $facts ] );
	foreach my $jail ( sort( keys( %{$jails} ) ) ) {
		push( @targets, [ { jail => $jail }, $jails->{$jail} // {}, $facts->{jails}{$jail} ] );
	}

	my @steps;
	foreach my $entry (@targets) {
		my ( $target, $target_config, $target_facts ) = @{$entry};
		next if !exists( $target_config->{groups} ) && !exists( $target_config->{users} );
		my $jail = $target->{jail};
		if ( !defined($target_facts) ) {
			System::InvAndConf::Steps::skip( $plan, 'jail', $jail, 'its users could not be read, is it running?', 1 );
			next;
		}
		my $backend = $class->backend( %opts, target => $target );
		if ( !$backend->can_manage($target_facts) ) {
			die("no supported user tools found\n") if !defined($jail);
			System::InvAndConf::Steps::skip( $plan, 'jail', $jail, 'no supported user tools found in it', 1 );
			next;
		}

		# planned on its own, so what is a jail's can be marked as such
		my %state = (
			plan    => { skipped => [] },
			steps   => [],
			target  => $target,
			os      => $os,
			backend => $backend,
			facts   => $target_facts,
			config  => $target_config,
			protect => \%protect,
		);
		_plan_groups( \%state, $target_config->{groups} // {} );
		_plan_users( \%state, $target_config->{users}   // {} );
		_plan_removals( \%state, $target_config );

		# A failure stops the rest of the target's steps, as later ones
		# build on earlier ones, but not those of another target.
		foreach my $step ( @{ $state{steps} } ) {
			$step->{group} = 'users';
			next if !defined($jail);
			$step->{group} .= ' jail ' . $jail;
			$step->{jail} = $jail;
			$step->{summary} .= ' in jail ' . $jail;
		}
		if ( defined($jail) ) {
			$_->{jail} = $jail foreach @{ $state{plan}{skipped} };
		}
		push( @{ $plan->{skipped} }, @{ $state{plan}{skipped} } );
		push( @steps,                @{ $state{steps} } );
	} ## end foreach my $entry (@targets)
	System::InvAndConf::Steps::add_steps( $plan, @steps );

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. The steps are all in the
C<users> group, so a failure stops the rest.

    my $result = System::InvAndConf::Users::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 check_target_config

Checks the config of one target, a hash ref of C<groups>, C<users>, and
the flags, see L</Config>. Returns a list of what is wrong, empty if it is fine.

- config :: The hash ref.

- where :: What to add to errors to say where, such as C< in jail
www>, or C<''>.

    my @errors = check_target_config( { groups => { ops => { gid => 'x' } } }, '' );
    # ( 'gid of group ops "x" is not a number' )

=cut

sub check_target_config {
	my ( $config, $where ) = @_;

	$where //= '';
	if ( !defined($config) ) {
		$config = {};
	}
	return ( 'the config' . $where . ' is not a hash' ) if ref($config) ne 'HASH';

	my @errors = System::InvAndConf::Util::unknown_keys(
		$config,
		( $where eq '' ? undef : 'the config' . $where ),
		qw(groups users), @FLAGS
	);
	push( @errors, map { $_ . $where } System::InvAndConf::Util::flag_errors( $config, @FLAGS ) );

	my $groups = $config->{groups} // {};
	my %absent_groups;
	my %gids;
	if ( ref($groups) ne 'HASH' ) {
		push( @errors, 'groups' . $where . ' is not a hash of group names to hashes' );
		$groups = {};
	}
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		# How the group is named in errors.
		my $error_subject = 'group ' . $name . $where;
		if ( !valid_name($name) ) {
			push( @errors, 'group name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $entry = $groups->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $error_subject . ' is not a hash' );
			next;
		}
		push( @errors, System::InvAndConf::Util::unknown_keys( $entry, $error_subject, sort( keys(%GROUP_KEYS) ) ) );
		my $state = $entry->{state} // 'present';
		if ( ref($state) || !$GROUP_STATES{$state} ) {
			push( @errors, 'state of ' . $error_subject . ' "' . $state . '" is not absent or present' );
		} elsif ( $state eq 'absent' ) {
			$absent_groups{$name} = 1;
		}
		if ( defined( $entry->{gid} ) ) {
			if ( !_valid_id( $entry->{gid} ) ) {
				push( @errors, 'gid of ' . $error_subject . ' "' . $entry->{gid} . '" is not a number' );
			} elsif ( $state eq 'present' && defined( $gids{ $entry->{gid} } ) ) {
				push( @errors, 'gid of ' . $error_subject . ' is the same as group ' . $gids{ $entry->{gid} } . '\'s' );
			} elsif ( $state eq 'present' ) {
				$gids{ $entry->{gid} } = $name;
			}
		}
	} ## end foreach my $name ( sort( keys( %{$groups} ) ) )

	my $users = $config->{users} // {};
	if ( ref($users) ne 'HASH' ) {
		push( @errors, 'users' . $where . ' is not a hash of user names to hashes' );
		$users = {};
	}
	my %uids;
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		if ( !valid_name($name) ) {
			push( @errors, 'user name "' . $name . '"' . $where . ' is not valid' );
			next;
		}
		my $entry = $users->{$name};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, 'user ' . $name . $where . ' is not a hash' );
			next;
		}
		push( @errors, _user_errors( $name, $entry, $where, \%absent_groups ) );
		my $state = $entry->{state} // 'present';
		if ( !ref($state) && $state ne 'absent' && _valid_id( $entry->{uid} ) ) {
			if ( defined( $uids{ $entry->{uid} } ) ) {
				push( @errors,
					'uid of user ' . $name . $where . ' is the same as user ' . $uids{ $entry->{uid} } . '\'s' );
			} else {
				$uids{ $entry->{uid} } = $name;
			}
		}
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	return @errors;
} ## end sub check_target_config

=head2 valid_name

Returns 1 if a user or group name is safe to hand to the user tools,
otherwise 0. Letters, digits, and C<_ . -> are allowed, starting with a
letter or C<_>, at most 32 long.

    valid_name('jdoe');     # 1
    valid_name('-o');       # 0

=cut

sub valid_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 1 if $name =~ /\A[A-Za-z_][A-Za-z0-9_.\-]{0,31}\z/;
	return 0;
}

=head2 valid_password_hash

Returns 1 if a password hash is one the config may give, otherwise 0. A
crypt hash such as C<$6$salt$hash>, C<$2b$...>, or C<$y$...>, a
traditional DES one, or C<*> for no password.

    valid_password_hash('$6$saltsalt$abc...');    # 1
    valid_password_hash('hunter2');               # 0

=cut

sub valid_password_hash {
	my ($hash) = @_;

	return 0 if !defined($hash);
	return 0 if ref($hash);
	return 0 if length($hash) > 1024;
	return 1 if $hash eq '*';
	return 1 if $hash =~ /\A\$[A-Za-z0-9]+\$[^\s:\$][^\s:]*\z/;
	return 1 if $hash =~ /\A[.\/0-9A-Za-z]{13}\z/;
	return 0;
} ## end sub valid_password_hash

# _user_errors
#
# Checks one user entry of a config, for check_target_config.
#
# Args...
#   - name :: The user's name.
#   - entry :: Its hash ref.
#   - where :: As for check_target_config.
#   - absent_groups :: Hash ref of the group names wanted absent, which
#     the user may not be in.
#
# Returns a list of what is wrong, empty if it is fine.
#
# Example...
#   _user_errors( 'jdoe', { shell => 'sh' }, '', {} );    # ( 'shell of user jdoe is not an absolute path of letters, digits, and _ . + @ / -' )
sub _user_errors {
	my ( $name, $entry, $where, $absent_groups ) = @_;

	# How the user is named in errors.
	my $error_subject = 'user ' . $name . $where;
	my @errors        = System::InvAndConf::Util::unknown_keys( $entry, $error_subject, sort( keys(%USER_KEYS) ) );
	my $state         = $entry->{state} // 'present';
	if ( ref($state) || !$USER_STATES{$state} ) {
		push( @errors, 'state of ' . $error_subject . ' "' . $state . '" is not absent, locked, or present' );
	}
	if ( defined( $entry->{uid} ) && !_valid_id( $entry->{uid} ) ) {
		push( @errors, 'uid of ' . $error_subject . ' "' . $entry->{uid} . '" is not a number' );
	}
	if ( defined( $entry->{group} ) ) {
		if ( !valid_name( $entry->{group} ) ) {
			push( @errors, 'group of ' . $error_subject . ' is not a valid group name' );
		} elsif ( $absent_groups->{ $entry->{group} } ) {
			push( @errors, 'group of ' . $error_subject . ', ' . $entry->{group} . ', is wanted absent' );
		}
	}
	if ( defined( $entry->{groups} ) ) {
		if ( ref( $entry->{groups} ) ne 'ARRAY' ) {
			push( @errors, 'groups of ' . $error_subject . ' is not an array of group names' );
		} else {
			foreach my $group ( @{ $entry->{groups} } ) {
				if ( !valid_name($group) ) {
					push( @errors, 'groups of ' . $error_subject . ' has a group name that is not valid' );
				} elsif ( $absent_groups->{$group} ) {
					push( @errors, 'groups of ' . $error_subject . ' has ' . $group . ', which is wanted absent' );
				}
			}
		}
	} ## end if ( defined( $entry->{groups} ) )
	foreach my $key (qw(groups_exclusive move_home create_home ssh_keys_exclusive)) {
		next if System::InvAndConf::Util::is_flag( $entry->{$key} );
		push( @errors, $key . ' of ' . $error_subject . ' is not true or false' );
	}
	foreach my $key (qw(shell home)) {
		next if !defined( $entry->{$key} );
		if (   ref( $entry->{$key} )
			|| $entry->{$key} !~ m{\A/[A-Za-z0-9._+\@/\-]*\z}
			|| length( $entry->{$key} ) > 1024 )
		{
			push( @errors,
				$key . ' of ' . $error_subject . ' is not an absolute path of letters, digits, and _ . + @ / -' );
		}
	} ## end foreach my $key (qw(shell home))
	if (
		defined( $entry->{comment} )
		&& (   ref( $entry->{comment} )
			|| $entry->{comment} =~ /[:\x00-\x1f\x7f]/
			|| length( $entry->{comment} ) > 1024 )
		)
	{
		push( @errors, 'comment of ' . $error_subject . ' may not have : or control characters' );
	}
	if ( defined( $entry->{expire} ) && !defined( _expire_epoch( $entry->{expire} ) ) ) {
		push( @errors, 'expire of ' . $error_subject . ' is not YYYY-MM-DD or never' );
	}
	if ( defined( $entry->{login_class} )
		&& ( ref( $entry->{login_class} ) || $entry->{login_class} !~ /\A[A-Za-z0-9_.\-]{0,32}\z/ ) )
	{
		push( @errors, 'login_class of ' . $error_subject . ' is not valid' );
	}
	if ( defined( $entry->{password_hash_secret} ) ) {
		push( @errors, 'password_hash_secret of ' . $error_subject . ' was not filled in as a password_hash' );
	}
	if ( defined( $entry->{password_hash} ) && !valid_password_hash( $entry->{password_hash} ) ) {
		push( @errors, 'password_hash of ' . $error_subject . ' is not a crypt hash or *' );
	}
	if ( defined( $entry->{password_update} )
		&& ( ref( $entry->{password_update} ) || !$PASSWORD_UPDATES{ $entry->{password_update} } ) )
	{
		push( @errors, 'password_update of ' . $error_subject . ' is not always or on_create' );
	}
	if ( defined( $entry->{ssh_keys} ) ) {
		if ( ref( $entry->{ssh_keys} ) ne 'ARRAY' ) {
			push( @errors, 'ssh_keys of ' . $error_subject . ' is not an array of authorized_keys lines' );
		} else {
			my $number = 0;
			foreach my $line ( @{ $entry->{ssh_keys} } ) {
				$number++;
				next if System::InvAndConf::Users::Keys::valid($line);
				push( @errors, 'ssh_keys of ' . $error_subject . ' line ' . $number . ' is not a valid key' );
			}
		}
	} ## end if ( defined( $entry->{ssh_keys} ) )

	return @errors;
} ## end sub _user_errors

# _plan_groups
#
# Plans adding groups wanted present that are not there, and changing
# the GID of those that differ, for plan.
#
# Args...
#   - state :: The planning state hash ref of one target, as plan makes
#     it, of plan, a hash ref of that target's skipped, steps, target, os,
#     backend, facts, config, and protect.
#   - groups :: The config's groups hash ref.
#
# Returns nothing. Adds to the plan's steps and skipped, and sets
# state's will_have, a hash ref of the group names there after the
# group steps, for checking the users' groups.
#
# Example...
#   _plan_groups( \%state, { ops => { gid => 2000 } } );
sub _plan_groups {
	my ( $state, $groups ) = @_;

	my $facts = $state->{facts};
	my $local = $facts->{groups} // {};
	# The local groups by gid, and every group there will be once the
	# group steps are done.
	my %by_gid;
	my %will_have;
	foreach my $name ( keys( %{$local} ) ) {
		$by_gid{ $local->{$name}{gid} } = $name;
		$will_have{$name} = 1;
	}
	my $force   = $state->{config}{force};
	my $backend = $state->{backend};
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		my $entry = $groups->{$name};
		next if ( $entry->{state} // 'present' ) ne 'present';
		my $gid     = $entry->{gid};
		my $current = $local->{$name};
		if ( !defined($current) ) {
			if ( !$force && _nss_has( $state, 'groups', $name ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name,
					'not in the local files, but a group by that name comes from NSS', 1 );
				next;
			}
			if ( defined($gid) && defined( $by_gid{$gid} ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name,
					'gid ' . $gid . ' is already ' . $by_gid{$gid} . '\'s', 1 );
				next;
			}
			_step(
				$state, 'group_add', 'group', $name,
				'add group ' . $name,
				$backend->group_add( $state->{target}, $name, $gid )
			);
			$will_have{$name} = 1;
			next;
		} ## end if ( !defined($current) )
		next if !defined($gid);
		next if $gid == $current->{gid};
		if ( !$force ) {
			System::InvAndConf::Steps::skip(
				$state->{plan},
				'group',
				$name,
				'gid is '
					. $current->{gid}
					. ', changing it to '
					. $gid
					. ' needs force, as files keep the old one',
				1
			);
			next;
		} ## end if ( !$force )
		if ( defined( $by_gid{$gid} ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name,
				'gid ' . $gid . ' is already ' . $by_gid{$gid} . '\'s', 1 );
			next;
		}
		_step(
			$state, 'group_mod', 'group', $name,
			'change the gid of group ' . $name . ' to ' . $gid,
			$backend->group_mod( $state->{target}, $name, { gid => $gid } )
		);
	} ## end foreach my $name ( sort( keys( %{$groups} ) ) )
	$state->{will_have} = \%will_have;

	return;
} ## end sub _plan_groups

# _plan_users
#
# Plans adding and changing users wanted present or locked, then their
# passwords, keys, and locking, for plan.
#
# Args...
#   - state :: The planning state hash ref, as for _plan_groups, after it.
#   - users :: The config's users hash ref.
#
# Returns nothing. Adds to the plan's steps and skipped.
#
# Example...
#   _plan_users( \%state, { jdoe => { groups => ['wheel'] } } );
sub _plan_users {
	my ( $state, $users ) = @_;

	my $facts = $state->{facts};
	my $local = $facts->{users} // {};
	my %by_uid;
	foreach my $local_name ( keys( %{$local} ) ) {
		$by_uid{ $local->{$local_name}{uid} } = $local_name;
	}
	foreach my $name ( sort( keys( %{$users} ) ) ) {
		my $entry  = $users->{$name};
		my $wanted = $entry->{state} // 'present';
		next if $wanted eq 'absent';

		my @wanted_groups;
		if ( defined( $entry->{group} ) ) {
			push( @wanted_groups, $entry->{group} );
		}
		if ( defined( $entry->{groups} ) ) {
			push( @wanted_groups, @{ $entry->{groups} } );
		}
		my @missing;
		foreach my $group_name (@wanted_groups) {
			if ( !$state->{will_have}{$group_name} ) {
				push( @missing, $group_name );
			}
		}
		if ( defined( $missing[0] ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'group ' . $missing[0] . ' does not exist',
				1 );
			next;
		}
		if ( defined( $entry->{login_class} ) && $state->{os} ne 'freebsd' ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'login_class is only for FreeBSD', 1 );
			next;
		}
		my $current = $local->{$name};
		if ( !defined($current) ) {
			if ( !$state->{config}{force} && _nss_has( $state, 'users', $name ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name,
					'not in the local files, but a user by that name comes from NSS', 1 );
				next;
			}
			if ( defined( $entry->{uid} ) && defined( $by_uid{ $entry->{uid} } ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name,
					'uid ' . $entry->{uid} . ' is already ' . $by_uid{ $entry->{uid} } . '\'s', 1 );
				next;
			}
		} elsif ( defined( $entry->{uid} ) && $entry->{uid} != $current->{uid} ) {
			if ( !$state->{config}{force} ) {
				System::InvAndConf::Steps::skip(
					$state->{plan},
					'user',
					$name,
					'uid is '
						. $current->{uid}
						. ', changing it to '
						. $entry->{uid}
						. ' needs force, as files keep the old one',
					1
				);
				next;
			} ## end if ( !$state->{config}{force} )
			if ( defined( $by_uid{ $entry->{uid} } ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name,
					'uid ' . $entry->{uid} . ' is already ' . $by_uid{ $entry->{uid} } . '\'s', 1 );
				next;
			}
		} ## end elsif ( defined( $entry->{uid} ) && $entry->{...})

		if ( !defined($current) ) {
			_plan_user_add( $state, $name, $entry );
		} else {
			_plan_user_mod( $state, $name, $entry, $current );
		}
		_plan_user_access( $state, $name, $entry, $current );
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	return;
} ## end sub _plan_users

# _plan_user_add
#
# Plans adding a user, for _plan_users.
#
# Args...
#   - state :: The planning state hash ref.
#   - name :: The user's name.
#   - entry :: Its config hash ref.
#
# Returns nothing. Adds the user_add step.
#
# Example...
#   _plan_user_add( \%state, 'jdoe', { shell => '/bin/sh' } );
sub _plan_user_add {
	my ( $state, $name, $entry ) = @_;

	my %spec = ( create_home => 1 );
	foreach my $key (qw(uid group home shell comment expire login_class)) {
		$spec{$key} = $entry->{$key} if defined( $entry->{$key} );
	}
	# A group by the user's name would make the tools refuse to make one.
	if ( !defined( $spec{group} ) && $state->{will_have}{$name} ) {
		$spec{group} = $name;
	}
	if ( defined( $entry->{groups} ) ) {
		$spec{groups} = [ _unique( @{ $entry->{groups} } ) ];
	}
	if ( defined( $entry->{create_home} ) ) {
		$spec{create_home} = _bool( $entry->{create_home} );
	}
	_step(
		$state, 'user_add', 'user', $name,
		'add user ' . $name,
		$state->{backend}->user_add( $state->{target}, $name, \%spec )
	);

	return;
} ## end sub _plan_user_add

# _plan_user_mod
#
# Plans changing an existing user's passwd fields and groups, for
# _plan_users.
#
# Args...
#   - state :: The planning state hash ref.
#   - name :: The user's name.
#   - entry :: Its config hash ref.
#   - current :: Its hash ref from the facts.
#
# Returns nothing. Adds a user_mod step if anything differs.
#
# Example...
#   _plan_user_mod( \%state, 'jdoe', { shell => '/bin/sh' }, $facts->{users}{jdoe} );
sub _plan_user_mod {
	my ( $state, $name, $entry, $current ) = @_;

	my $groups = $state->{facts}{groups} // {};
	my %changes;
	if ( defined( $entry->{uid} ) && $entry->{uid} != $current->{uid} ) {
		$changes{uid} = $entry->{uid};
	}
	if ( defined( $entry->{group} ) ) {
		# The primary group is the first group by name with the user's gid.
		my @group_names = sort( keys( %{$groups} ) );
		my $primary     = first { $groups->{$_}{gid} == $current->{gid} } @group_names;
		if ( !defined($primary) || $primary ne $entry->{group} ) {
			$changes{group} = $entry->{group};
		}
	}
	if ( defined( $entry->{groups} ) ) {
		my @current_groups;
		foreach my $group_name ( sort( keys( %{$groups} ) ) ) {
			foreach my $member ( @{ $groups->{$group_name}{members} } ) {
				if ( $member eq $name ) {
					push( @current_groups, $group_name );
					last;
				}
			}
		}
		my @want = _unique( @{ $entry->{groups} } );
		if ( !_bool( $entry->{groups_exclusive} ) ) {
			@want = _unique( @want, @current_groups );
		}
		if ( join( ',', @want ) ne join( ',', @current_groups ) ) {
			$changes{groups} = \@want;
		}
	} ## end if ( defined( $entry->{groups} ) )
	foreach my $key (qw(home shell comment login_class)) {
		next if !defined( $entry->{$key} );
		my $current_value = $current->{$key} // '';
		if ( $entry->{$key} ne $current_value ) {
			$changes{$key} = $entry->{$key};
		}
	}
	if ( defined( $changes{home} ) && _bool( $entry->{move_home} ) ) {
		if ( !$state->{config}{allow_move_home} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name,
				'home not moved or changed, moving homes is not allowed', 0 );
			delete( $changes{home} );
		} elsif ( _protected_user( $state, $current ) && !$state->{config}{force} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'moving its home needs force', 1 );
			delete( $changes{home} );
		} else {
			_step(
				$state,
				'move_home',
				'user',
				$name,
				'move the home of ' . $name . ' from ' . $current->{home} . ' to ' . $changes{home},
				$state->{backend}->move_home( $state->{target}, $name, $current->{home}, $changes{home} )
			);
		} ## end else [ if ( !$state->{config}{allow_move_home} ) ]
	} ## end if ( defined( $changes{home} ) && _bool( $entry...))
	if ( defined( $entry->{expire} ) ) {
		# The facts give no expire as undef, the config as 'never'.
		my $current_expire = $current->{expire};
		if ( !defined($current_expire) ) {
			$current_expire = 'never';
		}
		if ( $entry->{expire} ne $current_expire ) {
			$changes{expire} = $entry->{expire};
		}
	} ## end if ( defined( $entry->{expire} ) )
	return if !%changes;

	_step(
		$state, 'user_mod', 'user', $name,
		'change ' . join( ', ', sort( keys(%changes) ) ) . ' of user ' . $name,
		$state->{backend}->user_mod( $state->{target}, $name, \%changes )
	);

	return;
} ## end sub _plan_user_mod

# _plan_user_access
#
# Plans setting a user's password, writing their keys, and locking or
# unlocking their password, for _plan_users.
#
# Args...
#   - state :: The planning state hash ref.
#   - name :: The user's name.
#   - entry :: Its config hash ref.
#   - current :: Its hash ref from the facts, undef for a new user.
#
# Returns nothing. Adds the steps needed, and skipped items for what is
# refused.
#
# Example...
#   _plan_user_access( \%state, 'jdoe', { password_hash => '$6$...', state => 'locked' }, undef );
sub _plan_user_access {
	my ( $state, $name, $entry, $current ) = @_;

	my $facts   = $state->{facts};
	my $backend = $state->{backend};
	my $target  = $state->{target};
	my $wanted  = $entry->{state} // 'present';

	my $set_password = 0;
	if ( defined( $entry->{password_hash} ) ) {
		if ( !defined($current) ) {
			$set_password = 1;
		} else {
			my $update_always = 0;
			if ( ( $entry->{password_update} // 'always' ) eq 'always' ) {
				$update_always = 1;
			}
			# A hash that can not be read may differ.
			my $hash_may_differ = 0;
			if ( !$facts->{password_known} ) {
				$hash_may_differ = 1;
			} else {
				my $current_hash = $current->{hash} // '';
				if ( $current_hash ne $entry->{password_hash} ) {
					$hash_may_differ = 1;
				}
			}
			if ( $update_always && $hash_may_differ ) {
				$set_password = 1;
			}
		} ## end else [ if ( !defined($current) ) ]
	} ## end if ( defined( $entry->{password_hash} ) )
	if ($set_password) {
		# The backend returns the command and what it is given on stdin.
		my @password_command = $backend->password( $target, $name, $entry->{password_hash} );
		my $command          = $password_command[0];
		my $stdin            = $password_command[1];
		_step( $state, 'password', 'user', $name, 'set the password hash of ' . $name, $command, stdin => $stdin );
	}

	if ( defined( $entry->{ssh_keys} ) ) {
		# The keys the user has now. '' for a new user, as it has none,
		# undef if they could not be read, else the authorized_keys
		# contents.
		my $current_keys;
		if ( !defined($current) ) {
			$current_keys = '';
		} elsif ( $facts->{keys_known} && defined( $facts->{keys} ) ) {
			$current_keys = $facts->{keys}{$name};
		}
		my $exclusive         = _bool( $entry->{ssh_keys_exclusive} );
		my @current_key_lines = System::InvAndConf::Users::Keys::lines($current_keys);
		my $has_valid_key     = 0;
		foreach my $line (@current_key_lines) {
			if ( System::InvAndConf::Users::Keys::valid($line) ) {
				$has_valid_key = 1;
				last;
			}
		}
		# An exclusive empty list would take away every key it has.
		my $removes_every_key = 0;
		if ( $exclusive && !defined( $entry->{ssh_keys}[0] ) && $has_valid_key ) {
			$removes_every_key = 1;
		}
		if ( !defined($current_keys) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name,
				'its authorized_keys could not be read, so keys were not written', 1 );
		} elsif ( $removes_every_key && !$state->{config}{force} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'removing every key it has needs force',
				1 );
		} else {
			my @merged_lines
				= System::InvAndConf::Users::Keys::merge( \@current_key_lines, $entry->{ssh_keys}, $exclusive );
			my $content = System::InvAndConf::Users::Keys::content(@merged_lines);
			if ( $content ne $current_keys ) {
				# The backend returns the command and the user it runs as.
				my @keys_command = $backend->keys_command( $target, $name );
				my $command      = $keys_command[0];
				my $run_as       = $keys_command[1];
				_step(
					$state, 'ssh_keys', 'user', $name, 'write the authorized keys of ' . $name, $command,
					stdin  => $content,
					run_as => $run_as
				);
			} ## end if ( $content ne $current_keys )
		} ## end else [ if ( !defined($current_keys) ) ]
	} ## end if ( defined( $entry->{ssh_keys} ) )

	# Setting the hash replaces any lock.
	my $locked = 0;
	if ( defined($current) && $current->{locked} && !$set_password ) {
		$locked = 1;
	}
	my $has_password = 0;
	if ($set_password) {
		if ( $entry->{password_hash} ne '*' ) {
			$has_password = 1;
		}
	} elsif ( defined($current) ) {
		$has_password = $current->{password_set};
	}
	if ( $wanted eq 'locked' && !$locked ) {
		if ( defined($current) && _protected_user( $state, $current ) && !$state->{config}{force} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'locking it needs force', 1 );
		} elsif ( $state->{os} ne 'freebsd' && !$has_password ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'not locked, it has no password to lock',
				0 );
		} else {
			_step( $state, 'lock', 'user', $name, 'lock the password of ' . $name, $backend->lock( $target, $name ) );
		}
	} elsif ( $wanted eq 'present' && $locked ) {
		_step( $state, 'unlock', 'user', $name, 'unlock the password of ' . $name, $backend->unlock( $target, $name ) );
	}

	return;
} ## end sub _plan_user_access

# _plan_removals
#
# Plans removing users and then groups wanted absent, for plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - config :: The target's config hash ref.
#
# Returns nothing. Adds the steps, and skipped items for those not
# removed.
#
# Example...
#   _plan_removals( \%state, { users => { olduser => { state => 'absent' } } } );
sub _plan_removals {
	my ( $state, $config ) = @_;

	my $facts        = $state->{facts};
	my $backend      = $state->{backend};
	my $users        = $config->{users}  // {};
	my $groups       = $config->{groups} // {};
	my $local_users  = $facts->{users}   // {};
	my $local_groups = $facts->{groups}  // {};
	my %removed;

	foreach my $name ( sort( keys( %{$users} ) ) ) {
		next if ( $users->{$name}{state} // 'present' ) ne 'absent';
		my $current = $local_users->{$name};
		next if !defined($current);
		if ( !$config->{allow_remove} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'not removed, removing is not allowed', 0 );
			next;
		}
		if ( _protected_user( $state, $current ) && !$config->{force} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'user', $name, 'removing it needs force', 1 );
			next;
		}
		my $remove_home = 0;
		if ( $config->{remove_home} ) {
			$remove_home = 1;
		}
		my $summary = 'remove user ' . $name;
		if ($remove_home) {
			$summary .= ' and its home';
		}
		_step( $state, 'user_del', 'user', $name, $summary,
			$backend->user_del( $state->{target}, $name, $remove_home ) );
		$removed{$name} = 1;
	} ## end foreach my $name ( sort( keys( %{$users} ) ) )

	my $min_gid = $facts->{min_gid} // $System::InvAndConf::Users::Inventory::Local::MIN_ID;
	foreach my $name ( sort( keys( %{$groups} ) ) ) {
		next if ( $groups->{$name}{state} // 'present' ) ne 'absent';
		my $current = $local_groups->{$name};
		next if !defined($current);
		if ( !$config->{allow_remove} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name, 'not removed, removing is not allowed',
				0 );
			next;
		}
		# Groups with gid 0, below where local ones start, or named in
		# @PROTECT_GROUPS, are only removed with force.
		my $protected = 0;
		if ( $current->{gid} == 0 ) {
			$protected = 1;
		}
		if ( $current->{gid} < $min_gid ) {
			$protected = 1;
		}
		foreach my $protected_group (@PROTECT_GROUPS) {
			if ( $protected_group eq $name ) {
				$protected = 1;
				last;
			}
		}
		if ( $protected && !$config->{force} ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name, 'removing it needs force', 1 );
			next;
		}
		# Users not being removed that have it as their primary group.
		my @primary_of;
		foreach my $user_name ( sort( keys( %{$local_users} ) ) ) {
			next if $removed{$user_name};
			if ( $local_users->{$user_name}{gid} == $current->{gid} ) {
				push( @primary_of, $user_name );
			}
		}
		if ( defined( $primary_of[0] ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name,
				'it is the primary group of ' . join( ', ', @primary_of ), 1 );
			next;
		}
		# userdel and pw userdel take out the user's own group, of its name and
		# with no one else in it, so a groupdel after would fail. Where it is
		# left, as without USERGROUPS_ENAB, the next run removes it.
		my $own_user = $local_users->{$name};
		if (   $removed{$name}
			&& $own_user->{gid} == $current->{gid}
			&& !grep { $_ ne $name } @{ $current->{members} // [] } )
		{
			System::InvAndConf::Steps::skip( $state->{plan}, 'group', $name, 'removed with the user of its name', 0 );
			next;
		}
		_step(
			$state, 'group_del', 'group', $name,
			'remove group ' . $name,
			$backend->group_del( $state->{target}, $name )
		);
	} ## end foreach my $name ( sort( keys( %{$groups} ) ) )

	return;
} ## end sub _plan_removals

# _protected_user
#
# Tells if an existing user is only removed or locked with force.
#
# Args...
#   - state :: The planning state hash ref.
#   - user :: The user's hash ref from the facts.
#
# Returns 1 if it is root, toor, given in protect, has UID 0, or a UID
# below where local ones start, else 0.
#
# Example...
#   _protected_user( \%state, { name => 'www', uid => 80 } );    # 1
sub _protected_user {
	my ( $state, $user ) = @_;

	return 1 if $state->{protect}{ $user->{name} };
	return 1 if $user->{uid} == 0;
	return 1 if $user->{uid} < ( $state->{facts}{min_uid} // $System::InvAndConf::Users::Inventory::Local::MIN_ID );
	return 0;
}

# _nss_has
#
# Tells if NSS knows a user or group the local files do not, only for
# the host.
#
# Args...
#   - state :: The planning state hash ref.
#   - kind :: 'users' or 'groups'.
#   - name :: The name.
#
# Returns 1 if NSS has it, else 0. Uses the facts' nss if given.
#
# Example...
#   _nss_has( \%state, 'users', 'jdoe' );    # 1 if jdoe is an LDAP user
sub _nss_has {
	my ( $state, $kind, $name ) = @_;

	my $nss = $state->{facts}{nss};
	if ( ref($nss) eq 'HASH' ) {
		my $nss_names = $nss->{$kind};
		if ( defined($nss_names) && $nss_names->{$name} ) {
			return 1;
		}
		return 0;
	}
	return 0 if !System::InvAndConf::Target::is_host( $state->{target} );
	# In scalar context, getpwnam gives the uid and getgrnam the gid.
	if ( $kind eq 'users' ) {
		my $uid = getpwnam($name);
		return 1 if defined($uid);
		return 0;
	}
	my $gid = getgrnam($name);
	return 1 if defined($gid);
	return 0;
} ## end sub _nss_has

# _step
#
# Adds a step to the plan.
#
# Args...
#   - state :: The planning state hash ref.
#   - action :: The step's name, such as 'user_add'.
#   - kind :: 'user' or 'group'.
#   - item :: The user or group name.
#   - summary :: What it does, such as 'add user jdoe'.
#   - command :: Array ref of the command.
#   - extra :: Optional stdin and run_as.
#
# Returns nothing.
#
# Example...
#   _step( \%state, 'lock', 'user', 'jdoe', 'lock the password of jdoe', [ 'usermod', '-L', 'jdoe' ] );
sub _step {
	my ( $state, $action, $kind, $item, $summary, $command, %extra ) = @_;

	my %step = ( name => $action, kind => $kind, item => $item, summary => $summary, command => $command );
	foreach my $key (qw(stdin run_as)) {
		$step{$key} = $extra{$key} if defined( $extra{$key} );
	}
	push( @{ $state->{steps} }, \%step );

	return;
} ## end sub _step

# _valid_id
#
# Tells if a UID or GID is a whole number that fits.
#
# Args...
#   - id :: The value.
#
# Returns 1 if it is, else 0.
#
# Example...
#   _valid_id(1001);    # 1
sub _valid_id {
	my ($id) = @_;

	return 0 if !defined($id);
	return 0 if ref($id);
	return 0 if $id !~ /\A[0-9]{1,10}\z/;
	return 0 if $id > 4294967294;
	return 1;
}

# _bool
#
# Turns a boolean config value into 1 or 0.
#
# Args...
#   - value :: The value, may be undef.
#
# Returns 1 if true, else 0.
#
# Example...
#   _bool(undef);    # 0
sub _bool {
	my ($value) = @_;

	return 1 if $value;
	return 0;
}

# _unique
#
# Sorts names and drops repeats.
#
# Args...
#   - names :: The list of names.
#
# Returns the sorted list.
#
# Example...
#   _unique( 'wheel', 'ops', 'wheel' );    # ( 'ops', 'wheel' )
sub _unique {
	my (@names) = @_;

	my %seen;
	foreach my $name (@names) {
		$seen{$name} = 1;
	}
	my @sorted = sort( keys(%seen) );

	return @sorted;
} ## end sub _unique

# _expire_epoch
#
# Turns an expire value into seconds since the epoch, UTC midnight of the
# day.
#
# Args...
#   - expire :: 'YYYY-MM-DD' or 'never'.
#
# Returns the seconds, 0 for never, or undef if it is not valid.
#
# Example...
#   _expire_epoch('2027-01-01');    # 1798761600
sub _expire_epoch {
	my ($expire) = @_;

	return undef if !defined($expire);
	return undef if ref($expire);
	return 0     if $expire eq 'never';
	my $year;
	my $month;
	my $day;
	if ( $expire =~ /\A([0-9]{4})-([0-9]{2})-([0-9]{2})\z/ ) {
		$year  = $1;
		$month = $2;
		$day   = $3;
	} else {
		return undef;
	}
	my $epoch = eval { timegm( 0, 0, 0, $day, $month - 1, $year ) };
	return undef if !defined($epoch);
	return undef if $epoch <= 0;

	return $epoch;
} ## end sub _expire_epoch

1;
