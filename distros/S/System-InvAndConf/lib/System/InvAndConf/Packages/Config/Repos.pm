package System::InvAndConf::Packages::Config::Repos;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Packages::Target           qw();
use System::InvAndConf::Target                     qw();
use System::InvAndConf::Packages::Inventory::Repos qw();
use System::InvAndConf::Packages::Config           qw();
use System::InvAndConf::Steps                      qw();
use System::InvAndConf::Util                       qw();

=head1 NAME

System::InvAndConf::Packages::Config::Repos - adding, removing, enabling, and disabling package repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# What plan can do.
our %ACTIONS = (
	add     => 1,
	remove  => 1,
	enable  => 1,
	disable => 1,
);

# The longest key taken, in bytes.
our $MAX_KEY_LENGTH = 65536;

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Config::Repos;

    my $before = System::InvAndConf::Packages::Inventory::Repos->collect;
    my $plan   = System::InvAndConf::Packages::Config::Repos->plan(
        action     => 'add',
        name       => 'docker',
        url        => 'https://download.docker.com/linux/debian',
        suites     => ['trixie'],
        components => ['stable'],
        key        => $armored_key,
        refresh    => 1,
    );
    print System::InvAndConf::Steps::describe_step($_) foreach ( @{ $plan->{steps} } );
    my $result = System::InvAndConf::Packages::Config::Repos->apply($plan);
    print System::InvAndConf::Packages::Config::Repos->changes( $before, System::InvAndConf::Packages::Inventory::Repos->collect, $plan );

=head1 DESCRIPTION

Changes package repos in two steps, like L<System::InvAndConf::Packages::Config>, so
what will be done can be looked at first:

- L</plan> :: Works out the files to write, edit, or delete, and the
commands to run. Nothing is changed.

- L</apply> :: Does them.

It does an action, not a config, so is not a config unit, see
L<System::InvAndConf/Actions>.

Repos are only added in files of their own, named starting with
C<TOOL->, or on Alpine, which has one file, on a line after a
C<# TOOL NAME> line, and only those are removed, TOOL being
L<System::InvAndConf::Util/tool_name>, C<dangernoodle> by default, as
in the paths below. Other repos can
be enabled and disabled, which edits the file they are in, or for
FreeBSD, writes an override. An edit is refused if the file changed
between planning and applying.

Files are written via L<System::InvAndConf::Steps/apply_file_step>, to a
temp file in the same dir renamed into place, so a half written file is
never read.

The targets are the host and, on FreeBSD, a running C<jail>, whose
files are written under its path from C<jls>. Arch and Gentoo repos can
be listed but not changed, as that means editing pacman.conf or
repos.conf.

=head2 Actions

- add :: Adds a repo, or if one added before has the same name, updates
it to what is given. A repo of that name not added this way is refused.

- remove :: Removes a repo added by C<add>, and its key. Others are
refused.

- enable, disable :: Enables or disables a repo. Those already so are
skipped.

A repo not there is skipped for remove, enable, and disable.

=head2 Signing

Repos are added with signature checking on. Without a C<key>, the keys
the system already trusts are used, such as Debian's archive keyring.
With one, it is written as a file of its own and the repo is checked
with only it where the family can do that, apt, dnf, and pkg. Disabling
signature checks needs C<allow_unsigned>, and can not be done with a
key. apk always checks signatures.

Keys are given as text, an ASCII armored OpenPGP key for apt, dnf, and
zypper, and a PEM public key for pkg and apk.

=head2 Per Family

- FreeBSD :: Adds C</usr/local/etc/pkg/repos/dangernoodle-NAME.conf>,
with the key in C</usr/local/etc/pkg/keys/dangernoodle-NAME.pub>, as
C<signature_type: pubkey>, else C<fingerprints> with the system's keys.
A URL starting C<pkg+> gets C<mirror_type: srv>. Enabling or disabling a
repo not added writes C<NAME: { enabled: yes }> or
C<NAME: { enabled: no }> to C</usr/local/etc/pkg/repos/NAME.conf>, which
pkg reads after C</etc/pkg>, or if that file is there and only sets up
that repo, changes its C<enabled>.

- Debian :: Adds C</etc/apt/sources.list.d/dangernoodle-NAME.sources>,
deb822, with the key in C</etc/apt/keyrings/dangernoodle-NAME.asc> as
its C<Signed-By>. Needs C<suites>, and C<components> unless the suite
is a path ending in C</>. Enabling or disabling sets C<Enabled> in
C<.sources> files, and comments out one line entries, starting them
with C<#dangernoodle-disabled#> so only those are enabled again.

