package Monitoring::Sneck::DangerNoodle::Agent::Deploy;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(read_file);
use System::InvAndConf::Services;
use System::InvAndConf::Steps qw();
use System::InvAndConf::Util  qw();
use Monitoring::Sneck::DangerNoodle::Agent::RcFiles;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Deploy - installs, enables, and starts the agent's service

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The service's name under every init system.
our $SERVICE = 'agent_dangernoodle';

# Where the OpenWrt script keeps what must survive a reboot, as its base
# dir is on tmpfs. Its PERSIST_DIR.
our $OPENWRT_PERSIST_DIR = '/etc/dangernoodle_agent';

# What the OpenWrt script always links into the base dir from
# PERSIST_DIR, and what each keep option adds to that.
our @OPENWRT_PERSIST = (qw(agent.json keyring.json));
our %OPENWRT_KEEP    = (
	keep_signed_jobs   => 'signed_jobs.json',
	keep_cron_runs     => 'cron_runs.json',
	keep_template_runs => 'template_runs.json',
);

# The lines around what deploy puts in /etc/sysupgrade.conf on OpenWrt.
our $SYSUPGRADE_BEGIN = '# BEGIN agent_dangernoodle, managed by agent_dangernoodle deploy';
our $SYSUPGRADE_END   = '# END agent_dangernoodle';

# Each service file, keyed as in RcFiles' %SCRIPTS...
#   path :: Where it goes.
#   mode :: Its mode.
#   backend :: The options of System::InvAndConf::Services::backend for it.
our %RC = (
	freebsd => {
		path    => '/usr/local/etc/rc.d/agent_dangernoodle',
		mode    => oct('0555'),
		backend => { os => 'freebsd' },
	},
	openrc => {
		path    => '/etc/init.d/agent_dangernoodle',
		mode    => oct('0755'),
		backend => { os => 'linux', init => 'openrc' },
	},
	openwrt => {
		path    => '/etc/init.d/agent_dangernoodle',
		mode    => oct('0755'),
		backend => { os => 'linux', init => 'procd' },
	},
	systemd => {
		path    => '/etc/systemd/system/agent_dangernoodle.service',
		mode    => oct('0644'),
		backend => { os => 'linux', init => 'systemd' },
	},
);

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Deploy;
    use System::InvAndConf::Steps;

    my $plan = Monitoring::Sneck::DangerNoodle::Agent::Deploy::plan(
        base_dir => '/var/db/dangernoodle_agent',
        bin      => '/usr/local/bin/agent_dangernoodle',
    );
    my $result = System::InvAndConf::Steps::apply($plan);
    print Monitoring::Sneck::DangerNoodle::Agent::Deploy::report( $plan, $result );

=head1 DESCRIPTION

Installs the service file for the init system from
L<Monitoring::Sneck::DangerNoodle::Agent::RcFiles>, with the agent's
path and base dir in it, then enables and starts the service.

- freebsd :: C</usr/local/etc/rc.d/agent_dangernoodle>, mode 0555. The
paths are set as C<agent_dangernoodle_bin> and
C<agent_dangernoodle_base_dir> in rc.conf.

- openrc :: C</etc/init.d/agent_dangernoodle>, mode 0755. The paths are
set as for FreeBSD, in C</etc/conf.d/agent_dangernoodle>.

- openwrt :: C</etc/init.d/agent_dangernoodle>, mode 0755, with C<PROG>,
C<BASE_DIR>, and C<PERSIST> in it changed. C<PERSIST> is
C<@OPENWRT_PERSIST>, agent.json and keyring.json, plus the file of each
keep option given. The base dir is on tmpfs, and the script links each of
those into it from C<$OPENWRT_PERSIST_DIR>, /etc/dangernoodle_agent, so
they survive a reboot. C<$OPENWRT_PERSIST_DIR>, the agent, the script,
and its C</etc/rc.d> links are listed in C</etc/sysupgrade.conf>, so a
firmware upgrade keeps them, in a block between C<$SYSUPGRADE_BEGIN> and
C<$SYSUPGRADE_END> that is added if missing and replaced if it differs,
leaving the rest of the file alone. Enabled and started via the script, as
L<System::InvAndConf::Services> can not change procd services yet.

