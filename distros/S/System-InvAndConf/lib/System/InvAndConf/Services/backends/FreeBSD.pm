package System::InvAndConf::Services::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Services::backends::FreeBSD - FreeBSD rc.d services

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# For each rc.d script named in the args, prints a "## NAME" line, what
# service NAME rcvar gives, its path after "#@ ", and its name= and
# rcvar*= lines after "#= ", and the vars it reads, from $var, ${var}, and
# checkyesno var, after "#> ", in one run rather than one per script. The
# path is looked for as service does, in /etc/rc.d then local_startup.
# For a jail, the whole of it is run inside the jail via jexec.
our $RCVAR_SCRIPT
	= q{startup=$(sysrc -n local_startup 2>/dev/null) || startup=/usr/local/etc/rc.d; }
	. q{for name; do echo "## $name"; service "$name" rcvar 2>/dev/null; }
	. q{for dir in /etc/rc.d $startup; do if [ -f "$dir/$name" ]; then echo "#@ $dir/$name"; }
	. q{grep -E '^(name|rcvar[0-9]*)=' "$dir/$name" | sed 's/^/#= /'; }
	. q!grep -oE '[$][{]?[A-Za-z_][A-Za-z0-9_]*|checkyesno[[:space:]]+[A-Za-z_][A-Za-z0-9_]*' "$dir/$name" !
	. q!| sed -E 's/^([$][{]?|checkyesno[[:space:]]+)/#> /' | sort -u; break; fi; done; done; true!;

=head1 DESCRIPTION

Via C<service>, with C<-j> for a jail target.

- start, stop, restart, reload :: C<onestart>, C<onestop>,
C<onerestart>, and C<onereload>, so they work whether or not the
service is enabled in rc.conf.

- enable, disable :: C<service $name enable> and C<disable>, which set
its rc.conf var, such as C<sshd_enable>, via sysrc.

- status :: Exists if C<service -l> lists it, enabled if C<service
$name enabled> exits 0, and running if C<service $name onestatus> does.
A script without a status command is neither, leaving running undef.

There is no mask.

See L<System::InvAndConf::Services::backends::Linux> for what each method is for.

=head1 METHODS

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 actions

Returns every action but mask and unmask, plus set and unset.

=cut

sub actions {
	return qw(start stop restart reload enable disable set unset);
}

=head2 targets

Returns C<jail>.

=cut

sub targets {
	return ('jail');
}

=head2 list

Lists via C<service -l>, with enabled from C<service -e>. Running is
only checked for the scripts C<service -e> lists, see L</running>, and
undef for the rest, including scripts without a rcvar. Enabled by
default is from C<sysrc -D -A>, the defaults of
C</etc/defaults/rc.conf>, and each script's rcvar, see L</rcvars> and
L</default_enabled>. A script without a rcvar, such as C<hostname>,
runs at boot whatever is set, so is enabled, though C<service -e> leaves
it out. Each running one has the C<pid> its status gave,
for telling which processes are its, see L<System::InvAndConf::Services::Stale>.

=cut