- RHEL :: Adds C</etc/yum.repos.d/dangernoodle-NAME.repo>, with the key
in C</etc/pki/rpm-gpg/RPM-GPG-KEY-dangernoodle-NAME> as its
C<gpgkey>, which dnf imports when first used. The URL may be a
C<baseurl>, C<mirrorlist>, or C<metalink>. Enabling or disabling sets
C<enabled> in the repo's file.

- SUSE :: Adds C</etc/zypp/repos.d/dangernoodle-NAME.repo>, with the key
in C</etc/pki/rpm-gpg/RPM-GPG-KEY-dangernoodle-NAME>, imported with
C<rpm --import>. Removing leaves the key in the rpm database, as other
repos may be signed with it. Enabling or disabling uses C<zypper
modifyrepo>.

- Alpine :: Adds the URL to C</etc/apk/repositories>, after a
C<# dangernoodle NAME> line. apk finds keys by file name, so a key
needs C<key_name>, the name the repo signs with, such as
C<builder-5f8a2b10.rsa.pub>, and is written to C</etc/apk/keys>. One
already there with other contents is refused. Enabling or disabling
comments the line out or back in.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Config::Repos::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Config::Repos::backends::Linux>, which
can not manage any, with
L<System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Config::Repos::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Config::Repos::backends::Linux::SUSE>, and
L<System::InvAndConf::Packages::Config::Repos::backends::Linux::Alpine>.

=head1 METHODS

=head2 facts

Finds what L</plan> needs about a target. Returns a hash ref of
C<family>, C<root>, true if running as root, C<fs_root>, from
L<System::InvAndConf::Packages::Inventory::Repos/fs_root>, C<repos>, from
L<System::InvAndConf::Packages::Inventory::Repos>, empty if they can not be listed, and
C<repos_known>, 1 if they could be. Takes C<target> and the options of
L<System::InvAndConf::Packages::Type/backend>.

    my $facts = System::InvAndConf::Packages::Config::Repos->facts( target => { jail => 'www' } );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os     = $opts{os} // $OSNAME;
	my $repos  = System::InvAndConf::Packages::Inventory::Repos->collect( %opts, target => $target );

	my %facts = (
		family      => 'freebsd',
		root        => 0,
		fs_root     => System::InvAndConf::Packages::Inventory::Repos->fs_root($target),
		repos       => [],
		repos_known => 0,
	);
	if ( $os ne 'freebsd' ) {
		$facts{family} = System::InvAndConf::Packages::Target::family( $target, $os );
	}
	if ( $EUID == 0 ) {
		$facts{root} = 1;
	}
	if ( defined($repos) ) {
		$facts{repos}       = $repos;
		$facts{repos_known} = 1;
	}

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to do an action. Nothing is changed. Dies saying why if it
can not be done. For a jail, a file reached through a symlink inside it is
refused, and the steps carry C<root> and C<relative>, so the write is
checked again when applied.

- action :: C<add>, C<remove>, C<enable>, or C<disable>. Required.

- name :: The repo, as from L<System::InvAndConf::Packages::Inventory::Repos>. Required. For
add, letters, digits, and C<_ . ->, starting with a letter or digit.

- url :: For add, where it is. http, https, ftp, or file, or for pkg,
any of those with C<pkg+> before it, such as C<pkg+https>.

- url_type :: For add on RHEL, C<baseurl>, C<mirrorlist>, or
C<metalink>. Default :: baseurl

- key :: For add, the key text, see L</Signing>.

- key_name :: For add on Alpine with a key, the key's file name.

- allow_unsigned :: For add, turn signature checks off.

- suites, components :: For add on Debian, array refs.

- priority :: For add, the priority, an integer. Not for apt or apk.
1 to 99 for dnf and zypper.

- refresh :: Refresh the package database after, if anything changed.

- dry_run :: Change nothing, putting every step in C<not_run>.

- target :: See L<System::InvAndConf::Packages::Target>. Default :: the host

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Such as C<os> and C<family>, which also pick
the backend. Used to find the facts when C<facts> is not given.

Returns a hash ref of...

- action, name, dry_run :: As given.

- target :: As given, normalized, see
L<System::InvAndConf::Target/normalize>.

- updated :: For add, 1 if a repo added before is being changed.

- skipped :: Array ref of hash refs of C<name> and C<why>, such as C<not
present>, C<already added>, or C<already enabled>.