- systemd :: C</etc/systemd/system/agent_dangernoodle.service>, mode
0644, with C<ExecStart=> and C<DANGERNOODLE_AGENT_BASE_DIR> in it
changed, followed by C<systemctl daemon-reload>.

A service file there that is a symlink, has another mode, or is owned by
someone other than who deploys is written anew with the mode above,
even if its content matches, as editing it in place would keep the mode
and owner it has, or those of the link's target.

A masked systemd unit is refused, even with C<force>, as writing it over
its link to C</dev/null> would undo the mask. Unmask it first.

If the service is running and its file or vars changed, it is restarted
rather than started.

=head1 FUNCTIONS

=head2 plan

Works out the steps. Nothing is run. Dies saying why if it can not be
done: the agent not registered in the base dir, or for openwrt in
C<$OPENWRT_PERSIST_DIR>, a keep option for another rc, a path that is not
plain, no service file for the init system, not root unless a dry run,
its status not read, the service masked, or the service file there
differing, unless C<force>, the error then having the diff.

- base_dir :: The base dir. Required.

- bin :: The agent, a absolute path. Required.

- rc :: Which service file, a key of C<%RC>. Default :: from the OS and
init system

- force :: If true, a service file there that differs is replaced.

- dry_run :: If true, the steps go in C<not_run> rather than C<steps>.

- no_enable, no_start :: If true, it is not enabled, or not started or
restarted.

- keep_signed_jobs, keep_cron_runs, keep_template_runs :: openwrt only. If
true, signed_jobs.json, cron_runs.json, or template_runs.json is added to
C<PERSIST>, so it survives a reboot. Default :: false

Also takes C<os> and C<init> for finding C<rc>, as for
L<System::InvAndConf::Services/backend>, and C<root>, overriding if
running as root, for tests.

Returns a plan for L<System::InvAndConf::Steps/apply>, a hash ref of
C<dry_run>, C<steps>, C<not_run>, C<skipped>, as from
L<System::InvAndConf::Steps/start_plan>, plus...

- rc, path :: The service file and where it goes.

- notes :: Array ref of things to look at.

Every step is in the group C<deploy>, so once one fails the rest are
not done.

    my $plan = plan( base_dir => '/var/db/dangernoodle_agent', bin => '/usr/local/bin/agent_dangernoodle', dry_run => 1 );
    # { rc => 'systemd', path => '/etc/systemd/system/agent_dangernoodle.service', dry_run => 1, steps => [],
    #   not_run => [ { name => 'write', ... }, { name => 'daemon-reload', ... }, { name => 'enable', ... },
    #                { name => 'start', ... } ],
    #   skipped => [], notes => [] }

=cut

