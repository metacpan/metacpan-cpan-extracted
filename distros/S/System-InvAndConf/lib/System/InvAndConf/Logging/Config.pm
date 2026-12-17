package System::InvAndConf::Logging::Config;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Util           qw();
use System::InvAndConf::Steps          qw();
use System::InvAndConf::Shares::Config qw();

=head1 NAME

System::InvAndConf::Logging::Config - remote syslog, journald retention, and log rotation drop-ins

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Logging::Config;

    my $plan = System::InvAndConf::Logging::Config->plan(
        config => { remote => [ { host => 'log1.example.com', protocol => 'tcp' } ] } );
    my $result = System::InvAndConf::Logging::Config->apply($plan);

=head1 DESCRIPTION

Sets up where logs are sent and how long they are kept, each through one
drop-in file of its own, so the daemons' main configs are never edited.

- remote :: The syslog daemon running, rsyslog, syslog-ng, or FreeBSD's
syslogd, forwards to the targets. The drop-in is checked with
C<rsyslogd -N1> or C<syslog-ng --syntax-only> before the daemon is
restarted. FreeBSD's syslogd has no check and only sends over UDP.

- journald :: Settings of journald, such as C<SystemMaxUse>, then
journald is restarted.

- rotate :: Rotation of the logs named...

=over 4

- Linux :: Via logrotate, checked with C<logrotate -d> on its main
config. It fails on an error in the drop-in, or on a log of it that
another file also rotates, as logrotate would then skip one of them.

- FreeBSD :: Via newsyslog, checked with C<newsyslog -n> on the drop-in
alone, so a log another file already rotates is not caught.

=back

If a check or restart fails, the drop-in is put back as it was and the
daemon restarted again. A drop-in is only used where the main config
reads it, else that part is refused.

Each drop-in starts with a C<# NAME: > line, NAME being
L<System::InvAndConf::Util/tool_name>, holding the config it
was made from as JSON, so what was set can be read back, see
L</managed>.

=head2 Config

- remote :: Array of targets, each a hash of C<host>, a name or IP,
C<port>, default 514, or 6514 for TLS, C<protocol>, C<udp>, the default,
C<tcp>, or C<tls>, C<select>, a syslog selector such as C<auth,authpriv.*>
or C<*.info;mail.none>, default C<*.*>, and C<ca_file>, the CA to check
the target against, needed for TLS. Empty sends nowhere. Up to 16.

- journald :: Hash of journald settings, of those in C<%JOURNALD_KEYS>,
to values.

- rotate :: Hash of absolute paths, globs allowed, to hashes of...

=over 4

- keep :: How many old logs to keep, 1 to 1000.

- period :: C<hourly>, C<daily>, C<weekly>, or C<monthly>.

- max_size :: Rotate once bigger than this, such as C<100M>. At least
one of C<period> and C<max_size> is needed.

- compress :: True to compress old logs.

- mode :: newsyslog only, the octal mode of new logs. Default :: 640

- missing_ok :: False for logrotate to complain about a missing log,
and for newsyslog, which has no such complaint, to create it.
Default :: true

=back

    { "remote": [ { "host": "log1.example.com", "protocol": "tls", "ca_file": "/etc/ssl/log-ca.pem" } ],
      "journald": { "SystemMaxUse": "2G", "MaxRetentionSec": "30day" },
      "rotate": { "/var/log/nginx/*.log": { "keep": 14, "period": "daily", "compress": true } } }

=cut

# The settings journald may be given.
our %JOURNALD_KEYS = map { $_ => 1 } qw(Storage Compress Seal SplitMode SyncIntervalSec RateLimitIntervalSec
	RateLimitBurst SystemMaxUse SystemKeepFree SystemMaxFileSize SystemMaxFiles RuntimeMaxUse RuntimeKeepFree
	RuntimeMaxFileSize RuntimeMaxFiles MaxRetentionSec MaxFileSec ForwardToSyslog ForwardToKMsg ForwardToConsole
	ForwardToWall MaxLevelStore MaxLevelSyslog MaxLevelKMsg MaxLevelConsole MaxLevelWall);

# Syslog facilities and levels a selector may name.
our %FACILITIES = map { $_ => 1 } qw(auth authpriv console cron daemon ftp kern lpr mail mark news ntp security
	syslog user uucp local0 local1 local2 local3 local4 local5 local6 local7 *);
our %LEVELS = map { $_ => 1 } qw(emerg alert crit err warning notice info debug none *);

# The levels from the lowest up, for syslog-ng ranges.
our @LEVEL_ORDER = qw(debug info notice warning err crit alert emerg);

# The default port of each protocol.
our %PORTS = ( udp => 514, tcp => 514, tls => 6514 );

# How often each period rotates for newsyslog.
our %NEWSYSLOG_WHEN = ( hourly => '1', daily => '@T00', weekly => '$W0D00', monthly => '$M1D00' );