- steps :: Array ref of hash refs, each one of:

=over 4

- write :: C<path> and C<content>, written with C<mode>.

- edit :: C<path>, C<content>, and C<original>, the contents planned
from, which must still be there.

- delete :: C<path>.

- command :: Any other step. C<name>, such as C<import> or C<refresh>,
C<command>, an array ref, C<env>, and maybe C<ok_exits>, as for
L<System::InvAndConf::Packages::Config/plan>.

=back

Paths include the target's path, so are as seen from the host.

- not_run :: For a dry run, the steps, else empty.

    # on RHEL, with epel enabled in /etc/yum.repos.d/epel.repo
    my $plan = System::InvAndConf::Packages::Config::Repos->plan( action => 'disable', name => 'epel' );
    # { action => 'disable', name => 'epel', target => {}, dry_run => 0, updated => 0, skipped => [], not_run => [],
    #   steps => [ { name => 'edit', path => '/etc/yum.repos.d/epel.repo',
    #                content => "[epel]\nenabled=0\nname=EPEL\nmetalink=https://...\ngpgcheck=1\n",
    #                original => "[epel]\nname=EPEL\nmetalink=https://...\ngpgcheck=1\n" } ] }

    my $plan = System::InvAndConf::Packages::Config::Repos->plan( action => 'disable', name => 'nope' );
    # { action => 'disable', name => 'nope', ..., skipped => [ { name => 'nope', why => 'not present' } ], steps => [] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my $action = $opts{action} // '';
	die( 'action "' . $action . "\" is not add, remove, enable, or disable\n" ) if !$ACTIONS{$action};
	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my $os     = $opts{os} // $OSNAME;
	die("a root can not be managed, only the host or a jail\n") if defined( $target->{root} );
	if ( defined( $target->{jail} ) && $os ne 'freebsd' ) {
		die("jails are only managed on FreeBSD\n");
	}

	my $backend = $class->backend( %opts, target => $target );
	my $facts   = $opts{facts} // $class->facts( %opts, target => $target );
	if ( !$backend->can_manage ) {
		my $family = $facts->{family} // 'this family';
		die( 'managing repos is not supported for ' . $family . "\n" );
	}
	my $dry_run = 0;
	if ( $opts{dry_run} ) {
		$dry_run = 1;
	}
	if ( !$facts->{root} && !$dry_run ) {
		die("repo changes need to run as root\n");
	}
	die("repos could not be listed\n")          if !$facts->{repos_known};
	die("the jail's path could not be found\n") if !defined( $facts->{fs_root} );
	my $name = $opts{name};
	die( 'repo name "' . ( $name // '' ) . "\" is not valid\n" ) if !valid_repo_name($name);

	my %plan = (
		action  => $action,
		name    => $name,
		target  => $target,
		dry_run => $dry_run,
		updated => 0,
		skipped => [],
		steps   => [],
		not_run => [],
	);
	my $repo      = _find_repo( $facts->{repos}, $name );
	my %step_opts = ( name => $name, repo => $repo, fs_root => $facts->{fs_root}, facts => $facts );
	my @steps;

	# 1 if enable or disable would leave it as it is
	my $already_toggled = 0;
	if ( defined($repo) ) {
		if ( $action eq 'enable' && $repo->{enabled} ) {
			$already_toggled = 1;
		}
		if ( $action eq 'disable' && !$repo->{enabled} ) {
			$already_toggled = 1;
		}
	}

	if ( $action eq 'add' ) {
		if ( $name !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]*\z/ ) {
			die( 'repo name "' . $name . "\" can not be added, only letters, digits, and _ . -\n" );
		}
		if ( defined($repo) && !$repo->{managed} ) {
			die( 'repo ' . $name . ' exists and was not added by ' . System::InvAndConf::Util::tool_name() . "\n" );
		}
		my $checked  = $class->_check_add( $backend, %opts );
		my %add_opts = %step_opts;
		foreach my $key ( keys( %{$checked} ) ) {
			$add_opts{$key} = $checked->{$key};
		}
		@steps = $backend->add_steps(%add_opts);
		if ( defined($repo) ) {
			$plan{updated} = 1;
		}
	} elsif ( !defined($repo) ) {
		push( @{ $plan{skipped} }, { name => $name, why => 'not present' } );
	} elsif ( $action eq 'remove' ) {
		if ( !$repo->{managed} ) {
			die(      'repo '
					. $name
					. ' was not added by '
					. System::InvAndConf::Util::tool_name()
					. ", only those can be removed\n" );
		}
		@steps = $backend->remove_steps(%step_opts);
	} elsif ($already_toggled) {
		push( @{ $plan{skipped} }, { name => $name, why => 'already ' . $action . 'd' } );
	} else {
		my $enable = 0;
		if ( $action eq 'enable' ) {
			$enable = 1;
		}
		@steps = $backend->toggle_steps( %step_opts, enable => $enable );
	}

	# Leave out what would change nothing, and commands that only go
	# with a file that is not being written.
	my %kept;
	foreach my $step (@steps) {
		# A jail's file is checked and written under its root, so a symlink
		# made inside it can not point the write at the host's files.
		my $check_path = $step->{path};
		if ( defined($check_path) && $facts->{fs_root} ne '' && index( $check_path, $facts->{fs_root} . '/' ) == 0 ) {
			$step->{root}     = $facts->{fs_root};
			$step->{relative} = substr( $check_path, length( $facts->{fs_root} ) );
			$check_path       = System::InvAndConf::Util::under_root( $step->{root}, $step->{relative} );
			die( $step->{path} . " is reached through a symlink inside the jail\n" ) if !defined($check_path);
		}
		if ( $step->{name} eq 'write' ) {
			my $current = read_file( $check_path, err_mode => 'quiet' );
			if ( defined($current) && $current eq $step->{content} ) {
				next;
			}
		}
		if ( $step->{name} eq 'edit' ) {
			next if $step->{content} eq $step->{original};
		}
		# nothing there to delete, not even a dangling link
		if ( $step->{name} eq 'delete' ) {
			if ( !-e $check_path && !-l $check_path ) {
				next;
			}
		}
		if ( defined( $step->{after_write} ) ) {
			next if !$kept{ $step->{after_write} };
		}
		if ( defined( $step->{path} ) ) {
			$kept{ $step->{path} } = 1;
		}
		push( @{ $plan{steps} }, $step );
	} ## end foreach my $step (@steps)
	if ( !defined( $plan{steps}[0] ) ) {
		if ( $action eq 'add' ) {
			push( @{ $plan{skipped} }, { name => $name, why => 'already added' } );
		}
		return \%plan;
	}

	if ( $opts{refresh} ) {
		my %refresh_opts = ( action => 'refresh', target => $target, dry_run => $dry_run );
		foreach my $key (qw(os family)) {
			if ( exists( $opts{$key} ) ) {
				$refresh_opts{$key} = $opts{$key};
			}
		}
		my $refresh = System::InvAndConf::Packages::Config->plan(%refresh_opts);
		push( @{ $plan{steps} }, @{ $refresh->{steps} }, @{ $refresh->{not_run} } );
	} ## end if ( $opts{refresh} )
	foreach my $step ( @{ $plan{steps} } ) {
		# a failure stops the rest, as each builds on the one before
		$step->{group} = 'repos';
		next if !defined( $step->{command} );
		# the step's own env wins over the defaults
		$step->{env} = System::InvAndConf::Steps::command_env( $step->{env} );
	}
	# A dry run runs nothing, listing the steps instead.
	if ($dry_run) {
		$plan{not_run} = $plan{steps};
		$plan{steps}   = [];
	}

	return \%plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same, but with a C<timeout> of 3600
by default. The steps are all in the C<repos> group, so a failure stops
the rest. A command is done if it exits with one of its C<ok_exits>.

    my $result = System::InvAndConf::Packages::Config::Repos->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, timeout => 3600, %opts );
}