sub list {
	my ( $class, $target ) = @_;

	my $names   = System::InvAndConf::Util::run_command( _service($target), '-l' );
	my $enabled = $class->enabled($target);
	return undef if !defined($names);
	return undef if !defined($enabled);
	my $defaults = _sysrc_vars( $target, '-D', '-A', '-e' );

	# Only enabled scripts are asked if they are running, as asking runs
	# a command for each.
	my %enabled;
	my %running;
	my %pids;
	foreach my $name ( @{$enabled} ) {
		$enabled{$name} = 1;
		my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( _service($target), $name, 'onestatus' );
		$running{$name} = running_from_status( $exit, $output );
		$pids{$name}    = pid_from_status($output) if $running{$name};
	}

	my @script_names;
	foreach my $line ( split( /\n/, $names ) ) {
		if ( $line =~ /\S/ ) {
			push( @script_names, $line );
		}
	}

	my $rcvars = rcvars( $target, \@script_names );

	my @services;
	foreach my $name ( sort(@script_names) ) {
		my %service = (
			name        => $name,
			enabled     => 0,
			running     => $running{$name},
			pid         => $pids{$name},
			description => undef
		);
		# Without the rcvars, the var is guessed from the name.
		my $rcvar
			= defined($rcvars)
			? $rcvars->{$name}{rcvar} // ''
			: __PACKAGE__->var_prefix($name) . 'enable';
		# service -e only lists scripts with a rcvar, but those without one
		# run at boot all the same.
		if ( $enabled{$name} || ( $rcvar // 'x' ) eq '' ) {
			$service{enabled} = 1;
		}
		$service{default_enabled} = default_enabled( $defaults, $rcvar );
		$service{rcvar}           = $rcvar;
		push( @services, \%service );
	} ## end foreach my $name ( sort(@script_names) )

	return \@services;
} ## end sub list

=head2 enabled

Via C<service -e>.

=cut

sub enabled {
	my ( $class, $target ) = @_;

	my $output = System::InvAndConf::Util::run_command( _service($target), '-e' );
	return undef if !defined($output);

	return [ sort( @{ parse_enabled($output) } ) ];
}

=head2 running

Asks each enabled script, or with C<all>, each one C<service -l>
lists, via C<service $name onestatus>.

=cut

sub running {
	my ( $class, $target, %opts ) = @_;

	my $names;
	if ( $opts{all} ) {
		my $output = System::InvAndConf::Util::run_command( _service($target), '-l' );
		if ( defined($output) ) {
			$names = [];
			foreach my $line ( split( /\n/, $output ) ) {
				if ( $line =~ /\S/ ) {
					push( @{$names}, $line );
				}
			}
		}
	} else {
		$names = $class->enabled($target);
	}
	return undef if !defined($names);

	my @running;
	foreach my $name ( @{$names} ) {
		if ( _onestatus( $target, $name ) ) {
			push( @running, $name );
		}
	}

	return [ sort(@running) ];
} ## end sub running

=head2 status

Checks each name, see L</DESCRIPTION>.

=cut

sub status {
	my ( $class, $target, $names ) = @_;

	my $listed = System::InvAndConf::Util::run_command( _service($target), '-l' );
	if ( !defined($listed) ) {
		my %unknown;
		foreach my $name ( @{$names} ) {
			$unknown{$name} = undef;
		}
		return \%unknown;
	}
	my %exists;
	foreach my $listed_name ( split( /\n/, $listed ) ) {
		$exists{$listed_name} = 1;
	}

	my %status;
	foreach my $name ( @{$names} ) {
		if ( !$exists{$name} ) {
			$status{$name} = { exists => 0, enabled => 0, running => 0, masked => 0 };
			next;
		}
		# run_command_status returns the output and the exit code. "enabled"
		# exits 0 if the service is enabled.
		my @enabled_status = System::InvAndConf::Util::run_command_status( _service($target), $name, 'enabled' );
		my $enabled_exit   = $enabled_status[1];
		my %service_status = (
			exists  => 1,
			enabled => 0,
			running => _onestatus( $target, $name ),
			masked  => 0,
		);
		if ( $enabled_exit == 0 ) {
			$service_status{enabled} = 1;
		}
		$status{$name} = \%service_status;
	} ## end foreach my $name ( @{$names} )

	return \%status;
} ## end sub status

=head2 steps

    System::InvAndConf::Services::backends::FreeBSD->steps( 'start', 'nginx', { jail => 'www' } );
    # ( { command => [ 'service', '-j', 'www', 'nginx', 'onestart' ] } )

=cut

sub steps {
	my ( $class, $action, $name, $target ) = @_;

	my $command = 'one' . $action;
	if ( $action =~ /\A(?:enable|disable)\z/ ) {
		$command = $action;
	}

	return ( { command => [ _service($target), $name, $command ] } );
} ## end sub steps

=head2 var_targets

Returns C<jail>, via C<sysrc -j>.

=cut

sub var_targets {
	return ('jail');
}

=head2 var_prefix

Returns the service's rc.conf var prefix, its name with anything but
letters, digits, and C<_> made C<_>, then C<_>, such as C<nginx_>.

    System::InvAndConf::Services::backends::FreeBSD->var_prefix('php-fpm');    # 'php_fpm_'

=cut

sub var_prefix {
	my ( $class, $name ) = @_;

	my $prefix = $name;
	$prefix =~ s/[^A-Za-z0-9_]/_/g;

	return $prefix . '_';
}

=head2 var_matchers

Returns a hash ref of service names to what their rc.conf vars look
like, as from L</matcher>, found via L</rcvars>, with the vars set in
rc.conf or in C</etc/defaults/rc.conf> as those that are real. If the
rcvars can not be found, each is guessed from the service name, see
L</var_prefix>.

Takes a normalized target and an array ref of service names.

    System::InvAndConf::Services::backends::FreeBSD->var_matchers( {}, ['mysql-server'] );
    # { 'mysql-server' => { prefixes => { mysql_ => 3 }, names => {}, reads => {} } }

=cut

sub var_matchers {
	my ( $class, $target, $names ) = @_;

	my $rcvars = rcvars( $target, $names ) // {};
	my %known;
	foreach my $vars ( _sysrc_vars($target), _sysrc_vars( $target, '-D', '-A', '-e' ) ) {
		next if ref($vars) ne 'HASH';
		$known{$_} = 1 foreach keys( %{$vars} );
	}
	my %matchers;
	foreach my $name ( @{$names} ) {
		$matchers{$name} = matcher( $name, $rcvars->{$name}, \%known );
	}

	return \%matchers;
} ## end sub var_matchers

=head2 matcher

Works out what a service's rc.conf vars look like, used to tell its vars
from the rest, and to pick between services both matching a var, see
L<System::InvAndConf::Services/vars_all>. Returns a hash ref of...

- prefixes :: Hash ref of prefixes to how much they say about the
service. 3 for its rc name then C<_>, such as C<mysql_> for
C<mysql-server>, else the guess of L</var_prefix>. 1 for its rcvar, and
those its script hides as C<rcvar1> and the like, less C<_enable>, then
C<_>, such as C<firewall_> for C<ipfw> or C<clear_tmp_> for C<cleartmp>.

- names :: Hash ref of exact var names to the same, 1 for a rcvar not
ending in C<_enable>, such as C<background_fsck>, which is also a prefix
with C<_> after it.

- reads :: Hash ref of the other vars its script reads, such as
C<dumpdev> for C<savecore> or C<nfsv4_server_enable> for C<nfsd>, to 1,
those that are real rc.conf vars only. These say the least, less than
any prefix.

Takes the service name, its hash ref from L</parse_rcvars>, which may be
undef, and a hash ref of the real rc.conf var names, those set or in the
defaults, which may be undef, leaving C<reads> empty.

    matcher( 'savecore', { name => 'savecore', rcvar => 'savecore_enable', hidden_rcvars => [], reads => [ 'dumpdev', 'name' ] },
        { dumpdev => 1, savecore_enable => 1 } );
    # { prefixes => { savecore_ => 3 }, names => {}, reads => { dumpdev => 1 } }

=cut

sub matcher {
	my ( $service, $info, $known ) = @_;

	my %matcher = ( prefixes => {}, names => {}, reads => {} );
	# Each is kept at the most it says about the service.
	my $add = sub {
		my ( $kind, $match, $rank ) = @_;
		$matcher{$kind}{$match} = $rank if ( $matcher{$kind}{$match} // 0 ) < $rank;
	};

	my $rc_name = defined($info) ? $info->{name} : undef;
	$add->( 'prefixes', defined($rc_name) ? $rc_name . '_' : __PACKAGE__->var_prefix($service), 3 );
	foreach my $rcvar ( grep { defined && $_ ne '' } ( $info->{rcvar}, @{ $info->{hidden_rcvars} // [] } ) ) {
		if ( $rcvar =~ /\A(.+)_enable\z/ ) {
			$add->( 'prefixes', $1 . '_', 1 );
		} else {
			$add->( 'names',    $rcvar,       1 );
			$add->( 'prefixes', $rcvar . '_', 1 );
		}
	}
	foreach my $read ( @{ $info->{reads} // [] } ) {
		$matcher{reads}{$read} = 1 if $known->{$read};
	}

	return \%matcher;
} ## end sub matcher

=head2 var_facts

Returns C<kind> C<sysrc> and the vars set in the rc.conf files, all of
them, via C<sysrc -a -e>, or undef if that fails, such as for a jail
not running.

=cut

sub var_facts {
	my ( $class, $target, $name ) = @_;

	my $vars = _sysrc_vars($target);
	return undef if !defined($vars);

	return { kind => 'sysrc', path => undef, current => undef, vars => $vars };
}

=head2 vars

One C<sysrc -a -e>, with C<-j> for a jail, every service getting the
same hash ref of all the rc.conf vars, for L<System::InvAndConf::Services/vars_all>
to filter by prefix. If sysrc fails, each is undef.

=cut

sub vars {
	my ( $class, $target, $names ) = @_;

	my $all_vars = _sysrc_vars($target);

	my %vars;
	foreach my $name ( @{$names} ) {
		$vars{$name} = $all_vars;
	}

	return \%vars;
} ## end sub vars

=head2 var_steps

Returns C<sysrc name=value ...> to set, and C<sysrc -x name ...> to
unset, with C<-j> for a jail.

    System::InvAndConf::Services::backends::FreeBSD->var_steps( {}, 'nginx', $facts, { nginx_flags => '-q' }, [] );
    # ( { command => [ 'sysrc', 'nginx_flags=-q' ] } )

=cut

sub var_steps {
	my ( $class, $target, $name, $facts, $set, $unset ) = @_;

	my @steps;
	my @pairs;
	foreach my $var_name ( sort( keys( %{$set} ) ) ) {
		push( @pairs, $var_name . '=' . $set->{$var_name} );
	}
	if ( defined( $pairs[0] ) ) {
		push( @steps, { command => [ 'sysrc', _jail($target), @pairs ] } );
	}
	if ( defined( $unset->[0] ) ) {
		push( @steps, { command => [ 'sysrc', _jail($target), '-x', @{$unset} ] } );
	}

	return @steps;
} ## end sub var_steps

=head1 FUNCTIONS

=head2 parse_sysrc

Parses C<sysrc -a -e> output, C<name="value"> a line, into a hash ref of
names to values.

    parse_sysrc("sshd_enable=\"YES\"\nhostname=\"web-01\"\n");    # { sshd_enable => 'YES', hostname => 'web-01' }

=cut

sub parse_sysrc {
	my ($output) = @_;

	my %vars;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A([A-Za-z_][A-Za-z0-9_]*)=(.*)\z/ ) {
			my $name  = $1;
			my $value = $2;
			if ( $value =~ /\A"(.*)"\z/ ) {
				$value = $1;
			} elsif ( $value =~ /\A'(.*)'\z/ ) {
				$value = $1;
			}
			$vars{$name} = $value;
		} ## end if ( $line =~ /\A([A-Za-z_][A-Za-z0-9_]*)=(.*)\z/)
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \%vars;
} ## end sub parse_sysrc

=head2 parse_enabled

Parses C<service -e> output, the paths of enabled rc.d scripts, into an
array ref of their names.

    parse_enabled("/etc/rc.d/sshd\n/usr/local/etc/rc.d/nginx\n");    # [ 'sshd', 'nginx' ]

=cut

sub parse_enabled {
	my ($output) = @_;

	my @names;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ m{([^/\s]+)\s*\z} ) {
			push( @names, $1 );
		}
	}

	return \@names;
} ## end sub parse_enabled

=head2 rcvars

Finds the rc name, rcvar, and hidden rcvars of each rc.d script. None of
them is always named after the script, such as C<mysql> and
C<mysql_enable> for C<mysql-server>, C<firewall_enable> for C<ipfw>, or
C<clear_tmp_enable> for C<cleartmp>, which hides it as C<rcvar1> so it
always runs. Asks C<service NAME rcvar> and reads each script's
C<name=> and C<rcvar*=> lines, for all of them in one C</bin/sh> run,
inside the jail via C<jexec> for a jail, see C<$RCVAR_SCRIPT>.

- target :: A normalized target hash ref.

- names :: Array ref of the script names.

Returns a hash ref as from L</parse_rcvars>, or undef if it could not be
run.

    my $rcvars = rcvars( {}, [ 'mysql-server', 'cleartmp' ] );
    # { 'mysql-server' => { name => 'mysql', rcvar => 'mysql_enable', path => '/usr/local/etc/rc.d/mysql-server', hidden_rcvars => [],
    #                      reads => [ 'command', 'mysql_dbdir', ... ] },
    #   cleartmp => { name => 'cleartmp', rcvar => '', path => '/etc/rc.d/cleartmp', hidden_rcvars => ['clear_tmp_enable'],
    #                 reads => [ 'clear_tmp_X', 'rcvar1' ] } }

=cut

sub rcvars {
	my ( $target, $names ) = @_;

	return {} if !@{$names};
	my @command = ( '/bin/sh', '-c', $RCVAR_SCRIPT, 'sh', @{$names} );
	unshift( @command, 'jexec', $target->{jail} ) if defined( $target->{jail} );
	my $output = System::InvAndConf::Util::run_command(@command);
	return undef if !defined($output);

	return parse_rcvars($output);
} ## end sub rcvars

=head2 parse_rcvars

Parses the output of C<$RCVAR_SCRIPT> into a hash ref of script names to
hash refs of...

- name :: The script's rc name, the prefix of its vars, from the
C<# NAME> or C<# NAME : DESC> line rc.subr starts its rcvar output with,
else its C<name=> line, or undef if neither is there.

- rcvar :: The var that enables it, the first C<VAR="value"> line of its
rcvar output, or C<''> for a script with none, as it runs whenever it
is called.

- path :: The script, or undef if not found.

- hidden_rcvars :: Array ref of the vars of its C<rcvar1=> and like
lines, which turn parts of it on without it being enabled, with
C<${name}> and C<$name> filled in. Those not a plain var name after
that are left out.

- reads :: Array ref of the vars its script reads, from C<$var>,
C<${var}>, and C<checkyesno var>, sorted. Most are its own locals, such
as C<pidfile>, which L</matcher> leaves out.

    parse_rcvars("## cleartmp\n# cleartmp : Purge /tmp directory\n#\n\n#@ /etc/rc.d/cleartmp\n"
        . "#= name=\"cleartmp\"\n#= rcvar1=\"clear_tmp_enable\"\n#> clear_tmp_X\n#> rcvar1\n");
    # { cleartmp => { name => 'cleartmp', rcvar => '', path => '/etc/rc.d/cleartmp', hidden_rcvars => ['clear_tmp_enable'],
    #     reads => [ 'clear_tmp_X', 'rcvar1' ] } }

=cut

sub parse_rcvars {
	my ($text) = @_;

	my %rcvars;
	my %lines_of;
	my $script;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A## (\S+)\s*\z/ ) {
			$script            = $1;
			$rcvars{$script}   = { name => undef, rcvar => '', path => undef, hidden_rcvars => [], reads => [] };
			$lines_of{$script} = {};
			next;
		}
		next if !defined($script);
		my $found = $rcvars{$script};
		if ( $line =~ /\A#@ (\S+)\s*\z/ ) {
			$found->{path} = $1;
		} elsif ( $line =~ /\A#> ([A-Za-z_][A-Za-z0-9_]*)\s*\z/ ) {
			push( @{ $found->{reads} }, $1 );
		} elsif ( $line =~ /\A#= (name|rcvar[0-9]+)=(.*?)\s*\z/ ) {
			my ( $var, $value ) = ( $1, $2 );
			$value =~ s/\A(["'])(.*)\1\z/$2/;
			push( @{ $lines_of{$script}{$var} }, $value );
		} elsif ( !defined( $found->{name} )
			&& $found->{rcvar} eq ''
			&& $line =~ /\A# ([A-Za-z_][A-Za-z0-9_]*)(?:\s|\z)/ )
		{
			$found->{name} = $1;
		} elsif ( $found->{rcvar} eq '' && $line =~ /\A([A-Za-z_][A-Za-z0-9_]*)=/ ) {
			$found->{rcvar} = $1;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	# The script's own lines fill in the name and hidden rcvars.
	foreach my $script ( keys(%rcvars) ) {
		my $found = $rcvars{$script};
		my $lines = $lines_of{$script};
		$found->{name} //= ( grep { /\A[A-Za-z_][A-Za-z0-9_]*\z/ } @{ $lines->{name} // [] } )[0];
		my $name = $found->{name} // '';
		foreach my $var ( sort( grep { /\Arcvar[0-9]+\z/ } keys( %{$lines} ) ) ) {
			foreach my $value ( @{ $lines->{$var} } ) {
				$value =~ s/\$\{name\}|\$name\b/$name/g;
				push( @{ $found->{hidden_rcvars} }, $value ) if $value =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
			}
		}
	} ## end foreach my $script ( keys(%rcvars) )

	return \%rcvars;
} ## end sub parse_rcvars

=head2 default_enabled

Says if a service is enabled by default.

- defaults :: The vars of C<sysrc -D -A -e>, as from L</parse_sysrc>.

- rcvar :: The service's rcvar, as from L</rcvars>, C<''> for one with
none.

Returns 1 if it has no rcvar, as it always runs, or if its rcvar is yes,
true, on, or 1 in the defaults, as C<checkyesno> takes it, so it agrees
with C<service -e>, else 0. So C<dumpdev> of C<AUTO> is 0, and scripts
not in the defaults, those of ports, default to off. Undef if the
defaults could not be read.

    default_enabled( { cron_enable => 'YES' }, 'cron_enable' );     # 1
    default_enabled( { dumpdev => 'AUTO' }, 'dumpdev' );            # 0
    default_enabled( { cron_enable => 'YES' }, 'nginx_enable' );    # 0
    default_enabled( {}, '' );                                      # 1
    default_enabled( undef, 'cron_enable' );                        # undef

=cut

sub default_enabled {
	my ( $defaults, $rcvar ) = @_;

	return undef if ref($defaults) ne 'HASH';
	return 1     if ( $rcvar // '' ) eq '';
	my $value = $defaults->{$rcvar} // '';

	return $value =~ /\A\s*(?:yes|true|on|1)\s*\z/i ? 1 : 0;
}

=head2 running_from_status

Says if a service is running, from the exit code and output of C<service
$name onestatus>. Returns 1 if it exited 0, 0 if it said it is not
running, else undef, as for a script without a status command.

    running_from_status( 1, "sshd is not running.\n" );    # 0

=cut

sub running_from_status {
	my ( $exit, $output ) = @_;

	return 1 if $exit == 0;
	return 0 if ( $output // '' ) =~ /is not running/;

	return undef;
}

=head2 pid_from_status

Gives the pid C<service $name onestatus> says a service is running as,
or undef if it does not say.

    pid_from_status("nginx is running as pid 1234.\n");    # 1234

=cut

sub pid_from_status {
	my ($output) = @_;

	return $1 if ( $output // '' ) =~ /\bas pid ([0-9]+)/;

	return undef;
}

# _onestatus
#
# Asks a rc.d script if its service is running.
#
# Args...
#   - target :: A normalized target hash ref.
#   - name :: The script name.
#
# Returns 1 or 0, or undef if the script can not say, as from
# running_from_status.
#
# Example...
#   _onestatus( { jail => 'www' }, 'nginx' );    # 1
sub _onestatus {
	my ( $target, $name ) = @_;

	my @onestatus_result = System::InvAndConf::Util::run_command_status( _service($target), $name, 'onestatus' );
	my $output           = $onestatus_result[0];
	my $exit             = $onestatus_result[1];

	return running_from_status( $exit, $output );
}

# _sysrc_vars
#
# Reads rc.conf vars via sysrc, with -j for a jail target. By default
# every var set in the rc.conf files, via sysrc -a -e. Given -D -A -e, the
# defaults from /etc/defaults/rc.conf and what it reads, such as
# vendor.conf. -a can not be used for those, as it leaves out every var
# that is at its default, which with -D is all of them.
#
# Args...
#   - target :: A normalized target hash ref.
#   - flags :: Optional, the sysrc flags to use instead of -a -e.
#
# Returns the hash ref of var names to values from parse_sysrc, or undef
# if sysrc fails, such as for a jail not running.
#
# Example...
#   _sysrc_vars( { jail => 'www' } );    # { nginx_enable => 'YES', hostname => 'www' }
#   _sysrc_vars( {}, '-D', '-A', '-e' );    # { sshd_enable => 'NO', cron_enable => 'YES', ... }
sub _sysrc_vars {
	my ( $target, @flags ) = @_;

	@flags = ( '-a', '-e' ) if !@flags;
	my $output = System::InvAndConf::Util::run_command( 'sysrc', _jail($target), @flags );
	return undef if !defined($output);

	return parse_sysrc($output);
}

# _service
#
# Gives the service command, with -j for a jail target.
#
# Args...
#   - target :: A normalized target hash ref.
#
# Returns the list of the command and its leading args.
#
# Example...
#   _service( { jail => 'www' } );    # ( 'service', '-j', 'www' )
sub _service {
	my ($target) = @_;

	return ( 'service', '-j', $target->{jail} ) if defined( $target->{jail} );

	return ('service');
}

# _jail
#
# Gives the -j args of sysrc for a jail target.
#
# Args...
#   - target :: A normalized target hash ref.
#
# Returns ( '-j', $jail ) for a jail, else an empty list.
#
# Example...
#   _jail( { jail => 'www' } );    # ( '-j', 'www' )
sub _jail {
	my ($target) = @_;

	return ( '-j', $target->{jail} ) if defined( $target->{jail} );

	return ();
}

1;