sub plan {
	my (%opts) = @_;

	foreach my $required (qw(base_dir bin)) {
		die( $required . " is required\n" ) if !defined( $opts{$required} );
	}
	# Paths go into service files and rc vars unquoted.
	foreach my $path_option (qw(base_dir bin)) {
		if ( $opts{$path_option} !~ /\A\/[\w.\/+-]+\z/ ) {
			die(      $path_option . ' "'
					. $opts{$path_option}
					. '" is not a absolute path of only letters, digits, and _.+-/'
					. "\n" );
		}
	}
	my $base_dir = $opts{base_dir};
	$base_dir =~ s/(?<=.)\/+\z//;
	my $bin = $opts{bin};
	die( $bin . " is not executable\n" ) if !-x $bin;
	my $rc = $opts{rc};
	if ( !defined($rc) ) {
		my $os = lc( $opts{os} // $OSNAME );
		if ( $os eq 'freebsd' ) {
			$rc = 'freebsd';
		} elsif ( $os eq 'linux' ) {
			my $init = $opts{init};
			if ( !exists( $opts{init} ) ) {
				$init = System::InvAndConf::Services::detect_init();
			}
			my %rc_for_init = ( systemd => 'systemd', openrc => 'openrc', procd => 'openwrt' );
			if ( defined($init) ) {
				$rc = $rc_for_init{$init};
			}
		} ## end elsif ( $os eq 'linux' )
		die("no service file for this OS and init system\n") if !defined($rc);
	} ## end if ( !defined($rc) )
	if ( !defined( $RC{$rc} ) ) {
		die( 'rc "' . $rc . '" is not one of ' . join( ', ', sort( keys(%RC) ) ) . "\n" );
	}
	my %backend = %{ $RC{$rc}{backend} };
	my $path    = $RC{$rc}{path};

	# On OpenWrt, agent.json is kept in PERSIST_DIR and linked into the base
	# dir by the script on start.
	my $registered_dir = $base_dir;
	if ( $rc eq 'openwrt' ) {
		$registered_dir = $OPENWRT_PERSIST_DIR;
	}
	die( $registered_dir . "/agent.json not found, run agent_dangernoodle -b " . $registered_dir . " register first\n" )
		if !-f $registered_dir . '/agent.json';

	my @persist = @OPENWRT_PERSIST;
	foreach my $keep ( sort( keys(%OPENWRT_KEEP) ) ) {
		next                                    if !$opts{$keep};
		die( $keep . " is only for openwrt\n" ) if $rc ne 'openwrt';
		push( @persist, $OPENWRT_KEEP{$keep} );
	}

	my $dry_run = 0;
	if ( $opts{dry_run} ) {
		$dry_run = 1;
	}
	my $root = 0;
	if ( $EUID == 0 ) {
		$root = 1;
	}
	if ( exists( $opts{root} ) ) {
		$root = $opts{root};
	}
	die("installing the service needs to run as root\n") if !$root && !$dry_run;

	# The script with the paths put in, for those that have them in it.
	my %replacements = (
		systemd => [
			[
				qr/^Environment=DANGERNOODLE_AGENT_BASE_DIR=.*$/m,
				'Environment=DANGERNOODLE_AGENT_BASE_DIR=' . $base_dir
			],
			[ qr/^ExecStart=\S+/m, 'ExecStart=' . $bin ],
		],
		openwrt => [
			[ qr/^BASE_DIR=.*$/m, 'BASE_DIR=' . $base_dir ],
			[ qr/^PERSIST=.*$/m,  'PERSIST="' . join( ' ', @persist ) . '"' ],
			[ qr/^PROG=.*$/m,     'PROG=' . $bin ],
		],
	);
	my $content = $Monitoring::Sneck::DangerNoodle::Agent::RcFiles::SCRIPTS{$rc};
	foreach my $replacement ( @{ $replacements{$rc} // [] } ) {
		my ( $pattern, $line ) = @{$replacement};
		if ( $content !~ s/$pattern/$line/ ) {
			die( 'the ' . $rc . ' script has no line matching ' . $pattern . ", so the paths can not be put in it\n" );
		}
	}

	# The service as it is now. A masked one is refused, even with force,
	# as writing the unit over its link to /dev/null would undo the mask.
	my $status = System::InvAndConf::Services->status( %backend, services => [$SERVICE] )->{$SERVICE};
	die( 'could not get the status of ' . $SERVICE . "\n" ) if !defined($status);
	if ( $status->{masked} ) {
		die( $SERVICE . ' is masked, run systemctl unmask ' . $SERVICE . " first\n" );
	}

	my $current = read_file( System::InvAndConf::Util::root_path($path), err_mode => 'quiet' );
	if ( defined($current) && $current ne $content && !$opts{force} ) {
		die(      $path
				. " differs from what would be installed, use force to replace it\n"
				. System::InvAndConf::Steps::line_diff( $current, $content ) );
	}

	# A edit keeps the mode and owner of what is there, those of its target
	# for a symlink, such as one to a file of mode 0666. So a symlink, or a
	# file not of the service file's mode or not owned by who deploys, is
	# written anew, even if its content matches.
	my $perms_wrong = 0;
	my @path_stat   = lstat( System::InvAndConf::Util::root_path($path) );
	if ( defined( $path_stat[2] ) ) {
		if ( -l _ ) {
			$perms_wrong = 1;
		} elsif ( ( $path_stat[2] & oct('07777') ) != $RC{$rc}{mode} ) {
			$perms_wrong = 1;
		} elsif ( $path_stat[4] != $EUID ) {
			$perms_wrong = 1;
		}
	}

	my %plan = (
		rc      => $rc,
		path    => $path,
		dry_run => $dry_run,
		steps   => [],
		not_run => [],
		skipped => [],
		notes   => [],
	);
	my @steps;
	my $changed = 0;
	# Without a current content, file_step makes a write, which takes the
	# mode given below and the owner of who deploys.
	my $current_for_step = $current;
	if ($perms_wrong) {
		$current_for_step = undef;
	}
	my @file_steps = System::InvAndConf::Steps::file_step(
		path    => $path,
		current => $current_for_step,
		content => $content,
		item    => $SERVICE
	);
	if ( defined( $file_steps[0] ) ) {
		$changed = 1;
		if ( $file_steps[0]{name} eq 'write' ) {
			$file_steps[0]{mode} = $RC{$rc}{mode};
		}
		push( @steps, @file_steps );
		if ( $rc eq 'systemd' ) {
			push(
				@steps,
				{
					name    => 'daemon-reload',
					summary => 'systemctl daemon-reload',
					command => [ 'systemctl', 'daemon-reload' ]
				}
			);
		} ## end if ( $rc eq 'systemd' )
	} else {
		System::InvAndConf::Steps::skip( \%plan, 'file', $path, 'already up to date' );
	}

	# What sysupgrade keeps over a firmware upgrade on OpenWrt, in a block
	# of its own that is put in or replaced, leaving the rest of the file
	# alone. The rc.d links keep it enabled.
	if ( $rc eq 'openwrt' ) {
		my ($start) = $content =~ /^START=([0-9]+)$/m;
		my ($stop)  = $content =~ /^STOP=([0-9]+)$/m;
		my $block   = join( "\n",
			$SYSUPGRADE_BEGIN, $OPENWRT_PERSIST_DIR . '/',
			$bin,              $path,
			'/etc/rc.d/S' . $start . $SERVICE,
			'/etc/rc.d/K' . $stop . $SERVICE,
			$SYSUPGRADE_END ) . "\n";
		my $sysupgrade_file = '/etc/sysupgrade.conf';
		my $sysupgrade_current
			= read_file( System::InvAndConf::Util::root_path($sysupgrade_file), err_mode => 'quiet' );
		my $sysupgrade_new = $sysupgrade_current // '';
		if ( $sysupgrade_new !~ s/^\Q$SYSUPGRADE_BEGIN\E\n.*?^\Q$SYSUPGRADE_END\E\n?/$block/ms ) {
			if ( $sysupgrade_new ne '' && $sysupgrade_new !~ /\n\z/ ) {
				$sysupgrade_new .= "\n";
			}
			$sysupgrade_new .= $block;
		}
		my @sysupgrade_steps = System::InvAndConf::Steps::file_step(
			path    => $sysupgrade_file,
			current => $sysupgrade_current,
			content => $sysupgrade_new,
			item    => $SERVICE
		);
		if ( defined( $sysupgrade_steps[0] ) ) {
			push( @steps, @sysupgrade_steps );
		} else {
			System::InvAndConf::Steps::skip( \%plan, 'file', $sysupgrade_file, 'already up to date' );
		}
	} ## end if ( $rc eq 'openwrt' )

	# The service as it is now. Before the file is written it does not
	# exist, so is taken as there, but neither enabled nor running.
	my %service_facts = %{$status};
	if ( !$service_facts{exists} ) {
		%service_facts = ( exists => 1, enabled => 0, running => 0, masked => 0 );
	}

	# What is done to the service, in turn.
	my @actions;
	if ( $rc eq 'freebsd' || $rc eq 'openrc' ) {
		push( @actions, 'set' );
	}
	if ( !$opts{no_enable} ) {
		push( @actions, 'enable' );
	}
	if ( !$opts{no_start} ) {
		push( @actions, 'start' );
	}

	foreach my $action (@actions) {
		# A running service whose file or vars changed is restarted, to
		# take them.
		if ( $action eq 'start' && $changed && $service_facts{running} ) {
			$action = 'restart';
		}

		if ( $rc eq 'openwrt' ) {
			my %done_why = ( enable => 'already enabled', start => 'already running' );
			my %done     = ( enable => $service_facts{enabled}, start => $service_facts{running} );
			if ( $done{$action} ) {
				System::InvAndConf::Steps::skip( \%plan, 'service', $action, $done_why{$action} );
				next;
			}
			push( @steps, { name => $action, summary => $path . ' ' . $action, command => [ $path, $action ] } );
			next;
		} ## end if ( $rc eq 'openwrt' )

		my %service_plan_opts = (
			%backend,
			action   => $action,
			services => [$SERVICE],
			dry_run  => $dry_run,
			facts    => { init => $rc, root => $root, services => { $SERVICE => {%service_facts} } },
		);
		if ( $action eq 'set' ) {
			$service_plan_opts{vars} = {
				agent_dangernoodle_base_dir => $base_dir,
				agent_dangernoodle_bin      => $bin,
			};
		}
		my $service_plan = System::InvAndConf::Services->plan(%service_plan_opts);
		foreach my $skipped ( @{ $service_plan->{skipped} } ) {
			# A skip failing the service plan, such as the vars not being
			# readable, fails the deploy too.
			System::InvAndConf::Steps::skip( \%plan, 'service', $action, $skipped->{why}, $skipped->{fail} );
		}
		my @service_steps = @{ $service_plan->{steps} };
		if ($dry_run) {
			@service_steps = @{ $service_plan->{not_run} };
		}
		if ( $action eq 'set' && defined( $service_steps[0] ) ) {
			$changed = 1;
		}
		foreach my $step (@service_steps) {
			if ( !defined( $step->{summary} ) ) {
				if ( defined( $step->{command} ) ) {
					$step->{summary} = join( ' ', @{ $step->{command} } );
				} else {
					$step->{summary} = $step->{name} . ' ' . $step->{path};
				}
			}
			push( @steps, $step );
		} ## end foreach my $step (@service_steps)
	} ## end foreach my $action (@actions)

	foreach my $step (@steps) {
		$step->{group} = 'deploy';
	}
	System::InvAndConf::Steps::add_steps( \%plan, @steps );

	return \%plan;
} ## end sub plan

=head2 report

Says how it went, a line per step, then those skipped and any notes.
For a dry run, it says nothing was changed and what would have been
done.

- plan :: The plan from L</plan>.

- result :: The result of L<System::InvAndConf::Steps/apply>, undef for
a dry run.

    print report( $plan, $result );
    # wrote /etc/systemd/system/agent_dangernoodle.service
    # done: systemctl daemon-reload
    # done: systemctl --no-ask-password enable -- agent_dangernoodle
    # done: systemctl --no-ask-password start -- agent_dangernoodle

=cut

sub report {
	my ( $plan, $result ) = @_;

	my $text = '';
	if ( $plan->{dry_run} ) {
		$text .= 'dry run, nothing was changed' . "\n";
		foreach my $step ( @{ $plan->{not_run} } ) {
			my $would = 'would ';
			if ( defined( $step->{command} ) ) {
				$would = 'would run: ';
			}
			$text .= $would . System::InvAndConf::Steps::describe_step($step);
		}
	} else {
		foreach my $step ( @{ $result->{steps} // [] } ) {
			my $output = $step->{output} // '';
			if ( $step->{state} eq 'done' && !defined( $step->{command} ) ) {
				$text .= $output;
				next;
			}
			$text .= $step->{state} . ': ' . $step->{summary} . "\n";
			if ( $step->{state} ne 'done' && $output ne '' ) {
				foreach my $output_line ( split( /\n/, $output ) ) {
					$text .= '  ' . $output_line . "\n";
				}
			}
		} ## end foreach my $step ( @{ $result->{steps} // [] } )
	} ## end else [ if ( $plan->{dry_run} ) ]
	foreach my $skipped ( @{ $plan->{skipped} } ) {
		$text .= 'skipped ' . $skipped->{kind} . ' ' . $skipped->{name} . ', ' . $skipped->{why} . "\n";
	}
	foreach my $note ( @{ $plan->{notes} } ) {
		$text .= 'note: ' . $note . "\n";
	}

	return $text;
} ## end sub report

1;