=head2 changes

Says what changed, comparing the repos before and after. Returns the
text, a line per repo, or an empty string if there is nothing to say.

- before :: Not used, as the plan says what was meant. Taken so the call
matches L<System::InvAndConf::Packages::Config/changes>.

- after :: Array ref of repos, as from
L<System::InvAndConf::Packages::Inventory::Repos>, may be undef. Without
it, each step is taken to have worked.

- plan :: The plan from L</plan>.

    print System::InvAndConf::Packages::Config::Repos->changes( $before, $after, $plan );
    # added docker https://download.docker.com/linux/debian

=cut

sub changes {
	my ( $class, $before, $after, $plan ) = @_;

	my $text = '';
	if ( defined( $plan->{steps}[0] ) ) {
		my $name   = $plan->{name};
		my $action = $plan->{action};
		my $repo   = _find_repo( $after // [], $name );

		my %done = ( add => 'added', remove => 'removed', enable => 'enabled', disable => 'disabled' );
		my $done = $done{$action};
		if ( $action eq 'add' && $plan->{updated} ) {
			$done = 'updated';
		}

		if ( !defined($after) ) {
			$text .= $done . ' ' . $name . "\n";
		} elsif ( $action eq 'add' ) {
			if ( defined($repo) ) {
				$text .= $done . ' ' . $name . ' ' . ( $repo->{url} // '' ) . "\n";
			} else {
				$text .= 'not added ' . $name . "\n";
			}
		} elsif ( $action eq 'remove' ) {
			if ( defined($repo) ) {
				$text .= 'not removed ' . $name . "\n";
			} else {
				$text .= 'removed ' . $name . "\n";
			}
		} else {
			my $wanted = 0;
			if ( $action eq 'enable' ) {
				$wanted = 1;
			}
			if ( defined($repo) && $repo->{enabled} == $wanted ) {
				$text .= $done . ' ' . $name . "\n";
			} else {
				$text .= 'not ' . $done . ' ' . $name . "\n";
			}
		} ## end else [ if ( !defined($after) ) ]
	} ## end if ( defined( $plan->{steps}[0] ) )
	foreach my $skipped ( @{ $plan->{skipped} // [] } ) {
		$text .= 'skipped ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
	}

	return $text;
} ## end sub changes

=head1 FUNCTIONS

=head2 valid_repo_name

Returns 1 if a repo name is safe to act on, otherwise 0. Letters,
digits, and C<_ . - /> are allowed, starting with a letter or digit, and
never C<..>, as Alpine repos are named by their path. L</plan> only adds
those without C</>.

    valid_repo_name('epel');           # 1
    valid_repo_name('v3.20/main');     # 1
    valid_repo_name('../x');           # 0

=cut

sub valid_repo_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 100;
	return 0 if $name =~ /\.\./;

	return 1 if $name =~ /\A[A-Za-z0-9][A-Za-z0-9_.\/\-]*\z/;
	return 0;
} ## end sub valid_repo_name

=head2 valid_repo_url

Returns 1 if a URL may be used for a repo, otherwise 0. http, https,
ftp, and file, any of them with C<pkg+> before it for pkg, without
whitespace, quotes, or anything a config file would read as markup.
Variables such as C<$releasever> and C<${ABI}> are allowed.

    valid_repo_url('https://download.docker.com/linux/debian');    # 1

=cut

sub valid_repo_url {
	my ($url) = @_;

	return 0 if !defined($url);
	return 0 if ref($url);
	return 0 if length($url) > 2000;

	return 1 if $url =~ m{\A(?:pkg\+)?(?:https?|ftp|file)://[^\s"'\\<>|`\[\]#;]+\z};

	return 0;
} ## end sub valid_repo_url

=head2 key_kind

Returns C<pgp> for an ASCII armored OpenPGP public key, C<pem> for a PEM
public key, or undef for anything else, including more than one key or
anything around it.

    key_kind($text);    # 'pgp'

=cut

sub key_kind {
	my ($text) = @_;

	return undef if !defined($text);
	return undef if ref($text);
	return undef if length($text) > $MAX_KEY_LENGTH;

	# the armor lines around lines that do not start with a dash, or blank ones
	my $pgp_key_block = qr/
		\A\s*-----BEGIN\ PGP\ PUBLIC\ KEY\ BLOCK-----\n
		(?:[^\n-][^\n]*\n|\n)+
		-----END\ PGP\ PUBLIC\ KEY\ BLOCK-----\s*\z
	/x;
	# base64 between the PEM lines
	my $pem_key_block = qr/\A\s*-----BEGIN PUBLIC KEY-----\n[A-Za-z0-9+\/=\n]+-----END PUBLIC KEY-----\s*\z/;
	if ( $text =~ $pgp_key_block ) {
		return 'pgp';
	}
	if ( $text =~ $pem_key_block ) {
		return 'pem';
	}

	return undef;
} ## end sub key_kind

# _check_add
#
# Checks the options of an add against what the backend takes, returning
# them cleaned up for its add_steps.
#
# Args...
#   - backend :: The backend class.
#   - opts :: The options given to plan.
#
# Returns a hash ref of url, url_type, key, key_name, unsigned, suites,
# components, and priority, those not given undef or empty array refs.
# Dies saying what is wrong.
#
# Example...
#   $class->_check_add( $backend, url => 'https://x', suites => ['trixie'], components => ['main'] );
#   # { url => 'https://x', url_type => 'baseurl', key => undef, unsigned => 0, suites => ['trixie'], ... }
sub _check_add {
	my ( $class, $backend, %opts ) = @_;

	die( 'repo URL "' . ( $opts{url} // '' ) . "\" is not valid\n" ) if !valid_repo_url( $opts{url} );
	# pkg+ is pkg's SRV mirror type, which no other package manager knows
	die( 'repo URL "' . $opts{url} . "\" is pkg+, which is only for pkg\n" )
		if $opts{url} =~ /\Apkg\+/ && !$backend->isa('System::InvAndConf::Packages::Config::Repos::backends::FreeBSD');
	my $url_type = $opts{url_type} // 'baseurl';
	my %allowed_url_types;
	foreach my $allowed_url_type ( $backend->url_types ) {
		$allowed_url_types{$allowed_url_type} = 1;
	}
	if ( !$allowed_url_types{$url_type} ) {
		die( 'URL type "' . $url_type . '" is not ' . join( ', or ', $backend->url_types ) . "\n" );
	}

	my $key = $opts{key};
	if ( defined($key) && $key eq '' ) {
		$key = undef;
	}
	if ( defined($key) ) {
		die("a key can not be given with allow_unsigned\n") if $opts{allow_unsigned};
		my $kind = key_kind($key) // '';
		if ( $kind ne $backend->key_kind ) {
			die("the key is not an ASCII armored OpenPGP public key\n") if $backend->key_kind eq 'pgp';
			die("the key is not a PEM public key\n");
		}
		$key =~ s/\A\s+//;
		$key =~ s/\s*\z/\n/;
	} ## end if ( defined($key) )

	my %lists;
	my %singular = ( suites => 'suite', components => 'component' );
	foreach my $list (qw(suites components)) {
		my $values = $opts{$list} // [];
		die( $list . " must be an array ref\n" ) if ref($values) ne 'ARRAY';
		foreach my $value ( @{$values} ) {
			if ( !_valid_suite_or_component($value) ) {
				die( $singular{$list} . ' "' . ( $value // '' ) . "\" is not valid\n" );
			}
		}
		$lists{$list} = [ @{$values} ];
	} ## end foreach my $list (qw(suites components))

	my $priority = $opts{priority};
	if ( defined($priority) && $priority !~ /\A-?[0-9]{1,6}\z/ ) {
		die( 'priority "' . $priority . "\" is not an integer\n" );
	}

	my %clean = (
		url        => $opts{url},
		url_type   => $url_type,
		key        => $key,
		key_name   => $opts{key_name},
		unsigned   => 0,
		suites     => $lists{suites},
		components => $lists{components},
		priority   => System::InvAndConf::Packages::Inventory::Repos->to_int($priority),
	);
	if ( $opts{allow_unsigned} ) {
		$clean{unsigned} = 1;
	}
	$backend->check_add( \%clean );

	return \%clean;
} ## end sub _check_add

# _valid_suite_or_component
#
# Checks a Debian suite or component given to add.
#
# Args...
#   - value :: The suite or component, such as 'bookworm', 'main', or
#     './' for a flat repo. May be undef.
#
# Returns...
#   1 if valid, else 0.
#
# Example...
#   _valid_suite_or_component('bookworm-backports');    # 1
#   _valid_suite_or_component('../etc');                # 0
sub _valid_suite_or_component {
	my ($value) = @_;

	return 0 if !defined($value);
	return 0 if length($value) > 100;
	return 0 if $value !~ m{\A(?:[A-Za-z0-9][A-Za-z0-9._/+~\-]*|\.?/)\z};
	return 0 if $value =~ /\.\./;

	return 1;
} ## end sub _valid_suite_or_component

# _find_repo
#
# Finds a repo by name in a list of repos.
#
# Args...
#   - repos :: Array ref of repo hash refs, as from System::InvAndConf::Packages::Inventory::Repos->collect.
#   - name :: The repo name to look for.
#
# Returns...
#   The first repo hash ref with that name, or undef if none.
#
# Example...
#   my $repo = _find_repo( $facts->{repos}, 'docker' );    # { name => 'docker', enabled => 1, ... }
sub _find_repo {
	my ( $repos, $name ) = @_;

	foreach my $repo ( @{$repos} ) {
		if ( $repo->{name} eq $name ) {
			return $repo;
		}
	}

	return undef;
} ## end sub _find_repo

1;