# Where each part's drop-in is, by OS, then daemon or rotator, as sprintf
# formats given the tool name. On FreeBSD rsyslog and syslog-ng are ports,
# so under /usr/local/etc.
our %DROPINS = (
	linux => {
		rsyslog   => '/etc/rsyslog.d/50-%s.conf',
		syslog_ng => '/etc/syslog-ng/conf.d/%s.conf',
		syslogd   => '/etc/syslog.d/%s.conf',
		journald  => '/etc/systemd/journald.conf.d/%s.conf',
		logrotate => '/etc/logrotate.d/%s',
		newsyslog => '/etc/newsyslog.conf.d/%s.conf',
	},
	freebsd => {
		rsyslog   => '/usr/local/etc/rsyslog.d/50-%s.conf',
		syslog_ng => '/usr/local/etc/syslog-ng.d/%s.conf',
		syslogd   => '/etc/syslog.d/%s.conf',
		journald  => '/etc/systemd/journald.conf.d/%s.conf',
		logrotate => '/etc/logrotate.d/%s',
		newsyslog => '/etc/newsyslog.conf.d/%s.conf',
	},
);

# The main config of each daemon or rotator, which must read its drop-in,
# by OS as for %DROPINS.
our %MAIN_CONFIGS = (
	linux => {
		rsyslog   => '/etc/rsyslog.conf',
		syslog_ng => '/etc/syslog-ng/syslog-ng.conf',
		syslogd   => '/etc/syslog.conf',
		logrotate => '/etc/logrotate.conf',
		newsyslog => '/etc/newsyslog.conf',
	},
	freebsd => {
		rsyslog   => '/usr/local/etc/rsyslog.conf',
		syslog_ng => '/usr/local/etc/syslog-ng.conf',
		syslogd   => '/etc/syslog.conf',
		logrotate => '/etc/logrotate.conf',
		newsyslog => '/etc/newsyslog.conf',
	},
);

# The process each syslog daemon runs as, in the order looked for.
our @DAEMONS = ( [ 'rsyslog', 'rsyslogd' ], [ 'syslog_ng', 'syslog-ng' ], [ 'syslogd', 'syslogd' ] );

# The service each daemon is restarted as, per OS.
our %SERVICES = (
	linux   => { rsyslog => 'rsyslog',  syslog_ng => 'syslog-ng', journald => 'systemd-journald' },
	freebsd => { rsyslog => 'rsyslogd', syslog_ng => 'syslog-ng', syslogd  => 'syslogd' },
);

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine.

    my @errors = System::InvAndConf::Logging::Config->check_config( { remote => [ { host => 'log1', protocol => 'tls' } ] } );
    # ( 'remote log1 uses TLS, so needs a ca_file' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';
	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $config, undef, qw(remote journald rotate) ) );

	if ( exists( $config->{remote} ) ) {
		my $remote = $config->{remote};
		if ( ref($remote) ne 'ARRAY' ) {
			push( @errors, 'remote is not an array of targets' );
		} else {
			push( @errors, 'remote has more than 16 targets' ) if @{$remote} > 16;
			my %seen;
			foreach my $target ( @{$remote} ) {
				push( @errors, _check_target( $target, \%seen ) );
			}
		}
	} ## end if ( exists( $config->{remote} ) )

	if ( exists( $config->{journald} ) ) {
		my $journald = $config->{journald};
		if ( ref($journald) ne 'HASH' ) {
			push( @errors, 'journald is not a hash of settings to values' );
		} else {
			foreach my $name ( sort( keys( %{$journald} ) ) ) {
				my $value = $journald->{$name};
				if ( !$JOURNALD_KEYS{$name} ) {
					push( @errors, 'journald setting "' . $name . '" is not one taken' );
				} elsif ( !defined($value)
					|| ( ref($value)  && !JSON::is_bool($value) )
					|| ( !ref($value) && "$value" !~ /\A[A-Za-z0-9.%+\-]{1,64}\z/ ) )
				{
					push( @errors, 'journald ' . $name . ' is not a value of letters, digits, ., %, +, or -' );
				}
			} ## end foreach my $name ( sort( keys( %{$journald} ) ))
		} ## end else [ if ( ref($journald) ne 'HASH' ) ]
	} ## end if ( exists( $config->{journald} ) )

	if ( exists( $config->{rotate} ) ) {
		my $rotate = $config->{rotate};
		if ( ref($rotate) ne 'HASH' ) {
			push( @errors, 'rotate is not a hash of paths to settings' );
		} else {
			foreach my $path ( sort( keys( %{$rotate} ) ) ) {
				push( @errors, _check_rotate( $path, $rotate->{$path} ) );
			}
		}
	} ## end if ( exists( $config->{rotate} ) )

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of...

- os :: The OS.

- root :: True if running as root.

- daemon :: The syslog daemon running, C<rsyslog>, C<syslog_ng>, or
C<syslogd>, or undef.

- journald :: 1 if journald is there.

- rotator :: C<logrotate> or C<newsyslog>, or undef.

- init :: How services are restarted, C<systemd>, C<openrc>, C<procd>,
or C<rc>, or undef if not known, see
L<System::InvAndConf::Services/detect_init>.

- main :: The main configs to their text.

- dropins :: The drop-ins to their text, undef if not there.

- syslog_ng_source :: The first source the syslog-ng config names.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and
C<processes>, an array ref of the command names running, for tests.

    my $facts = System::InvAndConf::Logging::Config->facts;

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os    = lc( $opts{os} // $OSNAME );
	my %facts = ( os => $os, root => ( $EUID == 0 ? 1 : 0 ), main => {}, dropins => {} );

	my $processes = $opts{processes} // System::InvAndConf::Util::process_names();
	my %running   = map { $_ => 1 } @{$processes};
	foreach my $daemon (@DAEMONS) {
		my ( $name, $process ) = @{$daemon};
		next if $name eq 'syslogd' && $os ne 'freebsd';
		if ( $running{$process} ) {
			$facts{daemon} = $name;
			last;
		}
	}
	# Linux cuts command names to 15 characters.
	$facts{journald} = ( $os eq 'linux' && ( $running{'systemd-journal'} || $running{'systemd-journald'} ) ) ? 1 : 0;
	if ( $os eq 'freebsd' ) {
		$facts{rotator} = 'newsyslog';
	} elsif ( defined( System::InvAndConf::Util::find_in_path('logrotate') ) ) {
		$facts{rotator} = 'logrotate';
	}
	$facts{init} = 'rc';
	if ( $os ne 'freebsd' ) {
		require System::InvAndConf::Services;
		$facts{init} = System::InvAndConf::Services::detect_init();
	}

	foreach my $part ( grep { defined } $facts{daemon}, $facts{rotator} ) {
		$facts{main}{$part} = System::InvAndConf::Util::read_raw( _path( $part, 'main', $os ) );
	}
	foreach my $part ( grep { defined } $facts{daemon}, $facts{rotator}, ( $facts{journald} ? 'journald' : () ) ) {
		$facts{dropins}{$part} = System::InvAndConf::Util::read_raw( _path( $part, 'dropin', $os ) );
	}
	if ( ( $facts{daemon} // '' ) eq 'syslog_ng' && ( $facts{main}{syslog_ng} // '' ) =~ /^\s*source\s+(\w+)\s*\{/m ) {
		$facts{syslog_ng_source} = $1;
	}

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to set logging up as a config says. Nothing is changed.
Dies saying why if the config is not valid, or without root unless
C<dry_run>.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done, the steps going in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

Returns a hash ref of C<dry_run>, C<skipped>, C<steps>, and
C<not_run>, see L<System::InvAndConf::Steps/DESCRIPTION>. C<kind> of a
skipped item is C<remote>, C<journald>, or C<rotate>, and each step is
in a C<group> of its part.

    my $plan = System::InvAndConf::Logging::Config->plan( config => { journald => { SystemMaxUse => '2G' } } );

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'logging', %opts );
	my $config = normalize( $opts{config} );
	my @steps;
	my $skip = sub {
		my ( $kind, $why ) = @_;
		System::InvAndConf::Steps::skip( $plan, $kind, '', $why, 1 );
	};
	# A drop-in written, then checked, then its daemon restarted, all one
	# group, so a failure puts the drop-in back.
	my $add = sub {
		my ( $kind, $part, $content, $check, $restart ) = @_;
		my @file = System::InvAndConf::Steps::file_step(
			path    => _path( $part, 'dropin', $facts->{os} ),
			current => $facts->{dropins}{$part},
			content => $content,
		);
		return if !@file;
		push(
			@steps,
			map {
				{ %{$_}, group => $kind, item => $kind }
			} @file
		);
		push( @steps, { name => 'check', %{$check}, group => $kind, item => $kind, check => 1 } )
			if defined($check);
		if ( defined($restart) ) {
			push(
				@steps,
				{
					name    => 'restart',
					command => $restart,
					rerun   => $restart,
					check   => 1,
					group   => $kind,
					item    => $kind,
					summary => 'restart ' . join( ' ', @{$restart} ),
				}
			);
		} ## end if ( defined($restart) )
	}; ## end $add = sub

	if ( exists( $config->{remote} ) ) {
		my $daemon = $facts->{daemon};
		if ( !defined($daemon) ) {
			$skip->( 'remote', 'no syslog daemon running that can be set up, rsyslog, syslog-ng, or syslogd' );
		} elsif ( !_reads_dropin( $daemon, $facts ) ) {
			$skip->(
				'remote',
				_path( $daemon, 'main', $facts->{os} ) . ' does not read ' . _dropin_dir( $daemon, $facts->{os} )
			);
		} elsif ( !defined( $facts->{init} ) ) {
			$skip->( 'remote', 'the init system is not known, so ' . $daemon . ' can not be restarted' );
		} elsif ( $daemon eq 'syslogd' && grep { $_->{protocol} ne 'udp' } @{ $config->{remote} } ) {
			$skip->( 'remote', 'FreeBSD\'s syslogd only sends over UDP' );
		} elsif ( $daemon eq 'syslog_ng' && !defined( $facts->{syslog_ng_source} ) ) {
			$skip->( 'remote', 'the syslog-ng config names no source to forward' );
		} else {
			my %check = (
				rsyslog   => { command => [ 'rsyslogd', '-N1' ], summary => 'check it via rsyslogd -N1' },
				syslog_ng =>
					{ command => [ 'syslog-ng', '--syntax-only' ], summary => 'check it via syslog-ng --syntax-only' },
			);
			$add->(
				'remote',        $daemon, remote_dropin( $daemon, $config->{remote}, $facts->{syslog_ng_source} ),
				$check{$daemon}, _restart( $facts, $daemon )
			);
		} ## end else [ if ( !defined($daemon) ) ]
	} ## end if ( exists( $config->{remote} ) )

	if ( exists( $config->{journald} ) ) {
		if ( !$facts->{journald} ) {
			$skip->( 'journald', 'journald is not running' );
		} else {
			$add->(
				'journald', 'journald', journald_dropin( $config->{journald} ),
				undef,      _restart( $facts, 'journald' )
			);
		}
	} ## end if ( exists( $config->{journald} ) )

	if ( exists( $config->{rotate} ) ) {
		my $rotator = $facts->{rotator};
		if ( !defined($rotator) ) {
			$skip->( 'rotate', 'neither logrotate nor newsyslog is there' );
		} elsif ( !_reads_dropin( $rotator, $facts ) ) {
			$skip->(
				'rotate',
				_path( $rotator, 'main', $facts->{os} ) . ' does not read ' . _dropin_dir( $rotator, $facts->{os} )
			);
		} else {
			# logrotate is checked via its main config, as a log another file
			# there also rotates is only found reading both. It names the
			# second file read, ours or not, and the file a glob matched, so a
			# duplicate is ours if it is a file one of our paths matches.
			# Errors only of other files are not ours to fail on.
			my @our_files;
			foreach my $path ( sort( keys( %{ $config->{rotate} } ) ) ) {
				my $pattern = '';
				foreach my $token ( grep { $_ ne '' } split( /(\*|\?|\[[^\]]*\])/, $path ) ) {
					if ( $token eq '*' ) {
						$pattern .= '[^/]*';
					} elsif ( $token eq '?' ) {
						$pattern .= '[^/]';
					} elsif ( $token =~ /\A\[(!?)(.*)\]\z/ ) {
						# a class, ! negating it as ^ does in a regex
						$pattern .= '[' . ( $1 eq '!' ? '^' : '' ) . $2 . ']';
					} else {
						$pattern .= quotemeta($token);
					}
				} ## end foreach my $token ( grep { $_ ne '' } split( /(\*|\?|\[[^\]]*\])/...([)))
				push( @our_files, $pattern );
			} ## end foreach my $path ( sort( keys( %{ $config->{rotate...}})))
			my $our_files   = join( '|', @our_files );
			my $dropin      = _path( 'logrotate', 'dropin', $facts->{os} );
			my $dropin_name = quotemeta( ( split( /\//, $dropin ) )[-1] );
			my %check       = (
				logrotate => {
					command      => [ 'logrotate', '-d', _path( 'logrotate', 'main', $facts->{os} ) ],
					summary      => 'check it via logrotate -d',
					fail_pattern => qr{
						^error:\s
						(?:
							# an error on a line of ours
							(?:\S*/)?$dropin_name:\d+\s
							# ours skipped for an error in it
							| found\ error\ in\ file\ $dropin_name,
							# a log of ours another file also rotates
							| \S+:\d+\ duplicate\ log\ entry\ for\ (?:$our_files)$
						)
					}mx,
				},
				newsyslog => {
					command      => [ 'newsyslog', '-n', '-f', _path( 'newsyslog', 'dropin', $facts->{os} ) ],
					summary      => 'check it via newsyslog -n',
					fail_pattern => qr/^newsyslog: /m,
				},
			);
			$add->( 'rotate', $rotator, rotate_dropin( $rotator, $config->{rotate} ), $check{$rotator}, undef );
		} ## end else [ if ( !defined($rotator) ) ]
	} ## end if ( exists( $config->{rotate} ) )

	foreach my $step (@steps) {
		$step->{kind} //= 'command';
	}
	System::InvAndConf::Steps::add_steps( $plan, @steps );

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. C<remote>, C<journald>, and
C<rotate> are each a group, so a failure stops only the rest of its own,
and a C<check> step failing puts the files of its group back.

    my $result = System::InvAndConf::Logging::Config->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 managed

Reads back what a drop-in was made from. Returns a hash ref of C<config>,
the config part from its C<# NAME: > line, and C<intact>, 1 if the
file is still what that config makes, else 0, or undef if the file is
not there or has no such line.

- part :: C<rsyslog>, C<syslog_ng>, C<syslogd>, C<journald>,
C<logrotate>, or C<newsyslog>.

- text :: The file's text.

- source :: For syslog-ng, the source it forwards, as from L</facts>.

    managed( 'journald', $text );    # { config => { SystemMaxUse => '2G' }, intact => 1 }

=cut

sub managed {
	my ( $part, $text, $source ) = @_;

	my $config_line_start = '# ' . System::InvAndConf::Util::tool_name() . ': ';
	return undef if !defined($text) || $text !~ /\A\Q$config_line_start\E(.*)\n/;
	my $config = eval { JSON->new->decode($1) };
	return undef if !defined($config);

	my $made;
	if ( $part eq 'journald' ) {
		$made = eval { journald_dropin($config) };
	} elsif ( $part eq 'logrotate' || $part eq 'newsyslog' ) {
		$made = eval { rotate_dropin( $part, $config ) };
	} else {
		$made = eval { remote_dropin( $part, $config, $source ) };
	}

	return { config => $config, intact => ( defined($made) && $made eq $text ) ? 1 : 0 };
} ## end sub managed

=head2 normalize

Gives a valid config with the defaults of each target filled in, as
written in the drop-ins and compared by drift. Booleans become 1 or 0,
but in C<journald> C<yes> or C<no>, and its other values strings, as
journald.conf has them.

    normalize( { remote => [ { host => 'log1' } ] } );
    # { remote => [ { host => 'log1', port => 514, protocol => 'udp', select => '*.*' } ] }

=cut

sub normalize {
	my ($config) = @_;

	my %normal;
	if ( exists( $config->{remote} ) ) {
		$normal{remote} = [];
		foreach my $target ( @{ $config->{remote} } ) {
			my $protocol = $target->{protocol} // 'udp';
			my %entry    = (
				host     => $target->{host},
				port     => ( $target->{port} // $PORTS{$protocol} ) + 0,
				protocol => $protocol,
				select   => $target->{select} // '*.*',
			);
			$entry{ca_file} = $target->{ca_file} if defined( $target->{ca_file} );
			push( @{ $normal{remote} }, \%entry );
		} ## end foreach my $target ( @{ $config->{remote} } )
	} ## end if ( exists( $config->{remote} ) )
	if ( exists( $config->{journald} ) ) {
		$normal{journald} = {};
		foreach my $name ( keys( %{ $config->{journald} } ) ) {
			my $value = $config->{journald}{$name};
			$normal{journald}{$name} = JSON::is_bool($value) ? ( $value ? 'yes' : 'no' ) : "$value";
		}
	}
	if ( exists( $config->{rotate} ) ) {
		$normal{rotate} = {};
		foreach my $path ( keys( %{ $config->{rotate} } ) ) {
			my $entry  = $config->{rotate}{$path};
			my %rotate = ( keep => $entry->{keep} + 0, compress => $entry->{compress} ? 1 : 0 );
			$rotate{missing_ok} = ( $entry->{missing_ok} // 1 ) ? 1 : 0;
			foreach my $key (qw(period max_size mode)) {
				$rotate{$key} = "$entry->{$key}" if defined( $entry->{$key} );
			}
			$normal{rotate}{$path} = \%rotate;
		}
	} ## end if ( exists( $config->{rotate} ) )

	return \%normal;
} ## end sub normalize

=head2 remote_dropin

Makes the text of the forwarding drop-in of a syslog daemon.

- daemon :: C<rsyslog>, C<syslog_ng>, or C<syslogd>.

- remote :: The targets, normalized, see L</normalize>.

- source :: For syslog-ng, the source to forward.

    remote_dropin( 'syslogd', [ { host => 'log1', port => 514, protocol => 'udp', select => '*.*' } ] );
    # "# dangernoodle: [...]\n# Managed by DangerNoodle, changes here are overwritten.\n*.*\t\@log1:514\n"

=cut

sub remote_dropin {
	my ( $daemon, $remote, $source ) = @_;

	my $text  = _header($remote);
	my $index = 0;
	foreach my $target ( @{$remote} ) {
		$index++;
		my ( $host, $port, $protocol, $select ) = @{$target}{qw(host port protocol select)};
		if ( $daemon eq 'syslogd' ) {
			$text .= $select . "\t@" . ( $host =~ /:/ ? '[' . $host . ']' : $host ) . ':' . $port . "\n";
		} elsif ( $daemon eq 'rsyslog' ) {
			my @params = (
				'type="omfwd"',
				'target="' . $host . '"',
				'port="' . $port . '"',
				'protocol="' . ( $protocol eq 'udp' ? 'udp' : 'tcp' ) . '"'
			);
			if ( $protocol eq 'tls' ) {
				push( @params,
					'StreamDriver="gtls"',
					'StreamDriverMode="1"',
					'StreamDriverAuthMode="x509/name"',
					'StreamDriverPermittedPeers="' . $host . '"',
					'StreamDriver.CAFile="' . $target->{ca_file} . '"' );
			}
			if ( $protocol ne 'udp' ) {
				push( @params, 'queue.type="LinkedList"', 'queue.size="10000"', 'action.resumeRetryCount="-1"' );
			}
			$text .= $select . ' action(' . join( ' ', @params ) . ")\n";
		} elsif ( $daemon eq 'syslog_ng' ) {
			die("syslog-ng needs a source\n") if !defined($source);
			my $name = System::InvAndConf::Util::tool_name() . '_' . $index;
			my $tls
				= $protocol eq 'tls' ? ' tls(ca-file("' . $target->{ca_file} . '") peer-verify(required-trusted))' : '';
			$text
				.= 'destination d_'
				. $name
				. ' { network("'
				. $host
				. '" port('
				. $port
				. ') transport("'
				. $protocol . '")'
				. $tls
				. "); };\n";
			my $filter     = syslog_ng_filter($select);
			my $filter_ref = '';
			if ( defined($filter) ) {
				$text .= 'filter f_' . $name . ' { ' . $filter . " };\n";
				$filter_ref = ' filter(f_' . $name . ');';
			}
			$text .= 'log { source(' . $source . ');' . $filter_ref . ' destination(d_' . $name . "); };\n";
		} else {
			die( 'unknown syslog daemon ' . $daemon . "\n" );
		}
	} ## end foreach my $target ( @{$remote} )

	return $text;
} ## end sub remote_dropin

=head2 syslog_ng_filter

Turns a syslog selector into a syslog-ng filter expression, or undef for
C<*.*>, which needs none. A level is that level and up, C<=level> only
that level, and C<none> leaves the facilities out.

    syslog_ng_filter('auth,authpriv.*;kern.=crit');
    # '(facility(auth,authpriv)) or (facility(kern) and level(crit))'

=cut

sub syslog_ng_filter {
	my ($select) = @_;

	my ( @wanted, @unwanted );
	foreach my $part ( split( /;/, $select ) ) {
		my ( $facilities, $level ) = split( /\./, $part, 2 );
		my @facility = $facilities eq '*' ? () : ( 'facility(' . $facilities . ')' );
		if ( $level eq 'none' ) {
			push( @unwanted, @facility );
			next;
		}
		my @level;
		if ( $level =~ /\A=(.+)\z/ ) {
			@level = ( 'level(' . $1 . ')' );
		} elsif ( $level ne '*' ) {
			@level = ( 'level(' . $level . '..emerg)' );
		}
		push( @wanted, @facility || @level ? '(' . join( ' and ', @facility, @level ) . ')' : '' );
	} ## end foreach my $part ( split( /;/, $select ) )
	my $all     = grep { $_ eq '' } @wanted;
	my @clauses = $all ? () : ( join( ' or ', @wanted ) );
	push( @clauses, map { 'not ' . $_ } @unwanted );
	return undef if !@clauses;

	return join( ' and ', @clauses );
} ## end sub syslog_ng_filter

=head2 journald_dropin

Makes the text of the journald drop-in from the normalized settings.

    journald_dropin( { SystemMaxUse => '2G' } );
    # "# dangernoodle: {...}\n# Managed by ...\n[Journal]\nSystemMaxUse=2G\n"

=cut

sub journald_dropin {
	my ($journald) = @_;

	my $text = _header($journald) . "[Journal]\n";
	$text .= $_ . '=' . $journald->{$_} . "\n" foreach sort( keys( %{$journald} ) );

	return $text;
}

=head2 rotate_dropin

Makes the text of the rotation drop-in from the normalized settings.

- rotator :: C<logrotate> or C<newsyslog>.

- rotate :: Paths to their settings.

newsyslog takes sizes in kilobytes, so C<max_size> is turned into those.

    rotate_dropin( 'newsyslog', { '/var/log/app.log' => { keep => 7, period => 'daily', compress => 1, missing_ok => 1 } } );
    # "...\n/var/log/app.log\t640\t7\t*\t\@T00\tX\n"

=cut

sub rotate_dropin {
	my ( $rotator, $rotate ) = @_;

	my $text = _header($rotate);
	foreach my $path ( sort( keys( %{$rotate} ) ) ) {
		my $entry = $rotate->{$path};
		if ( $rotator eq 'logrotate' ) {
			my @lines;
			push( @lines, $entry->{period} ) if defined( $entry->{period} );
			push( @lines, 'rotate ' . $entry->{keep} );
			if ( defined( $entry->{max_size} ) ) {
				# logrotate takes k or K, but only M and G, not m or g
				push( @lines, ( defined( $entry->{period} ) ? 'maxsize ' : 'size ' ) . uc( $entry->{max_size} ) );
			}
			push( @lines, 'compress' )  if $entry->{compress};
			push( @lines, 'missingok' ) if $entry->{missing_ok};
			push( @lines, 'notifempty' );
			$text .= $path . " {\n" . join( '', map { '    ' . $_ . "\n" } @lines ) . "}\n";
		} elsif ( $rotator eq 'newsyslog' ) {
			my $flags = '';
			$flags .= 'G' if $path =~ /[*?\[]/;
			$flags .= 'X' if $entry->{compress};
			$flags .= 'C' if !$entry->{missing_ok};
			$text  .= join( "\t",
				$path,
				$entry->{mode} // '640',
				$entry->{keep},
				defined( $entry->{max_size} ) ? size_kb( $entry->{max_size} )       : '*',
				defined( $entry->{period} )   ? $NEWSYSLOG_WHEN{ $entry->{period} } : '*',
				$flags eq ''                  ? '-'                                 : $flags ) . "\n";
		} else {
			die( 'unknown rotator ' . $rotator . "\n" );
		}
	} ## end foreach my $path ( sort( keys( %{$rotate} ) ) )

	return $text;
} ## end sub rotate_dropin

=head2 size_kb

Turns a size, bytes or with a C<k>, C<m>, or C<g> suffix, into whole
kilobytes, at least 1.

    size_kb('100M');    # 102400

=cut

sub size_kb {
	my ($size) = @_;

	my %multiplier = ( '' => 1 / 1024, k => 1, m => 1024, g => 1024 * 1024 );
	my ( $number, $suffix ) = $size =~ /\A([0-9]+)([kKmMgG]?)\z/;
	my $kb = int( $number * $multiplier{ lc($suffix) } + 0.999 );

	return $kb < 1 ? 1 : $kb;
}

# _check_target
#
# Checks one target of remote, for check_config.
#
# Args...
#   - target :: The target hash ref.
#   - seen :: Hash ref of the protocol://host:port already given, to 1.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_target( { host => 'log1', protocol => 'tls' }, {} );    # ( 'remote log1 uses TLS, so needs a ca_file' )
sub _check_target {
	my ( $target, $seen ) = @_;

	return ('a remote target is not a hash') if ref($target) ne 'HASH';
	my @errors;
	push( @errors,
		System::InvAndConf::Util::unknown_keys( $target, 'remote target', qw(host port protocol select ca_file) ) );
	my $host = $target->{host};
	if ( !defined($host) || ref($host) || $host !~ /\A(?:[A-Za-z0-9][A-Za-z0-9.\-]{0,252}|[0-9A-Fa-f:.]{2,45})\z/ ) {
		return ( @errors, 'remote host "' . ( $host // '' ) . '" is not a host name or IP' );
	}
	my $protocol = $target->{protocol} // 'udp';
	if ( ref($protocol) || !$PORTS{$protocol} ) {
		push( @errors, 'protocol of remote ' . $host . ' is not udp, tcp, or tls' );
		$protocol = 'udp';
	}
	my $port = $target->{port} // $PORTS{$protocol};
	if ( ref($port) || $port !~ /\A[0-9]{1,5}\z/ || $port < 1 || $port > 65535 ) {
		push( @errors, 'port of remote ' . $host . ' is not 1 to 65535' );
	} elsif ( $seen->{ $protocol . '://' . $host . ':' . $port }++ ) {
		push( @errors, 'remote ' . $protocol . '://' . $host . ':' . $port . ' is given more than once' );
	}
	push( @errors, _check_select( $host, $target->{select} // '*.*' ) );
	if ( defined( $target->{ca_file} ) ) {
		if ( ref( $target->{ca_file} ) || $target->{ca_file} !~ m{\A/[^\s"'\\]{1,1023}\z} ) {
			push( @errors, 'ca_file of remote ' . $host . ' is not an absolute path without whitespace or quotes' );
		} elsif ( $protocol ne 'tls' ) {
			push( @errors, 'ca_file of remote ' . $host . ' is only for TLS' );
		}
	} elsif ( $protocol eq 'tls' ) {
		push( @errors, 'remote ' . $host . ' uses TLS, so needs a ca_file' );
	}

	return @errors;
} ## end sub _check_target

# _check_select
#
# Checks a syslog selector, parts of facilities and a level joined by ;.
#
# Args...
#   - host :: The target's host, for the error.
#   - select :: The selector.
#
# Returns a list of what is wrong, empty if fine.
#
# Example...
#   _check_select( 'log1', 'auth.nope' );    # ( 'select of remote log1, "auth.nope", has an unknown level nope' )
sub _check_select {
	my ( $host, $select ) = @_;

	my $where = 'select of remote ' . $host;
	return ( $where . ' is not a string' ) if ref($select) || $select eq '' || length($select) > 512;
	my $wanted = 0;
	foreach my $part ( split( /;/, $select, -1 ) ) {
		my ( $facilities, $level ) = split( /\./, $part, 2 );
		return ( $where . ', "' . $select . '", is not FACILITY.LEVEL parts joined by ;' )
			if !defined($level) || $facilities eq '';
		foreach my $facility ( split( /,/, $facilities, -1 ) ) {
			return ( $where . ', "' . $select . '", has an unknown facility ' . $facility ) if !$FACILITIES{$facility};
		}
		( my $bare = $level ) =~ s/\A=//;
		return ( $where . ', "' . $select . '", has an unknown level ' . $level )
			if !$LEVELS{$bare} || ( $level =~ /\A=/ && $bare =~ /\A(?:none|\*)\z/ );
		$wanted++ if $level ne 'none';
	} ## end foreach my $part ( split( /;/, $select, -1 ) )
	return ( $where . ', "' . $select . '", selects nothing' ) if !$wanted;

	return ();
} ## end sub _check_select

# _check_rotate
#
# Checks one path of rotate, for check_config.
#
# Args...
#   - path :: The path or glob.
#   - entry :: Its settings hash ref.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_rotate( '/var/log/app.log', { keep => 0 } );    # ( 'keep of rotate /var/log/app.log is not 1 to 1000', ... )
sub _check_rotate {
	my ( $path, $entry ) = @_;

	return ( 'rotate path "' . $path . '" is not an absolute path without whitespace, quotes, #, {, or }' )
		if $path !~ m{\A/[^\s"'\\#{}]{1,1023}\z} || $path =~ m{(?:\A|/)\.\.(?:/|\z)};
	return ( 'rotate ' . $path . ' is not a hash' ) if ref($entry) ne 'HASH';
	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$entry,
			'rotate ' . $path,
			qw(keep period max_size compress mode missing_ok)
		)
	);
	my $keep = $entry->{keep};
	if ( !defined($keep) || ref($keep) || $keep !~ /\A[0-9]{1,4}\z/ || $keep < 1 || $keep > 1000 ) {
		push( @errors, 'keep of rotate ' . $path . ' is not 1 to 1000' );
	}
	if ( defined( $entry->{period} ) && ( ref( $entry->{period} ) || !$NEWSYSLOG_WHEN{ $entry->{period} } ) ) {
		push( @errors, 'period of rotate ' . $path . ' is not hourly, daily, weekly, or monthly' );
	}
	if ( defined( $entry->{max_size} )
		&& ( ref( $entry->{max_size} ) || $entry->{max_size} !~ /\A[0-9]{1,12}[kKmMgG]?\z/ ) )
	{
		push( @errors, 'max_size of rotate ' . $path . ' is not a size such as 100M' );
	}
	if ( !defined( $entry->{period} ) && !defined( $entry->{max_size} ) ) {
		push( @errors, 'rotate ' . $path . ' needs a period or max_size' );
	}
	if ( defined( $entry->{mode} ) && ( ref( $entry->{mode} ) || $entry->{mode} !~ /\A0?[0-7]{3}\z/ ) ) {
		push( @errors, 'mode of rotate ' . $path . ' is not an octal mode such as 640' );
	}
	foreach my $flag (qw(compress missing_ok)) {
		next if System::InvAndConf::Util::is_flag( $entry->{$flag} );
		push( @errors, $flag . ' of rotate ' . $path . ' is not true or false' );
	}

	return @errors;
} ## end sub _check_rotate

# _header
#
# Makes the first lines of a drop-in, the config it is made from as JSON
# and a line saying it is managed.
#
# Args...
#   - config :: The normalized config part.
#
# Returns the text.
#
# Example...
#   _header( { SystemMaxUse => '2G' } );
#   # "# dangernoodle: {\"SystemMaxUse\":\"2G\"}\n# Managed by DangerNoodle, changes here are overwritten.\n"
sub _header {
	my ($config) = @_;

	return
		  '# '
		. System::InvAndConf::Util::tool_name() . ': '
		. JSON->new->canonical(1)->encode($config) . "\n"
		. System::InvAndConf::Util::managed_header('#') . "\n";
}

# _path
#
# Gives the drop-in or main config of a part, from %DROPINS, with the tool
# name filled in, or %MAIN_CONFIGS, those of Linux for any OS but FreeBSD.
#
# Args...
#   - part :: As for managed.
#   - which :: 'dropin' or 'main'.
#   - os :: The OS, lower case.
#
# Returns the path, or undef for a part with none.
#
# Example...
#   _path( 'syslog_ng', 'main', 'freebsd' );    # '/usr/local/etc/syslog-ng.conf'
sub _path {
	my ( $part, $which, $os ) = @_;

	my $os_key = $os eq 'freebsd' ? 'freebsd' : 'linux';
	return $MAIN_CONFIGS{$os_key}{$part} if $which eq 'main';
	return undef                         if !defined( $DROPINS{$os_key}{$part} );

	return sprintf( $DROPINS{$os_key}{$part}, System::InvAndConf::Util::tool_name() );
}

# _dropin_dir
#
# Gives the dir a part's drop-in is in.
#
# Args...
#   - part :: As for managed.
#   - os :: The OS, lower case.
#
# Returns the dir.
#
# Example...
#   _dropin_dir( 'rsyslog', 'linux' );    # '/etc/rsyslog.d'
sub _dropin_dir {
	my ( $part, $os ) = @_;

	( my $dir = _path( $part, 'dropin', $os ) ) =~ s{/[^/]+\z}{};

	return $dir;
}

# _reads_dropin
#
# Says if a daemon's or rotator's main config reads its drop-in dir, by
# an include naming the dir.
#
# Args...
#   - part :: As for managed.
#   - facts :: The facts, for main and os.
#
# Returns 1 or 0.
#
# Example...
#   _reads_dropin( 'rsyslog', { os => 'linux', main => { rsyslog => "\$IncludeConfig /etc/rsyslog.d/*.conf\n" } } );    # 1
sub _reads_dropin {
	my ( $part, $facts ) = @_;

	my $main = $facts->{main}{$part} // '';
	my $dir  = _dropin_dir( $part, $facts->{os} );
	foreach my $line ( split( /\n/, $main ) ) {
		next     if $line =~ /\A\s*#/;
		return 1 if $line =~ /(?:IncludeConfig|include|\@include|<include>)\b.*\Q$dir\E/i;
	}

	return 0;
} ## end sub _reads_dropin

# _restart
#
# Gives the command restarting a daemon.
#
# Args...
#   - facts :: The facts, for os and init.
#   - part :: 'rsyslog', 'syslog_ng', 'syslogd', or 'journald'.
#
# Returns the command as an array ref.
#
# Example...
#   _restart( { os => 'freebsd', init => 'rc' }, 'syslogd' );    # [ 'service', 'syslogd', 'restart' ]
sub _restart {
	my ( $facts, $part ) = @_;

	my $os      = $facts->{os} eq 'freebsd' ? 'freebsd' : 'linux';
	my $service = $SERVICES{$os}{$part} // $part;
	return [ 'service',    $service, 'restart' ] if $facts->{init} eq 'rc';
	return [ 'rc-service', $service, 'restart' ] if $facts->{init} eq 'openrc';
	return [ '/etc/init.d/' . $service, 'restart' ] if $facts->{init} eq 'procd';

	return [ 'systemctl', 'restart', $service ];
} ## end sub _restart

1;
