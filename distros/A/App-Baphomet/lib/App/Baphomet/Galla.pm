package App::Baphomet::Galla;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Ref::Util qw( is_plain_arrayref is_plain_hashref );
use base 'Error::Helper';
use POE                                      qw( Wheel::ExtendedFollowTail );
use POE::Wheel::Run::DaemonHelper 0.2.0      ();
use POE::Component::Server::JSONUnix         ();
use POE::Component::Server::JSONUnix::Client ();
use File::Spec                               ();
use List::Util                               qw( max min sum0 uniqstr );
use Path::Tiny                               qw( path );
use Text::CSV_XS                             ();
use JSON::MaybeXS                            qw( encode_json decode_json );
use Encode                                   ();
use Fcntl                                    qw( :flock );
use POSIX                                    qw( strftime );
use Socket                                   qw( AF_INET AF_INET6 inet_pton );
use Sys::Hostname                            ();
use Ereshkigal::Client                       ();
use Ereshkigal::IP                           qw( normalize_ip normalize_cidr );
use Log::Gate::IP                            qw( compile_networks ip_in_networks ip_network ip_family ip_unmapped );
use App::Baphomet::Config
	qw( load_config check_kur_def kur_split resolve_settings resolve_country_codes resolve_asn_lists resolve_namtar_lists resolve_active_time resolve_rule_config check_rule_config_names read_digest_key watcher_rules watcher_logs watcher_journal watcher_is_journal watcher_join );
use Log::Parser               ();
use Log::Gate::Primitives     ();
use App::Baphomet::Rules      ();
use Log::Gate::Marks          ();
use Log::Gate::Tracks         ();
use Log::Gate                 ();
use Log::Gate::dnsbl          ();
use App::Baphomet::Namtar     ();
use App::Baphomet::ClayTablet ();
use Log::Drek 'log_drek', { ident => 'baphomet' };

=head1 NAME

App::Baphomet::Galla - Log watching worker for Baphomet.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# the CSV writer and reader for the ledger and every CSV tablet... the
# counters, subnet, pending, positions, and cursors. quotes a field only when
# it holds a comma or a quote, so a row with neither is the same plain form
# the tablets and the ledger have always held. no eol is set, as a tablet is
# handed to its backend as a list of bare lines, so the ledger write adds its
# own newline. all of them are read line-wise, so a newline is stripped from a
# field before it is written rather than quoted. a field is left the bytes it
# is, as everything it is compared with is bytes... decoded, a log with a name
# that is not ASCII would not be found under it
my $csv = Text::CSV_XS->new(
	{
		'binary'       => 1,
		'decode_utf8'  => 0,
		'quote_space'  => 0,
		'quote_binary' => 0,
	}
);

=head1 SYNOPSIS

    use App::Baphomet::Galla;

    my $galla = App::Baphomet::Galla->new(
                    'config' => '/usr/local/etc/baphomet/config.toml',
                    'name'   => 'sshd',
                );

    $galla->start_server;

Each galla handles a single kur from the config... it follows the log of
each watcher of that kur, parses the lines, checks them against the rules,
counts matches per IP, and once a IP racks up max_score matches within
find_time seconds, banishes it to Kur via the Ereshkigal manager socket.

Normally spawned and supervised by C<baphomet>, but usable standalone via
the C<galla> bin.

=head1 METHODS

=head2 new

Initiates the object. All errors are considered fatal, meaning if new fails
it will die.

    - config :: Path to the TOML config file. See L<App::Baphomet::Config>
          for the format.
        Default :: /usr/local/etc/baphomet/config.toml

    - name :: The name of the kur under the config this galla is for.
        Default :: undef

All rules referenced by the watchers are loaded, compiled, and their
embedded tests ran, with a failure of any of that being fatal.

=cut

sub new {
	my ( $blank, %opts ) = @_;

	my $self = {
		perror        => undef,
		error         => undef,
		errorLine     => undef,
		errorFilename => undef,
		errorString   => "",
		errorExtra    => {
			# the installed Error::Helper reads all_fatal where its POD says
			# all_errors_fatal... both are set so the contract holds either way
			all_errors_fatal => 1,
			all_fatal        => 1,
			flags            => {
				1 => 'configLoadFailed',
				2 => 'noSuchKur',
				3 => 'invalidKurDef',
				4 => 'NErunBaseDir',
				5 => 'nonRWrunBaseDir',
				6 => 'rulesLoadFailed',
				7 => 'tabletStoreError',
			},
			fatal_flags      => {},
			perror_not_fatal => 0,
		},
		config                   => '/usr/local/etc/baphomet/config.toml',
		name                     => undef,
		settings                 => undef,
		watchers                 => {},
		rules                    => undef,
		counters                 => {},
		rule_counters            => {},
		shadow_counters          => {},
		shadow_rule_counters     => {},
		distinct_counters        => {},
		shadow_distinct_counters => {},
		subnet_counters          => { v4 => {}, v6 => {} },
		shadow_subnet_counters   => { v4 => {}, v6 => {} },
		marks                    => {},
		mark_sync                => 0,
		mark_stream_id           => undef,
		# tracked records... per track name a hash of keys, each a record of
		# accumulated fields. local to this galla by design and never fleet
		# synced, a record republished per stage line on a busy MX being a
		# different order of traffic than a scalar brand
		tracked           => {},
		namtar_files      => {},
		pending_bans      => {},
		pending_cidr_bans => {},
		kur_client        => undef,
		inflight_bans     => {},
		dns_async         => 0,
		dns_client        => undef,
		dns_bg            => undef,
		tail_to_watcher   => {},
		started           => undef,
		stopping          => 0,
		server            => undef,
		stats             => {
			lines            => 0,
			unparsed         => 0,
			matched          => 0,
			ignored          => 0,
			joined           => 0,
			bans             => 0,
			ban_errors       => 0,
			recidivists      => 0,
			sightings        => 0,
			demoted          => 0,
			alerts           => 0,
			subnet_bans      => 0,
			subnet_alerts    => 0,
			hostname_dropped => 0,
			dns_failures     => 0,
			rdns_failures    => 0,
			dnsbl_failures   => 0,
			forgiven         => 0,
			per_watcher      => {},
			per_rule         => {},
		},
	};
	bless( $self, ref($blank) || $blank );

	if ( defined( $opts{config} ) ) {
		$self->{config} = $opts{config};
	}
	$self->{name} = $opts{name};

	my $config;
	try {
		$config = load_config( $self->{config} );
	} catch ($caught) {
		$self->{perror}      = 1;
		$self->{error}       = 1;
		$self->{errorString} = $caught;
		$self->warn;
	}
	$self->{run_base_dir}      = $config->{run_base_dir};
	$self->{tablet_base_dir}   = $config->{tablet_base_dir};
	$self->{ledger_keep}       = $config->{ledger_keep};
	$self->{ereshkigal_socket} = $config->{ereshkigal_socket};
	$self->{recidive}          = $config->{recidive};
	$self->{timeout}           = $config->{timeout};
	$self->{checkpoint}        = $config->{checkpoint};
	$self->{rescan_start}      = $config->{rescan_start};
	$self->{journalctl_bin}    = $config->{journalctl_bin};
	$self->{eve_log}           = $config->{eve_log};
	$self->{eve_enable}        = $config->{eve_enable};
	$self->_open_geoip( 'geoip',      $config->{geoip_db} );
	$self->_open_geoip( 'geoip_asn',  $config->{geoip_asn_db} );
	$self->_open_geoip( 'geoip_city', $config->{geoip_city_db} );

	# the key a digest gate hashes under... one that will not read leaves
	# none, and a rule with a digest gate then will not bind, as hashing
	# under no key would be no hashing at all
	$self->{digest_key} = undef;
	if ( defined( $config->{digest_key} ) ) {
		try {
			$self->{digest_key} = read_digest_key( $config->{digest_key} );
		} catch ($caught) {
			$self->{perror}      = 1;
			$self->{error}       = 1;
			$self->{errorString} = $caught;
			$self->warn;
		}
	} ## end if ( defined( $config->{digest_key} ) )
	$self->{enable_dns}       = $config->{enable_dns};
	$self->{usedns_timeout}   = $config->{usedns_timeout};
	$self->{usedns_max_addrs} = $config->{usedns_max_addrs};
	$self->{banished_history} = $config->{banished_history};
	$self->{dns_cache}        = {};
	$self->{dns_resolve}      = undef;

	if ( $self->{enable_dns} ) {
		$self->_open_dns;
	}
	$self->{enable_rdns}    = $config->{enable_rdns};
	$self->{rdns_timeout}   = $config->{rdns_timeout};
	$self->{enable_dnsbl}   = $config->{enable_dnsbl};
	$self->{rdns_cache}     = {};
	$self->{country_cache}  = {};
	$self->{asn_cache}      = {};
	$self->{location_cache} = {};
	# the lines some banning rule named a offender on, by watcher and then by
	# the start of the ten seconds they landed in, and how far back the
	# pressure gates bound below read it... zero, and nothing metered, with
	# none of them
	$self->{pressure_meter}     = {};
	$self->{pressure_window}    = 0;
	$self->{account_cache}      = {};
	$self->{group_cache}        = {};
	$self->{dns_reverse}        = undef;
	$self->{dns_forward}        = undef;
	$self->{dns_listed}         = undef;
	$self->{hostname}           = Sys::Hostname::hostname();
	$self->{last_checkpoint}    = 0;
	$self->{positions}          = {};
	$self->{join_buffers}       = {};
	$self->{line_seqs}          = {};
	$self->{journal_cursors}    = {};

	if ( !defined( $self->{name} ) || !defined( $config->{kur}{ $self->{name} } ) ) {
		$self->{perror} = 1;
		$self->{error}  = 2;
		$self->{errorString}
			= 'No kur named "' . ( $self->{name} // 'undef' ) . '" under the config "' . $self->{config} . '"';
		$self->warn;
	}

	my $def = $config->{kur}{ $self->{name} };
	try {
		check_kur_def( $self->{name}, $def );
	} catch ($caught) {
		$self->{perror}      = 1;
		$self->{error}       = 3;
		$self->{errorString} = $caught;
		$self->warn;
	}

	my ( $kur_settings, $watchers ) = kur_split($def);
	$self->{settings} = $kur_settings;

	# the kur's ignore_ips extend the global ones
	my @ignore_entries = (
		@{ $config->{ignore_ips} },
		is_plain_arrayref( $kur_settings->{ignore_ips} ) ? @{ $kur_settings->{ignore_ips} } : ()
	);
	$self->{ignore_ips} = compile_networks( \@ignore_entries, 'ignore_ips' );

	# internal marks your own hosts, for ban_not_internal rules that banish
	# the other end of a flow... it defaults to the ignore list at each
	# level, so what you ignore is treated as yours
	my @internal_entries = defined( $config->{internal} ) ? @{ $config->{internal} } : @{ $config->{ignore_ips} };
	if ( defined( $kur_settings->{internal} ) ) {
		push( @internal_entries, @{ $kur_settings->{internal} } );
	} elsif ( is_plain_arrayref( $kur_settings->{ignore_ips} ) ) {
		push( @internal_entries, @{ $kur_settings->{ignore_ips} } );
	}
	$self->{internal} = compile_networks( \@internal_entries, 'internal' );

	foreach my $dir ( $self->{run_base_dir}, $self->{run_base_dir} . '/galla' ) {
		# makes any missing parents too, and is a no-op for a existing dir... a
		# failure surfaces via the checks below
		eval { path($dir)->mkpath; };
		if ( !-d $dir ) {
			$self->{perror}      = 1;
			$self->{error}       = 4;
			$self->{errorString} = 'run dir,"' . $dir . '", does not exist or is not a directory';
			$self->warn;
		}
		if ( !-r $dir || !-w $dir ) {
			$self->{perror}      = 1;
			$self->{error}       = 5;
			$self->{errorString} = 'run dir,"' . $dir . '", is either not writable or readable by the current user';
			$self->warn;
		}
	} ## end foreach my $dir ( $self->{run_base_dir}, $self->...)

	# the state tablets go through a pluggable backend under the global
	# ClayTablet config... the file backend, the default, is the current
	# on-disk system and defaults its base dir to tablet_base_dir. an
	# unusable backend or store is a fatal startup error, like a bad run dir
	try {
		$self->{tablet} = App::Baphomet::ClayTablet->new(
			'config'          => $config->{ClayTablet},
			'name'            => $self->{name},
			'tablet_base_dir' => $self->{tablet_base_dir},
		);
	} catch ($caught) {
		$self->{perror}      = 1;
		$self->{error}       = 7;
		$self->{errorString} = $caught;
		$self->warn;
	}
	# only a backend that stood up has a store to verify
	if ( defined( $self->{tablet} ) ) {
		my $tablet_error = $self->{tablet}->verify;
		if ( defined($tablet_error) ) {
			$self->{perror}      = 1;
			$self->{error}       = 7;
			$self->{errorString} = $tablet_error;
			$self->warn;
		}
		# whether the store carries a fleet mark sync bus... the galla then
		# publishes brands to it and drains the fleet's into its own marks
		$self->{mark_sync} = $self->{tablet}->mark_sync;
	} ## end if ( defined( $self->{tablet} ) )

	# make the EVE log's dir when enabled, so a first write does not fail
	# just for a missing dir... a unwritable one is only logged, as
	# telemetry should never take the galla down
	if ( $self->{eve_enable} ) {
		$self->_ensure_eve_dir;
	}

	# point the primitive fragment library at the tablet dir cache before
	# any rule compiles... just names the dir, resolving nothing, so a
	# offender-tokens-only deployment pays nothing. the first rule to use a
	# fragment resolves Log-Munger's base once and caches it there, and a
	# restart or a sibling galla reads the cache instead of re-parsing
	Log::Gate::Primitives::configure( 'cache_dir' => $self->{tablet_base_dir} );

	try {
		$self->{rules}
			= App::Baphomet::Rules->new( 'rules_dir' => $config->{rules_dir}, 'groups_dir' => $config->{groups_dir} );
	} catch ($caught) {
		$self->{perror}      = 1;
		$self->{error}       = 6;
		$self->{errorString} = $caught;
		$self->warn;
	}

	# what the gates are judged over that is the same for every watcher... the
	# mark store and the resolver are handed over when a gate is asked and not
	# now, so a gate judges over what the galla has at the time, the resolver
	# only standing up once every rule is bound, and the blocklist asker is the
	# same. the two locators answer undef for a address their database can not
	# place, and for any address with no database up, on which a country or
	# asn gate fails closed
	my %gate_services = (
		'marks'         => sub { return $self->{marks}; },
		'locator'       => sub { return $self->_country_of( $_[0] ); },
		'asn_locator'   => sub { return $self->_asn_of( $_[0] ); },
		'city_locator'  => sub { return $self->_location_of( $_[0] ); },
		'forgive'       => sub { return $self->_forgive(@_); },
		'notice'        => sub { log_drek( 'notice', $_[0], undef, 'galla-' . $self->{name} ); return; },
		'resolver'      => sub { return $self->_rdns_resolver; },
		'dnsbl'         => sub { return $self->_dnsbl_asker; },
		'accounts'      => sub { return $self->_account_of( $_[0] ); },
		'groups'        => sub { return $self->_group_of( $_[0] ); },
		'account_names' => sub { return $self->_account_names; },
		'digest_key'    => $self->{digest_key},
		# how many bans of a address the banishments brand remembers, which
		# no banished gate's times may ask more than
		'banished_history' => $self->{banished_history},
		'rules_hit'     => sub { return $self->_rules_hit(@_); },
		'score_of'      => sub { return $self->_address_score(@_); },
		# undef for a galla not started as a server, as one a test drives
		'uptime'       => sub { return defined( $self->{started} ) ? time - $self->{started} : undef; },
		'namtar_files' => $self->{namtar_files},
		# ip_in_networks is a plain set membership test... over the internal set it
		# says a address is one of ours, and over ignore_ips that it is never
		# to be branded
		'internal'  => sub { return ip_in_networks( $self->{internal},    $_[0] ); },
		'brandable' => sub { return !ip_in_networks( $self->{ignore_ips}, $_[0] ); },
		# each brand set or lifted is gossiped to the fleet when there is a bus
		'on_set' => sub {
			my ( $name, $key, $value, $expires, $set ) = @_;
			if ( $self->{mark_sync} ) {
				$self->{tablet}->mark_publish( 'set', $name, $key, $value, $expires, $set );
			}
			return;
		},
		'on_unset' => sub {
			my ( $name, $key ) = @_;
			if ( $self->{mark_sync} ) {
				$self->{tablet}->mark_publish( 'unset', $name, $key, undef, undef );
			}
			return;
		},
	);

	# what the gates bound below need of the galla, for the startup checks, and
	# every list file they read, each loaded once all of the watchers are bound
	my %gate_needs;
	my %namtar_slots;
	# and the rules each watcher lists, for the check of what rule_config names
	my %listed;

	foreach my $watcher_name ( sort( keys( %{$watchers} ) ) ) {
		my $watcher = $watchers->{$watcher_name};

		my $is_journal = watcher_is_journal($watcher);
		my $parser     = $watcher->{parser} // ( $is_journal ? 'journal' : 'syslog' );

		# expand any %group% entries in the rule list into their member rules
		# ahead of loading, deduped and in order... a unresolvable group or a
		# bad member dies loudly here, the same as a bad rule does below
		my @rule_names;
		try {
			@rule_names = $self->{rules}->expand_rules( watcher_rules($watcher) );
			$listed{$watcher_name} = \@rule_names;
		} catch ($caught) {
			$self->{perror}      = 1;
			$self->{error}       = 6;
			$self->{errorString} = 'Failed to expand the rules for the watcher "' . $watcher_name . '"... ' . $caught;
			$self->warn;
		}

		# what each rule below is bound against, all of it layered for this
		# watcher... what its gates are judged over, the services joined by the
		# lists the country, asn, namtar_list, and active_time gates name from,
		# the operator's per-rule config table, and the settings
		my %gate_context = (
			%gate_services,
			'country_codes' => resolve_country_codes( $config, $kur_settings, $watcher ),
			'asn_lists'     => resolve_asn_lists( $config, $kur_settings, $watcher ),
			# what a pressure gate reads, of this watcher or of the galla as
			# the gate asks
			'pressure'     => sub { return $self->_pressure_of( $watcher_name, @_ ); },
			'namtar_lists' => resolve_namtar_lists( $config, $kur_settings, $watcher ),
			'active_time'  => resolve_active_time( $config, $kur_settings, $watcher ),
		);
		my $rule_config
			= resolve_rule_config( $kur_settings, $watcher, sub { return $self->{rules}->group_members( $_[0] ); } );
		my $settings = resolve_settings( $config, $kur_settings, $watcher );

		# one binding per rule, in the config's order... what the rule means on
		# this watcher. rule objects are shared across watchers while everything
		# above layers per watcher, so what is resolved against it lives on the
		# binding and not on the rule. none of it changes once the galla is up,
		# so it is resolved here, once, and not again on every match. each is a
		# hash of...
		#
		#    - name :: The rule's name, type and all.
		#    - rule :: The compiled rule object.
		#    - watcher :: The watcher's name.
		#    - gates :: Hash ref of the rule's gates, bound for this watcher...
		#          line and offense, each a array ref of the gates of that
		#          phase, and early and last_always, as
		#          Log::Gate::bind_rule_gates returns it.
		#    - eve_only :: 1 if the rule only observes on this watcher, 0 if not.
		#    - max_score :: The score a subject has to reach to be banished.
		#    - find_time :: The seconds its hits have to land within to count.
		#    - ban_time :: The seconds a ban lasts, undef for the kur's default.
		#    - weight :: What one hit adds to the score.
		#    - own_bucket :: True if the rule counts in a bucket of its own
		#          and not the one the rest of the galla's rules share.
		#    - weighs :: 1 if the rule's weigh gates may multiply the weight, which
		#          is where its own weight would be honored, 0 if not.
		#    - eve :: A hash of what every EVE event of the pair says of the rule.
		my @bindings;
		foreach my $rule_name (@rule_names) {
			my $rule;
			try {
				$rule = $self->{rules}->load($rule_name);
			} catch ($caught) {
				$self->{perror} = 1;
				$self->{error}  = 6;
				$self->{errorString}
					= 'Failed to load the rule "'
					. $rule_name
					. '" for the watcher "'
					. $watcher_name . '"... '
					. $caught;
				$self->warn;
			} ## end catch ($caught)

			# check_kur_def already vetted the type/parser pairing of the
			# explicit rules, but a rule pulled in through a %group% never
			# passed under its eye... so a group member of a type this
			# watcher's parser can not feed is caught here, loudly, rather
			# than silently matching nothing
			my ($rule_type) = split( /\//, $rule_name );
			if ( !App::Baphomet::Rules::type_accepts_parser( $rule_type, $parser ) ) {
				$self->{perror} = 1;
				$self->{error}  = 6;
				$self->{errorString}
					= 'The rule "'
					. $rule_name
					. '" of the watcher "'
					. $watcher_name
					. '" is of the type "'
					. $rule_type
					. '", whose lines the parser "'
					. $parser
					. '" does not produce';
				$self->warn;
			} ## end if ( !App::Baphomet::Rules::type_accepts_parser...)

			# the rule's gates, bound over this watcher's context and sorted by
			# phase, the order the rule wrote them in kept within each... the
			# ones of the line phase, which a line goes down to be a offense,
			# and the ones of the offense phase, which each offense it made
			# then goes down. the first to turn a line away or veto a offense
			# ends the walk, sparing the GeoIP and DNS lookups of the gates
			# after it. a list or window the watcher does not define is fatal,
			# like a bad rule
			my $gates;
			try {
				$gates = Log::Gate::bind_rule_gates( $rule->rule_gates, \%gate_context,
					'The rule "' . $rule_name . '" of the watcher "' . $watcher_name . '"' );
			} catch ($caught) {
				$self->{perror}      = 1;
				$self->{error}       = 6;
				$self->{errorString} = $caught;
				$self->warn;
			}

			# what the gates need of the galla for the startup checks to act on,
			# and the list files read by the ones that read any, for loading
			foreach my $gate ( @{ $gates->{line} }, @{ $gates->{offense} } ) {
				foreach my $need ( $gate->needs ) {
					$gate_needs{$need} = 1;
				}
				foreach my $slot ( $gate->can('list_slots') ? $gate->list_slots : () ) {
					$namtar_slots{ $slot->{key} } = $slot;
				}
				# the meter is kept as far back as the pressure gate that
				# reads furthest does
				# a gate with a baseline reads that far back again
				if ( $gate->{type} eq 'pressure' ) {
					my $read_back = $gate->{seconds} + ( $gate->{baseline} // 0 );
					if ( $read_back > $self->{pressure_window} ) {
						$self->{pressure_window} = $read_back;
					}
				}
			} ## end foreach my $gate ( @{ $gates->{line} }, @{ $gates...})

			# the operator's per-rule config table for this rule, if any... it
			# beats both the rule file's own numbers and, for the presentation
			# knobs, the watcher-resolved defaults
			my $rule_cfg = $rule_config->{$rule_name} // {};

			# observe mode... the config's eve_only for the rule wins, then the
			# rule's own, then the watcher-resolved one, so a deployment can be
			# set observe at any level and a trusted rule opt back in either in
			# its file or from the config
			my $eve_only = $rule_cfg->{eve_only} // $rule->eve_only // $settings->{eve_only};

			# how a hit of the rule is counted. when the watcher allows it, the
			# rule's own thresholds and weight speak over the watcher's... without
			# the consent every weight is 1, so a shipped rule can not reshape the
			# tuning. the per-rule config table lays over the top of that, beating
			# the rule file's numbers and honored regardless of the consent... it
			# is the operator's own hand, not a shipped default
			my $allow     = $settings->{allow_per_rule_thresholds};
			my %overrides = $allow ? %{ $rule->thresholds } : ();
			foreach my $threshold ( 'max_score', 'find_time', 'ban_time' ) {
				if ( defined( $rule_cfg->{$threshold} ) ) {
					$overrides{$threshold} = $rule_cfg->{$threshold};
				}
			}
			my $weight = 1;
			if ( defined( $rule_cfg->{weight} ) ) {
				$weight = $rule_cfg->{weight} + 0;
			} elsif ($allow) {
				$weight = $rule->weight;
			}

			# a weigh gate is a weight the rule says for itself, so it speaks
			# where the rule's own weight does
			my $weighs = ( $allow || defined( $rule_cfg->{weight} ) ) ? 1 : 0;

			# a rule overriding how counting works gets a bucket of its own, so
			# its window does not cross-contaminate the shared one, while a
			# ban_time-only override counts in the shared bucket and only bans
			# differently. the bucket is keyed by rule name across the galla, so a
			# config max_score or find_time on a rule shared by two watchers of
			# one kur shares the one bucket
			my $own_bucket = defined( $overrides{max_score} ) || defined( $overrides{find_time} );

			# what every EVE event of the pair says of the rule. gid, sid, and rev
			# are the Suricata alert.gid/signature_id/rev analogues and always
			# integers... gid 0 shipped / 1 override, sid the rule name's hash, rev
			# the def's or 0 when unversioned. the effective severity is the
			# config's for the rule, then the rule's own, then the watcher-resolved
			# default_severity. category is Suricata's alert.category, the
			# classtype put into prose, so a reader never meets the slug and the
			# field lines up with a Suricata event of the same class
			my %eve = (
				'msg'        => $rule->msg,
				'gid'        => $rule->gid,
				'sid'        => $rule->sid,
				'rev'        => $rule->rev // 0,
				'rule'       => $rule->info,
				'severity'   => $rule_cfg->{severity} // $rule->severity // $settings->{default_severity},
				'category'   => $rule->category,
				'references' => $rule->references,
				'attack'     => $rule->attack,
			);
			# the first five are always emitted, the rest only when set
			foreach my $when_set ( 'severity', 'category', 'references', 'attack' ) {
				if ( !defined( $eve{$when_set} ) ) {
					delete( $eve{$when_set} );
				}
			}

			# max_score is made a number as the events render it as the threshold,
			# and one quoted in a rule file or the config would render as a string
			push(
				@bindings,
				{
					'name'       => $rule_name,
					'rule'       => $rule,
					'watcher'    => $watcher_name,
					'gates'      => $gates,
					'eve_only'   => $eve_only,
					'max_score'  => ( $overrides{max_score} // $settings->{max_score} ) + 0,
					'find_time'  => $overrides{find_time} // $settings->{find_time},
					'ban_time'   => $overrides{ban_time}  // $settings->{ban_time},
					'weight'     => $weight,
					'own_bucket' => $own_bucket,
					'weighs'     => $weighs,
					'eve'        => \%eve,
				}
			);
		} ## end foreach my $rule_name (@rule_names)

		# the joiner, compiled... check_kur_def already vetted it, so a die
		# here is the same config error it already flagged
		my $join_compiled;
		try {
			$join_compiled = watcher_join($watcher);
		} catch ($caught) {
			$self->{perror}      = 1;
			$self->{error}       = 3;
			$self->{errorString} = $caught;
			$self->warn;
		}

		$self->{watchers}{$watcher_name} = {
			'is_journal'      => $is_journal,
			'log_spec'        => $is_journal ? []                            : [ watcher_logs($watcher) ],
			'journal_matches' => $is_journal ? [ watcher_journal($watcher) ] : [],
			'parser'          => $parser,
			'join'            => $join_compiled,
			'bindings'        => \@bindings,
			# the prefilter... which field of a record picks the rules worth
			# offering it to, and the lazily filled index of that field's
			# values to the bindings. see _index_field and _rule_candidates
			'index_field' => _index_field( \@bindings ),
			'rule_index'  => {},
			'settings'    => $settings,
			# usedns, what settles a offense's hostnames the way this watcher
			# has it... a ban_var value that is not a IP is a hostname the
			# daemon logged, hostile input. under no it is dropped, under
			# resolve_seen it becomes one subject per address it resolves to,
			# each still naming the var and the name it came from, and under
			# resolve_ban it counts by name, resolving at the threshold over
			# in _ban_ip
			'usedns_subjects' => sub { return $self->_usedns_subjects( $watcher_name, $_[0] ); },
			'tail'            => undef,
			'journal_helper'  => undef,
		};
	} ## end foreach my $watcher_name ( sort( keys( %{$watchers...})))

	try {
		check_rule_config_names( $self->{name}, $kur_settings, $watchers, \%listed );
	} catch ($caught) {
		$self->{perror}      = 1;
		$self->{error}       = 6;
		$self->{errorString} = $caught;
		$self->warn;
	}

	# how far back a hit in each bucket still counts... the longest find_time
	# of what counts in it, so what is read of a bucket is what a next hit in it
	# would be added to. a rule bucket nothing counts in any more, one restored
	# from before a config change, goes by the longest of all
	my @counting       = map { @{ $_->{bindings} } } values( %{ $self->{watchers} } );
	my $longest_window = max( map { $_->{find_time} } @counting ) // 0;
	$self->{longest_window} = $longest_window;
	$self->{shared_window}  = max( map { $_->{find_time} } grep { !$_->{own_bucket} } @counting ) // $longest_window;
	$self->{rule_windows}   = {};
	foreach my $binding ( grep { $_->{own_bucket} } @counting ) {
		$self->{rule_windows}{ $binding->{name} }
			= max( $binding->{find_time}, $self->{rule_windows}{ $binding->{name} } // 0 );
	}
	$self->{subnet_window}
		= max( map { $_->{settings}{subnet_find_time} // $_->{settings}{find_time} } values( %{ $self->{watchers} } ) )
		// 0;
	# and how long the sweeper and a restart leave be a bucket with no new hit,
	# whatever it is of... a day, or the longest of the above when that is more
	$self->{keep_window} = max( 86400, $longest_window, $self->{subnet_window} );

	# one pass over the built watchers gathers what the startup checks below
	# act on... sorted, so the usedns warning names its watchers in a stable
	# order
	my $has_detection = 0;
	my @dns_wanting;
	my %munge_reps;
	my %bound_rules;
	my %forgiven_rules;
	foreach my $watcher_name ( sort( keys( %{ $self->{watchers} } ) ) ) {
		my $built = $self->{watchers}{$watcher_name};

		foreach my $binding ( @{ $built->{bindings} } ) {
			my $rule_obj = $binding->{rule};
			if ( $rule_obj->is_detection ) {
				$has_detection = 1;
			}
			# one gate per distinct munger set is enough... the processor is
			# kept by the set, so warming it for one warms it for all
			foreach my $gate ( grep { $_->{type} eq 'mungers' } @{ $rule_obj->rule_gates } ) {
				$munge_reps{ join( ', ', @{ $gate->{set} } ) } = $gate;
			}
			$bound_rules{ $binding->{name} } = 1;
			foreach my $gate ( grep { $_->{type} eq 'forgive' } @{ $rule_obj->rule_gates } ) {
				%forgiven_rules = ( %forgiven_rules, %{ $gate->{rules} } );
			}
		} ## end foreach my $binding ( @{ $built->{bindings} } )

		# a resolve usedns with out the machinery behind it behaves as no
		if ( $built->{settings}{usedns} ne 'no' && !defined( $self->{dns_resolve} ) ) {
			push( @dns_wanting, $watcher_name );
			$built->{settings}{usedns} = 'no';
		}
	} ## end foreach my $watcher_name ( sort( keys( %{ $self...})))

	# a detection rule writes only to EVE, so it is a silent no-op with the log
	# off... force it on when any is loaded, make the dir a first write needs,
	# and say so, rather than leave the operator wondering why nothing lands
	if ( $has_detection && !$self->{eve_enable} ) {
		$self->{eve_enable} = 1;
		$self->_ensure_eve_dir;
		log_drek( 'info', 'a detection rule is loaded... EVE output enabled to ' . $self->{eve_log},
			undef, 'galla-' . $self->{name} );
	}

	# usedns forced to no above... say so loudly rather than silently never
	# banishing a hostname
	if (@dns_wanting) {
		my $dns_reason = 'enable_dns is off';
		if ( $self->{enable_dns} ) {
			$dns_reason = 'Net::DNS or POE::Component::Client::DNS is not loadable... ' . ( $self->{dns_error} // '' );
		}
		log_drek(
			'err',
			'usedns is configured on '
				. join( ', ', @dns_wanting ) . ' but '
				. $dns_reason
				. '... treated as no, hostname offenders banish nobody',
			undef,
			'galla-' . $self->{name}
		);
	} ## end if (@dns_wanting)

	# a gate that asks the resolver, as reverse_dns does, or a blocklist, as
	# dnsbl does, fails closed with out the machinery behind it, so those rules
	# count nothing... a silent hole, so say so loudly. the two ride the one
	# machinery, each under a consent of its own, and it only stands up at all
	# when some gate needs it and has its consent
	foreach my $asking ( [ 'resolver', 'reverse_dns', 'enable_rdns' ], [ 'dnsbl', 'dnsbl', 'enable_dnsbl' ] ) {
		my ( $need, $gate_type, $consent ) = @{$asking};
		if ( !$gate_needs{$need} ) {
			next;
		}
		if ( !$self->{$consent} ) {
			log_drek(
				'err',
				$gate_type
					. '-gated rules are configured but '
					. $consent
					. ' is off... those gates fail closed and will count nothing',
				undef,
				'galla-' . $self->{name}
			);
			next;
		} ## end if ( !$self->{$consent} )
		if ( !defined( $self->{dns_reverse} ) && !defined( $self->{rdns_error} ) ) {
			$self->_open_rdns;
		}
		if ( defined( $self->{rdns_error} ) ) {
			log_drek(
				'err',
				$gate_type
					. '-gated rules are configured but Net::DNS or POE::Component::Client::DNS is not loadable...'
					. ' those gates fail closed and will count nothing... '
					. $self->{rdns_error},
				undef,
				'galla-' . $self->{name}
			);
		} ## end if ( defined( $self->{rdns_error} ) )
	} ## end foreach my $asking ( [ 'resolver', 'reverse_dns'...])

	# a gate that asks the locator, as country does, fails closed with no GeoIP
	# database behind it, so those rules banish nobody... that is a silent
	# hole, so say so loudly. not a perror, the galla runs fine, the gated
	# rules just never fire
	if ( $gate_needs{locator} && !defined( $self->{geoip} ) ) {
		log_drek(
			'err',
			'country-gated rules are configured but no GeoIP database is loaded'
				. ( defined( $self->{geoip_error} ) ? '... ' . $self->{geoip_error} : '... geoip_db is unset' )
				. '... those gates fail closed and will banish nobody',
			undef,
			'galla-' . $self->{name}
		);
	} ## end if ( $gate_needs{locator} && !defined( $self...))

	# the same hole for a gate that asks the asn locator
	if ( $gate_needs{asn_locator} && !defined( $self->{geoip_asn} ) ) {
		log_drek(
			'err',
			'asn-gated rules are configured but no ASN database is loaded'
				. (
					defined( $self->{geoip_asn_error} )
					? '... ' . $self->{geoip_asn_error}
					: '... geoip_asn_db is unset'
				)
				. '... those gates fail closed and will banish nobody',
			undef,
			'galla-' . $self->{name}
		);
	} ## end if ( $gate_needs{asn_locator} && !defined(...))

	# and for a gate that asks the city locator
	if ( $gate_needs{city_locator} && !defined( $self->{geoip_city} ) ) {
		log_drek(
			'err',
			'travel-gated rules are configured but no city database is loaded'
				. (
					defined( $self->{geoip_city_error} )
					? '... ' . $self->{geoip_city_error}
					: '... geoip_city_db is unset'
				)
				. '... those gates never hold and their rules will sight nobody',
			undef,
			'galla-' . $self->{name}
		);
	} ## end if ( $gate_needs{city_locator} && !defined...)

	# a forgive gate takes back the hits of the rules it names, and a rule no
	# watcher of this galla lists counts none... a name spelled wrong forgives
	# nothing and says nothing, so say it here
	my @never_counted = grep { !$bound_rules{$_} } sort( keys(%forgiven_rules) );
	if (@never_counted) {
		log_drek(
			'err',
			'forgive gates name rules no watcher lists, so nothing is ever forgiven for them... '
				. join( ', ', @never_counted ),
			undef,
			'galla-' . $self->{name}
		);
	}

	# a rule naming mungers pulls Log-Munger in for enrichment. unlike the
	# fail-closed gates above, a munger that will not load is fatal... the rule
	# asked for enrichment it can not get, so there is no safe degraded mode.
	# prewarm every declared set once here (the processors memoize, shared
	# across rules), so a bad munger is caught at startup, named loudly, and
	# refuses the galla rather than dying mid-line later
	foreach my $set ( sort keys(%munge_reps) ) {
		try {
			$munge_reps{$set}->processor;
		} catch ($caught) {
			$self->{perror}      = 1;
			$self->{error}       = 6;
			$self->{errorString} = 'the mungers (' . $set . ') could not be loaded... ' . $caught;
			log_drek( 'err', $self->{errorString}, undef, 'galla-' . $self->{name} );
			$self->warn;
		}
	} ## end foreach my $set ( sort keys(%munge_reps) )

	# load every namtar list slot the gates reference once, up front... the
	# sweeper refreshes them on mtime change from here on. a slot that loads
	# empty or unreadable matches nobody, so those gates banish nobody from
	# it... a silent hole, so name them loudly
	foreach my $key ( sort( keys(%namtar_slots) ) ) {
		$self->_load_namtar_file( $namtar_slots{$key} );
	}
	my @empty = grep { !%{ $self->{namtar_files}{$_}{set} } } sort( keys(%namtar_slots) );
	if (@empty) {
		my @paths = map { $self->{namtar_files}{$_}{path} } @empty;
		log_drek(
			'err',
			'these namtar list files loaded empty or unreadable, gates matching them banish nobody... '
				. join( ', ', @paths ),
			undef,
			'galla-' . $self->{name}
		);
	} ## end if (@empty)

	# bring back the tablets... counters, pending bans, stats, correlation
	# context, and log positions from the last run
	$self->_load_state;

	return $self;
} ## end sub new

=head2 socket_path

Returns the path of the unix socket for this instance.

    my $socket_path = $galla->socket_path;

=cut

sub socket_path {
	my ($self) = @_;

	return $self->{run_base_dir} . '/galla/' . $self->{name} . '.sock';
}

=head2 pid_path

Returns the path of the PID file for this instance.

    my $pid_path = $galla->pid_path;

=cut

sub pid_path {
	my ($self) = @_;

	return $self->{run_base_dir} . '/galla/' . $self->{name} . '.pid';
}

=head2 state_path

Returns the locator of a state tablet of the given kind for this instance...
a path for the file backend, a store key for others.

    my $path = $galla->state_path('counters');

=cut

sub state_path {
	my ( $self, $kind ) = @_;

	return $self->{tablet}->locator($kind);
}

=head2 checkpoint

Writes the state tablets out now... the counters, the subnet buckets, the
distinct-cardinality sets, the pending bans, the log positions, the journal
cursors, the running stats, the correlation context, the marks, the tracked
records, and the mark-stream cursor. Then compacts the shared ledger, pruning
it here rather than on every ban. Called periodically by the sweeper and on
stop.

    $galla->checkpoint;

=cut

sub checkpoint {
	my ($self) = @_;

	my $now   = time;
	my $ident = 'galla-' . $self->{name};

	# every tablet is built as a list of lines and handed to the backend,
	# which logs and swallows a storage failure, as a failed checkpoint should
	# not take the galla down. a entry that will not encode is logged and left
	# out, so one bad entry costs its own line rather than the whole tablet

	# counters... ip,hit_epoch,weight,rule one row per live hit, rule empty
	# for the shared bucket and the rule name for a per-rule bucket. the
	# shadow buckets of observe mode are ephemeral and never chiseled. old
	# three-column rows without a weight restore fine, weighing 1. by and
	# account are the rule that counted the hit and the account it was about,
	# either empty when there is none. a newline is dropped from any of them, a
	# tablet being read a line at a time, where one would let a logged value
	# write a row of its own
	my @counter_lines   = ('ip,hit,weight,rule,by,account');
	my %counter_buckets = ( '' => $self->{counters}, %{ $self->{rule_counters} } );
	foreach my $bucket_name ( sort( keys(%counter_buckets) ) ) {
		foreach my $ip ( sort( keys( %{ $counter_buckets{$bucket_name} } ) ) ) {
			foreach my $entry ( @{ $counter_buckets{$bucket_name}{$ip} } ) {
				my ( $epoch, $weight, $by, $account ) = @{$entry};
				$csv->combine( map { s{[\r\n]}{}gr }
						( $ip, $epoch, $weight, $bucket_name, $by // '', $account // '' ) );
				push( @counter_lines, $csv->string );
			}
		}
	} ## end foreach my $bucket_name ( sort( keys(%counter_buckets...)))
	$self->{tablet}->write( 'counters', \@counter_lines );

	# subnet buckets... family,net,hit_epoch,weight,member one row per live
	# deposit, so a restart resumes a partial subnet count and remembers who
	# fed it. the family is v4 or v6, the two kept apart. the shadow buckets of
	# observe mode are ephemeral and never chiseled
	my @subnet_lines = ('family,net,hit,weight,member');
	foreach my $family ( sort( keys( %{ $self->{subnet_counters} } ) ) ) {
		my $store = $self->{subnet_counters}{$family};
		foreach my $network ( sort( keys( %{$store} ) ) ) {
			foreach my $entry ( @{ $store->{$network} } ) {
				$csv->combine( $family, $network, $entry->[0], $entry->[1], $entry->[2] // '' );
				push( @subnet_lines, $csv->string );
			}
		}
	}
	$self->{tablet}->write( 'subnet', \@subnet_lines );

	# distinct-cardinality sets... one JSON line per (rule, ip, distinct value)
	# with the value's newest epoch, the ip being what the set is keyed by and so
	# the value of the by field for a rule that has one, so a restart resumes a partial count
	my @distinct_lines;
	foreach my $rule_name ( sort( keys( %{ $self->{distinct_counters} } ) ) ) {
		foreach my $ip ( sort( keys( %{ $self->{distinct_counters}{$rule_name} } ) ) ) {
			my $set = $self->{distinct_counters}{$rule_name}{$ip};
			foreach my $value ( sort( keys( %{$set} ) ) ) {
				my $line = eval {
					encode_json(
						{ 'rule' => $rule_name, 'ip' => $ip, 'value' => $value, 'epoch' => $set->{$value} } );
				};
				if ( !defined($line) ) {
					log_drek(
						'err',
						'encoding a distinct value of "' . $rule_name . '" for the distinct tablet failed... ' . $@,
						undef,
						$ident
					);
					next;
				}
				push( @distinct_lines, $line );
			} ## end foreach my $value ( sort( keys( %{$set} ) ) )
		} ## end foreach my $ip ( sort( keys( %{ $self->{distinct_counters...}})))
	} ## end foreach my $rule_name ( sort( keys( %{ $self->{...}})))
	$self->{tablet}->write( 'distinct', \@distinct_lines );

	# pending bans... ip,ban_time, and its CIDR twin net,ban_time, ban_time
	# empty meaning undef, for bans the manager could not be reached for
	$self->_write_pending_tablet( 'pending',      'ip',  $self->{pending_bans} );
	$self->_write_pending_tablet( 'pending_cidr', 'net', $self->{pending_cidr_bans} );

	# log positions... file,inode,offset. of what a tail says only the files it is
	# following are taken, it handing back the rest as it was given them. a
	# position for a file no tail follows and that is gone from disk is dead
	# weight, and dropped... dated glob logs would otherwise pile up in the tablet
	# forever. the tablets are read line-wise, so a newline in a path is dropped
	# rather than quoted
	my %followed;
	foreach my $tail ( grep { defined($_) } map { $_->{tail} } values( %{ $self->{watchers} } ) ) {
		my $positions = $tail->positions;
		foreach my $file ( $tail->files ) {
			$followed{$file} = 1;
			if ( defined( $positions->{$file} ) ) {
				$self->{positions}{$file} = $positions->{$file};
			}
		}
	}
	foreach my $file ( keys( %{ $self->{positions} } ) ) {
		if ( !$followed{$file} && !-e $file ) {
			delete( $self->{positions}{$file} );
		}
	}
	my @position_lines = ('file,inode,offset');
	foreach my $file ( sort( keys( %{ $self->{positions} } ) ) ) {
		my $pos = $self->{positions}{$file};
		$csv->combine( $file =~ s{[\r\n]}{}gr, $pos->{inode}, $pos->{offset} );
		push( @position_lines, $csv->string );
	}
	$self->{tablet}->write( 'positions', \@position_lines );

	# journal cursors... watcher,cursor, so a restart resumes the journal
	# just after the last line seen rather than from now. a newline is dropped
	# from either for the same reason as from a position's path
	my @cursor_lines = ('watcher,cursor');
	foreach my $watcher_name ( sort( keys( %{ $self->{journal_cursors} } ) ) ) {
		my $cursor = $self->{journal_cursors}{$watcher_name};
		if ( defined($cursor) && $cursor ne '' ) {
			$csv->combine( map { s{[\r\n]}{}gr } ( $watcher_name, $cursor ) );
			push( @cursor_lines, $csv->string );
		}
	}
	$self->{tablet}->write( 'cursors', \@cursor_lines );

	# the running stats, one JSON line, so the totals mean since first
	# loosing rather than since the last respawn... stats that will not encode
	# leave the last good tablet in place rather than writing a empty one
	my $stats_line = eval { encode_json( $self->{stats} ); };
	if ( defined($stats_line) ) {
		$self->{tablet}->write( 'stats', [$stats_line] );
	} else {
		log_drek( 'err', 'encoding the stats for the stats tablet failed... ' . $@, undef, $ident );
	}

	# correlation context, structured so JSON lines... one rule per line. a
	# rule whose state will not dump or encode is left out
	my @context_lines;
	my %seen;
	foreach my $watcher_name ( sort( keys( %{ $self->{watchers} } ) ) ) {
		foreach my $binding ( @{ $self->{watchers}{$watcher_name}{bindings} } ) {
			my $rule_name = $binding->{name};
			if ( $seen{$rule_name} ) {
				next;
			}
			$seen{$rule_name} = 1;
			my $line;
			try {
				my $state = $binding->{rule}->dump_state;
				if ( defined($state) ) {
					$line = encode_json( { 'rule' => $rule_name, 'state' => $state } );
				}
			} catch ($caught) {
				log_drek( 'err',
					'dumping the state of "' . $rule_name . '" for the context tablet failed... ' . $caught,
					undef, $ident );
				next;
			}
			if ( defined($line) ) {
				push( @context_lines, $line );
			}
		} ## end foreach my $binding ( @{ $self->{watchers}{$watcher_name...}})
	} ## end foreach my $watcher_name ( sort( keys( %{ $self...})))
	$self->{tablet}->write( 'context', \@context_lines );

	# marks... one JSON line per branded key, name,key,expires and the
	# stored value when there is one. unlike counters and correlation
	# these survive a restart by design, as ttls of a week are legitimate
	my @mark_lines;
	foreach my $mark_name ( sort( keys( %{ $self->{marks} } ) ) ) {
		my $store = $self->{marks}{$mark_name};
		foreach my $key ( sort( keys( %{$store} ) ) ) {
			my $line = eval {
				encode_json(
					{
						'name'    => $mark_name,
						'key'     => $key,
						'expires' => $store->{$key}{expires},
						defined( $store->{$key}{set} )  ? ( 'set'   => $store->{$key}{set} )   : (),
						exists( $store->{$key}{value} ) ? ( 'value' => $store->{$key}{value} ) : (),
						# who set it, for a marked gate that asks how many did
						$store->{$key}{here} ? ( 'here' => 1 ) : (),
						%{ $store->{$key}{hosts} // {} }
						? ( 'hosts' => [ sort( keys( %{ $store->{$key}{hosts} } ) ) ] )
						: (),
					}
				);
			};
			if ( !defined($line) ) {
				log_drek( 'err', 'encoding a "' . $mark_name . '" mark for the marks tablet failed... ' . $@,
					undef, $ident );
				next;
			}
			push( @mark_lines, $line );
		} ## end foreach my $key ( sort( keys( %{$store} ) ) )
	} ## end foreach my $mark_name ( sort( keys( %{ $self->{...}})))
	$self->{tablet}->write( 'marks', \@mark_lines );

	# tracked records... one JSON line per key, name,key,expires and the
	# accumulated fields. these survive a restart by design, a postfix queue
	# outliving a galla restart being exactly the case the store is for
	my @tracked_lines;
	foreach my $track_name ( sort( keys( %{ $self->{tracked} } ) ) ) {
		my $store = $self->{tracked}{$track_name};
		foreach my $key ( sort( keys( %{$store} ) ) ) {
			my $line = eval {
				encode_json(
					{
						'name'    => $track_name,
						'key'     => $key,
						'expires' => $store->{$key}{expires},
						'fields'  => $store->{$key}{fields},
					}
				);
			};
			if ( !defined($line) ) {
				log_drek( 'err', 'encoding a "' . $track_name . '" record for the tracked tablet failed... ' . $@,
					undef, $ident );
				next;
			}
			push( @tracked_lines, $line );
		} ## end foreach my $key ( sort( keys( %{$store} ) ) )
	} ## end foreach my $track_name ( sort( keys( %{ $self->...})))
	$self->{tablet}->write( 'tracked', \@tracked_lines );

	# the mark stream cursor... where the fleet mark bus was last drained to,
	# so a restart resumes the tail rather than replaying the whole stream.
	# host-local, like the journal cursors
	if ( $self->{mark_sync} ) {
		my $has_stream_id = defined( $self->{mark_stream_id} ) && $self->{mark_stream_id} ne '';
		$self->{tablet}->write( 'mark_stream', [ $has_stream_id ? $self->{mark_stream_id} : () ] );
	}

	# the shared ledger is pruned here rather than per ban, so a busy galla
	# never pays O(ledger) on the ban path
	$self->_ledger_compact;

	$self->{last_checkpoint} = $now;

	return;
} ## end sub checkpoint

# loads the tablets back at start... counters and distinct sets pruned of the
# stale, pending bans taken back up for retry, log positions kept for
# start_server to seek to, journal cursors restored, the running stats carried forward, correlation
# context restored into the rules, marks restored and pruned of the expired,
# and the mark stream drained to catch up on what the fleet branded while down.
# subnet buckets and tracked records come back too. each tablet has its own
# loader below, called here in order... subnet ahead of the counters so the
# counters' prune sorts and ages both
#
# args:
#   none
#
# returns:
#   nothing... the stores on $self are filled in place
#
# example:
#   $self->_load_state;
sub _load_state {
	my ($self) = @_;

	my $now = time;

	$self->_load_subnet($now);
	$self->_load_counters($now);
	$self->_load_distinct($now);
	$self->_load_pending_tablet( 'pending',      'ip',  $self->{pending_bans} );
	$self->_load_pending_tablet( 'pending_cidr', 'net', $self->{pending_cidr_bans} );
	$self->_load_positions;
	$self->_load_cursors;
	$self->_load_stats;
	$self->_load_context($now);
	$self->_load_marks($now);
	$self->_load_tracked($now);

	if ( $self->{mark_sync} ) {
		$self->_load_mark_stream;
	}

	return;
} ## end sub _load_state

# decodes a line of one of the JSON tablets, giving back the strings as the
# bytes they were when it was written. JSON hands every string back as
# characters, and one with a byte over 127 in it would then be taken for text
# decoded already by whatever tells the two apart, the EVE log for one
#
# args:
#   $line :: a line of a tablet, as encode_json made it
#
# returns:
#   what was encoded, or undef for a line that does not decode
#
# example:
#   my $decoded = _decode_tablet_line('{"name":"seen","key":"192.0.2.7","expires":1700000000}');
#   # { 'name' => 'seen', 'key' => '192.0.2.7', 'expires' => 1700000000 }
sub _decode_tablet_line {
	my ($line) = @_;

	my $decoded = eval { decode_json($line); };

	my @left = ($decoded);
	while (@left) {
		my $node = shift(@left);
		foreach my $value ( is_plain_hashref($node) ? values( %{$node} ) : is_plain_arrayref($node) ? @{$node} : () ) {
			if ( ref($value) ne '' ) {
				push( @left, $value );
			} elsif ( utf8::is_utf8($value) ) {
				utf8::downgrade( $value, 1 );
			}
		}
	} ## end while (@left)

	return $decoded;
} ## end sub _decode_tablet_line

# restores the accumulated per-ip and per-rule hit counters, then sorts each
# bucket by epoch and drops anything with nothing recent... the register path
# re-prunes per the effective find_time on the next hit. each entry lands as
# [ $hit_epoch, $weight, $counted_by, $account ] in $self->{counters} for the
# shared bucket or $self->{rule_counters}{$rule} for a per-rule one
#
# args:
#   $now :: the current epoch, the base the day-stale prune measures from
#
# returns:
#   nothing
#
# example:
#   $self->_load_counters(time);
sub _load_counters {
	my ( $self, $now ) = @_;

	# counters... a row has grown fields over time. six is the current
	# ip,hit,weight,rule,by,account form; four is the older one with out the
	# last two, and three the ip,hit,rule before that, its hit weighing 1; rows
	# from before per-rule thresholds land in the shared bucket like they always
	# did. a trailing empty field parses as a field of its own, so the forms
	# are told apart by the field count
	my $line_int = 0;
	foreach my $line ( $self->{tablet}->read('counters') ) {
		$line_int++;
		if ( ( $line_int == 1 && $line =~ /^ip,/ ) || $line eq '' ) {
			next;
		}
		if ( !$csv->parse($line) ) {
			next;
		}
		my @field = $csv->fields;
		my ( $ip, $hit ) = @field[ 0, 1 ];
		my ( $weight, $rule_name );
		if ( scalar(@field) >= 4 ) {
			( $weight, $rule_name ) = @field[ 2, 3 ];
		} else {
			( $weight, $rule_name ) = ( 1, $field[2] );
		}
		if ( !defined($ip) || !defined($hit) || $hit !~ /^[0-9]+$/ ) {
			next;
		}
		# perl writes a small enough one as 5e-05
		if ( !defined($weight) || $weight !~ /^[0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]+)?$/i || $weight + 0 <= 0 ) {
			$weight = 1;
		}
		# the rule that counted the hit and the account it was about, of a
		# six-field row... a empty one is none, and a row from before them
		# has neither, so its hit is one no forgive gate takes back
		my ( $counted_by, $account ) = map { ( defined($_) && $_ ne '' ) ? $_ : undef } @field[ 4, 5 ];
		my $entry = [ $hit + 0, $weight + 0, $counted_by, $account ];
		if ( defined($rule_name) && $rule_name ne '' ) {
			push( @{ $self->{rule_counters}{$rule_name}{$ip} }, $entry );
		} else {
			push( @{ $self->{counters}{$ip} }, $entry );
		}
	} ## end foreach my $line ( $self->{tablet}->read('counters'...))

	$self->_prune_restored_counters($now);

	return;
} ## end sub _load_counters

# restores the subnet buckets, per family, remembering each deposit's member
# IP... loaded before the counters so their shared prune sorts and ages these
# too. a row for a family other than v4 or v6, or with a unusable epoch, is
# skipped. a missing weight restores as 1, like the per-IP counters. each
# deposit lands as [ $hit_epoch, $weight, $member_ip ] under
# $self->{subnet_counters}{$family}{$network}, the member undef when empty
#
# args:
#   $now :: the current epoch... unused here, taken for symmetry with the
#           other loaders as the prune that ages these happens later
#
# returns:
#   nothing
#
# example:
#   $self->_load_subnet(time);
sub _load_subnet {
	my ( $self, $now ) = @_;

	my $line_int = 0;
	foreach my $line ( $self->{tablet}->read('subnet') ) {
		$line_int++;
		if ( ( $line_int == 1 && $line =~ /^family,/ ) || $line eq '' ) {
			next;
		}
		if ( !$csv->parse($line) ) {
			next;
		}
		my ( $family, $network, $hit, $weight, $member ) = $csv->fields;
		if ( !defined($family) || ( $family ne 'v4' && $family ne 'v6' ) ) {
			next;
		}
		if ( !defined($network) || $network eq '' || !defined($hit) || $hit !~ /^[0-9]+$/ ) {
			next;
		}
		# perl writes a small enough one as 5e-05
		if ( !defined($weight) || $weight !~ /^[0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]+)?$/i || $weight + 0 <= 0 ) {
			$weight = 1;
		}
		push(
			@{ $self->{subnet_counters}{$family}{$network} },
			[ $hit + 0, $weight + 0, ( defined($member) && $member ne '' ? $member : undef ) ]
		);
	} ## end foreach my $line ( $self->{tablet}->read('subnet'...))

	return;
} ## end sub _load_subnet

# sort each restored counter bucket by epoch, per-IP and subnet stores
# alike, and drop entries with nothing recent, then drop any per-rule
# bucket left empty... the register path re-prunes per the effective
# find_time on the next hit, and relies on the time-ordering settled here.
# "nothing recent" means the newest entry is older than any find_time, or a
# day, see the keep_window that new works out
#
# args:
#   $now :: the current epoch the cut is measured from
#
# returns:
#   nothing... the buckets are rewritten in place
#
# example:
#   $self->_prune_restored_counters(time);
sub _prune_restored_counters {
	my ( $self, $now ) = @_;

	foreach my $bucket ( $self->{counters}, values( %{ $self->{rule_counters} } ) ) {
		foreach my $ip ( keys( %{$bucket} ) ) {
			my @sorted = sort { $a->[0] <=> $b->[0] } @{ $bucket->{$ip} };
			if ( !@sorted || ( $now - $sorted[-1][0] ) > $self->{keep_window} ) {
				delete( $bucket->{$ip} );
			} else {
				$bucket->{$ip} = \@sorted;
			}
		}
	} ## end foreach my $bucket ( $self->{counters}, values(...))
	foreach my $rule_name ( keys( %{ $self->{rule_counters} } ) ) {
		if ( !%{ $self->{rule_counters}{$rule_name} } ) {
			delete( $self->{rule_counters}{$rule_name} );
		}
	}

	# the restored subnet buckets, per family... sort each network's deposits
	# and drop any with nothing recent, the same as the per-IP buckets
	foreach my $store ( values( %{ $self->{subnet_counters} } ) ) {
		foreach my $network ( keys( %{$store} ) ) {
			my @sorted = sort { $a->[0] <=> $b->[0] } @{ $store->{$network} };
			if ( !@sorted || ( $now - $sorted[-1][0] ) > $self->{keep_window} ) {
				delete( $store->{$network} );
			} else {
				$store->{$network} = \@sorted;
			}
		}
	} ## end foreach my $store ( values( %{ $self->{subnet_counters...}}))

	return;
} ## end sub _prune_restored_counters

# distinct-cardinality sets, restored per (rule, ip, value) and pruned of
# anything past the keep_window... the register path re-prunes to the
# effective find_time on the next hit. each line is a JSON object of rule,
# ip, value, and epoch, landing as
# $self->{distinct_counters}{$rule}{$ip}{$value} = $epoch. a line that does
# not decode or lacks any of the four is skipped
#
# args:
#   $now :: the current epoch the cut is measured from
#
# returns:
#   nothing
#
# example:
#   $self->_load_distinct(time);
sub _load_distinct {
	my ( $self, $now ) = @_;

	foreach my $line ( $self->{tablet}->read('distinct') ) {
		if ( $line eq '' ) {
			next;
		}
		my $decoded = _decode_tablet_line($line);
		if (   !is_plain_hashref($decoded)
			|| !defined( $decoded->{rule} )
			|| !defined( $decoded->{ip} )
			|| !defined( $decoded->{value} )
			|| !defined( $decoded->{epoch} )
			|| $decoded->{epoch} !~ /^[0-9]+$/
			|| ( $now - $decoded->{epoch} ) > $self->{keep_window} )
		{
			next;
		} ## end if ( !is_plain_hashref($decoded) || !defined...)
		$self->{distinct_counters}{ $decoded->{rule} }{ $decoded->{ip} }{ $decoded->{value} } = $decoded->{epoch} + 0;
	} ## end foreach my $line ( $self->{tablet}->read('distinct'...))

	return;
} ## end sub _load_distinct

# pending bans, the ip and cidr flavors alike... a subject and, optionally,
# the ban_time it is owed. a CSV tablet of subject,ban_time with a header
# line naming the key column, taken back up for the sweeper to retry
#
# args:
#   $kind       :: the tablet kind to read, 'pending' or 'pending_cidr'
#   $key_column :: the header's first column, 'ip' or 'net', used to skip
#                  the header line
#   $store      :: the hash ref to fill, subject to ban_time, the ban_time
#                  undef when the row's is empty or not a integer
#
# returns:
#   nothing
#
# example:
#   $self->_load_pending_tablet( 'pending', 'ip', $self->{pending_bans} );
sub _load_pending_tablet {
	my ( $self, $kind, $key_column, $store ) = @_;

	my $line_int = 0;
	foreach my $line ( $self->{tablet}->read($kind) ) {
		$line_int++;
		if ( ( $line_int == 1 && $line =~ /^\Q$key_column\E,/ ) || $line eq '' ) {
			next;
		}
		if ( !$csv->parse($line) ) {
			next;
		}
		my ( $subject, $ban_time ) = $csv->fields;
		if ( !defined($subject) || $subject eq '' ) {
			next;
		}
		$store->{$subject} = ( defined($ban_time) && $ban_time =~ /^[0-9]+$/ ) ? $ban_time + 0 : undef;
	} ## end foreach my $line ( $self->{tablet}->read($kind))

	return;
} ## end sub _load_pending_tablet

# the writer twin... subject,ban_time with a empty ban_time meaning undef,
# under a header of the key column and ban_time, subjects sorted
#
# args:
#   $kind       :: the tablet kind to write, 'pending' or 'pending_cidr'
#   $key_column :: the header's first column, 'ip' or 'net'
#   $store      :: the hash ref of subject to ban_time (undef for the
#                  kur's default) to write out
#
# returns:
#   nothing
#
# example:
#   $self->_write_pending_tablet( 'pending_cidr', 'net', $self->{pending_cidr_bans} );
sub _write_pending_tablet {
	my ( $self, $kind, $key_column, $store ) = @_;

	my @lines = ( $key_column . ',ban_time' );
	foreach my $subject ( sort( keys( %{$store} ) ) ) {
		$csv->combine( $subject, $store->{$subject} // '' );
		push( @lines, $csv->string );
	}
	$self->{tablet}->write( $kind, \@lines );

	return;
} ## end sub _write_pending_tablet

# log positions... the saved inode and offset a file was last read to, read
# from the file,inode,offset CSV tablet into $self->{positions} as file path
# to { inode => $inode, offset => $offset } for the tails to carry on from. a row not
# exactly three fields, or with a non-integer inode or offset, is skipped
#
# args:
#   none
#
# returns:
#   nothing
#
# example:
#   $self->_load_positions;
sub _load_positions {
	my ($self) = @_;

	my $line_int = 0;
	foreach my $line ( $self->{tablet}->read('positions') ) {
		$line_int++;
		if ( ( $line_int == 1 && $line =~ /^file,/ ) || $line eq '' ) {
			next;
		}
		if ( !$csv->parse($line) ) {
			next;
		}
		my @fields = $csv->fields;
		my ( $file, $inode, $offset ) = @fields;
		if ( @fields != 3 || $file eq '' || $inode !~ /^[0-9]+$/ || $offset !~ /^[0-9]+$/ ) {
			next;
		}
		$self->{positions}{$file} = { 'inode' => $inode + 0, 'offset' => $offset + 0 };
	} ## end foreach my $line ( $self->{tablet}->read('positions'...))

	return;
} ## end sub _load_positions

# journal cursors, kept only for a watcher that still exists and is still a
# journal one. read from the watcher,cursor CSV tablet into
# $self->{journal_cursors}, watcher name to cursor string, for _journal_cmd
# to resume after
#
# args:
#   none
#
# returns:
#   nothing
#
# example:
#   $self->_load_cursors;
sub _load_cursors {
	my ($self) = @_;

	my $line_int = 0;
	foreach my $line ( $self->{tablet}->read('cursors') ) {
		$line_int++;
		if ( ( $line_int == 1 && $line =~ /^watcher,/ ) || $line eq '' ) {
			next;
		}
		if ( !$csv->parse($line) ) {
			next;
		}
		my @fields = $csv->fields;
		my ( $watcher_name, $cursor ) = @fields;
		# only for a watcher that still exists and is still a journal one
		if (   @fields == 2
			&& defined( $self->{watchers}{$watcher_name} )
			&& $self->{watchers}{$watcher_name}{is_journal} )
		{
			$self->{journal_cursors}{$watcher_name} = $cursor;
		}
	} ## end foreach my $line ( $self->{tablet}->read('cursors'...))

	return;
} ## end sub _load_cursors

# stats... take the stored totals, but only shapes and numbers that make
# sense, as the tablet may be from a older format. only keys $self->{stats}
# already has are taken... a hash for a hash key, a integer for a counter
# key. the first line that decodes to a hash is used and the rest ignored
#
# args:
#   none
#
# returns:
#   nothing... $self->{stats} is updated in place
#
# example:
#   $self->_load_stats;
sub _load_stats {
	my ($self) = @_;

	foreach my $line ( $self->{tablet}->read('stats') ) {
		if ( $line eq '' ) {
			next;
		}
		my $decoded = _decode_tablet_line($line);
		if ( !is_plain_hashref($decoded) ) {
			next;
		}
		foreach my $key ( keys( %{ $self->{stats} } ) ) {
			if ( !defined( $decoded->{$key} ) ) {
				next;
			}
			if ( is_plain_hashref( $self->{stats}{$key} ) ) {
				if ( is_plain_hashref( $decoded->{$key} ) ) {
					$self->{stats}{$key} = $decoded->{$key};
				}
			} elsif ( ref( $decoded->{$key} ) eq '' && $decoded->{$key} =~ /^[0-9]+$/ ) {
				$self->{stats}{$key} = $decoded->{$key} + 0;
			}
		} ## end foreach my $key ( keys( %{ $self->{stats} } ) )
		last;
	} ## end foreach my $line ( $self->{tablet}->read('stats'...))

	return;
} ## end sub _load_stats

# correlation context, handed back to each rule to restore its own state.
# each line is a JSON object of rule and state... the rule is loaded by name
# and its restore_state called with the state, a rule that no longer loads
# being skipped
#
# args:
#   $now :: the current epoch, passed to restore_state so the rule can drop
#           what has aged out
#
# returns:
#   nothing
#
# example:
#   $self->_load_context(time);
sub _load_context {
	my ( $self, $now ) = @_;

	foreach my $line ( $self->{tablet}->read('context') ) {
		if ( $line eq '' ) {
			next;
		}
		my $decoded = _decode_tablet_line($line);
		if ( !is_plain_hashref($decoded) || !defined( $decoded->{rule} ) ) {
			next;
		}
		my $rule_obj;
		eval { $rule_obj = $self->{rules}->load( $decoded->{rule} ); };
		if ( defined($rule_obj) ) {
			$rule_obj->restore_state( $decoded->{state}, $now );
		}
	} ## end foreach my $line ( $self->{tablet}->read('context'...))

	return;
} ## end sub _load_context

# marks, restored whole and pruned of anything already expired. each line is
# a JSON object of name, key, expires, and optionally set, value, here, and
# hosts, landing as $self->{marks}{$name}{$key} = { expires, set, value,
# here, hosts }, hosts turned from a array into a hash of host to 1
#
# args:
#   $now :: the current epoch, a mark expiring at or before it is dropped
#
# returns:
#   nothing
#
# example:
#   $self->_load_marks(time);
sub _load_marks {
	my ( $self, $now ) = @_;

	foreach my $line ( $self->{tablet}->read('marks') ) {
		if ( $line eq '' ) {
			next;
		}
		my $decoded = _decode_tablet_line($line);
		if (   !is_plain_hashref($decoded)
			|| !defined( $decoded->{name} )
			|| !defined( $decoded->{key} )
			|| !defined( $decoded->{expires} )
			|| $decoded->{expires} !~ /^[0-9]+$/
			|| $decoded->{expires} <= $now )
		{
			next;
		}
		my @hosts
			= is_plain_arrayref( $decoded->{hosts} )
			? grep { defined($_) && ref($_) eq '' } @{ $decoded->{hosts} }
			: ();
		$self->{marks}{ $decoded->{name} }{ $decoded->{key} } = {
			'expires' => $decoded->{expires} + 0,
			( defined( $decoded->{set} ) && $decoded->{set} =~ /^[0-9]+$/ ) ? ( 'set'   => $decoded->{set} + 0 ) : (),
			exists( $decoded->{value} )                                     ? ( 'value' => $decoded->{value} )   : (),
			$decoded->{here}                                                ? ( 'here'  => 1 )                   : (),
			@hosts ? ( 'hosts' => { map { $_ => 1 } @hosts } )                                                   : (),
		};
	} ## end foreach my $line ( $self->{tablet}->read('marks'...))

	return;
} ## end sub _load_marks

# tracked records, restored whole and pruned of anything already expired. a
# record whose fields are not a hash is dropped rather than trusted, a
# hand-edited or truncated tablet being the only way one gets here. each
# line is a JSON object of name, key, fields, and expires, landing as
# $self->{tracked}{$name}{$key} = { expires => $epoch, fields => \%fields }
#
# args:
#   $now :: the current epoch, a record expiring at or before it is dropped
#
# returns:
#   nothing
#
# example:
#   $self->_load_tracked(time);
sub _load_tracked {
	my ( $self, $now ) = @_;

	foreach my $line ( $self->{tablet}->read('tracked') ) {
		if ( $line eq '' ) {
			next;
		}
		my $decoded = _decode_tablet_line($line);
		if (   !is_plain_hashref($decoded)
			|| !defined( $decoded->{name} )
			|| !defined( $decoded->{key} )
			|| !is_plain_hashref( $decoded->{fields} )
			|| !defined( $decoded->{expires} )
			|| $decoded->{expires} !~ /^[0-9]+$/
			|| $decoded->{expires} <= $now )
		{
			next;
		} ## end if ( !is_plain_hashref($decoded) || !defined...)
		$self->{tracked}{ $decoded->{name} }{ $decoded->{key} } = {
			'expires' => $decoded->{expires} + 0,
			'fields'  => $decoded->{fields},
		};
	} ## end foreach my $line ( $self->{tablet}->read('tracked'...))

	return;
} ## end sub _load_tracked

# the mark stream cursor, then a first drain to catch up on whatever the
# fleet branded while this galla was down... over the local marks just
# restored above, so the two converge before the socket opens. a missing
# or trimmed-away cursor just replays the retained stream, which is safe.
# the cursor is the first non-empty line of the mark_stream tablet, put in
# $self->{mark_stream_id}. only called when mark_sync is on
#
# args:
#   none
#
# returns:
#   nothing
#
# example:
#   $self->_load_mark_stream;
sub _load_mark_stream {
	my ($self) = @_;

	foreach my $line ( $self->{tablet}->read('mark_stream') ) {
		if ( $line ne '' ) {
			$self->{mark_stream_id} = $line;
			last;
		}
	}
	$self->_sync_marks;

	return;
} ## end sub _load_mark_stream

# emits a event to the EVE log... a no-op unless eve_enable is on... the
# passed fields are merged over the common envelope, and a banish or
# found event_type carries eve_type baphomet for downstream tooling. the
# envelope is eve_type, event_type, timestamp, hostname, and kur. the record
# is scrubbed to UTF-8, encoded, and appended under a exclusive lock to
# eve_log. a encode or write failure is logged, never thrown
#
# args:
#   $event_type :: the EVE event_type, such as 'banish', 'alert', or
#                  'sighted'
#   $fields     :: a hash ref of the event's own fields, merged over the
#                  envelope
#
# returns:
#   nothing
#
# example:
#   $self->_eve_emit( 'banish', { 'banishing' => ['192.0.2.7'], 'ban_time' => 3600 } );
sub _eve_emit {
	my ( $self, $event_type, $fields ) = @_;

	if ( !$self->{eve_enable} ) {
		return;
	}

	my $record = {
		'eve_type'   => 'baphomet',
		'event_type' => $event_type,
		'timestamp'  => strftime( '%Y-%m-%dT%H:%M:%S%z', localtime(time) ),
		'hostname'   => $self->{hostname},
		'kur'        => $self->{name},
		%{$fields},
	};

	# log data is raw bytes of unknown encoding... scrub the record to valid
	# UTF-8 characters before encoding, so a captured field that is real
	# UTF-8 rides through faithfully (café stays café, not Latin-1 mojibake)
	# and one carrying hostile or malformed bytes becomes U+FFFD rather than
	# breaking the JSON... the offender IP is ASCII and always survives, so
	# the audit record emits whatever the surrounding text was
	$record = $self->_eve_utf8($record);

	my $line;
	try {
		$line = encode_json($record);
	} catch ($caught) {
		log_drek( 'err', 'encoding a EVE event failed... ' . $caught, undef, 'galla-' . $self->{name} );
		return;
	}

	# open, lock, append, close per event... atomic across the gallas
	# sharing the one file and correct under a log rotation
	try {
		open( my $fh, '>>', $self->{eve_log} ) || die( 'open failed... ' . $! );
		flock( $fh, LOCK_EX )                  || die( 'lock failed... ' . $! );
		# a full disk is only heard of by one or the other of these
		print( $fh $line . "\n" ) || die( 'write failed... ' . $! );
		close($fh)                || die( 'close failed... ' . $! );
	} catch ($caught) {
		log_drek( 'err', 'writing to the EVE log "' . $self->{eve_log} . '" failed... ' . $caught,
			undef, 'galla-' . $self->{name} );
	}

	return;
} ## end sub _eve_emit

# the parsed representation for a EVE event... the parsed JSON itself
# for the JSON parsers, the field hash otherwise.
#
# The envelope hash doubles as the per-line scratch space a rule memoises its
# decodes on (message_json its flatten, mungers their decomposed fields), and
# those are keyed with a leading underscore precisely so they can be told from
# the parser's own output and dropped here. Without the drop a message_json or
# munger rule's events carried its internal cache, nested hash and all. The
# parser field names lead with no underscore, so nothing real is lost, and the copy
# is paid per emitted event rather than per line.
#
# The json branch is left alone: those keys are the log's own, and a document
# with a leading-underscore field (an _id, say) has every right to it.
#
# args:
#   $parsed :: the parser's output for the line... a hash with a fields
#              hash for the field parsers, a hash or array for a JSON log
#
# returns:
#   the fields hash ref as is when there is one, else a shallow copy of a
#   hash less its leading-underscore keys, else $parsed untouched
#
# example:
#   my $parsed_for_eve = $self->_eve_parsed($parsed);
sub _eve_parsed {
	my ( $self, $parsed ) = @_;

	if ( is_plain_hashref($parsed) && is_plain_hashref( $parsed->{fields} ) ) {
		return $parsed->{fields};
	}

	if ( is_plain_hashref($parsed) ) {
		my %clean = map { $_ => $parsed->{$_} } grep { !/^_/ } keys( %{$parsed} );
		return \%clean;
	}

	return $parsed;
} ## end sub _eve_parsed

# the raw match line for a EVE event... normally the log line verbatim,
# but when that line is itself a JSON object or array it rides along
# decoded, so the eve stream carries the structure and not a escaped
# string blob. anything that does not decode stays the line as received
#
# args:
#   $raw :: the matched log line, may be undef
#
# returns:
#   a hash or array ref when the line starts with { or [ and decodes as
#   JSON, else $raw unchanged
#
# example:
#   my $raw_for_eve = $self->_eve_raw('{"src_ip":"192.0.2.7"}');
#   # { 'src_ip' => '192.0.2.7' }
sub _eve_raw {
	my ( $self, $raw ) = @_;

	if ( defined($raw) && $raw =~ /^\s*[\{\[]/ ) {
		my $decoded;
		eval { $decoded = decode_json($raw); };
		if ( !$@ && ref($decoded) ) {
			return $decoded;
		}
	}

	return $raw;
} ## end sub _eve_raw

# scrubs a EVE record to valid UTF-8 characters, cloning as it goes so the
# live found/parsed/marks data is never touched. a scalar carrying a high
# byte is a byte string of unknown encoding: it is decoded as UTF-8, with a
# malformed run replaced by U+FFFD rather than croaking, so hostile bytes
# can never break the encode. a pure-ASCII scalar or a number has no high
# byte and is left byte-identical, so JSON numbers stay numbers, and a
# string already decoded to characters (a JSON parser's output, flagged
# utf8) is left as is rather than double-decoded
#
# args:
#   $value :: a scalar, hash ref, or array ref, walked recursively... any
#             other ref, such as a JSON boolean, is passed through
#
# returns:
#   a deep copy of hashes and arrays with every high-byte string decoded
#   to characters, or the scalar itself when it needs nothing
#
# example:
#   my $clean = $self->_eve_utf8( { 'user' => "caf\xc3\xa9" } );
#   # { 'user' => "caf\x{e9}" }
sub _eve_utf8 {
	my ( $self, $value ) = @_;

	my $ref = ref($value);
	if ( $ref eq 'HASH' ) {
		return { map { ( $_ => $self->_eve_utf8( $value->{$_} ) ) } keys( %{$value} ) };
	}
	if ( $ref eq 'ARRAY' ) {
		return [ map { $self->_eve_utf8($_) } @{$value} ];
	}
	if ( $ref ne '' || !defined($value) ) {
		return $value;
	}

	if ( !utf8::is_utf8($value) && $value =~ /[^\x00-\x7f]/ ) {
		return Encode::decode( 'UTF-8', $value, Encode::FB_DEFAULT() );
	}

	return $value;
} ## end sub _eve_utf8

=head2 start_server

Starts following the logs and brings up the
L<POE::Component::Server::JSONUnix> server for this instance, calling
$poe_kernel->run.

This should not be expected to return till the galla is told to stop.

The socket is chmoded to 0600 given only the manager, running as the same
user, talks to it.

A sweeper runs every ten seconds, retrying bans Ereshkigal could not be
reached for or refused, dropping the match counts of whoever has had no hit
in a day, or in the longest find_time where that is longer.

Any globs in the log specs of the watchers are re-expanded every ten seconds as
well... new matches get followed and vanished matches get dropped, while literal
entries are never dropped.

The JSON commands handled are as below.

    - status :: Instance status info... watchers, stats, and how much is
          being counted or waiting on Kur.

    - accused :: The IPs currently accumulating offenses but not yet
          banished.

    - marked :: The live marks.

    - tracked :: The live tracked records.

    - watching :: Per watcher, what it is set to watch and what it is
          watching now.

    - stop :: Stop following the logs and exit.

None of them take args. Every result but stop's has name, this galla's kur,
beside its payload.

=head3 status

The result...

    - name :: The kur.

    - pid :: The galla's PID.

    - uptime :: Seconds since it started.

    - watchers :: Keyed by watcher name, each with its parser, rules, and
          settings (that watcher's effective settings), plus logs and
          following for a file watcher or journal and journal_running for a
          journal one, as in watching.

    - stats :: The running stats totals, with per_watcher and per_rule
          breakdowns.

    - tracked_ips :: How many IPs have live hits, each counted once across
          the shared and per-rule buckets.

    - tracked_subnets :: How many subnets have live tallies, v4 and v6
          together.

    - pending_bans :: IPs banished but not yet taken by Ereshkigal, whether
          it could not be reached or its kur refused.

    - pending_cidr_bans :: The subnet twin of pending_bans.

    - recidive :: The kur banishments escalate to, or undef.

=head3 accused

The result is accused, keyed by IP, across every bucket...

    - hits :: The raw count of still-live hits.

    - score :: Their weighted sum, what actually races max_score.

    - first :: Epoch of the oldest live hit.

    - last :: Epoch of the newest live hit.

    - rules :: The same four per rule, present only for a IP counted by a
          rule with its own thresholds.

=head3 marked

The result is marks, keyed by mark name, each branded key under it
having...

    - expires :: When the brand fades, epoch.

    - hosts :: How many hosts of the fleet set the brand.

    - value :: The harvested value, where the mark stores one.

A compound key, a vars mark, is its captures joined on the unit
separator, which JSON output shows as \u001f. Expired marks not yet swept
are left out.

=head3 tracked

The result is tracked, keyed by track name, each live record under it
keyed by its stored key and having...

    - expires :: When the record lapses, epoch.

    - key :: The key handed back split... a compound key as a array of its
          components, a single one as a plain scalar.

    - fields :: What the transaction has accumulated so far.

=head3 watching

The result is watchers, keyed by watcher name...

    - globs :: The literal paths and globs a file watcher hunts by.

    - following :: The concrete files its tail is on right now.

    - journal :: The journalctl matches, for a journal watcher.

    - journal_running :: Whether the journalctl is up, 0 or 1, for the
          same.

=head3 stop

The result...

    - stopping :: Always 1.

The kur client is shut first, so any ban still in flight answers with an
error and falls back into the pending queues. A checkpoint is written, and
another as the galla ends, which has those in it, to be retried on the next
start. The
tails come down, the reply is sent, and the server shuts down a second later.
Once the loop exits, start_server checkpoints again, catching anything
answered into the pending queues while it wound down.

=cut

sub start_server {
	my ($self) = @_;

	$self->errorblank;

	my $ident = 'galla-' . $self->{name};

	my $socket = $self->socket_path;
	my $server = POE::Component::Server::JSONUnix->spawn(
		'socket_path' => $socket,
		'socket_mode' => oct('0600'),
		'alias'       => $ident,
		'on_error'    => sub {
			my ( $operation, $errnum, $errstr ) = @_;
			log_drek(
				'err',
				'socket error during ' . $operation . ' on "' . $socket . '"... ' . $errstr . ' (' . $errnum . ')',
				undef,
				$ident
			);
		},
		'commands' => {
			'status' => sub {
				return $self->_cmd_status;
			},
			'accused' => sub {
				return $self->_cmd_accused;
			},
			'marked' => sub {
				return $self->_cmd_marked;
			},
			'tracked' => sub {
				return $self->_cmd_tracked;
			},
			'watching' => sub {
				return $self->_cmd_watching;
			},
			'stop' => sub {
				my ( undef, undef, $ctx ) = @_;
				return $self->_cmd_stop($ctx);
			},
		},
	);
	$self->{server} = $server;

	# the persistent async client bans ride, so the event loop never blocks
	# on Kur... a down Ereshkigal at start is a normal state, hence lazy
	$self->_spawn_kur_client;

	# under POE the DNS work goes through the background engine... the
	# blocking closures stay the transport everywhere else
	$self->{dns_async} = 1;

	POE::Session->create(
		object_states => [
			$self => {
				'_start'          => '_poe_start',
				'got_line'        => '_poe_got_line',
				'tail_error'      => '_poe_tail_error',
				'tail_reset'      => '_poe_tail_reset',
				'tail_follow'     => '_poe_tail_follow',
				'tail_unfollow'   => '_poe_tail_unfollow',
				'journal_stdout'  => '_poe_journal_stdout',
				'journal_stderr'  => '_poe_journal_stderr',
				'sweep'           => '_poe_sweep',
				'join_flush'      => '_poe_join_flush',
				'stop_tails'      => '_poe_stop_tails',
				'dns_start'       => '_poe_dns_start',
				'dns_answered'    => '_poe_dns_answered',
			},
		],
	);

	$self->{started} = time;

	log_drek(
		'info',
		'started... socket='
			. $self->socket_path
			. ' watchers='
			. join( ',', sort( keys( %{ $self->{watchers} } ) ) ),
		undef,
		$ident
	);

	$poe_kernel->run;

	# a final checkpoint... anything an in-flight ban answered into the
	# pending queues while the loop was winding down persists too
	$self->checkpoint;

	log_drek( 'info', 'stopped', undef, $ident );

	return;
} ## end sub start_server

#
# POE states for the tailing session
#

# the tailing session's _start... sets the session alias stop_tails is
# posted to, starts a journalctl per journal watcher and a tail per file
# watcher, then schedules the first sweep in ten seconds and, when any watcher
# has a joiner, the first join_flush in one
#
# args:
#   KERNEL :: the POE kernel, from @_
#
# returns:
#   nothing
#
# example:
#   # never called directly, it is the session's '_start' state
#   POE::Session->create( object_states => [ $self => { '_start' => '_poe_start' } ] );
sub _poe_start {
	my ( $self, $kernel ) = @_[ OBJECT, KERNEL ];

	$kernel->alias_set( 'galla-tails-' . $self->{name} );

	foreach my $watcher_name ( sort( keys( %{ $self->{watchers} } ) ) ) {
		if ( $self->{watchers}{$watcher_name}{is_journal} ) {
			$self->_start_journal($watcher_name);
		} else {
			$self->_start_tail($watcher_name);
		}
	}

	$kernel->delay( 'sweep', 10 );

	# the joiner tick only runs when a watcher carries a joiner... a second
	# is the flush_after resolution, far finer than the sweep's ten
	foreach my $watcher_name ( keys( %{ $self->{watchers} } ) ) {
		if ( defined( $self->{watchers}{$watcher_name}{join} ) ) {
			$kernel->delay( 'join_flush', 1 );
			last;
		}
	}

	return;
} ## end sub _poe_start

# starts following the logs of a file watcher with a wheel for the lot, which
# rechecks the globs by itself every ten seconds and carries on from where each
# file was last read to... must be called from within the tailing session, as
# that is who the wheel belongs to. a watcher whose logs come to no file as of
# now is logged. it is mapped to by the wheel's ID for the states below, which
# the wheel has sent to only once this has returned
#
# args:
#   $watcher_name :: the name of the file watcher
#
# returns:
#   nothing
#
# example:
#   $self->_start_tail('auth');
sub _start_tail {
	my ( $self, $watcher_name ) = @_;

	my $watcher = $self->{watchers}{$watcher_name};
	my $tail    = POE::Wheel::ExtendedFollowTail->new(
		'Filename'       => $watcher->{log_spec},
		'Positions'      => $self->{positions},
		'RescanInterval' => 10,
		'RescanStart'    => $self->{rescan_start},
		'InputEvent'     => 'got_line',
		'ErrorEvent'     => 'tail_error',
		'ResetEvent'     => 'tail_reset',
		'FollowEvent'    => 'tail_follow',
		'UnfollowEvent'  => 'tail_unfollow',
	);
	$watcher->{tail} = $tail;
	$self->{tail_to_watcher}{ $tail->ID } = $watcher_name;

	if ( !$tail->files ) {
		log_drek( 'err',
			'the watcher "' . $watcher_name . '" resolved to no files at all... globs will be rechecked',
			undef, 'galla-' . $self->{name} );
	}

	return;
} ## end sub _start_tail

# builds the journalctl command for a journal watcher... follow mode, JSON
# output, the saved cursor if there is one, and the watcher's matches. with
# no cursor it starts at --lines 0, reading only from now
#
# args:
#   $watcher_name :: the name of a journal watcher
#
# returns:
#   the command as a list, ready to be the program of a DaemonHelper
#
# example:
#   my @cmd = $self->_journal_cmd('sshd');
#   # ( '/usr/bin/journalctl', '--follow', '--output', 'json', '--lines', '0',
#   #   '_SYSTEMD_UNIT=sshd.service' )
sub _journal_cmd {
	my ( $self, $watcher_name ) = @_;

	my @cmd = ( $self->{journalctl_bin}, '--follow', '--output', 'json' );

	my $cursor = $self->{journal_cursors}{$watcher_name};
	if ( defined($cursor) && $cursor ne '' ) {
		# resume just after where we left off so nothing is re-processed
		push( @cmd, '--after-cursor', $cursor );
	} else {
		# a fresh start reads only from now, not the whole history
		push( @cmd, '--lines', '0' );
	}

	push( @cmd, @{ $self->{watchers}{$watcher_name}{journal_matches} } );

	return @cmd;
} ## end sub _journal_cmd

# starts a journalctl for a journal watcher under a
# POE::Wheel::Run::DaemonHelper, which from then on restarts it whenever it
# exits. a restart waits for 1 second, doubling each time up to 60, and starts
# over at 1 when it had run over a minute. each restart carries on from the
# cursor of the last line. must be called from within the tailing session, as
# what it says is handled by the states of that. a no-op when the watcher
# already has one or the galla is stopping
#
# args:
#   $watcher_name :: the name of a journal watcher
#
# returns:
#   nothing. the DaemonHelper is put in journal_helper of the watcher
#
# example:
#   $self->_start_journal('sshd');
sub _start_journal {
	my ( $self, $watcher_name ) = @_;

	my $ident   = 'galla-' . $self->{name};
	my $watcher = $self->{watchers}{$watcher_name};

	if ( defined( $watcher->{journal_helper} ) || $self->{stopping} ) {
		return;
	}

	# the callbacks are called from the session of the DaemonHelper, so lines
	# are sent on to this one to be handled the same as those of a file
	my $session_id = $poe_kernel->get_active_session->ID;

	$watcher->{journal_helper} = POE::Wheel::Run::DaemonHelper->new(
		'program'       => [ $self->_journal_cmd($watcher_name) ],
		'initial_delay' => 1,
		'max_delay'     => 60,
		'reset_after'   => 60,
		# the below log it as of the galla instead
		'status_syslog' => 0,
		'start_cb'      => sub {
			my ($helper) = @_;
			log_drek(
				'info',
				'following the journal for the watcher "'
					. $watcher_name . '"... '
					. join( ' ', @{ $helper->program } ),
				undef, $ident
			);
			return;
		},
		'stdout_cb' => sub {
			my ( undef, $line ) = @_;
			$poe_kernel->call( $session_id, 'journal_stdout', $line, $watcher_name );
			return;
		},
		'stderr_cb' => sub {
			my ( undef, $line ) = @_;
			$poe_kernel->call( $session_id, 'journal_stderr', $line, $watcher_name );
			return;
		},
		'exit_cb' => sub {
			my ( $helper, undef, undef, $delay ) = @_;
			# undef once stop_tails has called off restarts
			if ( !defined($delay) ) {
				return;
			}
			log_drek( 'err',
				'journalctl for the watcher "' . $watcher_name . '" exited, restarting in ' . $delay . ' seconds',
				undef, $ident );
			# built again as the cursor to carry on from is part of it, and with
			# the old one what has been read since would be handled twice
			$helper->program( 'program' => [ $self->_journal_cmd($watcher_name) ] );
			return;
		},
	);
	$watcher->{journal_helper}->create_session;

	return;
} ## end sub _start_journal

# the journal_stdout state... one JSON line from a watcher's journalctl.
# the __CURSOR is pulled out for a clean resume, then the line goes to
# _handle_line with a source of journal plus its matches, as there is no
# file to name. a line that comes once stop_tails has let go of the journalctl
# is dropped
#
# args:
#   ARG0 :: the line journalctl wrote
#   ARG1 :: the name of the journal watcher it is for
#
# returns:
#   nothing
#
# example:
#   # from the stdout_cb _start_journal sets
#   $poe_kernel->call( $session_id, 'journal_stdout', $line, $watcher_name );
sub _poe_journal_stdout {
	my ( $self, $line, $watcher_name ) = @_[ OBJECT, ARG0, ARG1 ];

	if ( !defined( $self->{watchers}{$watcher_name}{journal_helper} ) ) {
		return;
	}

	chomp($line);

	# grab the cursor for a clean resume before handing the line off... a
	# cheap targeted pull rather than a full decode
	if ( $line =~ /"__CURSOR"\s*:\s*"((?:[^"\\]|\\.)*)"/ ) {
		my $cursor = $1;
		$cursor =~ s/\\(["\\])/$1/g;
		$self->{journal_cursors}{$watcher_name} = $cursor;
	}

	# the source for the EVE log... a journal watcher has no file
	my $matches = $self->{watchers}{$watcher_name}{journal_matches};
	my $source  = 'journal' . ( @{$matches} ? ':' . join( ',', @{$matches} ) : '' );

	$self->_handle_line( $watcher_name, $line, $source );

	return;
} ## end sub _poe_journal_stdout

# the journal_stderr state... logs whatever a watcher's journalctl said on
# stderr as a err. a line that comes once stop_tails has let go of the
# journalctl is dropped
#
# args:
#   ARG0 :: the stderr line
#   ARG1 :: the name of the journal watcher it is for
#
# returns:
#   nothing
#
# example:
#   # from the stderr_cb _start_journal sets
#   $poe_kernel->call( $session_id, 'journal_stderr', $line, $watcher_name );
sub _poe_journal_stderr {
	my ( $self, $line, $watcher_name ) = @_[ OBJECT, ARG0, ARG1 ];

	if ( !defined( $self->{watchers}{$watcher_name}{journal_helper} ) ) {
		return;
	}
	chomp($line);
	log_drek( 'err', 'journalctl for the watcher "' . $watcher_name . '" said... ' . $line,
		undef, 'galla-' . $self->{name} );

	return;
} ## end sub _poe_journal_stderr

# the got_line state... a line from a followed file, handed to
# _handle_line with the file as its source. a line from a wheel no longer
# mapped, one let go of by a stop, is ignored
#
# args:
#   ARG0 :: the line, newline already stripped by the wheel
#   ARG1 :: the ID of the watcher's POE::Wheel::ExtendedFollowTail
#   ARG2 :: the file it is of
#
# returns:
#   nothing
#
# example:
#   # POE::Wheel::ExtendedFollowTail fires it as its InputEvent
#   'InputEvent' => 'got_line',
sub _poe_got_line {
	my ( $self, $line, $wheel_id, $file ) = @_[ OBJECT, ARG0, ARG1, ARG2 ];

	my $watcher_name = $self->{tail_to_watcher}{$wheel_id};
	if ( !defined($watcher_name) ) {
		return;
	}

	$self->_handle_line( $watcher_name, $line, $file );

	return;
} ## end sub _poe_got_line

# the tail_error state... logs a error following a file as a err, naming the
# watcher, or unknown when the wheel is not mapped. the wheel is left be
#
# args:
#   ARG0 :: the operation that failed, such as read
#   ARG1 :: the errno number
#   ARG2 :: the error string
#   ARG3 :: the ID of the wheel
#
# returns:
#   nothing
#
# example:
#   # POE::Wheel::ExtendedFollowTail fires it as its ErrorEvent
#   'ErrorEvent' => 'tail_error',
sub _poe_tail_error {
	my ( $self, $operation, $errnum, $errstr, $wheel_id ) = @_[ OBJECT, ARG0 .. ARG3 ];

	my $watcher_name = $self->{tail_to_watcher}{$wheel_id} // 'unknown';

	log_drek(
		'err',
		'tail error for the watcher "'
			. $watcher_name
			. '" during '
			. $operation . '... '
			. $errstr . ' ('
			. $errnum . ')',
		undef,
		'galla-' . $self->{name}
	);

	return;
} ## end sub _poe_tail_error

# the tail_reset state... logs that a followed file was reset, most likely
# rotated, the wheel itself reopening it
#
# args:
#   ARG0 :: the ID of the wheel
#
# returns:
#   nothing
#
# example:
#   # POE::Wheel::ExtendedFollowTail fires it as its ResetEvent
#   'ResetEvent' => 'tail_reset',
sub _poe_tail_reset {
	my ( $self, $wheel_id ) = @_[ OBJECT, ARG0 ];

	my $watcher_name = $self->{tail_to_watcher}{$wheel_id} // 'unknown';

	log_drek( 'info', 'the log of the watcher "' . $watcher_name . '" was reset... rotated?',
		undef, 'galla-' . $self->{name} );

	return;
} ## end sub _poe_tail_reset

# the tail_follow state... logs that a file is now being followed, and ahead of
# that the offset when it is not from the end, or as a err that it is not there
# yet, in which case the wheel waits on it. the galla rules of Log::Munger decode
# these and the one of tail_reset, so the wording is not to be changed lightly
#
# args:
#   ARG0 :: the ID of the wheel
#   ARG1 :: the file
#   ARG2 :: the offset it is being read from, undef for the end or for one that
#           is not there
#
# returns:
#   nothing
#
# example:
#   # POE::Wheel::ExtendedFollowTail fires it as its FollowEvent
#   'FollowEvent' => 'tail_follow',
sub _poe_tail_follow {
	my ( $self, $wheel_id, $file, $offset ) = @_[ OBJECT, ARG0, ARG1, ARG2 ];

	my $ident        = 'galla-' . $self->{name};
	my $watcher_name = $self->{tail_to_watcher}{$wheel_id} // 'unknown';

	if ( defined($offset) ) {
		log_drek( 'info', 'resuming "' . $file . '" at offset ' . $offset . ' for the watcher "' . $watcher_name . '"',
			undef, $ident );
	} elsif ( !-e $file ) {
		log_drek( 'err', 'the log "' . $file . '" of the watcher "' . $watcher_name . '" does not exist yet',
			undef, $ident );
	}
	log_drek( 'info', 'following "' . $file . '" for the watcher "' . $watcher_name . '"', undef, $ident );

	return;
} ## end sub _poe_tail_follow

# the tail_unfollow state... logs that a file no glob matches any more has been
# let go of
#
# args:
#   ARG0 :: the ID of the wheel
#   ARG1 :: the file
#
# returns:
#   nothing
#
# example:
#   # POE::Wheel::ExtendedFollowTail fires it as its UnfollowEvent
#   'UnfollowEvent' => 'tail_unfollow',
sub _poe_tail_unfollow {
	my ( $self, $wheel_id, $file ) = @_[ OBJECT, ARG0, ARG1 ];

	my $watcher_name = $self->{tail_to_watcher}{$wheel_id} // 'unknown';

	log_drek( 'info', 'no longer following "' . $file . '" for the watcher "' . $watcher_name . '"... unmatched',
		undef, 'galla-' . $self->{name} );

	return;
} ## end sub _poe_tail_unfollow

# the sweep state, every ten seconds... runs _sweep, checkpoints when the checkpoint interval has passed, and schedules
# itself again. once stopping it does nothing and stops rescheduling, so
# the session can end
#
# args:
#   KERNEL :: the POE kernel
#
# returns:
#   nothing
#
# example:
#   $kernel->delay( 'sweep', 10 );
sub _poe_sweep {
	my ( $self, $kernel ) = @_[ OBJECT, KERNEL ];

	if ( $self->{stopping} ) {
		return;
	}

	$self->_sweep;

	# checkpoint the tablets on the configured cadence
	if ( $self->{checkpoint} && ( time - $self->{last_checkpoint} ) >= $self->{checkpoint} ) {
		$self->checkpoint;
	}

	$kernel->delay( 'sweep', 10 );

	return;
} ## end sub _poe_sweep

# the join_flush state, every second while any watcher has a joiner...
# flushes the join buffers gone quiet past their flush_after and schedules
# itself again. once stopping it does nothing and stops rescheduling
#
# args:
#   KERNEL :: the POE kernel
#
# returns:
#   nothing
#
# example:
#   $kernel->delay( 'join_flush', 1 );
sub _poe_join_flush {
	my ( $self, $kernel ) = @_[ OBJECT, KERNEL ];

	if ( $self->{stopping} ) {
		return;
	}

	$self->_flush_stale_join_buffers;
	$kernel->delay( 'join_flush', 1 );

	return;
} ## end sub _poe_join_flush

# tears the tail wheels down so the session can end and the kernel can exit.
# the stop_tails state... flushes every join buffer, drops the tail wheels,
# TERMs each journalctl with it not to be restarted, empties the tail map, shuts the DNS client, then
# clears the alarms and the session alias
#
# args:
#   KERNEL :: the POE kernel
#
# returns:
#   nothing
#
# example:
#   $poe_kernel->post( 'galla-tails-' . $self->{name}, 'stop_tails' );
sub _poe_stop_tails {
	my ( $self, $kernel ) = @_[ OBJECT, KERNEL ];

	# whatever record a joiner is midway through gathering goes through the
	# pipeline whole, so a clean stop drops nothing buffered
	$self->_flush_stale_join_buffers(1);

	foreach my $watcher ( values( %{ $self->{watchers} } ) ) {
		$watcher->{tail} = undef;
		if ( defined( $watcher->{journal_helper} ) ) {
			$watcher->{journal_helper}->restart_ctl( 'restart_ctl' => 0 );
			$watcher->{journal_helper}->kill( 'signal' => 'TERM' );
			$watcher->{journal_helper} = undef;
		}
	}
	$self->{tail_to_watcher} = {};

	# the DNS client holds this session alive while a query is in flight...
	# shutting it down lets go, the pending answers discarded
	if ( defined( $self->{dns_client} ) ) {
		$self->{dns_client}->shutdown;
		$self->{dns_client} = undef;
	}

	$kernel->alarm_remove_all;
	$kernel->alias_remove( 'galla-tails-' . $self->{name} );

	return;
} ## end sub _poe_stop_tails

#
# the actual line handling... plain methods so they are testable with out
# the POE side running
#

# ticks a stat by name... the galla-wide count always, plus the per
# watcher and per rule breakdowns when those are known
#
# args:
#   $key          :: the stat to tick, such as 'lines' or 'bans'
#   $watcher_name :: the watcher to also tick it under, or undef
#   $rule_name    :: the rule to also tick it under, or undef
#
# returns:
#   nothing
#
# example:
#   $self->_tick( 'matched', 'auth', 'sshd' );
sub _tick {
	my ( $self, $key, $watcher_name, $rule_name ) = @_;

	$self->{stats}{$key}++;
	if ( defined($watcher_name) ) {
		$self->{stats}{per_watcher}{$watcher_name}{$key}++;
	}
	if ( defined($rule_name) ) {
		$self->{stats}{per_rule}{$rule_name}{$key}++;
	}

	return;
} ## end sub _tick

# handles a single physical line from the log of the specified watcher...
# a watcher with a joiner glues continuation lines onto their head line
# ahead of the parser, so what the rules judge is one logical record. a
# unknown watcher is ignored. with no joiner the line goes straight to
# _process_record... with one, a continuation is buffered onto its head
# (flushing at max_lines) and a head line flushes the last record and
# starts a new buffer
#
# args:
#   $watcher_name :: the watcher the line came in on
#   $line         :: the physical line
#   $source       :: where it came from, the file path or the journal
#                    source string, may be undef
#
# returns:
#   whatever _process_record returned when there is no joiner, else
#   nothing
#
# example:
#   $self->_handle_line( 'auth', $line, '/var/log/auth.log' );
sub _handle_line {
	my ( $self, $watcher_name, $line, $source ) = @_;

	my $watcher = $self->{watchers}{$watcher_name};
	if ( !defined($watcher) ) {
		return;
	}

	$self->_tick( 'lines', $watcher_name );

	my $join = $watcher->{join};
	if ( !defined($join) ) {
		return $self->_process_record( $watcher_name, $line, $source );
	}

	# buffers are per source as continuation only means adjacency within
	# one file, and several files may feed one watcher interleaved
	my $source_key = $source // '';
	my $buffer     = $self->{join_buffers}{$watcher_name}{$source_key};

	if ( defined($buffer) && $line =~ $join->{continuation} ) {
		push( @{ $buffer->{lines} }, $line );
		$buffer->{last_seen} = time;
		if ( scalar( @{ $buffer->{lines} } ) >= $join->{max_lines} ) {
			$self->_flush_join_buffer( $watcher_name, $source_key );
		}
		return;
	}

	# a head line... the record before it is whole, so flush it, then
	# buffer this one awaiting its continuations... a continuation with
	# no head to glue to, like starting mid record, heads its own
	$self->_flush_join_buffer( $watcher_name, $source_key );
	$self->{join_buffers}{$watcher_name}{$source_key}
		= { 'lines' => [$line], 'source' => $source, 'last_seen' => time };

	return;
} ## end sub _handle_line

# flushes one join buffer through the pipeline as a single record, the
# physical lines glued with newlines... a record of more than one line
# ticks joined
#
# args:
#   $watcher_name :: the watcher the buffer belongs to
#   $source_key   :: the buffer's source, the empty string for undef
#
# returns:
#   what _process_record returned, or nothing when there was no buffer
#
# example:
#   $self->_flush_join_buffer( 'mail', '/var/log/maillog' );
sub _flush_join_buffer {
	my ( $self, $watcher_name, $source_key ) = @_;

	my $buffer = delete( $self->{join_buffers}{$watcher_name}{$source_key} );
	if ( !defined($buffer) ) {
		return;
	}
	if ( scalar( @{ $buffer->{lines} } ) > 1 ) {
		$self->_tick( 'joined', $watcher_name );
	}

	return $self->_process_record( $watcher_name, join( "\n", @{ $buffer->{lines} } ), $buffer->{source} );
} ## end sub _flush_join_buffer

# flushes every join buffer not fed since its watcher's flush_after ago...
# ran on the joiner tick, and forced by the stop path so nothing buffered
# is dropped on a clean stop. a buffer whose watcher has lost its joiner
# is flushed too
#
# args:
#   $force :: true flushes every buffer regardless of age, optional
#
# returns:
#   nothing
#
# example:
#   $self->_flush_stale_join_buffers;     # the tick
#   $self->_flush_stale_join_buffers(1);  # on stop
sub _flush_stale_join_buffers {
	my ( $self, $force ) = @_;

	my $now = time;
	foreach my $watcher_name ( sort( keys( %{ $self->{join_buffers} } ) ) ) {
		my $join = $self->{watchers}{$watcher_name}{join};
		foreach my $source_key ( sort( keys( %{ $self->{join_buffers}{$watcher_name} } ) ) ) {
			my $buffer = $self->{join_buffers}{$watcher_name}{$source_key};
			if ( $force || !defined($join) || ( $now - $buffer->{last_seen} ) >= $join->{flush_after} ) {
				$self->_flush_join_buffer( $watcher_name, $source_key );
			}
		}
	}

	return;
} ## end sub _flush_stale_join_buffers

# the most distinct values one watcher's rule index will hold before it is
# thrown away and refilled. the value comes off the log line, so a hostile
# or broken producer can chisel a fresh one per line and the index must not
# grow with it... a real watcher sees a handful, and the whole shipped rule
# set names well under a hundred daemons
my $rule_index_max = 1024;

# picks the field a watcher's rules discriminate on best, the one its rule
# index is keyed by, or undef when they offer nothing worth keying on.
#
# The daemon is the field for a syslog watcher and needs no election... every
# syslog rule carries a daemons list and the parser always yields the daemon,
# so it is taken whenever any rule gates on one. Otherwise each rule is asked
# for the field equalities its gate makes mandatory... a hash of field name to
# the set of values that field may hold, empty for a rule offering none... and
# the most selective field wins.
#
# Selective, not popular. The field the most rules name is not the field that
# thins the list most: on a suricata watcher every rule pins event_type and
# nearly every rule pins alert.category, but event_type takes the one value
# alert across the whole set where alert.category takes one per rule. Keying
# on the first hands a line every rule back, keying on the second hands it
# one or two. So each candidate field is scored by the average candidate
# count it would yield... the rules pinning nothing on it, which every line
# reaches, plus the rules pinning it spread over the distinct values they pin
# between them. Lowest wins, ties going to the lexically first so the choice
# is deterministic across restarts. Any field at all beats none, the score
# being an upper bound that counts only the values some rule pins... a record
# whose value no rule pins reaches no rule and costs nothing, which the
# average does not see. undef comes back only when no rule pins anything.
#
# Args...
#
#    - bindings :: The watcher's arrayref of bindings, of which only the
#          rule of each is read.
#
# Returns the field name as a plain string, the reserved '%%%DAEMON%%%' for
# the syslog daemon (which is a field of the parsed envelope rather than of
# the record's field space), or undef for a watcher with nothing to index on,
# whose lines are then offered to every rule as they were before.
#
# example:
#    my $field = _index_field( \@bindings );
#    # '%%%DAEMON%%%' for a syslog watcher, 'alert.category' for a suricata one
sub _index_field {
	my ($bindings) = @_;

	my %pinning;
	my %values;
	foreach my $binding ( @{$bindings} ) {
		my $rule_obj = $binding->{rule};
		# a rule that gates on a daemon settles it... a daemons list is
		# required of the one type that has one and names few daemons each,
		# so nothing a gate could offer beats it
		if ( !$rule_obj->accepts_daemon(undef) ) {
			return '%%%DAEMON%%%';
		}
		my $discriminators = $rule_obj->gate_discriminators;
		foreach my $field ( keys( %{$discriminators} ) ) {
			$pinning{$field}++;
			foreach my $value ( keys( %{ $discriminators->{$field} } ) ) {
				$values{$field}{$value} = 1;
			}
		}
	} ## end foreach my $binding ( @{$bindings} )

	my $best;
	my $best_score;
	foreach my $field ( sort( keys(%pinning) ) ) {
		my $distinct = scalar( keys( %{ $values{$field} } ) );
		# no value at all is rules asking one field for two things at once,
		# which no record is and so none of them is ever a candidate
		my $pinned_share = $distinct ? $pinning{$field} / $distinct : 0;
		my $score        = ( scalar( @{$bindings} ) - $pinning{$field} ) + $pinned_share;
		if ( !defined($best_score) || $score < $best_score ) {
			$best       = $field;
			$best_score = $score;
		}
	} ## end foreach my $field ( sort( keys(%pinning) ) )

	return $best;
} ## end sub _index_field

# the bindings whose rule a record could possibly match, in order, from the
# watcher's rule index... what _process_record walks instead of every rule on
# the watcher.
#
# Both halves rest on the same contract: a rule the index leaves out would
# have refused the line before doing or remembering anything, so skipping the
# walk and making it are the same judgment. A syslog rule is indexed by the
# daemons gates that lead its list, where nothing has been asked ahead of
# them. A json rule only offers a discriminator when it has no capture,
# ignore, key, or track gate, since each of those does or keeps something for
# a record its gate gate refuses... a capture judges on its own tests and can
# complete a deferred offense. Nor does one offer what a gate gate below a
# extract, a match, or the like pins, that field maybe being one the rule made
# and no record has. Nothing is indexed on a gate it can fire around.
#
# Args...
#
#    - watcher :: The watcher hash, the one out of $self->{watchers}.
#
#    - parsed :: The parsed record, as Log::Parser handed it back.
#          The index field is read from its envelope for the daemon, from its
#          flattened fields otherwise.
#
# Returns an arrayref of the watcher's bindings, in the order the watcher
# holds them, so walking it keeps the config's rule order and with it the
# overlap semantics. A watcher with no index field returns every binding,
# built once and held, so it walks exactly what it always did.
#
# example:
#    foreach my $binding ( @{ $self->_rule_candidates( $watcher, $parsed ) } ) { ... }
sub _rule_candidates {
	my ( $self, $watcher, $parsed ) = @_;

	my $field = $watcher->{index_field};
	my $daemon;
	my $value;
	if ( !defined($field) ) {
		# nothing to key on... one list, every rule, built once
		$value = '';
	} elsif ( $field eq '%%%DAEMON%%%' ) {
		$daemon = $parsed->{daemon};
		$value  = $daemon;
	} elsif ( is_plain_hashref( $parsed->{fields} ) ) {
		$value = $parsed->{fields}{$field};
	}

	# undef is a key in its own right, and one no value can collide with... a
	# record simply missing the indexed field hits it, and is answered the
	# same way the rules themselves would answer it
	my $key = defined($value) ? $value : "\0undef";

	my $cached = $watcher->{rule_index}{$key};
	if ( defined($cached) ) {
		return $cached;
	}

	my @candidates;
	foreach my $binding ( @{ $watcher->{bindings} } ) {
		if ( !defined($field) ) {
			push( @candidates, $binding );
			next;
		}
		if ( $field eq '%%%DAEMON%%%' ) {
			if ( $binding->{rule}->accepts_daemon($daemon) ) {
				push( @candidates, $binding );
			}
			next;
		}

		# a rule naming no value for the indexed field constrains it not at
		# all, so it is a candidate for every line... only one that pins the
		# field is asked whether this value is among what it pins
		my $pinned = $binding->{rule}->gate_discriminators->{$field};
		if ( !defined($pinned) || ( defined($value) && $pinned->{$value} ) ) {
			push( @candidates, $binding );
		}
	} ## end foreach my $binding ( @{ $watcher->{bindings} })

	if ( scalar( keys( %{ $watcher->{rule_index} } ) ) >= $rule_index_max ) {
		$watcher->{rule_index} = {};
	}
	$watcher->{rule_index}{$key} = \@candidates;

	return \@candidates;
} ## end sub _rule_candidates

# handles a single logical record... the whole line for most watchers, the
# joined lines for one with a joiner. parses it, ticking unparsed when the
# parser gives up, then walks the candidate rules in config order... each
# rule's line gates, then per offense its offense gates, counting the
# survivors via _register_hit, draining the crossings that raised, and
# emitting the found, noted, or sighting event when no crossing stood in
# for it. the watcher's overlap setting decides whether a consuming rule
# ends the walk (first), demotes the later ones (shadow), or neither (all)
#
# args:
#   $watcher_name :: the watcher the record came in on
#   $line         :: the record, newline-joined when a joiner glued it
#   $source       :: the file path or journal source string, may be undef
#
# returns:
#   nothing
#
# example:
#   $self->_process_record( 'auth', $line, '/var/log/auth.log' );
sub _process_record {
	my ( $self, $watcher_name, $line, $source ) = @_;

	my $watcher = $self->{watchers}{$watcher_name};
	if ( !defined($watcher) ) {
		return;
	}

	my $parsed = Log::Parser::parse( $watcher->{parser}, $line );
	if ( !defined($parsed) ) {
		$self->_tick( 'unparsed', $watcher_name );
		return;
	}

	my $now = time;

	# the record's position in its own file, for the staged rules whose
	# skip bound counts intervening lines... keyless staging slots by the
	# source too
	my $seq_source = $source // '';
	my $line_ctx   = {
		'seq'    => ++$self->{line_seqs}{$watcher_name}{$seq_source},
		'source' => $seq_source,
		# carried so the rules do not each call time per line
		'now' => $now,
		# the live tracked-record store, read by a rule's tracked and
		# not_tracked gates and written by its track gates
		'tracked' => $self->{tracked},
	};

	# rules are checked in order and, under the default overlap of first,
	# the first to match wins, so a line matching more than one rule only
	# counts once... except a rule whose mark gates veto and a mark_only
	# rule that only brands do not consume the line, so matching falls
	# through to the later rules. under overlap shadow the first rule to
	# consume keeps the real judgment and every later firing rule is
	# demoted to observe mode for the hit, a noted counting into the
	# shadow buckets; under overlap all every firing rule judges for
	# real. the
	# watcher name scopes any correlation state, as keys like conn ids
	# are only unique within one log.
	#
	# only the rules this record could match are walked, in their config
	# order... the rest would have vetoed on their daemon gate or their
	# indexed field before doing or remembering anything, so not calling
	# them is the same judgment for a fraction of the work. see
	# _rule_candidates
	my $overlap = $watcher->{settings}{overlap};
	my $demoted = 0;
	my $metered = 0;
	foreach my $binding ( @{ $self->_rule_candidates( $watcher, $parsed ) } ) {
		my $rule_obj  = $binding->{rule};
		my $rule_name = $binding->{name};

		# the line goes down the rule's gates of the line phase, in the order
		# the rule wrote them, which leaves standing the offense it made and
		# any a earlier line left waiting on this one... a capture line may
		# complete several at once
		my $offenses = $rule_obj->walk_line( $binding->{gates}, $parsed, $watcher_name, $line_ctx );
		if ( !@{$offenses} ) {
			next;
		}

		# a track_only rule is mark_only's sibling... it harvests, never
		# counts, and does not consume the line. one flag drives both, a rule
		# declaring either being a harvest rule as far as counting goes
		my $track_only   = $rule_obj->track_only;
		my $mark_only    = $rule_obj->mark_only || $track_only;
		my $is_detection = $rule_obj->is_detection;

		# observe mode, as the binding resolved it for the rule on this watcher
		my $eve_only       = $binding->{eve_only};
		my $track_only_eve = $watcher->{settings}{track_only_eve_store};

		my $consumed = 0;
		foreach my $one ( @{$offenses} ) {
			# the offense goes down the gates of the offense phase, in the order
			# the rule wrote them... the ones that read it, the naming of who it
			# counts against, the ones keyed by the offender, and the brands. a
			# veto means the rule did not really fire, so it brands nobody,
			# emits nothing, and does not consume the line, which falls through
			# to the later rules... the legit crawler the reverse_dns gate
			# cleared, say. one that got as far as its naming matched, whatever
			# became of its offenders after
			$one->{now}    = $now;
			$one->{set}    = [];
			$one->{lifted} = [];
			$one->{usedns} = $watcher->{usedns_subjects};
			$one->{scope}  = $watcher_name;
			my $stands = Log::Gate::walk_offense( $binding->{gates}, $one );
			if ( $one->{named} ) {
				$self->_tick( 'matched', $watcher_name, $rule_name );

				# what the pressure gates read... a line a banning rule named a
				# offender on, once however many rules did, and only metered
				# when some gate reads it. a rule that only sights or only
				# brands is no sign of a attack
				if ( $self->{pressure_window} && !$metered && !$is_detection && !$mark_only ) {
					$metered = 1;
					$self->{pressure_meter}{$watcher_name}{ $now - ( $now % 10 ) }++;
				}
			} ## end if ( $one->{named} )
			if ( !$stands ) {
				next;
			}

			# the EVE context for this match, shared by the found event and
			# any banish it triggers... the binding is what the event says of
			# the rule, and watcher and rule_name ride along for the stats and
			# the ledger
			my $context = {
				'source' => $source,
				'raw'    => $line,
				'parsed' => $parsed,
				'found'  => $one->{data},
				'stages' => $one->{stages},
				# what the rule's weigh gates multiplied the weight of its hits by
				'weight_times' => $one->{weight_times},
				'binding'      => $binding,
				'rule_name'    => $rule_name,
				'watcher'      => $watcher_name,
			};

			# who the offense is left counting against, once the walk is
			# done... the offenders are settled here when no gate had cause to,
			# any hostname among them handled as the watcher's usedns has it,
			# and each value kept once however many vars named it, as one line
			# is one piece of evidence about a address. a detection rule
			# banishes nobody, so it has subjects and no offenders
			my @survivors = @{ Log::Gate::settle_offenders($one) };

			# what each var named, and what each is worth once counted... read
			# by _eve_fields into subject_vars and subject_vars_scores. the var
			# that held a value travels beside it, so every event this result
			# raises can say which var named what and what each one is worth
			# instead of promoting a single scalar that has to misdescribe the
			# rest. the score map is filled as the offenders are registered
			# below, and the context holds it by reference, so a event built
			# from a copy of this context still sees the whole of it
			$context->{subjects}        = $one->{subjects} // [];
			$context->{subject_scores}  = {};
			$context->{subject_crossed} = {};

			# settle who is counted, how, and whether the line is consumed
			my @to_count;
			my $count_eve_only = $eve_only;
			if ($is_detection) {
				# detection-only... each subject counts into the shadow buckets
				# and never banishes. a subject crossing threshold raises a
				# sighted, a match itself is a sighting. it consumes the line
				# the same as any firing non-mark_only rule
				@to_count = uniqstr( map { $_->{value} } @{ $context->{subjects} } );
				$consumed = 1;
			} else {
				# only a survivor is counted, so only a survivor earns a score
				# entry... a subject a gate vetoed keeps its place in
				# subject_vars with nothing beside it in subject_vars_scores,
				# which is that veto on the record. a mark_only rule only
				# brands, counting nobody and not consuming
				if ( !$mark_only ) {
					@to_count = @survivors;
					if ($demoted) {
						# a later firing rule under overlap shadow... the line
						# already counted for real through the winner, so this
						# hit is handled as observe mode would handle it,
						# eve_only forced on: it counts into the same shadow
						# buckets observe mode fills, where it can neither
						# cause nor delay a real ban, its crossing raising a
						# alert, and ignore_ips is honored on the way in just
						# as for a real judgment
						$count_eve_only = 1;
						$self->_tick( 'demoted', $watcher_name, $rule_name );
					} else {
						$consumed = 1;
					}
				} ## end if ( !$mark_only )
			} ## end else [ if ($is_detection) ]

			my ( $set, $lifted ) = ( $one->{set}, $one->{lifted} );
			$context->{marks_set} = $set;
			$context->{unmarked}  = $lifted;

			# the crossings this result raises, held on the context until the
			# last subject has been counted... see _defer_crossing
			$context->{crossings} = [];

			my $score;
			foreach my $subject_value (@to_count) {
				my $registered = $self->_register_hit( $binding, $subject_value, $context, $count_eve_only );
				if ( defined($registered) ) {
					$context->{subject_scores}{$subject_value} = $registered;
					$score //= $registered;
				}
			}

			# a subject that crossed raised a terminal event (banish, alert, or
			# sighted, per-IP or subnet) that already stands for the match, so
			# the routine found/noted/sighting is then redundant
			my $terminal = @{ $context->{crossings} } ? 1 : 0;

			# every subject is counted and the score map is whole, so the
			# crossings held back may act now and write it entire
			$self->_drain_crossings($context);

			# a track_only rule's own events are largely monitoring noise, so
			# they are gated behind track_only_eve_store. it never counts and so
			# can never cross a threshold, which leaves the routine event as all
			# it can raise here and makes the gating complete... the rule that
			# reads the record and fires still carries its full payload
			if ( !$terminal && !( $track_only && !$track_only_eve ) ) {
				# observe mode colors the match event noted, not found, and a
				# demoted match reads as observe mode. a mark_only rule brands
				# the same before and after the winner, so it keeps its found
				# either way
				my $event = 'found';
				if ($is_detection) {
					$event = 'sighting';
				} elsif ( $eve_only || ( $demoted && !$mark_only ) ) {
					$event = 'noted';
				}
				$self->_eve_emit( $event, $self->_eve_fields( $context, $score, $set, $lifted ) );
			} ## end if ( !$terminal && !( $track_only && !$track_only_eve...))
		} ## end foreach my $one ( @{$offenses} )

		if ($consumed) {
			if ( !defined($overlap) || $overlap eq 'first' ) {
				last;
			}
			if ( $overlap eq 'shadow' ) {
				# the real judgment has been made... every later firing rule
				# is demoted to observe mode
				$demoted = 1;
			}
			# overlap all just keeps going, every firing rule judging for real
		} ## end if ($consumed)
	} ## end foreach my $binding ( @{ $self->_rule_candidates...})

	return;
} ## end sub _process_record

# builds the raw/parsed/found/rule/path/score fields of a EVE event from a
# match context... only assembled when the EVE log is on.
#
# args:
#   $context :: the match context _process_record built. reads source, raw,
#               parsed, found, stages, threshold, and binding, the last for
#               the rule and for what every event of it says of the rule
#   $score   :: the offender's accumulated weighted score, equal to the raw
#               hit tally when no weights are in play, or undef where nothing
#               was counted
#   $set     :: arrayref of the brands the match set, defaulting to the
#               context's marks_set
#   $lifted  :: arrayref of the brands the match lifted, defaulting to the
#               context's unmarked
#
# returns a hashref of the fields, a empty one when the EVE log is off.
#
# example:
#   my $fields = $self->_eve_fields( $context, $score );
sub _eve_fields {
	my ( $self, $context, $score, $set, $lifted ) = @_;

	if ( !$self->{eve_enable} ) {
		return {};
	}

	# the brands set and lifted default off the context, so a terminal event
	# (a banish, an alert, a sighted) carries them the same as the found it
	# now stands in for... the found path still passes them explicitly
	$set    //= $context->{marks_set};
	$lifted //= $context->{unmarked};
	# each key as the captures it was made of read, and not as the store escapes it
	foreach my $brands ( $set, $lifted ) {
		if ( !defined($brands) ) {
			next;
		}
		$brands = [
			map {
				{ %{$_}, 'key' => join( "\x1f", Log::Gate::Marks::split_key( $_->{key} ) ) }
			} @{$brands}
		];
	} ## end foreach my $brands ( $set, $lifted )

	# the flow's endpoints and the account it was about, lifted to the top level
	# from the found data under the vars the rule names or the src_ip / dest_ip
	# / src_port / dest_port / user defaults... all five always emitted, null
	# when the named var is absent, so a consumer can lean on them being there
	my $found   = is_plain_hashref( $context->{found} ) ? $context->{found} : {};
	my $binding = $context->{binding};
	my $rule    = $binding->{rule};
	my $tracked = $self->_track_eve( $rule, $found, time );

	# a rule that keeps what it found out of the tablets may keep the line it
	# was found in out of the log as well, the stages' lines with it
	my $with_line = $rule->eve_line;
	my $stages    = $context->{stages};
	if ( defined($stages) && !$with_line ) {
		$stages = [ map { my %hit = %{$_}; delete( $hit{line} ); \%hit } @{$stages} ];
	}

	return {
		defined( $context->{source} ) ? ( 'path' => $context->{source} ) : (),
		$with_line
		? (
			'raw'    => $self->_eve_raw( $context->{raw} ),
			'parsed' => $self->_eve_parsed( $context->{parsed} ),
			)
		: (),
		'found' => $context->{found},
		# a staged rule's whole story... each stage hit's index, epoch, and
		# line, the raw above being only the final one
		defined($stages) ? ( 'stages' => $stages ) : (),
		'src_ip'    => $found->{ $rule->src_ip_var },
		'dest_ip'   => $found->{ $rule->dest_ip_var },
		'src_port'  => _eve_port( $found->{ $rule->src_port_var } ),
		'dest_port' => _eve_port( $found->{ $rule->dest_port_var } ),
		'user'      => $found->{ $rule->user_var },
		# what each ban_var or detection_var named, and what each is worth
		$self->_subject_var_fields($context),
		# what the event says of the rule, the same for every event of the
		# rule on this watcher and so built when the two were bound... msg,
		# gid, sid, rev, and rule always, and severity, category, references,
		# and attack when set
		%{ $binding->{eve} },
		defined($score) ? ( 'score' => $score ) : (),
		# the score the offender had to reach, so the event reads on its own...
		# absent along with the score when nothing was counted, a mark_only rule
		# or a result whose every candidate was ignored or internal
		defined( $context->{threshold} )   ? ( 'threshold' => $context->{threshold} ) : (),
		( defined($set) && @{$set} )       ? ( 'marks_set' => $set )                  : (),
		( defined($lifted) && @{$lifted} ) ? ( 'unmarked'  => $lifted )               : (),
		# the tracked records this result rides, read live... vars per track
		# name the record's accumulated fields, key the id that found it
		defined($tracked) ? ( 'tracked' => $tracked ) : (),
	};
} ## end sub _eve_fields

# writes a match's subjects out as the three var-keyed EVE fields... what each
# var named, what each is worth, and which of them crossed. a rule may name
# several ban_vars or several detection_vars, and a usedns resolution may turn
# one of them into several addresses, so the offense is a list and the event
# says so rather than promoting one scalar that would have to misdescribe the
# rest of it.
#
# args:
#   $context :: the match context. reads subjects, the arrayref of
#               { var, value, hostname } records _process_record built,
#               subject_scores, the hashref of counted value => live score it
#               filled while registering them, and subject_crossed, the
#               hashref of crossing value => the threshold it reached.
#               hostname is set only where usedns resolved a name into the
#               addresses it answered with
#
# returns a list of key/value pairs to splat into a EVE record, empty when the
# context has no subjects... a recidive escalation, a pending ban restored
# off a tablet, or a rule naming no var that captured anything.
#
# subject_vars gives each var the bare value it captured, or, where a name was
# resolved, that name beside its addresses. subject_vars_scores mirrors that
# shape: a scalar against a bare value, a map of value => score against a
# decomposed one. a var absent from subject_vars_scores was named but never
# counted, which is how a subject in ignore_ips or one a per-offender gate
# vetoed says so plainly. subjects_crossed names only the vars that reached
# their threshold, against the number they had to reach, and is absent
# entirely where nothing crossed... which is every routine found, noted, and
# sighting, a crossing suppressing those in favor of the terminal event it
# raises.
#
#   # SRC named 1.2.3.4 and counted to 3, short of a max_score of 5
#   ( 'subject_vars' => { 'SRC' => '1.2.3.4' }, 'subject_vars_scores' => { 'SRC' => 3 } )
#
#   # the same var a couple of hits later, crossing
#   ( 'subject_vars' => { 'SRC' => '1.2.3.4' }, 'subject_vars_scores' => { 'SRC' => 5 },
#     'subjects_crossed' => { 'SRC' => 5 } )
#
#   # SRC named bad.example.com, resolve_seen turning it into two addresses
#   # counted apart, the first of them over
#   ( 'subject_vars' => { 'SRC' => { 'hostname' => 'bad.example.com',
#                                    'ip'       => [ '192.0.2.72', '192.0.2.73' ] } },
#     'subject_vars_scores' => { 'SRC' => { '192.0.2.72' => 5, '192.0.2.73' => 1 } },
#     'subjects_crossed'    => { 'SRC' => 5 } )
#
#   # a detection rule's USER, five distinct values deep and over
#   ( 'subject_vars' => { 'USER' => 'admin' }, 'subject_vars_scores' => { 'USER' => 5 },
#     'subjects_crossed' => { 'USER' => 5 } )
sub _subject_var_fields {
	my ( $self, $context ) = @_;

	my $subjects = is_plain_hashref($context) ? $context->{subjects} : undef;
	if ( !is_plain_arrayref($subjects) || !@{$subjects} ) {
		return ();
	}

	my $scores  = is_plain_hashref( $context->{subject_scores} )  ? $context->{subject_scores}  : {};
	my $crossed = is_plain_hashref( $context->{subject_crossed} ) ? $context->{subject_crossed} : {};

	# the records gathered back under the var that held them, in the order the
	# rule names its vars... one record to a var ordinarily, and one per
	# address where a name was resolved
	my @order;
	my %by_var;
	foreach my $subject ( @{$subjects} ) {
		if ( !defined( $by_var{ $subject->{var} } ) ) {
			$by_var{ $subject->{var} } = [];
			push( @order, $subject->{var} );
		}
		push( @{ $by_var{ $subject->{var} } }, $subject );
	}

	my %vars;
	my %var_scores;
	my %var_crossed;
	foreach my $var (@order) {
		my $records  = $by_var{$var};
		my $hostname = $records->[0]{hostname};
		my @values   = map { $_->{value} } @{$records};

		# decomposed where a name was resolved into addresses, and a bare
		# value only where the var holds the one thing and nothing resolved
		# it. a var somehow holding several unresolved values is written as
		# the list it is rather than losing all but the first
		if ( defined($hostname) ) {
			$vars{$var} = { 'hostname' => $hostname, 'ip' => \@values };
		} elsif ( scalar(@values) == 1 ) {
			$vars{$var} = $values[0];
		} else {
			$vars{$var} = \@values;
		}

		my %held;
		foreach my $value (@values) {
			if ( defined( $scores->{$value} ) ) {
				$held{$value} = $scores->{$value};
			}
			# a var crossed the moment any one value under it did... where a
			# name resolved to several addresses they raced the one threshold,
			# so whichever of them tipped over names the same number
			if ( defined( $crossed->{$value} ) ) {
				$var_crossed{$var} = $crossed->{$value};
			}
		} ## end foreach my $value (@values)
		if ( !%held ) {
			next;
		}
		$var_scores{$var} = ref( $vars{$var} ) ? \%held : $held{ $values[0] };
	} ## end foreach my $var (@order)

	return (
		'subject_vars' => \%vars,
		%var_scores  ? ( 'subject_vars_scores' => \%var_scores )  : (),
		%var_crossed ? ( 'subjects_crossed'    => \%var_crossed ) : (),
	);
} ## end sub _subject_var_fields

# holds a threshold crossing until the whole result has been counted, then
# runs it... a crossing acting the moment it happened would write its
# subject_vars_scores with every subject after it in the list still uncounted,
# so a two-var rule's banish would carry only the first var's score and read
# as though the second had never been counted at all.
#
# args:
#   $context  :: the match context of the result being counted, whose crossings
#                key holds the queue when _process_record has one standing.
#                undef or a context without the key, as when _register_hit is
#                driven directly, runs the crossing at once
#   $crossing :: a closure taking no arguments and doing whatever the crossing
#                does... _ban_ip, _alert_ip, _sighted, _ban_subnet, or
#                _alert_subnet, with the arguments it closed over
#
# returns nothing. a crossing raised off the per-result path still acts rather
# than being silently dropped. a non-empty queue is also how _process_record
# knows the result raised a terminal event.
#
# example:
#   $self->_defer_crossing( $context, sub { $self->_ban_ip( $ip, $ban_time, $context, $score ); } );
sub _defer_crossing {
	my ( $self, $context, $crossing ) = @_;

	if ( is_plain_hashref($context) && is_plain_arrayref( $context->{crossings} ) ) {
		push( @{ $context->{crossings} }, $crossing );
		return;
	}

	$crossing->();

	return;
} ## end sub _defer_crossing

# runs the crossings _defer_crossing held for this result, in the order they
# were raised... called once every offender has been counted and the context's
# subject_scores is whole, and before the routine found/noted/sighting that
# the crossings may have made redundant.
#
# the queue is taken off the context before the first crossing runs rather
# than emptied, so anything a crossing raises in turn acts at once instead of
# queueing onto a list nobody will drain again, and the closures, which hold
# the context, stop being reachable from it.
#
# args:
#   $context :: the match context _process_record stood the queue up on
#
# returns nothing.
#
# example:
#   $self->_drain_crossings($context);
sub _drain_crossings {
	my ( $self, $context ) = @_;

	my $queue = delete( $context->{crossings} );
	if ( !is_plain_arrayref($queue) ) {
		return;
	}

	foreach my $crossing ( @{$queue} ) {
		$crossing->();
	}

	return;
} ## end sub _drain_crossings

# stands the optional DNS resolver up for usedns, if enable_dns consents...
# stores a resolving closure on success, a error string otherwise. a set
# enable_dns with no loadable Net::DNS leaves usedns behaving as no, which
# the watcher build says loudly. the closure is the seam the tests inject
# a mock resolver through. needs POE::Component::Client::DNS loadable too,
# for the background engine
#
# args:
#   none... usedns_timeout is read off $self
#
# returns:
#   nothing. on success dns_resolver holds the Net::DNS::Resolver and
#   dns_resolve a closure taking a hostname and returning a array ref of
#   its A and AAAA addresses, or undef for none. on failure dns_error holds
#   the error
#
# example:
#   $self->_open_dns;
#   my $addrs = $self->{dns_resolve}->('mail.example.com');    # [ '192.0.2.25' ]
sub _open_dns {
	my ($self) = @_;

	$self->{dns_error} = undef;
	try {
		require Net::DNS::Resolver;
		my $resolver = Net::DNS::Resolver->new(
			'udp_timeout' => $self->{usedns_timeout},
			'tcp_timeout' => $self->{usedns_timeout},
			'retry'       => 1,
		);
		# the background engine rides POE::Component::Client::DNS, loaded here
		# so a missing one disables DNS as loudly as a missing Net::DNS... the
		# resolver is kept as the sign the kind is ready for background queries
		require POE::Component::Client::DNS;
		$self->{dns_resolver} = $resolver;
		$self->{dns_resolve}  = sub {
			my ($hostname) = @_;
			my @addrs;
			foreach my $type ( 'A', 'AAAA' ) {
				my $reply = $resolver->query( $hostname, $type );
				if ( defined($reply) ) {
					foreach my $rr ( $reply->answer ) {
						if ( $rr->type eq $type ) {
							push( @addrs, $rr->address );
						}
					}
				}
			} ## end foreach my $type ( 'A', 'AAAA' )
			if ( !@addrs ) {
				return undef;
			}
			return \@addrs;
		}; ## end sub
	} catch ($caught) {
		$self->{dns_error} = $caught;
	}

	return;
} ## end sub _open_dns

# stands the reverse DNS machinery up for the reverse_dns gates... the PTR
# and forward closures return a array ref (possibly empty... authoritative
# absence is an answer) or undef (failure), the distinction the gate's
# fail-closed logic leans on. only called when some rule carries the gate,
# so Net::DNS stays optional for everyone else. the closures are the seam
# the tests inject mocks through
#
# args:
#   none... rdns_timeout is read off $self
#
# returns:
#   nothing. on success rdns_resolver holds the Net::DNS::Resolver, and
#   three closures are set... dns_reverse taking a address and answering its
#   PTR names, dns_forward taking a hostname and answering its A and AAAA
#   addresses, and dns_listed taking a blocklist query name and answering
#   its A records. on failure rdns_error holds the error
#
# example:
#   $self->_open_rdns;
#   my $names = $self->{dns_reverse}->('192.0.2.7');    # [ 'crawl.example.com' ]
sub _open_rdns {
	my ($self) = @_;

	$self->{rdns_error} = undef;
	try {
		require Net::DNS::Resolver;
		my $resolver = Net::DNS::Resolver->new(
			'udp_timeout' => $self->{rdns_timeout},
			'tcp_timeout' => $self->{rdns_timeout},
			'retry'       => 1,
		);
		# loaded and kept as with dns_resolver
		require POE::Component::Client::DNS;
		$self->{rdns_resolver} = $resolver;
		my $ask = sub {
			my ( $query_name, @types ) = @_;
			my @found;
			foreach my $type (@types) {
				# scalar first, as a failed send in list context could be a
				# empty list and shift _dns_fold's args
				my $packet  = $resolver->send( $query_name, $type );
				my $answers = _dns_fold( $packet, $type );
				if ( !defined($answers) ) {
					return undef;
				}
				push( @found, @{$answers} );
			} ## end foreach my $type (@types)
			return \@found;
		}; ## end $ask = sub
		$self->{dns_reverse} = sub {
			my ($address) = @_;
			return $ask->( $address, 'PTR' );
		};
		$self->{dns_forward} = sub {
			my ($hostname) = @_;
			return $ask->( $hostname, 'A', 'AAAA' );
		};
		# a blocklist answers with A records alone
		$self->{dns_listed} = sub {
			my ($query_name) = @_;
			return $ask->( $query_name, 'A' );
		};
	} catch ($caught) {
		$self->{rdns_error} = $caught;
	}

	return;
} ## end sub _open_rdns

# folds a reply packet into the tri-valued outcome the blocking closures
# return... an arrayref of extracted values for NOERROR/NXDOMAIN (possibly
# empty, authoritative absence being an answer), undef for a failure. a PTR
# record that names nothing is left out. a plain function, not a method
#
# args:
#   $packet :: the Net::DNS::Packet answered, or undef for a send that failed
#   $qtype  :: the type asked, 'PTR', 'A', or 'AAAA'... PTR records give
#              their ptrdname, the rest their address
#
# returns:
#   a array ref of the names or addresses of the answers of that type, or
#   undef for a undef packet or a rcode other than NOERROR or NXDOMAIN
#
# example:
#   my $answers = _dns_fold( $resolver->send( '192.0.2.7', 'PTR' ), 'PTR' );
sub _dns_fold {
	my ( $packet, $qtype ) = @_;

	if ( !defined($packet) ) {
		return undef;
	}
	my $rcode = eval { $packet->header->rcode };
	if ( !defined($rcode) || ( $rcode ne 'NOERROR' && $rcode ne 'NXDOMAIN' ) ) {
		return undef;
	}

	my @found;
	foreach my $rr ( $packet->answer ) {
		if ( $qtype eq 'PTR' && $rr->type eq 'PTR' ) {
			my $ptr_name = $rr->ptrdname;
			if ( defined($ptr_name) ) {
				push( @found, $ptr_name );
			}
		} elsif ( $rr->type eq $qtype ) {
			push( @found, $rr->address );
		}
	} ## end foreach my $rr ( $packet->answer )

	return \@found;
} ## end sub _dns_fold

# whether background queries of the given kind can actually fly... the
# galla must be under POE (dns_async, set by start_server) and hold either
# the injectable seam or the kind's resolver. without this the blocking
# closures stay the transport, which is what keeps run_tests and a galla
# driven directly by the tests working with out an event loop
#
# args:
#   $kind :: 'rdns' for the reverse_dns and dnsbl lookups, anything else,
#            such as 'dns', for usedns
#
# returns:
#   1 when background queries can fly, else 0
#
# example:
#   if ( $self->_dns_async_ready('rdns') ) { ... }
sub _dns_async_ready {
	my ( $self, $kind ) = @_;

	if ( !$self->{dns_async} ) {
		return 0;
	}
	if ( defined( $self->{dns_bg} ) ) {
		return 1;
	}
	return defined( $kind eq 'rdns' ? $self->{rdns_resolver} : $self->{dns_resolver} ) ? 1 : 0;
} ## end sub _dns_async_ready

# fires one background query, $done receiving the folded tri-value...
# routed through the tails session so the DNS client answers back to it no
# matter which session initiated (a kur client completion, say). the dns_bg
# closure is the test seam, standing in for the whole wire engine when
# injected
#
# args:
#   $kind  :: 'rdns' or the usedns kind, picking which timeout applies
#   $qname :: the name to ask about... a address for a PTR, a hostname or
#             blocklist query name otherwise
#   $qtype :: the record type, 'PTR', 'A', or 'AAAA'
#   $done  :: a code ref called later with the folded answer, a array ref
#             or undef as _dns_fold returns
#
# returns:
#   nothing, the answer arriving through $done
#
# example:
#   $self->_dns_query_bg( 'rdns', '192.0.2.7', 'PTR', sub { my ($names) = @_; ... } );
sub _dns_query_bg {
	my ( $self, $kind, $qname, $qtype, $done ) = @_;

	if ( defined( $self->{dns_bg} ) ) {
		$self->{dns_bg}->( $kind, $qname, $qtype, $done );
		return;
	}

	$poe_kernel->post(
		'galla-tails-' . $self->{name},
		'dns_start',
		{
			'kind'  => $kind,
			'qname' => $qname,
			'qtype' => $qtype,
			'done'  => $done,
		}
	);

	return;
} ## end sub _dns_query_bg

# the wire half of the engine, handed to POE::Component::Client::DNS, which
# owns the socket, the select, the retries, and the deadline... the kind's
# configured timeout rides each request. the client is spawned on first use,
# so a test can inject one aimed at its own nameserver, and is given a empty
# hosts file so A and AAAA answers come from DNS alone, as they do for the
# blocking closures, never from /etc/hosts. a name that can not be asked
# about, one with a empty label or a label over 63 bytes, is answered as a
# failure and never reaches the client. the dns_start state
#
# args:
#   ARG0 :: the query hash _dns_query_bg posted... kind, qname, qtype, and
#           done, riding through as the request's context
#
# returns:
#   nothing. $done is called with undef before it returns for a name that can
#   not be asked about
#
# example:
#   $poe_kernel->post( 'galla-tails-' . $self->{name}, 'dns_start',
#       { 'kind' => 'rdns', 'qname' => '192.0.2.7', 'qtype' => 'PTR', 'done' => $done } );
sub _poe_dns_start {
	my ( $self, $query ) = @_[ OBJECT, ARG0 ];

	# a name out of the log is UTF-8 bytes, and Net::DNS wants characters to
	# make the xn-- form of one that is not ASCII
	my $qname = $query->{qname};
	utf8::decode($qname);

	# the client dies on any false name, and 0 is one a PTR record can hold...
	# with the root dot on it is the same name and true
	if ( $qname eq '0' ) {
		$qname = '0.';
	}

	# the names are hostile input, and Net::DNS dies on one it can not encode.
	# in the client that die ends the galla, as POE carries it out of the
	# client's session past any eval put around the resolve below, so the name
	# is encoded here first
	my $can_ask = $qname ne '' && eval { Net::DNS::Packet->new( $qname, $query->{qtype} )->data; 1; };
	if ( !$can_ask ) {
		$query->{done}->(undef);
		return;
	}

	my $timeout = $query->{kind} eq 'rdns' ? $self->{rdns_timeout} : $self->{usedns_timeout};

	$self->{dns_client} //= POE::Component::Client::DNS->spawn(
		'Alias'     => 'galla-dns-' . $self->{name},
		'HostsFile' => File::Spec->devnull,
	);
	$self->{dns_client}->resolve(
		'event'   => 'dns_answered',
		'host'    => $qname,
		'type'    => $query->{qtype},
		'context' => $query,
		'timeout' => $timeout,
	);

	return;
} ## end sub _poe_dns_start

# the client's answer, its packet folded into the tri-value $done expects...
# a timeout or a failed read arrives as a undef packet, so it fails closed.
# the dns_answered state
#
# args:
#   ARG0 :: the POE::Component::Client::DNS answer hash... response, the
#           packet or undef, type, the type asked, and context, the query
#           hash whose done is called
#
# returns:
#   nothing
#
# example:
#   # the DNS client fires it, as _poe_dns_start asked
#   'event' => 'dns_answered',
sub _poe_dns_answered {
	my ( $self, $answer ) = @_[ OBJECT, ARG0 ];

	$answer->{context}{done}->( _dns_fold( $answer->{response}, $answer->{type} ) );

	return;
}

# opens one of the three MaxMind databases, if it is configured... the country
# one the country gates are judged over, the ASN one the asn gates are, or the
# city one the travel gates are.
# a missing database is not fatal, the gates fail closed.
#
# args:
#   $kind :: which database, 'geoip' for the country one, 'geoip_asn' for
#            the ASN one, or 'geoip_city' for the city one. the reader is kept under that key of the galla
#            and a error string under that key with _error on the end, both
#            undef when no path is set
#   $path :: the path of the database file, or undef for none configured
#
# returns nothing.
#
# example:
#   $self->_open_geoip( 'geoip_asn', '/var/db/GeoIP/GeoLite2-ASN.mmdb' );
#   if ( !defined( $self->{geoip_asn} ) ) { ... $self->{geoip_asn_error} ... }
sub _open_geoip {
	my ( $self, $kind, $path ) = @_;

	$self->{$kind} = undef;
	$self->{ $kind . '_error' } = undef;
	if ( !defined($path) ) {
		return;
	}

	try {
		require IP::Geolocation::MMDB;
		$self->{$kind} = IP::Geolocation::MMDB->new( 'file' => $path );
	} catch ($caught) {
		$self->{ $kind . '_error' } = $caught =~ s/\s+at\s+\S+\s+line\s+\d+\.?\s*$//r;
	}

	return;
} ## end sub _open_geoip

# where a IP is per the city database, cached 60 seconds as the country of
# one is... a lookup dies on a bad address, so it is eval'd.
#
# args:
#   $ip :: the address to place, a IPv4 or IPv6 string
#
# returns a hash ref of lat and lon, the latitude and longitude in degrees,
# and radius, the kilometres the database says the place is good to, 0 when
# it does not say. undef when there is no database, the value is not a
# locatable address, or the database has no coordinates for it.
#
# example:
#   my $place = $self->_location_of('192.0.2.7');    # { 'lat' => 51.5072, 'lon' => -0.1276, 'radius' => 20 }
sub _location_of {
	my ( $self, $ip ) = @_;

	if ( !defined( $self->{geoip_city} ) || !defined($ip) ) {
		return undef;
	}

	my $now    = time;
	my $cached = $self->{location_cache}{$ip};
	if ( defined($cached) && $cached->{expires} > $now ) {
		return $cached->{place};
	}

	my $record   = eval { $self->{geoip_city}->record_for_address($ip); };
	my $location = is_plain_hashref($record) ? $record->{location} : undef;
	my $place;
	if ( is_plain_hashref($location) && defined( $location->{latitude} ) && defined( $location->{longitude} ) ) {
		$place = {
			'lat'    => $location->{latitude} + 0,
			'lon'    => $location->{longitude} + 0,
			'radius' => ( $location->{accuracy_radius} // 0 ) + 0,
		};
	}

	Log::Gate::Marks::bound_expiring_store( $self->{location_cache}, $ip, $now );
	$self->{location_cache}{$ip} = { 'place' => $place, 'expires' => $now + 60 };

	return $place;
} ## end sub _location_of

# how many lines some banning rule named a offender on of late, which is what
# a pressure gate reads. the meter is kept in spans of ten seconds, and a
# span counts whole while any of it is within the time asked of, so the
# answer may run up to ten seconds long and never short.
#
# args:
#   $watcher_name :: the watcher the asking gate is bound on
#   $scope        :: 'watcher' to count that watcher's lines alone, or
#                    'galla' to count those of every watcher
#   $seconds      :: how far back to count
#   $now          :: the time to count back from, a epoch
#
# returns the count, 0 when nothing has been metered.
#
# example:
#   my $matched = $self->_pressure_of( 'auth', 'watcher', 60, time );    # 240
sub _pressure_of {
	my ( $self, $watcher_name, $scope, $seconds, $now ) = @_;

	my @meters
		= $scope eq 'galla' ? values( %{ $self->{pressure_meter} } ) : ( $self->{pressure_meter}{$watcher_name} );

	my $count = 0;
	foreach my $meter ( grep { defined($_) } @meters ) {
		foreach my ( $span_start, $lines ) ( %{$meter} ) {
			if ( $span_start > $now - $seconds - 10 && $span_start <= $now ) {
				$count += $lines;
			}
		}
	}

	return $count;
} ## end sub _pressure_of

# takes back the hits rules have counted against a address, for the forgive
# gate... out of the shared bucket and the rules' own, and out of the shadow
# ones of observe mode the same, so what a rule would have done stays in step
# with what it did. the subnet buckets and the distinct sets are left, a
# deposit in them not being one address's or one account's to take back.
#
# args:
#   $address :: the address whose hits are taken back
#   $rules   :: hash ref whose keys are the names of the rules whose hits
#               are taken back
#   $account :: the account the hits have to have been about, or undef to
#               take them back whoever they were about
#
# returns the number of hits taken back.
#
# example:
#   my $forgiven = $self->_forgive( '192.0.2.7', { 'syslog/sshd' => 1 }, 'neti' );    # 3
sub _forgive {
	my ( $self, $address, $rules, $account ) = @_;

	my @buckets = ( $self->{counters}, $self->{shadow_counters} );
	foreach my $rule_name ( keys( %{$rules} ) ) {
		push( @buckets,
			grep { defined($_) } $self->{rule_counters}{$rule_name},
			$self->{shadow_rule_counters}{$rule_name} );
	}

	my $forgiven = 0;
	foreach my $bucket (@buckets) {
		my $hits = $bucket->{$address};
		if ( !defined($hits) ) {
			next;
		}
		my @kept;
		foreach my $hit ( @{$hits} ) {
			# a hit is [ time, weight, the rule that counted it, the account
			# it was about ]
			my $of_rule      = defined( $hit->[2] ) && $rules->{ $hit->[2] };
			my $same_account = !defined($account) || ( defined( $hit->[3] ) && $hit->[3] eq $account );
			if ( !( $of_rule && $same_account ) ) {
				push( @kept, $hit );
			}
		}
		$forgiven += scalar( @{$hits} ) - scalar(@kept);
		if (@kept) {
			$bucket->{$address} = \@kept;
		} else {
			delete( $bucket->{$address} );
		}
	} ## end foreach my $bucket (@buckets)

	$self->{stats}{forgiven} += $forgiven;

	return $forgiven;
} ## end sub _forgive

# how long a ban with no end is branded for, ten years... a brand has to have a
# end, and this is past any that will be asked after
my $ETERNAL_BRAND = 315_360_000;

# brands a address the galla has just banished, for the banished gate to
# read and, the brands being shared, for the rest of a fleet to... under
# banished for as long as the ban is to last, and under banishments with
# when this ban and the ones before it were made, a space between them, the
# last banished_history of them kept for ninety days.
#
# args:
#   $address  :: the address banished
#   $ban_time :: the seconds the ban lasts, 0 for one with no end, which is
#                branded for ten years, or undef for one whose length is the
#                kur's to choose, which is branded for a day
#
# returns nothing.
#
# example:
#   $self->_brand_banished( '192.0.2.7', 3600 );
sub _brand_banished {
	my ( $self, $address, $ban_time ) = @_;

	my $now    = time;
	my $gossip = sub {
		my ( $name, $key, $value, $expires, $set ) = @_;
		if ( $self->{mark_sync} ) {
			$self->{tablet}->mark_publish( 'set', $name, $key, $value, $expires, $set );
		}
		return;
	};

	my $lasts = $ban_time // 86400;
	if ( $lasts == 0 ) {
		$lasts = $ETERNAL_BRAND;
	}
	# setting a brand never shortens it, but a ban is as long as the last one
	# made. so one that would outlast this is cut down first, and lifted from the
	# rest of a fleet, which the set that follows puts back
	my $held = Log::Gate::Marks::live_mark( $self->{marks}, 'banished', $address, $now );
	if ( defined($held) && $held->{expires} > $now + $lasts ) {
		$held->{expires} = $now + $lasts;
		if ( $self->{mark_sync} ) {
			$self->{tablet}->mark_publish( 'unset', 'banished', $address );
		}
	}
	Log::Gate::Marks::mark_set( $self->{marks}, 'banished', $address, undef, $lasts, $now, $gossip );

	my $history = Log::Gate::Marks::live_mark( $self->{marks}, 'banishments', $address, $now );
	my @when    = ( split( / /, defined($history) ? $history->{value} // '' : '' ), $now );
	if ( @when > $self->{banished_history} ) {
		@when = @when[ -$self->{banished_history} .. -1 ];
	}
	Log::Gate::Marks::mark_set( $self->{marks}, 'banishments', $address, join( ' ', @when ),
		7776000, $now, $gossip );

	return;
} ## end sub _brand_banished

# the buckets hits are counted in, the shared one and each rule's own, with
# how far back a hit in each still counts. a hit past that is only there till
# the next one in the bucket or the sweeper clears it, so whatever reads a
# bucket goes by this.
#
# args:
#   $shadow :: true for the buckets of observe mode and detection rules in
#              place of the real ones
#
# returns:
#   a list of hash refs, the shared bucket first... hits, address to its array
#   ref of hits, window, the seconds a hit counts for, and rule, the rule a
#   bucket is of, undef for the shared one
#
# example:
#   foreach my $counted ( $self->_counting_buckets(0) ) { ... }
#   # { 'hits' => { '192.0.2.7' => [ [ 1700000000, 1, 'syslog/sshd', 'neti' ] ] },
#   #   'window' => 600, 'rule' => undef }
sub _counting_buckets {
	my ( $self, $shadow ) = @_;

	my $shared   = $shadow ? $self->{shadow_counters}      : $self->{counters};
	my $of_rules = $shadow ? $self->{shadow_rule_counters} : $self->{rule_counters};

	my @buckets = ( { 'hits' => $shared, 'window' => $self->{shared_window}, 'rule' => undef } );
	foreach my $rule_name ( keys( %{$of_rules} ) ) {
		push(
			@buckets,
			{
				'hits'   => $of_rules->{$rule_name},
				'window' => $self->{rule_windows}{$rule_name} // $self->{longest_window},
				'rule'   => $rule_name,
			}
		);
	} ## end foreach my $rule_name ( keys( %{$of_rules} ) )

	return @buckets;
} ## end sub _counting_buckets

# the rules that have hits against a address the galla is still counting,
# for the breadth gate... out of the shared bucket and the rules' own, real
# and of observe mode alike. a hit restored from a tablet that did not say
# which rule made it is no rule's.
#
# args:
#   $address :: the address whose hits are read
#   $since   :: the epoch a hit has to be newer than to be read
#
# returns a array ref of the rule names, each once.
#
# example:
#   my $rules = $self->_rules_hit( '192.0.2.7', time - 3600 );    # [ 'syslog/sshd', 'syslog/vsftpd' ]
sub _rules_hit {
	my ( $self, $address, $since ) = @_;

	my $now = time;
	my %rules;
	foreach my $counted ( $self->_counting_buckets(0), $self->_counting_buckets(1) ) {
		my $after = max( $since, $now - $counted->{window} );
		foreach my $hit ( @{ $counted->{hits}{$address} // [] } ) {
			# a hit is [ time, weight, the rule that counted it, the account ]
			if ( $hit->[0] > $after && defined( $hit->[2] ) ) {
				$rules{ $hit->[2] } = 1;
			}
		}
	}

	return [ keys(%rules) ];
} ## end sub _rules_hit

# what the hits the galla is still counting against a address add up to,
# for the scored gate... the weight of each, out of the shared bucket and
# the rules' own, real and of observe mode alike.
#
# args:
#   $address :: the address whose hits are added up
#   $since   :: the epoch a hit has to be newer than to be added
#
# returns the sum, 0 for a address with no live hits.
#
# example:
#   my $score = $self->_address_score( '192.0.2.7', 0 );    # 7
sub _address_score {
	my ( $self, $address, $since ) = @_;

	my $now   = time;
	my $score = 0;
	foreach my $counted ( $self->_counting_buckets(0), $self->_counting_buckets(1) ) {
		my $after = max( $since, $now - $counted->{window} );
		foreach my $hit ( @{ $counted->{hits}{$address} // [] } ) {
			# a hit is [ time, weight, the rule that counted it, the account ]
			if ( $hit->[0] > $after ) {
				$score += $hit->[1];
			}
		}
	}

	return $score;
} ## end sub _address_score

# the network a IP is on per the ASN database, cached 60 seconds as the
# country of one is... a lookup dies on a bad address, so it is eval'd.
#
# args:
#   $ip :: the address to place, a IPv4 or IPv6 string
#
# returns a hash ref of number, the AS number, and org, the name of who runs
# it or undef when the database has none. undef when there is no database,
# the value is not a locatable address, or the database has no AS number for
# it.
#
#   my $network = $self->_asn_of('192.0.2.7');    # { 'number' => 64496, 'org' => 'Example Hosting' }
sub _asn_of {
	my ( $self, $ip ) = @_;

	if ( !defined( $self->{geoip_asn} ) || !defined($ip) ) {
		return undef;
	}

	my $now    = time;
	my $cached = $self->{asn_cache}{$ip};
	if ( defined($cached) && $cached->{expires} > $now ) {
		return $cached->{network};
	}

	my $record = eval { $self->{geoip_asn}->record_for_address($ip); };
	my $network;
	if ( is_plain_hashref($record) && defined( $record->{autonomous_system_number} ) ) {
		$network = {
			'number' => $record->{autonomous_system_number} + 0,
			'org'    => $record->{autonomous_system_organization},
		};
	}

	Log::Gate::Marks::bound_expiring_store( $self->{asn_cache}, $ip, $now );
	$self->{asn_cache}{$ip} = { 'network' => $network, 'expires' => $now + 60 };

	return $network;
} ## end sub _asn_of

# the account of this host a name is, asked of the system's own account
# database and cached 60 seconds, as a name out of a log is the attacker's
# to choose and one behind LDAP or the like is not free to ask about. a name
# no account could have is never asked about.
#
# args:
#   $name :: the account name to look for
#
# returns a hash ref of uid and gid, the account's numeric ids, and shell,
# the path of its login shell, possibly empty. undef when there is no such
# account.
#
# example:
#   my $account = $self->_account_of('neti');    # { 'uid' => 1001, 'gid' => 1001, 'shell' => '/bin/sh' }
sub _account_of {
	my ( $self, $name ) = @_;

	if ( !defined($name) || $name eq '' || length($name) > 256 || $name =~ /[\x00-\x1f\x7f:\/]/ ) {
		return undef;
	}

	my $now    = time;
	my $cached = $self->{account_cache}{$name};
	if ( defined($cached) && $cached->{expires} > $now ) {
		return $cached->{account};
	}

	# name, passwd, uid, gid, quota, comment, gcos, dir, shell
	my @entry   = getpwnam($name);
	my $account = @entry ? { 'uid' => $entry[2], 'gid' => $entry[3], 'shell' => $entry[8] // '' } : undef;

	Log::Gate::Marks::bound_expiring_store( $self->{account_cache}, $name, $now );
	$self->{account_cache}{$name} = { 'account' => $account, 'expires' => $now + 60 };

	return $account;
} ## end sub _account_of

# the names of the accounts of this host, read out of the system's account
# database and kept five minutes, as one behind LDAP or the like is not free
# to walk. no more than ten thousand are read, a account database larger
# than that being no list of people a typo is made of.
#
# args:
#   none
#
# returns a array ref of the names.
#
# example:
#   my $names = $self->_account_names;    # [ 'root', 'daemon', 'neti', ... ]
sub _account_names {
	my ($self) = @_;

	my $now = time;
	if ( defined( $self->{account_names} ) && $self->{account_names}{expires} > $now ) {
		return $self->{account_names}{names};
	}

	my @names;
	setpwent();
	while ( my $name = getpwent() ) {
		push( @names, $name );
		if ( @names >= 10000 ) {
			last;
		}
	}
	endpwent();

	$self->{account_names} = { 'names' => \@names, 'expires' => $now + 300 };

	return \@names;
} ## end sub _account_names

# who is in a group of this host, asked of the system's own group database
# and cached 60 seconds as a account is. the group names are a rule's, not a
# log's, so there are only ever as many as the rules name.
#
# args:
#   $group :: the group name to look for
#
# returns a hash ref of gid, the group's numeric id, which a account whose
# own gid it is belongs to with out being listed, and members, a hash ref
# keyed by the names it lists. undef when there is no such group.
#
# example:
#   my $group = $self->_group_of('wheel');    # { 'gid' => 0, 'members' => { 'root' => 1, 'neti' => 1 } }
sub _group_of {
	my ( $self, $group_name ) = @_;

	my $now    = time;
	my $cached = $self->{group_cache}{$group_name};
	if ( defined($cached) && $cached->{expires} > $now ) {
		return $cached->{group};
	}

	# name, passwd, gid, members, the last a string of names space apart
	my @entry = getgrnam($group_name);
	my $group = @entry ? { 'gid' => $entry[2], 'members' => { map { $_ => 1 } split( ' ', $entry[3] // '' ) } } : undef;

	$self->{group_cache}{$group_name} = { 'group' => $group, 'expires' => $now + 60 };

	return $group;
} ## end sub _group_of

# what a gate that asks a DNS blocklist asks with... undef with dnsbl off or
# no transport, on which such a gate fails closed. the lookups ride the
# cache and the background engine of the reverse_dns gate, under keys of
# their own. the sub is built once and kept.
#
# args:
#   none
#
# returns a sub taking a zone and a address and answering a array ref of the
# addresses the zone lists it under, a empty one when it does not list it, or
# undef for a lookup that failed. undef when there is nothing to ask with.
#
#   my $asker = $self->_dnsbl_asker;
#   my $answers = $asker->( 'bl.example.org', '192.0.2.7' );    # ['127.0.0.2']
sub _dnsbl_asker {
	my ($self) = @_;

	if ( !$self->{enable_dnsbl} || !defined( $self->{dns_listed} ) ) {
		return undef;
	}
	$self->{dnsbl_gate_asker} //= sub {
		my ( $zone, $address ) = @_;
		my $query_name = Log::Gate::dnsbl::dnsbl_query_name( $address, $zone );
		if ( !defined($query_name) ) {
			return undef;
		}
		return $self->_rdns_cached( 'bl:' . $query_name, sub { $self->{dns_listed}->($query_name); } );
	};
	return $self->{dnsbl_gate_asker};
} ## end sub _dnsbl_asker

# the uppercased ISO country code of a IP per the GeoIP database, or undef
# when there is no database, the value is not a locatable address, or it
# has no country... a country lookup dies on a bad address, so eval it.
# answers are cached 60 seconds like the DNS ones, as this was the one
# uncached per-line gate lookup
#
# args:
#   $ip :: the address to place, a IPv4 or IPv6 string
#
# returns:
#   the two letter ISO country code, uppercased, or undef as above
#
# example:
#   my $country = $self->_country_of('192.0.2.7');    # 'NL'
sub _country_of {
	my ( $self, $ip ) = @_;

	if ( !defined( $self->{geoip} ) || !defined($ip) ) {
		return undef;
	}

	my $now    = time;
	my $cached = $self->{country_cache}{$ip};
	if ( defined($cached) && $cached->{expires} > $now ) {
		return $cached->{iso};
	}

	my $record;
	eval { $record = $self->{geoip}->record_for_address($ip); };
	my $iso;
	if ( !$@ && is_plain_hashref($record) && is_plain_hashref( $record->{country} ) ) {
		$iso = defined( $record->{country}{iso_code} ) ? uc( $record->{country}{iso_code} ) : undef;
	}

	Log::Gate::Marks::bound_expiring_store( $self->{country_cache}, $ip, $now );
	$self->{country_cache}{$ip} = { 'iso' => $iso, 'expires' => $now + 60 };

	return $iso;
} ## end sub _country_of

# the resolver pair a gate that asks reverse DNS judges over... undef with
# rdns off or no transport, on which such a gate fails closed.
# not to be confused with rdns_resolver, the Net::DNS handle the query
# engine rides... this is the judgment-side pair of cached-lookup closures.
# built once and kept
#
# args:
#   none
#
# returns:
#   a hash ref of two code refs, or undef as above... reverse takes a
#   address and answers its PTR names, forward takes a hostname and answers
#   its addresses, each a array ref (possibly empty) or undef for a failure,
#   through _rdns_cached
#
# example:
#   my $resolver = $self->_rdns_resolver;
#   my $names    = $resolver->{reverse}->('192.0.2.7');    # [ 'crawl.example.com' ]
sub _rdns_resolver {
	my ($self) = @_;

	if ( !$self->{enable_rdns} || !defined( $self->{dns_reverse} ) ) {
		return undef;
	}
	if ( !defined( $self->{rdns_gate_resolver} ) ) {
		$self->{rdns_gate_resolver} = {
			'reverse' => sub {
				my ($address) = @_;
				# a ::ffff: address has its PTR under in-addr.arpa, and
				# Net::DNS only knows that of some spellings of one
				$address = ip_unmapped($address);
				return $self->_rdns_cached( 'ptr:' . $address, sub { $self->{dns_reverse}->($address); } );
			},
			'forward' => sub {
				my ($hostname) = @_;
				return $self->_rdns_cached( 'fwd:' . $hostname, sub { $self->{dns_forward}->($hostname); } );
			},
		};
	} ## end if ( !defined( $self->{rdns_gate_resolver}...))
	return $self->{rdns_gate_resolver};
} ## end sub _rdns_resolver

# the cached tri-state lookups behind the reverse_dns and dnsbl gates... a
# array ref (possibly empty, authoritative absence) or undef (failure), both
# remembered, so a hostile flood of matches asks each question once a
# minute at most. under the background engine a cold key fires its query
# and answers undef for THIS line... a lookup failure, judged by the
# entry's on_servfail knob like any other... the real answer warm in the
# cache for the next line, and a flood on one cold key fires one query. a
# failed blocking lookup ticks dnsbl_failures for a bl: key, else
# rdns_failures
#
# args:
#   $cache_key :: the question, prefixed by kind... 'ptr:' and a address,
#                 'fwd:' and a hostname, or 'bl:' and a blocklist query name
#   $ask       :: a code ref doing the blocking lookup, returning a array
#                 ref or undef, only called when the background engine is
#                 not up
#
# returns:
#   the cached or freshly asked array ref, or undef for a failure or a
#   query still in flight
#
# example:
#   my $names = $self->_rdns_cached( 'ptr:192.0.2.7', sub { $self->{dns_reverse}->('192.0.2.7'); } );
sub _rdns_cached {
	my ( $self, $cache_key, $ask ) = @_;

	my $now    = time;
	my $cached = $self->{rdns_cache}{$cache_key};
	if ( defined($cached) && $cached->{expires} > $now ) {
		return $cached->{inflight} ? undef : $cached->{answer};
	}

	if ( $self->_dns_async_ready('rdns') ) {
		$self->_rdns_fire( $cache_key, $now );
		return undef;
	}

	my $answer = eval { $ask->(); };
	if ( $@ || ( defined($answer) && !is_plain_arrayref($answer) ) ) {
		$answer = undef;
	}
	if ( !defined($answer) ) {
		$self->_tick( $cache_key =~ /^bl:/ ? 'dnsbl_failures' : 'rdns_failures' );
	}

	# bound the cache the way the other stores are bounded
	Log::Gate::Marks::bound_expiring_store( $self->{rdns_cache}, $cache_key, $now );
	$self->{rdns_cache}{$cache_key} = { 'answer' => $answer, 'expires' => $now + 60 };

	return $answer;
} ## end sub _rdns_cached

# fires the background lookup a cold rdns cache key names... ptr: keys ask
# PTR of the address, bl: keys ask A of the blocklist name, and fwd: keys
# ask A and AAAA of the name, either failing whole if a family fails,
# matching the blocking $ask. a landed PTR answer proactively warms the
# forward confirmations of its first ten names, so the usual cold-name cost
# is one line, not one per chain hop. the key is marked in flight until it
# lands or twice rdns_timeout plus one passes, and the landed answer is
# cached 60 seconds
#
# args:
#   $cache_key :: the cold key, 'ptr:', 'fwd:', or 'bl:' and its subject
#   $now       :: the current epoch the in-flight expiry is measured from
#
# returns:
#   nothing, the answer landing in $self->{rdns_cache}
#
# example:
#   $self->_rdns_fire( 'ptr:192.0.2.7', time );
sub _rdns_fire {
	my ( $self, $cache_key, $now ) = @_;

	my ( $kind_prefix, $subject ) = split( /:/, $cache_key, 2 );

	Log::Gate::Marks::bound_expiring_store( $self->{rdns_cache}, $cache_key, $now );
	$self->{rdns_cache}{$cache_key} = {
		'inflight' => 1,
		'expires'  => $now + ( $self->{rdns_timeout} * 2 ) + 1,
	};

	my $settle = sub {
		my ($answer) = @_;
		if ( !defined($answer) ) {
			$self->_tick( $kind_prefix eq 'bl' ? 'dnsbl_failures' : 'rdns_failures' );
		}
		$self->{rdns_cache}{$cache_key} = { 'answer' => $answer, 'expires' => time + 60 };
		if ( $kind_prefix eq 'ptr' && defined($answer) ) {
			# warm the forward confirmations... PTR sets are small, but a
			# hostile one is capped rather than trusted
			my $warmed = 0;
			foreach my $ptr_name ( @{$answer} ) {
				last if ++$warmed > 10;
				my $fwd_key    = 'fwd:' . $ptr_name;
				my $fwd_cached = $self->{rdns_cache}{$fwd_key};
				if ( defined($fwd_cached) && $fwd_cached->{expires} > time ) {
					next;
				}
				$self->_rdns_fire( $fwd_key, time );
			}
		} ## end if ( $kind_prefix eq 'ptr' && defined($answer...))
		return;
	}; ## end $settle = sub

	if ( $kind_prefix eq 'ptr' ) {
		$self->_dns_query_bg( 'rdns', $subject, 'PTR', $settle );
		return;
	}

	# bl... a blocklist answers with A records alone
	if ( $kind_prefix eq 'bl' ) {
		$self->_dns_query_bg( 'rdns', $subject, 'A', $settle );
		return;
	}

	# fwd... both families must answer, either failing fails the whole,
	# exactly as the blocking $ask treats it
	my @found;
	my $failed;
	my $outstanding = 2;
	my $one_family  = sub {
		my ($answer) = @_;
		if ( !defined($answer) ) {
			$failed = 1;
		} else {
			push( @found, @{$answer} );
		}
		$outstanding--;
		if ( !$outstanding ) {
			$settle->( $failed ? undef : \@found );
		}
		return;
	}; ## end $one_family = sub
	foreach my $qtype ( 'A', 'AAAA' ) {
		$self->_dns_query_bg( 'rdns', $subject, $qtype, $one_family );
	}

	return;
} ## end sub _rdns_fire

# loads one namtar list slot's file into the galla's cache of them, under the
# slot's key, for the gates that read a list to be judged over and the sweeper
# to refresh. how the lines become a set is App::Baphomet::Namtar's to say...
# a unreadable file, or one with a entry the slot's type can not take, becomes
# a empty set matching nobody, and does not take the galla down, a feed not
# being config.
#
# args:
#   $slot :: the slot to load, a hash of key, type, nocase, and path as
#            App::Baphomet::Namtar makes one. a record out of the cache
#            serves as well, being a slot with more beside it
#
# returns nothing. the cache holds the slot's four fields with the file's
# mtime, undef for one that could not be read, so the sweeper tries it again
# till it can be, its compiled set, and unreadable, true for a file that is
# there and could not be read, which is logged the once.
#
# example:
#   $self->_load_namtar_file($slot);
sub _load_namtar_file {
	my ( $self, $slot ) = @_;

	my $path  = $slot->{path};
	my $mtime = ( stat($path) )[9];

	# a unreadable file reads as no lines. what made it so, its mode or a
	# directory over it, may be put right with its mtime being as it was, so
	# that is not kept
	my @lines;
	my $unreadable = 0;
	if ( defined($mtime) ) {
		try {
			@lines = path($path)->lines( { 'chomp' => 1 } );
		} catch ($caught) {
			$unreadable = 1;
			$mtime      = undef;
			my $cached = $self->{namtar_files}{ $slot->{key} };
			if ( !defined($cached) || !$cached->{unreadable} ) {
				log_drek( 'err', 'the namtar list "' . $path . '" can not be read, treating it as empty... ' . $caught,
					undef, 'galla-' . $self->{name} );
			}
		}
	} ## end if ( defined($mtime) )

	my $set;
	try {
		$set = App::Baphomet::Namtar::namtar_set( $slot, \@lines );
	} catch ($caught) {
		log_drek( 'err', 'the namtar list "' . $path . '" has a bad entry, treating it as empty... ' . $caught,
			undef, 'galla-' . $self->{name} );
		# a empty set of either type is a empty hash
		$set = {};
	}

	$self->{namtar_files}{ $slot->{key} } = {
		'key'        => $slot->{key},
		'type'       => $slot->{type},
		'nocase'     => $slot->{nocase},
		'path'       => $path,
		'mtime'      => $mtime,
		'set'        => $set,
		'unreadable' => $unreadable,
	};

	return;
} ## end sub _load_namtar_file

# the tracked records this found result rides, for the EVE event... per track
# name the live record's fields and the key that found it. read live at emit
# time rather than snapshotted, every emit happening inside the line's own
# processing: EVE and the ledger are written once at the determination and the
# sweeper's batched retry writes neither (see _ban_delivered), so the store can
# not move between the match and the event.
#
# the rule's track gates harvested ahead of this, so vars shows the record
# including this line's contribution... the reading a operator wants, at the
# price of a tracked gate above them having decided on a state one line
# older than the event displays.
#
# args:
#   $rule_obj :: the rule object whose tracks are read
#   $data     :: the found data hash ref the track keys are built from
#   $now      :: the current epoch, a record expired by then is not read
#
# returns:
#   a hash ref of vars and key, or undef when the rule tracks nothing or no
#   declared key resolved. vars is per track name the live record's fields,
#   key per track name the key that found it. a compound key renders as a
#   array of its components and a single key as a plain scalar, both
#   mapping to one keyword field in Elasticsearch, rather than emitting the
#   separator the store joins on
#
# example:
#   my $tracked = $self->_track_eve( $rule, $found, time );
#   # { 'vars' => { 'postfix_queue' => { 'from' => 'a@example.com' } },
#   #   'key'  => { 'postfix_queue' => '4F1A2B3C' } }
sub _track_eve {
	my ( $self, $rule_obj, $data, $now ) = @_;

	my $tracks = $rule_obj->tracks;
	if ( !@{$tracks} ) {
		return undef;
	}

	my ( %vars, %keys );
	foreach my $track ( @{$tracks} ) {
		my $key = Log::Gate::Tracks::track_key( $track, $data );
		if ( !defined($key) ) {
			next;
		}
		$keys{ $track->{name} } = Log::Gate::Tracks::track_render($key);
		my $record = Log::Gate::Tracks::track_get( $self->{tracked}, $track->{name}, $key, $now );
		if ( defined($record) ) {
			$vars{ $track->{name} } = { %{$record} };
		}
	} ## end foreach my $track ( @{$tracks} )

	if ( !%keys ) {
		return undef;
	}

	return { 'vars' => \%vars, 'key' => \%keys };
} ## end sub _track_eve

# drains the fleet mark bus and folds the new deltas into the live marks, all
# that are there, advancing the stream cursor... a no-op unless the store
# carries a bus. the
# read path never touches it, so a bus that is down just yields nothing and the
# gates keep deciding on the local marks
#
# args:
#   none
#
# returns:
#   nothing... $self->{marks} and $self->{mark_stream_id} are updated
#
# example:
#   $self->_sync_marks;
sub _sync_marks {
	my ($self) = @_;

	if ( !$self->{mark_sync} ) {
		return;
	}

	# a call hands back only so many, and stopping short could leave a brand of
	# our own lifted by a delta from ahead of the one that set it
	my $now  = time;
	my $more = 1;
	while ($more) {
		my ( $events, $new_id ) = $self->{tablet}->mark_drain( $self->{mark_stream_id} );
		foreach my $event ( @{$events} ) {
			$self->_ingest_mark_event( $event, $now );
		}
		$more = @{$events} && ( $new_id // '' ) ne ( $self->{mark_stream_id} // '' );
		$self->{mark_stream_id} = $new_id;
	}

	return;
} ## end sub _sync_marks

# applies one drained mark delta to the live marks. events fold in stream
# order, which is a single total order every galla agrees on, so this converges
# without any locking... provided every galla folds every delta, its own as
# well. those were applied when they were made, ahead of whatever another host
# had put in the stream before them, and folding them again in their place is
# what puts that right. a set is extend-only on the expiry, so a re-brand from
# anywhere never shortens a mark, and its value is taken unless a longer brand
# is held, a tie going to the later of the two; an unset lifts. a brand held
# that had expired when the delta was made counts for nothing. that goes by when
# the bus took it and not by now, as every galla folds it at a different now. for
# the same reason one that has expired since is folded still, the local sweeper
# clearing it, and only one that had when it was made is dropped. the delta's
# origin joins the brand's hosts, capped at 256
#
# args:
#   $event :: a drained delta hash... op ('set' or 'unset'), name, key, and
#             for a set expires, plus optionally set, value, origin, own,
#             true for one this galla made, and at, the epoch the bus took it
#             at. one missing op, name, or key is ignored
#   $now   :: the current epoch, taken for the at of one with out
#
# returns:
#   nothing
#
# example:
#   $self->_ingest_mark_event(
#       { 'op' => 'set', 'name' => 'banished', 'key' => '192.0.2.7', 'expires' => time + 3600,
#         'origin' => 'gw1.example.com' },
#       time
#   );
sub _ingest_mark_event {
	my ( $self, $event, $now ) = @_;

	my ( $op, $name, $key ) = ( $event->{op}, $event->{name}, $event->{key} );
	if ( !defined($op) || !defined($name) || !defined($key) ) {
		return;
	}

	if ( $op eq 'unset' ) {
		if ( defined( $self->{marks}{$name} ) && defined( $self->{marks}{$name}{$key} ) ) {
			delete( $self->{marks}{$name}{$key} );
			if ( !%{ $self->{marks}{$name} } ) {
				delete( $self->{marks}{$name} );
			}
		}
		return;
	}

	if ( $op eq 'set' ) {
		my $event_expires = $event->{expires};
		my $made_at       = $event->{at} // $now;
		if ( !defined($event_expires) || $event_expires !~ /^[0-9]+$/ || $event_expires <= $made_at ) {
			return;
		}
		$event_expires += 0;

		my $held = Log::Gate::Marks::live_mark( $self->{marks}, $name, $key, $made_at );

		# the set time folds to the earliest, so the whole fleet agrees on when
		# a stage first fired
		my $set = ( defined( $event->{set} ) && $event->{set} =~ /^[0-9]+$/ ) ? $event->{set} + 0 : undef;
		if ( defined($held) && defined( $held->{set} ) && ( !defined($set) || $held->{set} < $set ) ) {
			$set = $held->{set};
		}
		my $longest = ( defined($held) && $held->{expires} > $event_expires ) ? $held : $event;

		# who has set it... the host the delta came from joins whoever a live
		# brand already says did, this host among them. the set is bounded, a
		# fleet being a known size and a origin a string off the wire
		my $here  = $event->{own} || ( defined($held) && $held->{here} );
		my %hosts = defined($held) ? %{ $held->{hosts} // {} } : ();
		if (   !$event->{own}
			&& defined( $event->{origin} )
			&& ( exists( $hosts{ $event->{origin} } ) || keys(%hosts) < 256 ) )
		{
			$hosts{ $event->{origin} } = 1;
		}

		Log::Gate::Marks::bound_expiring_store( $self->{marks}{$name}, $key, $now );
		$self->{marks}{$name}{$key} = {
			'expires' => $longest->{expires} + 0,
			defined($set)               ? ( 'set'   => $set )              : (),
			exists( $longest->{value} ) ? ( 'value' => $longest->{value} ) : (),
			$here                       ? ( 'here'  => 1 )                 : (),
			%hosts                      ? ( 'hosts' => \%hosts )           : (),
		};
	} ## end if ( $op eq 'set' )

	return;
} ## end sub _ingest_mark_event

# registers a match of a subject, banning it once its accumulated score
# reaches max_score within find_time seconds... each match deposits the
# rule's weight, so a heavy signature bans faster and several different rules
# against one IP sum toward the one judgment. in eve_only observe mode, and
# for a detection rule, it counts into a shadow bucket kept wholly apart from
# the real ones and raises a alert or a sighted instead of banishing, so
# nothing is sent to Kur.
#
# args:
#   $binding  :: the binding of the rule that matched to its watcher, as new
#                built it... names the watcher and holds the max_score,
#                find_time, ban_time, and weight the hit is counted with and
#                whether the rule counts in a bucket of its own
#   $ip       :: the subject to count, a offender's address or, for a
#                detection rule, whatever its detection_var named
#   $context  :: the match context _process_record built, on which the
#                threshold and any crossing are left for the events to read
#   $eve_only :: true to count the hit in observe mode, the binding's own
#                eve_only or one forced by a demotion under overlap shadow
#
# returns the subject's live score, or undef when it is ignored and not being
# observed or a distinct rule's grouping key is missing.
#
# example:
#   my $score = $self->_register_hit( $binding, '192.0.2.7', $context, $binding->{eve_only} );
sub _register_hit {
	my ( $self, $binding, $ip, $context, $eve_only ) = @_;

	my $watcher_name = $binding->{watcher};
	my $detection    = $binding->{rule}->is_detection;

	# the ignored never accumulate so much as a counter... unless observe mode
	# is told, by the watcher's observe_ignored, to watch what ignore_ips would
	# otherwise drop. a detection subject is not necessarily a IP and never
	# banishes, so ignore_ips does not apply
	if ( !$detection && ip_in_networks( $self->{ignore_ips}, $ip ) ) {
		if ( !( $eve_only && $self->{watchers}{$watcher_name}{settings}{observe_ignored} ) ) {
			$self->_tick( 'ignored', $watcher_name );
			return undef;
		}
	}

	my $now = time;

	# detection rules, like observe mode, count into the shadow families so
	# they can never cause or delay a real ban
	my $use_shadow = ( $eve_only || $detection );

	# what the hit is counted with was resolved when the rule was bound to the
	# watcher... the rule's own numbers over the watcher's where it consents,
	# and the operator's per-rule config table over both
	my $max_score = $binding->{max_score};
	my $find_time = $binding->{find_time};
	my $ban_time  = $binding->{ban_time};
	my $weight    = $binding->{weight};
	if ( $binding->{weighs} && defined( $context->{weight_times} ) ) {
		$weight *= $context->{weight_times};
	}

	# the score, by one of two counting schemes... each clears its own bucket
	# on a crossing, then the crossing itself is shared below
	my $score;
	my $distinct = $binding->{rule}->distinct;
	if ( defined($distinct) ) {
		# distinct-cardinality counting... instead of summing hits, the bucket is
		# the set of distinct values of the rule's `of` field, keyed by the
		# grouping key, and the score is the set size. bans when the key has
		# produced max_score distinct values within find_time. the grouping key
		# is the `by` field when set (value_count, count of one field grouped by
		# another, N sources against one account), else the offender (plain
		# distinct-cardinality, N users from one source), and the ban always
		# lands on the current offender, so a non-bannable key like a username
		# still banishes the source that tipped it over
		my $dcounters = $use_shadow ? $self->{shadow_distinct_counters} : $self->{distinct_counters};
		my $rule_name = $binding->{name};
		my $of_value  = $context->{found}{ $distinct->{of} };
		my $key       = defined( $distinct->{by} ) ? $context->{found}{ $distinct->{by} } : $ip;
		if ( !defined($key) || $key eq '' ) {
			return undef;
		}

		$dcounters->{$rule_name}{$key} //= {};
		my $set = $dcounters->{$rule_name}{$key};

		# distinct values older than find_time no longer count... pruned before
		# the new value lands, so the bound below only ever evicts the live
		foreach my $value ( keys( %{$set} ) ) {
			if ( ( $now - $set->{$value} ) >= $find_time ) {
				delete( $set->{$value} );
			}
		}

		if ( defined($of_value) && $of_value ne '' ) {
			# bound the set per key, evicting the oldest so a flood of distinct
			# values can not grow it without limit... a linear min-scan, not a
			# sort, this being the per-line path under a deliberate value flood
			if ( !defined( $set->{$of_value} ) && scalar( keys( %{$set} ) ) >= 10000 ) {
				my $oldest;
				foreach my $held ( keys( %{$set} ) ) {
					if ( !defined($oldest) || $set->{$held} < $set->{$oldest} ) {
						$oldest = $held;
					}
				}
				delete( $set->{$oldest} );
			}
			$set->{$of_value} = $now;
		} ## end if ( defined($of_value) && $of_value ne '')

		$score = scalar( keys( %{$set} ) );

		# offender-keyed... the key is the banished IP, clear its set like a
		# counter. by-keyed value_count... the key is not the ban target, so
		# keep the set and banish the current offender, catching every further
		# source while the group stays over threshold
		if ( $score >= $max_score && $key eq $ip ) {
			delete( $dcounters->{$rule_name}{$key} );
		}
	} else {
		# observe mode and detection count into the shadow families, kept apart
		# so a watched or detection rule neither causes nor delays a real ban,
		# nor is polluted by one
		my $counters      = $use_shadow ? $self->{shadow_counters}      : $self->{counters};
		my $rule_counters = $use_shadow ? $self->{shadow_rule_counters} : $self->{rule_counters};

		my $bucket = $counters;
		if ( $binding->{own_bucket} ) {
			$bucket = $rule_counters->{ $binding->{name} } //= {};
		}

		# beside the time and the weight, the rule that counted the hit and
		# the account it was about, which is what a forgive gate takes hits
		# back by
		$bucket->{$ip} //= [];
		push(
			@{ $bucket->{$ip} },
			[ $now, $weight, $binding->{name}, $context->{found}{ $binding->{rule}->user_var } ]
		);

		# matches older than find_time no longer count... entries arrive in time
		# order, so shifting the expired off the front beats rebuilding the array
		while ( @{ $bucket->{$ip} } && ( $now - $bucket->{$ip}[0][0] ) >= $find_time ) {
			shift( @{ $bucket->{$ip} } );
		}

		$score = _score_of( $bucket->{$ip} );

		if ( $score >= $max_score ) {
			delete( $bucket->{$ip} );
		}
	} ## end else [ if ( defined($distinct) ) ]

	# the threshold this hit is racing rides the context, so every event the
	# match raises carries it beside the score... a score of 3 says nothing on
	# its own, and the number it is measured against is the one thing a reader
	# would otherwise have to go and dig out of the config, after resolving the
	# watcher over the kur over the global and the per-rule table over all
	# three. set once there is a score, as one with out the other says nothing
	$context->{threshold} = $max_score;

	if ( $score >= $max_score ) {
		# the crossing goes on the record, against the value that crossed and
		# the number it had to reach... a rule naming several vars leaves the
		# reader no way to tell which of them tipped over otherwise
		if ( is_plain_hashref( $context->{subject_crossed} ) ) {
			$context->{subject_crossed}{$ip} = $max_score;
		}
		# the terminal event it raises is held until the caller has counted the
		# rest of the offenders, so it carries the whole score map
		if ($detection) {
			$self->_defer_crossing( $context, sub { return $self->_sighted( $ip, $context, $score ); } );
		} elsif ($eve_only) {
			$self->_defer_crossing( $context, sub { return $self->_alert_ip( $ip, $ban_time, $context, $score ); } );
		} else {
			$self->_defer_crossing( $context, sub { return $self->_ban_ip( $ip, $ban_time, $context, $score ); } );
		}
	} ## end if ( $score >= $max_score )

	# alongside the per-IP judgment the offender also feeds a subnet bucket,
	# when the watcher names a prefix for this IP's family... its own per-hit
	# tally, threshold, and window regardless of how the per-IP judgment is
	# scored, and a crossing banishes the whole CIDR. a detection subject never
	# banishes, so it never buckets
	if ( !$detection ) {
		$self->_register_subnet_hit( $watcher_name, $ip, $context, $eve_only, $weight, $now );
	}

	return $score;
} ## end sub _register_hit

# feeds the subnet bucket for a offender, when its family has a configured
# prefix... v4 and v6 keep wholly separate stores, and only a family named in
# the settings buckets at all. each deposit remembers the member IP so a
# crossing can name who tipped it. crossing subnet_max_score within
# subnet_find_time banishes the CIDR, or in observe mode alerts on it. counts
# into the shadow store for observe mode, kept apart from the real one. a
# internal address never buckets. the threshold and window fall back to
# max_score and find_time when the subnet ones are unset, and the bucket is
# cleared on crossing so it re-arms. the crossing is deferred on the
# caller's context like a per-IP one
#
# args:
#   $watcher_name :: the watcher whose settings name the prefixes
#   $ip           :: the offender's address
#   $context      :: the match context, copied with the subnet threshold for
#                    the event and holding the crossing queue
#   $eve_only     :: true to count in the shadow store and alert, not banish
#   $weight       :: the weight the per-IP hit was counted with
#   $now          :: the current epoch
#
# returns:
#   nothing
#
# example:
#   $self->_register_subnet_hit( 'auth', '192.0.2.7', $context, 0, 1, time );
sub _register_subnet_hit {
	my ( $self, $watcher_name, $ip, $context, $eve_only, $weight, $now ) = @_;

	my $settings = $self->{watchers}{$watcher_name}{settings};

	# never bucket, let alone banish, our own space
	if ( ip_in_networks( $self->{internal}, $ip ) ) {
		return;
	}

	my $family = ip_family($ip);
	if ( !defined($family) ) {
		return;
	}
	my $prefix = $family eq 'v4' ? $settings->{ban_subnet_v4} : $settings->{ban_subnet_v6};
	if ( !defined($prefix) ) {
		return;
	}
	my $network = ip_network( $ip, $prefix );
	if ( !defined($network) ) {
		return;
	}

	# the subnet threshold and window fall back to the per-IP ones when the
	# watcher sets none of their own. the ban_time is the watcher's
	my $max_score = $settings->{subnet_max_score} // $settings->{max_score};
	my $find_time = $settings->{subnet_find_time} // $settings->{find_time};
	my $ban_time  = $settings->{ban_time};

	my $bucket = ( $eve_only ? $self->{shadow_subnet_counters} : $self->{subnet_counters} )->{$family};
	$bucket->{$network} //= [];
	push( @{ $bucket->{$network} }, [ $now, $weight, $ip ] );

	# deposits older than the subnet find_time no longer count... time
	# ordered, so the expired shift off the front
	while ( @{ $bucket->{$network} } && ( $now - $bucket->{$network}[0][0] ) >= $find_time ) {
		shift( @{ $bucket->{$network} } );
	}

	my $score = _score_of( $bucket->{$network} );
	if ( $score < $max_score ) {
		return;
	}

	# the members that fed the CIDR, distinct and in first-seen order, with the
	# window they spanned, for the eve bucket
	my @members    = uniqstr( map { $_->[2] } @{ $bucket->{$network} } );
	my @hit_epochs = map { $_->[0] } @{ $bucket->{$network} };
	my $first      = min(@hit_epochs);
	my $last       = max(@hit_epochs);
	my $info       = {
		'family'  => $family,
		'cidr'    => $network,
		'prefix'  => $prefix + 0,
		'members' => \@members,
		'hits'    => scalar( @{ $bucket->{$network} } ),
		'score'   => $score,
		defined($first) ? ( 'first' => $first ) : (),
		defined($last)  ? ( 'last'  => $last )  : (),
	};

	# clear on firing, like a per-IP bucket, so it re-arms rather than banishing
	# every further hit
	delete( $bucket->{$network} );

	# the subnet judgment races its own threshold, so the event carries that one
	# and not the per-IP number the context arrived with. a shallow copy rather
	# than a write, because the caller still holds this context and emits the
	# line's own found through it after we return... clobbering the field there
	# would have a per-IP found reporting the subnet's threshold. the copy drops
	# the crossing queue, which the closure below lands in... holding it as well
	# would be a reference cycle outliving the drain
	my $subnet_context = $context;
	if ( is_plain_hashref($context) ) {
		$subnet_context = { %{$context}, 'threshold' => $max_score + 0 };
		delete( $subnet_context->{crossings} );
	}

	# held on the original context with the per-IP crossings until the caller
	# has finished counting... the copy above is shallow, so the score map it
	# shares with the original is still filling and the deferred event reads it
	# whole. a queued crossing is also what tells the caller the triggering
	# line's routine found is redundant, a subnet banish standing for it just
	# as a per-IP one does
	if ($eve_only) {
		$self->_defer_crossing( $context,
			sub { return $self->_alert_subnet( $network, $ban_time, $subnet_context, $score, $info ); } );
	} else {
		$self->_defer_crossing( $context,
			sub { return $self->_ban_subnet( $network, $ban_time, $subnet_context, $score, $info ); } );
	}

	return;
} ## end sub _register_subnet_hit

# filters and transforms a subject list per the watcher's usedns... a subject
# whose value is a IP passes untouched, and one whose value is a hostname is
# dropped (no), resolved into one record per address it names (resolve_seen),
# or passed through to count by the name itself (resolve_ban), where the
# resolution waits for the threshold over in _ban_hostname. a value with a
# blank or a control character in it is no name any host has, and is dropped
# whatever the mode.
#
# args:
#   $watcher_name :: the watcher's name, for its usedns setting and the tick
#   $subjects     :: arrayref of subject records, each a hashref of var, the
#                    name of the ban_var that captured it, and value, what it
#                    captured
#
# returns the kept records as a list, each a fresh hashref so the caller's
# input is left alone. a record built from a resolution also carries hostname,
# the name the address answered for, which is what has the EVE event write the
# var as its name beside its addresses rather than as a bare string. a name
# that resolves to nothing, or past usedns_max_addrs, contributes no records
# at all.
#
#   my @subjects = $self->_usedns_subjects( 'sshd', [ { 'var' => 'SRC', 'value' => 'bad.example.com' } ] );
#
#   # resolve_seen, the name answering with two addresses
#   #   ( { 'var' => 'SRC', 'value' => '192.0.2.72', 'hostname' => 'bad.example.com' },
#   #     { 'var' => 'SRC', 'value' => '192.0.2.73', 'hostname' => 'bad.example.com' } )
#   # resolve_ban, counting by the name
#   #   ( { 'var' => 'SRC', 'value' => 'bad.example.com' } )
#   # no, naming nobody banishable
#   #   ()
sub _usedns_subjects {
	my ( $self, $watcher_name, $subjects ) = @_;

	my $mode = $self->{watchers}{$watcher_name}{settings}{usedns};
	my @kept;
	foreach my $subject ( @{$subjects} ) {
		if ( defined( ip_family( $subject->{value} ) ) ) {
			push( @kept, { %{$subject} } );
			next;
		}
		my $is_name = $subject->{value} !~ /[\x00-\x20\x7f]/;
		if ( $is_name && $mode eq 'resolve_ban' ) {
			push( @kept, { %{$subject} } );
			next;
		}
		if ( $is_name && $mode eq 'resolve_seen' ) {
			my $addrs = $self->_resolve_hostname_seen( $subject->{value} );
			if ( defined($addrs) ) {
				foreach my $addr ( @{$addrs} ) {
					push( @kept, { 'var' => $subject->{var}, 'value' => $addr, 'hostname' => $subject->{value} } );
				}
			}
			next;
		}
		# no, or no name at all... it names nobody banishable, though the
		# match still wrote to EVE
		$self->_tick( 'hostname_dropped', $watcher_name );
	} ## end foreach my $subject ( @{$subjects} )

	return @kept;
} ## end sub _usedns_subjects

# resolves a hostname to its addresses through the optional resolver,
# cached both ways, capped, and fenced... the ignored and the internal are
# dropped post-resolution absolutely, since the name was hostile input and
# must never aim Kur at your own, and a name resolving past
# usedns_max_addrs is refused whole rather than trimmed. failing closed
# every way... the failure mode is no ban, never a wrong one. this is the
# blocking form, through the dns_resolve closure
#
# args:
#   $hostname :: the name to resolve, hostile input off a log line
#
# returns:
#   a array ref of addresses, possibly empty, or undef for unresolvable or
#   refused
#
# example:
#   my $addrs = $self->_resolve_hostname('bad.example.com');    # [ '192.0.2.72' ]
sub _resolve_hostname {
	my ( $self, $hostname ) = @_;

	my $now    = time;
	my $cached = $self->{dns_cache}{$hostname};
	if ( defined($cached) && !$cached->{inflight} && $cached->{expires} > $now ) {
		return $cached->{addrs};
	}

	my $addrs;
	if ( defined( $self->{dns_resolve} ) ) {
		$addrs = eval { $self->{dns_resolve}->($hostname); };
		if ( $@ || !is_plain_arrayref($addrs) ) {
			$addrs = undef;
		}
	}

	return $self->_resolve_hostname_fence( $hostname, $addrs, $now );
} ## end sub _resolve_hostname

# the fences and the cache write shared by the blocking and background
# resolutions... max_addrs refusal, the absolute ignore/internal drops,
# the failure tick, and the answered cache entry, cached 60 seconds. a
# answer that is not a IP is dropped too
#
# args:
#   $hostname :: the name resolved
#   $addrs    :: the array ref of addresses it answered with, or undef for
#                a failure
#   $now      :: the current epoch the cache entry expires from
#
# returns:
#   the fenced array ref of addresses, possibly empty, or undef when the
#   lookup failed or the name was refused past usedns_max_addrs
#
# example:
#   my $fenced = $self->_resolve_hostname_fence( 'bad.example.com', [ '192.0.2.72', '10.0.0.1' ], time );
#   # [ '192.0.2.72' ] with 10.0.0.0/8 internal
sub _resolve_hostname_fence {
	my ( $self, $hostname, $addrs, $now ) = @_;

	if ( defined($addrs) && scalar( @{$addrs} ) > $self->{usedns_max_addrs} ) {
		log_drek(
			'err',
			'"'
				. $hostname
				. '" resolves to '
				. scalar( @{$addrs} )
				. ' addresses, past usedns_max_addrs... refused whole, banishing nobody',
			undef,
			'galla-' . $self->{name}
		);
		$addrs = undef;
	} ## end if ( defined($addrs) && scalar( @{$addrs} ...))

	if ( defined($addrs) ) {
		my @kept;
		foreach my $addr ( @{$addrs} ) {
			if ( !defined( ip_family($addr) ) ) {
				next;
			}
			if ( ip_in_networks( $self->{ignore_ips}, $addr ) || ip_in_networks( $self->{internal}, $addr ) ) {
				next;
			}
			push( @kept, $addr );
		}
		$addrs = \@kept;
	} else {
		$self->_tick('dns_failures');
	}

	# bound the cache the way the other stores are bounded
	Log::Gate::Marks::bound_expiring_store( $self->{dns_cache}, $hostname, $now );
	$self->{dns_cache}{$hostname} = { 'addrs' => $addrs, 'expires' => $now + 60 };

	return $addrs;
} ## end sub _resolve_hostname_fence

# the background form... a cache hit answers at once, a resolution already
# in flight is joined as a waiter rather than re-asked, and a cold name
# fires A and AAAA concurrently (the blocking closure asks them in turn),
# every waiter answered from the one fenced fold. falls back to the
# blocking path when the engine can not fly
#
# args:
#   $hostname :: the name to resolve
#   $done     :: a code ref called with the fenced answer, a array ref of
#                addresses or undef, as _resolve_hostname_fence returns
#
# returns:
#   nothing, the answer arriving through $done, possibly before this returns
#
# example:
#   $self->_resolve_hostname_async( 'bad.example.com', sub { my ($addrs) = @_; ... } );
sub _resolve_hostname_async {
	my ( $self, $hostname, $done ) = @_;

	if ( !$self->_dns_async_ready('dns') ) {
		$done->( $self->_resolve_hostname($hostname) );
		return;
	}

	my $now    = time;
	my $cached = $self->{dns_cache}{$hostname};
	if ( defined($cached) && $cached->{expires} > $now ) {
		if ( $cached->{inflight} ) {
			push( @{ $cached->{waiters} }, $done );
			return;
		}
		$done->( $cached->{addrs} );
		return;
	}

	Log::Gate::Marks::bound_expiring_store( $self->{dns_cache}, $hostname, $now );
	my $entry = $self->{dns_cache}{$hostname} = {
		'inflight' => 1,
		'waiters'  => [$done],
		# past the query deadline plus grace the entry is just stale
		'expires' => $now + ( $self->{usedns_timeout} * 2 ) + 1,
	};

	my @addrs;
	my $outstanding = 2;
	my $one_family  = sub {
		my ($found) = @_;
		if ( defined($found) ) {
			push( @addrs, @{$found} );
		}
		$outstanding--;
		if ($outstanding) {
			return;
		}
		# no addresses at all reads as a failure, matching the blocking
		# closure... the fence ticks, caches, and drops the fences' share
		my $fenced  = $self->_resolve_hostname_fence( $hostname, ( @addrs ? \@addrs : undef ), time );
		my $waiters = $entry->{waiters};
		foreach my $waiter ( @{$waiters} ) {
			$waiter->($fenced);
		}
		return;
	}; ## end $one_family = sub
	foreach my $qtype ( 'A', 'AAAA' ) {
		$self->_dns_query_bg( 'dns', $hostname, $qtype, $one_family );
	}

	return;
} ## end sub _resolve_hostname_async

# the per-line form resolve_seen counts through... never blocks and never
# waits. an answered cache is used, a cold name fires the background
# resolution and counts nobody THIS line (the fail-closed posture the
# feature already promises), the answer warm for the next line. without
# the engine the blocking path stands in its place
#
# args:
#   $hostname :: the name a resolve_seen watcher's ban_var captured
#
# returns:
#   the cached array ref of addresses, or undef for a failure, a cold name,
#   or a resolution still in flight
#
# example:
#   my $addrs = $self->_resolve_hostname_seen('bad.example.com');
sub _resolve_hostname_seen {
	my ( $self, $hostname ) = @_;

	if ( !$self->_dns_async_ready('dns') ) {
		return $self->_resolve_hostname($hostname);
	}

	my $cached = $self->{dns_cache}{$hostname};
	if ( defined($cached) && $cached->{expires} > time ) {
		return $cached->{inflight} ? undef : $cached->{addrs};
	}

	$self->_resolve_hostname_async( $hostname, sub { return; } );

	return undef;
} ## end sub _resolve_hostname_seen

# banishes what a hostname names... the resolve_ban terminal. resolution
# failing or refusing means no ban at all, said loudly... a hostname is
# never queued for retry, since what a name means changes with whoever
# controls it, and any pending entry for the name is dropped. a name already
# being resolved for a ban is left to that resolution. what it resolves to
# goes to _ban_ips as one banish, the context rewritten to the addresses
#
# args:
#   $hostname :: the name that crossed the threshold
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $context  :: the match context, or undef
#   $score    :: the score that crossed, or undef
#
# returns:
#   nothing
#
# example:
#   $self->_ban_hostname( 'bad.example.com', 3600, $context, 5 );
sub _ban_hostname {
	my ( $self, $hostname, $ban_time, $context, $score ) = @_;

	delete( $self->{pending_bans}{$hostname} );

	# a resolution already underway for this name will banish on its own
	if ( $self->{inflight_bans}{ 'host:' . $hostname } ) {
		return;
	}
	$self->{inflight_bans}{ 'host:' . $hostname } = 1;

	$self->_resolve_hostname_async(
		$hostname,
		sub {
			my ($addrs) = @_;
			delete( $self->{inflight_bans}{ 'host:' . $hostname } );
			if ( !defined($addrs) || !@{$addrs} ) {
				log_drek(
					'err',
					'"'
						. $hostname
						. '" crossed the threshold but resolved to nothing banishable... banishing nobody',
					undef,
					'galla-' . $self->{name}
				);
				return;
			} ## end if ( !defined($addrs) || !@{$addrs} )
			# one determination, one banish event, naming every address the
			# name answered with... the var that held the name is rewritten
			# into that name beside its addresses, so the chain of custody
			# from name to address is on the record
			$self->_ban_ips( $addrs, $ban_time, $self->_resolved_subject_context( $context, $hostname, $addrs ),
				$score );
			return;
		}
	);

	return;
} ## end sub _ban_hostname

# rewrites a match context for a name that has just been resolved... the
# threshold was crossed by the name under resolve_ban, so the context arrived
# holding the name as a bare value with the tally against it, and the banish
# about to be written lands on addresses instead. a shallow copy, because the
# caller still holds the original and a later crossing of another var reads
# its subjects and scores unrewritten.
#
# args:
#   $context  :: the match context, or undef for a banish with no match behind
#                it, such as a pending hostname restored off a tablet
#   $hostname :: the name that was counted and has now been resolved
#   $addrs    :: arrayref of the addresses it answered with
#
# returns a fresh context hashref with every subject record naming $hostname
# replaced by one record per address, each carrying the name under hostname,
# and with the name's score and crossing re-keyed onto each of those
# addresses... the tally and the threshold it reached were the name's, and each
# address it named inherits them whole. subjects naming anything else are left
# as they are. returns undef for a undef context.
#
#   # SRC counted 'bad.example.com' to 2, resolving to two addresses
#   my $resolved = $self->_resolved_subject_context( $context, 'bad.example.com',
#       [ '192.0.2.72', '192.0.2.73' ] );
#   # the event then reads
#   #   subject_vars        => { SRC => { hostname => 'bad.example.com',
#   #                                     ip => [ '192.0.2.72', '192.0.2.73' ] } }
#   #   subject_vars_scores => { SRC => { '192.0.2.72' => 2, '192.0.2.73' => 2 } }
#   #   subjects_crossed    => { SRC => 2 }
sub _resolved_subject_context {
	my ( $self, $context, $hostname, $addrs ) = @_;

	if ( !is_plain_hashref($context) ) {
		return undef;
	}

	my $resolved = { %{$context} };
	if ( !is_plain_arrayref( $resolved->{subjects} ) ) {
		return $resolved;
	}

	my $scores  = is_plain_hashref( $resolved->{subject_scores} )  ? $resolved->{subject_scores}  : {};
	my $crossed = is_plain_hashref( $resolved->{subject_crossed} ) ? $resolved->{subject_crossed} : {};

	my $name_score   = $scores->{$hostname};
	my $name_crossed = $crossed->{$hostname};

	my @subjects;
	my %rekeyed_scores  = %{$scores};
	my %rekeyed_crossed = %{$crossed};
	foreach my $subject ( @{ $resolved->{subjects} } ) {
		if ( $subject->{value} ne $hostname || defined( $subject->{hostname} ) ) {
			push( @subjects, $subject );
			next;
		}
		foreach my $addr ( @{$addrs} ) {
			push( @subjects, { 'var' => $subject->{var}, 'value' => $addr, 'hostname' => $hostname } );
			if ( defined($name_score) ) {
				$rekeyed_scores{$addr} = $name_score;
			}
			if ( defined($name_crossed) ) {
				$rekeyed_crossed{$addr} = $name_crossed;
			}
		}
	} ## end foreach my $subject ( @{ $resolved->{subjects} ...})

	$resolved->{subjects}        = \@subjects;
	$resolved->{subject_scores}  = \%rekeyed_scores;
	$resolved->{subject_crossed} = \%rekeyed_crossed;

	return $resolved;
} ## end sub _resolved_subject_context

# banishes a IP to Kur... the record and the send are decoupled. the record
# (the EVE banish, the ledger chisel, the recidive gate) lands here at the
# determination, synchronously and with the full context, so the audit does
# not wait on Ereshkigal. the send then rides Kur, pending for retry if the
# manager can not be reached, but never re-records... the banish is written
# once, when the decision was made. a target that is not a IP goes to
# _ban_hostname, else to _ban_ips as a one address list
#
# args:
#   $ip       :: the address, or a hostname a resolve_ban rule counted by
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $context  :: the match context, or undef for a ban with no match behind
#                it
#   $score    :: the score that crossed, or undef
#
# returns:
#   nothing
#
# example:
#   $self->_ban_ip( '192.0.2.7', 3600, $context, 5 );
sub _ban_ip {
	my ( $self, $ip, $ban_time, $context, $score ) = @_;

	# a target that is not a IP is a hostname a resolve_ban rule counted
	# by... resolve it now, at the threshold, and banish what survives
	if ( !defined( ip_family($ip) ) ) {
		return $self->_ban_hostname( $ip, $ban_time, $context, $score );
	}

	return $self->_ban_ips( [$ip], $ban_time, $context, $score );
} ## end sub _ban_ip

# banishes a set of addresses on the one determination... the ordinary banish
# hands it a single address and a resolved hostname hands it every address the
# name answered with, which is one judgment landing in several places and so
# one banish event rather than a stack of near-identical ones. the ledger
# chisel, the recidive gate, and the send stay per address, each address being
# banished in its own right.
#
# args:
#   $ip_list  :: arrayref of addresses, already resolved and known to be IPs
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $context  :: the match context, or undef for a banish with no match behind
#                it, such as a pending ban restored off a tablet
#   $score    :: the score that crossed, or undef where there was none
#
# returns nothing. an address already inflight or pending was recorded by the
# crossing that queued it, so it is dropped here... that guard is what dedups
# a flood of crossings during a Kur outage down to the one banish already
# written. nothing at all is written when every address is dropped that way.
#
# example:
#   $self->_ban_ips( [ '192.0.2.72', '192.0.2.73' ], 3600, $context, 5 );
sub _ban_ips {
	my ( $self, $ip_list, $ban_time, $context, $score ) = @_;

	my @banishing;
	foreach my $ip ( @{$ip_list} ) {
		if ( $self->{inflight_bans}{ 'ip:' . $ip } || exists( $self->{pending_bans}{$ip} ) ) {
			next;
		}
		$self->{inflight_bans}{ 'ip:' . $ip } = 1;
		push( @banishing, $ip );
	}

	if ( !@banishing ) {
		return;
	}

	my $watcher_name = defined($context) ? $context->{watcher}   : undef;
	my $rule_name    = defined($context) ? $context->{rule_name} : undef;

	# the record, at determination... one EVE event for the whole banishment,
	# then the tick, ledger chisel, and recidive gate per address, each being
	# banished in its own right. the ledger counts how often this address has
	# been banished across all kurs and the recidive gate reads that count
	$self->_emit_banish( \@banishing, $ban_time, $context, $score );
	foreach my $ip (@banishing) {
		$self->_tick( 'bans', $watcher_name, $rule_name );
		my $ledger_count = $self->_ledger_append_and_count( $ip, $context );
		$self->_recidive_check( $ip, $ledger_count );
		$self->_brand_banished( $ip, $ban_time );

		# then the send, async under POE... its outcome only pends or
		# clears, never touching EVE or the ledger
		$self->_kur_ban(
			$ip,
			$ban_time,
			undef,
			sub {
				my ($errors) = @_;
				$self->_ban_delivered( $ip, $ban_time, $errors->{$ip} );
				return;
			}
		);
	} ## end foreach my $ip (@banishing)

	return;
} ## end sub _ban_ips

# writes the EVE banish for a determination... one event however many
# addresses it lands on, the triggering line's envelope and all.
#
# args:
#   $ip_list  :: arrayref of the addresses being banished, which becomes the
#                event's banishing
#   $ban_time :: the ban duration in seconds, or undef
#   $context  :: the match context, or undef when there is no match behind it
#   $score    :: the score that crossed, or undef
#
# returns nothing. with a geoip_db loaded the event also carries country, but
# only where the whole banishment shares one... a single address always does
# and a name's addresses usually do, and where they differ there is no one
# country to name, so the field is left off rather than picking one of them.
#
# example:
#   $self->_emit_banish( [ '1.2.3.4' ], 3600, $context, 5 );
sub _emit_banish {
	my ( $self, $ip_list, $ban_time, $context, $score ) = @_;

	my $country;
	if ( $self->{eve_enable} && defined( $self->{geoip} ) ) {
		foreach my $ip ( @{$ip_list} ) {
			my $one = $self->_country_of($ip);
			if ( !defined($one) || ( defined($country) && $country ne $one ) ) {
				$country = undef;
				last;
			}
			$country = $one;
		}
	} ## end if ( $self->{eve_enable} && defined( $self...))

	$self->_eve_emit(
		'banish',
		{
			'banishing' => $ip_list,
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
			defined($country)  ? ( 'country'  => $country )  : (),
			defined($context)  ? %{ $self->_eve_fields( $context, $score ) } : (),
		}
	);

	return;
} ## end sub _emit_banish

# the delivery bookkeeping, shared by the determination-time send and the
# sweeper's batched retry... the record already happened, so this only
# clears the inflight mark and either pends the IP on a error or drops it
# from the retry queue on success. no EVE, no ledger... those were written
# once at the determination. a failure ticks ban_errors
#
# args:
#   $ip       :: the address the send was for
#   $ban_time :: the ban_time it was sent with, kept with it when pended
#   $error    :: the error string the send failed with, or undef on success
#
# returns:
#   nothing
#
# example:
#   $self->_ban_delivered( '192.0.2.7', 3600, undef );
sub _ban_delivered {
	my ( $self, $ip, $ban_time, $error ) = @_;

	delete( $self->{inflight_bans}{ 'ip:' . $ip } );

	if ( defined($error) ) {
		$self->_tick('ban_errors');
		$self->{pending_bans}{$ip} = $ban_time;
		log_drek( 'err', 'banishing ' . $ip . ' to Kur failed, will retry... ' . $error,
			undef, 'galla-' . $self->{name} );
		return;
	}

	delete( $self->{pending_bans}{$ip} );
	log_drek( 'info', 'banished ' . $ip . ' to Kur' . ( defined($ban_time) ? ' ban_time=' . $ban_time : '' ),
		undef, 'galla-' . $self->{name} );

	return;
} ## end sub _ban_delivered

# the observe-mode twin of _ban_ip... an eve_only rule whose shadow score
# reached max_score raises a alert instead of banishing. it writes the EVE
# event a banish would, envelope and country and all, but sends nothing to
# Kur, chisels no ledger, escalates no recidive, and ticks alerts not bans.
# the shadow bucket was already cleared by the caller, so it re-arms
#
# args:
#   $ip       :: the address that crossed
#   $ban_time :: the ban_time a real ban would have had, or undef
#   $context  :: the match context, or undef
#   $score    :: the shadow score that crossed, or undef
#
# returns:
#   nothing
#
# example:
#   $self->_alert_ip( '192.0.2.7', 3600, $context, 5 );
sub _alert_ip {
	my ( $self, $ip, $ban_time, $context, $score ) = @_;

	my $watcher_name = defined($context) ? $context->{watcher}   : undef;
	my $rule_name    = defined($context) ? $context->{rule_name} : undef;

	$self->_tick( 'alerts', $watcher_name, $rule_name );
	log_drek( 'info',
		'would banish ' . $ip . ' to Kur (observe mode)' . ( defined($ban_time) ? ' ban_time=' . $ban_time : '' ),
		undef, 'galla-' . $self->{name} );

	my $country = ( $self->{eve_enable} && defined( $self->{geoip} ) ) ? $self->_country_of($ip) : undef;
	$self->_eve_emit(
		'alert',
		{
			# what it would have banished, written the way the banish it
			# stands in for writes it
			'banishing' => [$ip],
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
			defined($country)  ? ( 'country'  => $country )  : (),
			defined($context)  ? %{ $self->_eve_fields( $context, $score ) } : (),
		}
	);

	return;
} ## end sub _alert_ip

# the detection twin of _ban_ip and _alert_ip... a detection rule whose shadow
# score reached max_score records a sighted for the subject that crossed it. it
# writes the EVE event with the same match envelope, but the subject is whatever
# the detection_var named, not necessarily a IP, so there is no country lookup
# and no ban_time. it sends nothing to Kur, chisels no ledger, escalates no
# recidive, and ticks sightings. the shadow bucket was already cleared, so it
# re-arms
#
# args:
#   $subject :: what the detection_var named that crossed, such as a account
#   $context :: the match context, or undef
#   $score   :: the shadow score that crossed, or undef
#
# returns:
#   nothing
#
# example:
#   $self->_sighted( 'admin', $context, 5 );
sub _sighted {
	my ( $self, $subject, $context, $score ) = @_;

	my $watcher_name = defined($context) ? $context->{watcher}   : undef;
	my $rule_name    = defined($context) ? $context->{rule_name} : undef;

	$self->_tick( 'sightings', $watcher_name, $rule_name );
	log_drek( 'info', 'sighted ' . $subject . ' (detection)', undef, 'galla-' . $self->{name} );

	# no banishing and no subject of its own... a detection rule banishes
	# nobody, and subject_vars already names every detection_var and what each
	# is worth, the one at threshold being the one that crossed
	$self->_eve_emit( 'sighted', { defined($context) ? %{ $self->_eve_fields( $context, $score ) } : (), } );

	return;
} ## end sub _sighted

# banishes a whole CIDR to Kur when its subnet bucket crossed... the twin of
# _ban_ip for the network case. queues the CIDR for the sweeper to retry if
# the manager could not be reached. the banish event lists the CIDR as its banishing,
# the last triggering line as its raw, and a bucket field naming the members
# that fed it. no country lookup, a CIDR has no single one. the CIDR is chiseled
# into the shared ledger under its own key, so a subnet banished too many times
# escalates to the recidive kur just as a IP would, as a cidr_ban. a CIDR
# already in flight or pending was recorded by the crossing that queued it,
# so it is dropped here
#
# args:
#   $network  :: the CIDR, such as '192.0.2.0/24'
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $context  :: the match context, or undef
#   $score    :: the subnet score that crossed
#   $info     :: the bucket hash _register_subnet_hit built... family, cidr,
#                prefix, members, hits, score, first, and last... written as
#                the event's bucket
#
# returns:
#   nothing
#
# example:
#   $self->_ban_subnet( '192.0.2.0/24', 3600, $context, 10, $info );
sub _ban_subnet {
	my ( $self, $network, $ban_time, $context, $score, $info ) = @_;

	# one record per ban-cycle, as for a IP... a crossing while inflight or
	# pending has been recorded already
	if ( $self->{inflight_bans}{ 'net:' . $network } || exists( $self->{pending_cidr_bans}{$network} ) ) {
		return;
	}
	$self->{inflight_bans}{ 'net:' . $network } = 1;

	# the record, at determination with the full bucket, independent of
	# delivery
	my $watcher_name = defined($context) ? $context->{watcher}   : undef;
	my $rule_name    = defined($context) ? $context->{rule_name} : undef;

	$self->_tick( 'subnet_bans', $watcher_name, $rule_name );

	$self->_eve_emit(
		'banish',
		{
			'banishing' => [$network],
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
			defined($info)     ? ( 'bucket'   => $info )     : (),
			defined($context)  ? %{ $self->_eve_fields( $context, $score ) } : (),
		}
	);

	# chisel the CIDR into the shared ledger, keyed on its own network string,
	# and escalate to the recidive kur when it has been banished too often
	my $ledger_count = $self->_ledger_append_and_count( $network, $context );
	$self->_recidive_check( $network, $ledger_count, 1 );

	# then the send, async under POE... its outcome only pends or clears
	$self->_kur_cidr_ban(
		$network,
		$ban_time,
		undef,
		sub {
			my ( $errors, $dropped ) = @_;
			$self->_subnet_ban_delivered( $network, $ban_time, $errors->{$network}, $dropped->{$network} );
			return;
		}
	);

	return;
} ## end sub _ban_subnet

# the CIDR delivery bookkeeping, the twin of _ban_delivered... the record
# already happened, so this only clears inflight and pends or drops the CIDR.
# a failure ticks ban_errors. a CIDR the kur was told to drop unbanned, its
# cidr_silent_drop, is said to be that and is not retried
#
# args:
#   $network  :: the CIDR the send was for
#   $ban_time :: the ban_time it was sent with, kept with it when pended
#   $error    :: the error string the send failed with, or undef on success
#   $dropped  :: why the kur dropped it, or undef when it did not
#
# returns:
#   nothing
#
# example:
#   $self->_subnet_ban_delivered( '192.0.2.0/24', 3600, undef, undef );
sub _subnet_ban_delivered {
	my ( $self, $network, $ban_time, $error, $dropped ) = @_;

	delete( $self->{inflight_bans}{ 'net:' . $network } );

	if ( defined($error) ) {
		$self->_tick('ban_errors');
		$self->{pending_cidr_bans}{$network} = $ban_time;
		log_drek( 'err', 'banishing ' . $network . ' to Kur failed, will retry... ' . $error,
			undef, 'galla-' . $self->{name} );
		return;
	}

	delete( $self->{pending_cidr_bans}{$network} );
	if ( defined($dropped) ) {
		log_drek( 'info', 'Kur dropped the ban of ' . $network . ', so it is not banished... ' . $dropped,
			undef, 'galla-' . $self->{name} );
		return;
	}
	log_drek( 'info', 'banished ' . $network . ' to Kur' . ( defined($ban_time) ? ' ban_time=' . $ban_time : '' ),
		undef, 'galla-' . $self->{name} );

	return;
} ## end sub _subnet_ban_delivered

# the observe-mode twin of _ban_subnet... a crossed shadow subnet bucket raises
# a alert instead of banishing, sending nothing to Kur, chiseling no ledger,
# and ticking subnet_alerts
#
# args:
#   $network  :: the CIDR that crossed
#   $ban_time :: the ban_time a real ban would have had, or undef
#   $context  :: the match context, or undef
#   $score    :: the shadow subnet score that crossed
#   $info     :: the bucket hash, as for _ban_subnet
#
# returns:
#   nothing
#
# example:
#   $self->_alert_subnet( '192.0.2.0/24', 3600, $context, 10, $info );
sub _alert_subnet {
	my ( $self, $network, $ban_time, $context, $score, $info ) = @_;

	my $watcher_name = defined($context) ? $context->{watcher}   : undef;
	my $rule_name    = defined($context) ? $context->{rule_name} : undef;

	$self->_tick( 'subnet_alerts', $watcher_name, $rule_name );
	log_drek(
		'info',
		'would banish '
			. $network
			. ' to Kur (observe mode)'
			. ( defined($ban_time) ? ' ban_time=' . $ban_time : '' ),
		undef,
		'galla-' . $self->{name}
	);

	$self->_eve_emit(
		'alert',
		{
			'banishing' => [$network],
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
			defined($info)     ? ( 'bucket'   => $info )     : (),
			defined($context)  ? %{ $self->_eve_fields( $context, $score ) } : (),
		}
	);

	return;
} ## end sub _alert_subnet

# spawns the persistent async client to the Ereshkigal manager socket...
# lazy-connecting, every request bounded by the config timeout and answered
# locally past it, so the galla's event loop never waits on Kur. only under
# POE... without it (run_tests, a galla driven directly by the tests) the
# blocking client stays the transport, via the _kur_ban fallbacks. errors
# and disconnects are logged
#
# args:
#   none
#
# returns:
#   nothing... the client is kept as $self->{kur_client}
#
# example:
#   $self->_spawn_kur_client;
sub _spawn_kur_client {
	my ($self) = @_;

	my $ident = 'galla-' . $self->{name};
	$self->{kur_client} = POE::Component::Server::JSONUnix::Client->spawn(
		'socket_path'     => $self->{ereshkigal_socket},
		'alias'           => $ident . '-kur-client',
		'auto_connect'    => 0,
		'request_timeout' => $self->{timeout},
		'on_error'        => sub {
			my ( $operation, $errnum, $errstr ) = @_;
			# name the Ereshkigal socket... a connect failure usually means
			# Ereshkigal is down or the path is wrong, and the path says which
			log_drek(
				'err',
				'kur client error during '
					. $operation . ' to "'
					. $self->{ereshkigal_socket} . '"... '
					. $errstr . ' ('
					. $errnum . ')',
				undef,
				$ident
			);
		},
		'on_disconnect' => sub {
			my ( undef, $reason ) = @_;
			log_drek( 'info', 'kur client disconnected... ' . $reason, undef, $ident );
		},
	);

	return;
} ## end sub _spawn_kur_client

# one command over the async client, $done->( $error, $result ) when answered,
# $error undef on ok. reconnects lazily (calls made while connecting are
# queued by the client) and, if the manager demands authentication, completes
# the ownership challenge once on this connection and resends... the same
# dance the blocking client does
#
# args:
#   $command :: the Ereshkigal command, such as 'ban' or 'cidr_ban'
#   $args    :: the hash ref of its args
#   $done    :: a code ref called once with the error string, or with undef
#               and the result of the answer on a status of ok
#
# returns:
#   nothing, the outcome arriving through $done
#
# example:
#   $self->_kur_call( 'ban', { 'ips' => ['192.0.2.7'], 'kur' => 'sshd' }, sub { my ($error) = @_; ... } );
sub _kur_call {
	my ( $self, $command, $args, $done ) = @_;

	my $client = $self->{kur_client};
	$client->connect;

	# a answer is ok on a status of ok, and otherwise carries its error, or
	# is not even a hash and so is a unknown error
	my $is_ok = sub {
		my ($response) = @_;
		return is_plain_hashref($response) && defined( $response->{status} ) && $response->{status} eq 'ok';
	};
	my $error_of = sub {
		my ($response) = @_;
		if ( is_plain_hashref($response) && defined( $response->{error} ) ) {
			return $response->{error};
		}
		return 'unknown error';
	};

	# sends the command, and on a answer of authentication required runs the
	# challenge and then sends itself the once more. auth state lives on the
	# connection, so one challenge is all a connection needs, and the resend
	# passes $may_authenticate false so a manager that goes on demanding
	# authentication is answered with its error rather than looped on
	my $send = sub {
		my ($may_authenticate) = @_;

		# held here as inside the callbacks below __SUB__ is the callback
		my $resend = __SUB__;

		$client->call(
			'command'  => $command,
			'args'     => $args,
			'callback' => sub {
				my ($response) = @_;
				if ( $is_ok->($response) ) {
					$done->( undef, $response->{result} );
					return;
				}
				my $error = $error_of->($response);
				if ( !$may_authenticate || $error !~ /^authentication required/ ) {
					$done->($error);
					return;
				}
				$client->authenticate(
					'callback' => sub {
						my ($verdict) = @_;
						if ( !$is_ok->($verdict) ) {
							$done->( 'authentication failed... ' . $error_of->($verdict) );
							return;
						}
						$resend->(0);
						return;
					},
				);
				return;
			},
		);
		return;
	}; ## end $send = sub
	$send->(1);

	return;
} ## end sub _kur_call

# reads what became of each subject of a ban or cidr_ban out of the answer.
# a status of ok from the manager says only that it passed the ban on, each
# kur's own outcome being inside... the kur down, the firewall refusing the one
# address, a CIDR on a kur with enable_cidr off. a fan_out gate answers for
# every member, and a subject any one of them took is banished. what a member
# beside it would not take is logged and ticked but not retried, as sending it
# again would start the ban over on every member that has it. a answer with no
# kurs in it is taken at its status
#
# args:
#   $subjects :: array ref of the addresses or CIDRs that were sent
#   $field    :: 'ips' or 'cidrs', the key each kur answers under
#   $error    :: the error the whole request failed with, or undef
#   $answer   :: the result of the answer, a hash ref of kurs, a kur name to
#                { ips => { address => { status, error } } }, { error => ... },
#                or { dropped => 1, reason => ... }, and rejected, a subject to
#                { error => ... } for what the manager passed to nobody
#
# returns:
#   two hash refs, each keyed by subject as it was sent... the error of every
#   one no kur took, and the reason for every one dropped by a kur's
#   cidr_silent_drop. a subject in neither is banished
#
# example:
#   my ( $errors, $dropped ) = $self->_kur_verdict( ['192.0.2.7'], 'ips', undef,
#       { 'kurs' => { 'sshd' => { 'error' => 'not running' } } } );
#   # ( { '192.0.2.7' => 'sshd... not running' }, {} )
sub _kur_verdict {
	my ( $self, $subjects, $field, $error, $answer ) = @_;

	if ( defined($error) ) {
		return ( { map { $_ => $error } @{$subjects} }, {} );
	}
	if ( !is_plain_hashref($answer) || !is_plain_hashref( $answer->{kurs} ) ) {
		return ( {}, {} );
	}

	my $rejected = is_plain_hashref( $answer->{rejected} ) ? $answer->{rejected} : {};

	my ( %errors, %dropped, %missed );
	foreach my $subject ( @{$subjects} ) {
		if ( defined( $rejected->{$subject} ) ) {
			$errors{$subject} = 'rejected by the manager';
			next;
		}

		# a kur answers under its own spelling of the subject
		my $key = ( $field eq 'cidrs' ? normalize_cidr($subject) : normalize_ip($subject) ) // $subject;

		my $taken;
		my @refusals;
		my @drops;
		foreach my $kur ( sort( keys( %{ $answer->{kurs} } ) ) ) {
			my $said = $answer->{kurs}{$kur};
			if ( !is_plain_hashref($said) ) {
				push( @refusals, $kur . '... unusable answer' );
				next;
			}
			if ( $said->{dropped} ) {
				push( @drops, $kur . '... ' . ( $said->{reason} // 'no reason given' ) );
				next;
			}
			if ( defined( $said->{error} ) ) {
				push( @refusals, $kur . '... ' . $said->{error} );
				next;
			}
			my $entry = is_plain_hashref( $said->{$field} ) ? $said->{$field}{$key} : undef;
			if ( is_plain_hashref($entry) && ( $entry->{status} // '' ) ne 'ok' ) {
				push( @refusals, $kur . '... ' . ( $entry->{error} // 'unknown error' ) );
				next;
			}
			$taken = 1;
		} ## end foreach my $kur ( sort( keys( %{ $answer->{kurs...}})))

		if ($taken) {
			foreach my $refusal (@refusals) {
				push( @{ $missed{$refusal} }, $subject );
			}
			next;
		}
		if ( @drops && !@refusals ) {
			$dropped{$subject} = join( ', ', @drops );
			next;
		}
		$errors{$subject} = @refusals ? join( ', ', @refusals ) : 'no kur answered';
	} ## end foreach my $subject ( @{$subjects} )

	foreach my $refusal ( sort( keys(%missed) ) ) {
		$self->_tick('ban_errors');
		log_drek(
			'err',
			'banishing '
				. join( ', ', @{ $missed{$refusal} } )
				. ' landed, but not on every kur, and will not be retried... '
				. $refusal,
			undef,
			'galla-' . $self->{name}
		);
	} ## end foreach my $refusal ( sort( keys(%missed) ) )

	return ( \%errors, \%dropped );
} ## end sub _kur_verdict

# a ban to the Ereshkigal manager, one ip or an arrayref, $done->($errors)
# when answered... async over the kur client when it is up, else the
# blocking _send_ban with $done called before this returns, which is what
# keeps a galla usable without a event loop
#
# args:
#   $ips      :: a address or a array ref of them
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $kur      :: the kur to ban in, or undef for this galla's own
#   $done     :: a code ref called with what _kur_verdict returns, a hash ref
#                of address to error for those not banished, empty on success
#
# returns:
#   nothing, the outcome arriving through $done
#
# example:
#   $self->_kur_ban( '192.0.2.7', 3600, undef, sub { my ($errors) = @_; ... } );
sub _kur_ban {
	my ( $self, $ips, $ban_time, $kur, $done ) = @_;

	my $ip_list  = is_plain_arrayref($ips) ? $ips : [$ips];
	my $answered = sub {
		my ( $error, $answer ) = @_;
		$done->( $self->_kur_verdict( $ip_list, 'ips', $error, $answer ) );
		return;
	};

	if ( !defined( $self->{kur_client} ) ) {
		my $answer;
		eval { $answer = $self->_send_ban( $ips, $ban_time, $kur ); };
		$answered->( $@ ? $@ : undef, $answer );
		return;
	}

	$self->_kur_call(
		'ban',
		{
			'ips' => $ip_list,
			'kur' => $kur // $self->{name},
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
		},
		$answered
	);

	return;
} ## end sub _kur_ban

# the CIDR twin of _kur_ban... Ereshkigal's cidr_ban over the kur client
# when it is up, else the blocking _send_cidr_ban
#
# args:
#   $networks :: a CIDR or a array ref of them
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $kur      :: the kur to ban in, or undef for this galla's own
#   $done     :: a code ref called with what _kur_verdict returns, a hash ref
#                of CIDR to error for those not banished, and one of CIDR to
#                reason for those a kur dropped
#
# returns:
#   nothing, the outcome arriving through $done
#
# example:
#   $self->_kur_cidr_ban( '192.0.2.0/24', 3600, undef, sub { my ( $errors, $dropped ) = @_; ... } );
sub _kur_cidr_ban {
	my ( $self, $networks, $ban_time, $kur, $done ) = @_;

	my $network_list = is_plain_arrayref($networks) ? $networks : [$networks];
	my $answered     = sub {
		my ( $error, $answer ) = @_;
		$done->( $self->_kur_verdict( $network_list, 'cidrs', $error, $answer ) );
		return;
	};

	if ( !defined( $self->{kur_client} ) ) {
		my $answer;
		eval { $answer = $self->_send_cidr_ban( $networks, $ban_time, $kur ); };
		$answered->( $@ ? $@ : undef, $answer );
		return;
	}

	$self->_kur_call(
		'cidr_ban',
		{
			'cidrs' => $network_list,
			'kur'   => $kur // $self->{name},
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
		},
		$answered
	);

	return;
} ## end sub _kur_cidr_ban

# the CIDR ban request to the Ereshkigal manager, its cidr_ban command... the
# manager masks the host bits, dedupes, and drops it on a kur that can not do
# CIDR per its cidr_silent_drop. to this galla's kur by default. takes one
# network or an arrayref of them, so the sweep drain sends a batch as one
# request. blocking, a fresh client per call
#
# args:
#   $network  :: a CIDR or a array ref of them
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $kur      :: the kur to ban in, or undef for this galla's own
#
# returns:
#   the result of the answer, as _kur_verdict reads it. dies when Ereshkigal
#   can not be reached or refuses the request whole
#
# example:
#   my $answer = $self->_send_cidr_ban( [ '192.0.2.0/24', '2001:db8::/48' ], 3600 );
sub _send_cidr_ban {
	my ( $self, $network, $ban_time, $kur ) = @_;

	my $client = Ereshkigal::Client->new(
		'socket'  => $self->{ereshkigal_socket},
		'timeout' => $self->{timeout},
	);

	return $client->call_ok(
		'cidr_ban',
		{
			'cidrs' => is_plain_arrayref($network) ? $network : [$network],
			'kur'   => $kur // $self->{name},
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
		}
	);
} ## end sub _send_cidr_ban

# the actual ban request to the Ereshkigal manager, to this galla's kur by
# default or the passed one for a recidive escalation. takes one ip or an
# arrayref of them, so the sweep drain sends a batch as one request.
# blocking, a fresh client per call
#
# args:
#   $ip       :: a address or a array ref of them
#   $ban_time :: the ban duration in seconds, or undef for the kur's default
#   $kur      :: the kur to ban in, or undef for this galla's own
#
# returns:
#   the result of the answer, as _kur_verdict reads it. dies when Ereshkigal
#   can not be reached or refuses the request whole
#
# example:
#   my $answer = $self->_send_ban( '192.0.2.7', 86400, 'recidive' );
sub _send_ban {
	my ( $self, $ip, $ban_time, $kur ) = @_;

	my $client = Ereshkigal::Client->new(
		'socket'  => $self->{ereshkigal_socket},
		'timeout' => $self->{timeout},
	);

	return $client->call_ok(
		'ban',
		{
			'ips' => is_plain_arrayref($ip) ? $ip : [$ip],
			'kur' => $kur // $self->{name},
			defined($ban_time) ? ( 'ban_time' => $ban_time ) : (),
		}
	);
} ## end sub _send_ban

# drains one pending ban queue, IP or CIDR... the pendings are grouped by
# owed ban_time and each group goes out as one batched request, so a down
# Ereshkigal costs the sweep one timeout per group rather than one per
# subject. a non-IP subject restored off an old tablet falls back through
# _ban_ip, which resolves-or-drops it as always. a subject already in flight
# is skipped. what of a group fails stays pending for the next sweep, logged
# once, and the rest of it is delivered
#
# args:
#   $pending :: the pending queue, subject to owed ban_time (undef for the
#               kur's default)... $self->{pending_bans} or
#               $self->{pending_cidr_bans}
#   $subnet  :: true when $pending holds CIDRs
#
# returns:
#   nothing
#
# example:
#   $self->_drain_pending_group( $self->{pending_cidr_bans}, 1 );
sub _drain_pending_group {
	my ( $self, $pending, $subnet ) = @_;

	my $inflight_prefix = $subnet ? 'net:' : 'ip:';

	my %groups;
	foreach my $subject ( sort( keys( %{$pending} ) ) ) {
		if ( !$subnet && !defined( ip_family($subject) ) ) {
			$self->_ban_ip( $subject, $pending->{$subject} );
			next;
		}
		# a subject already being answered for is left alone... the answer
		# will deliver it or leave it pending for the next sweep
		if ( $self->{inflight_bans}{ $inflight_prefix . $subject } ) {
			next;
		}
		my $group_key = $pending->{$subject} // '';
		push( @{ $groups{$group_key} }, $subject );
	} ## end foreach my $subject ( sort( keys( %{$pending} )...))

	my $ident = 'galla-' . $self->{name};
	foreach my $group_key ( sort( keys(%groups) ) ) {
		my $subjects = $groups{$group_key};
		my $ban_time = $group_key eq '' ? undef : $group_key + 0;
		foreach my $subject ( @{$subjects} ) {
			$self->{inflight_bans}{ $inflight_prefix . $subject } = 1;
		}
		my $answered = sub {
			my ( $errors, $dropped ) = @_;
			# the failures of a batch log once for the whole group rather than
			# per subject, and are left pending for the next sweep... the
			# record was written when each was first determined, so a retry
			# never re-emits EVE, it only re-attempts the send
			if ( %{$errors} ) {
				$self->_tick('ban_errors');
				log_drek(
					'err',
					'retrying '
						. scalar( keys( %{$errors} ) )
						. ' pending ban(s) failed, will retry again... '
						. join( ', ', uniqstr( sort( values( %{$errors} ) ) ) ),
					undef,
					$ident
				);
			} ## end if ( %{$errors} )
			foreach my $subject ( @{$subjects} ) {
				if ( defined( $errors->{$subject} ) ) {
					delete( $self->{inflight_bans}{ $inflight_prefix . $subject } );
				} elsif ($subnet) {
					$self->_subnet_ban_delivered( $subject, $ban_time, undef, $dropped->{$subject} );
				} else {
					$self->_ban_delivered( $subject, $ban_time, undef );
				}
			}
			return;
		}; ## end $answered = sub
		if ($subnet) {
			$self->_kur_cidr_ban( $subjects, $ban_time, undef, $answered );
		} else {
			$self->_kur_ban( $subjects, $ban_time, undef, $answered );
		}
	} ## end foreach my $group_key ( sort( keys(%groups) ) )

	return;
} ## end sub _drain_pending_group

=head2 ledger_path

Returns the path of the shared banishment ledger, banishments.csv under the
tablet base dir. It is not per galla, as every galla chisels its
banishments into the one ledger, and the recidive count reads across them
all.

    my $ledger = $galla->ledger_path;

=cut

sub ledger_path {
	my ($self) = @_;

	return $self->{tablet_base_dir} . '/banishments.csv';
}

# escalates to the recidive kur if the subject has now been banished
# max_score times within find_time across all kurs, per the ledger count
# from _ledger_append_and_count... a no-op when recidive is off, and never
# re-counts a recidive escalation itself. the subject is a IP normally, or
# a CIDR when $subnet is set, in which case the escalation goes out as a
# cidr_ban and no country is looked up, a CIDR having no single one. the
# threshold is the recidive max_score, 5 by default, and the ban_time the
# recidive one, 0 by default. a landed escalation writes its own banish
# event, recidive true, with the count beside it
#
# args:
#   $subject :: the address or CIDR just banished
#   $count   :: the ledger count _ledger_append_and_count returned, or
#               undef when the ledger could not be updated
#   $subnet  :: true when $subject is a CIDR, optional
#
# returns:
#   nothing
#
# example:
#   $self->_recidive_check( '192.0.2.7', $ledger_count );
#   $self->_recidive_check( '192.0.2.0/24', $ledger_count, 1 );
sub _recidive_check {
	my ( $self, $subject, $count, $subnet ) = @_;

	if ( !defined( $self->{recidive} ) ) {
		return;
	}
	# a escalation to the recidive kur is not itself a offense to count
	if ( $self->{name} eq $self->{recidive}{kur} ) {
		return;
	}

	my $max_score = $self->{recidive}{max_score} // 5;
	my $ban_time  = defined( $self->{recidive}{ban_time} ) ? $self->{recidive}{ban_time} : 0;

	if ( !defined($count) || $count < $max_score ) {
		return;
	}

	$self->_tick('recidivists');
	log_drek(
		'info',
		'recidivist '
			. $subject
			. ' banished '
			. $count
			. ' times, dragging through to the recidive kur "'
			. $self->{recidive}{kur} . '"',
		undef,
		'galla-' . $self->{name}
	);

	my $escalated = sub {
		my ( $errors, $dropped ) = @_;
		my $error = $errors->{$subject} // $dropped->{$subject};
		if ( defined($error) ) {
			$self->_tick('ban_errors');
			log_drek( 'err', 'banishing recidivist ' . $subject . ' failed... ' . $error,
				undef, 'galla-' . $self->{name} );
			return;
		}
		# a recidive escalation is its own banish event, to the recidive kur,
		# with the ledger count and no single triggering line
		my $country
			= ( !$subnet && $self->{eve_enable} && defined( $self->{geoip} ) ) ? $self->_country_of($subject) : undef;
		$self->_eve_emit(
			'banish',
			{
				'banishing' => [$subject],
				'kur'       => $self->{recidive}{kur},
				'ban_time'  => $ban_time,
				'count'     => $count,
				# what the ledger count had to reach, the recidive gate's own
				# threshold rather than any watcher's... the count is this
				# event's score, so it reads the same way
				'threshold' => $max_score + 0,
				defined($country) ? ( 'country' => $country ) : (),
				'recidive' => \1,
			}
		);
		return;
	}; ## end $escalated = sub

	if ($subnet) {
		$self->_kur_cidr_ban( $subject, $ban_time, $self->{recidive}{kur}, $escalated );
	} else {
		$self->_kur_ban( $subject, $ban_time, $self->{recidive}{kur}, $escalated );
	}

	return;
} ## end sub _recidive_check

# the recidive window in seconds, 0 when recidive is off... the recidive
# find_time, a week when unset
#
# args:
#   none
#
# returns:
#   the window in seconds, or 0
#
# example:
#   my $find_time = $self->_recidive_find_time;    # 604800
sub _recidive_find_time {
	my ($self) = @_;

	if ( !defined( $self->{recidive} ) ) {
		return 0;
	}
	return $self->{recidive}{find_time} // 604800;
}

# how much of the ledger ahead of the folded-to offset is remembered, a few rows
my $LEDGER_TAIL = 256;

# reads what is right ahead of a offset of the ledger... remembered beside the
# folded-to offset, it is what tells that the ledger was compacted since, as a
# sibling may do and others then append to till it is as long as it was
#
# args:
#   $fh     :: the open ledger handle, whose position is moved
#   $offset :: the offset to read up to
#
# returns:
#   the up to 256 bytes ahead of it. dies when it can not be read
#
# example:
#   my $tail = _ledger_tail( $fh, 4096 );
sub _ledger_tail {
	my ( $fh, $offset ) = @_;

	my $length = min( $offset, $LEDGER_TAIL );
	seek( $fh, $offset - $length, 0 )         || die( 'seek failed... ' . $! );
	defined( read( $fh, my $tail, $length ) ) || die( 'read failed... ' . $! );

	return $tail;
}

# folds ledger rows from the folded-to offset onward into the in-memory
# recidive tally, subject => [epochs]... rows landing on the recidive kur
# itself are never counted, as a escalation's landing is not a offense.
# expects the caller to hold the ledger lock. a ledger shorter than the
# offset, or with something else ahead of it than was there, was compacted, so
# the tally restarts from the top. rows already past the window are skipped,
# and the offset ends at EOF
#
# args:
#   $fh           :: the open, locked ledger handle
#   $now          :: the current epoch
#   $find_time    :: the recidive window in seconds
#   $recidive_kur :: the name of the recidive kur, whose rows are skipped
#
# returns:
#   nothing... $self->{ledger_tally}, $self->{ledger_offset}, and
#   $self->{ledger_tail} are updated. dies if a seek or read fails
#
# example:
#   $self->_ledger_fold( $fh, time, 604800, 'recidive' );
sub _ledger_fold {
	my ( $self, $fh, $now, $find_time, $recidive_kur ) = @_;

	# a ledger smaller than the folded-to offset was compacted by somebody, as
	# was one that no longer has the same rows ahead of it, so the tally starts
	# over from the top
	my $size = ( stat($fh) )[7];
	if (   !defined( $self->{ledger_offset} )
		|| $size < $self->{ledger_offset}
		|| _ledger_tail( $fh, $self->{ledger_offset} ) ne $self->{ledger_tail} )
	{
		$self->{ledger_offset} = 0;
		$self->{ledger_tally}  = {};
	}

	seek( $fh, $self->{ledger_offset}, 0 ) || die( 'seek failed... ' . $! );
	while ( my $line = <$fh> ) {
		chomp($line);
		if ( !$csv->parse($line) ) {
			next;
		}
		my ( $epoch, $kur, $row_ip ) = $csv->fields;
		if ( !defined($epoch) || $epoch !~ /^[0-9]+$/ || !defined($row_ip) || $row_ip eq '' ) {
			next;
		}
		if ( $kur eq $recidive_kur || ( $now - $epoch ) >= $find_time ) {
			next;
		}
		push( @{ $self->{ledger_tally}{$row_ip} }, $epoch + 0 );
	} ## end while ( my $line = <$fh> )
	$self->{ledger_offset} = tell($fh);
	$self->{ledger_tail}   = _ledger_tail( $fh, $self->{ledger_offset} );

	return;
} ## end sub _ledger_fold

# chisels a banishment row into the shared ledger under a exclusive lock
# and returns how many times this IP appears within the recidive window.
# rows are epoch,kur,ip,rule,watcher. only rows appended since the last
# look are read, folded into a live tally, so a ban costs O(new rows)
# rather than O(ledger)... the whole-ledger pruning to ledger_keep lives in
# _ledger_compact, off the ban path, on the checkpoint cadence. with
# recidive off the row is appended and nothing is read
#
# args:
#   $ip      :: the address or CIDR banished
#   $context :: the match context, its rule_name and watcher filling those
#               columns, or undef to leave them empty
#
# returns:
#   the count of rows for $ip in the window, this one included, 0 with
#   recidive off, or undef when the ledger could not be written, which is
#   logged
#
# example:
#   my $ledger_count = $self->_ledger_append_and_count( '192.0.2.7', $context );    # 3
sub _ledger_append_and_count {
	my ( $self, $ip, $context ) = @_;

	my $now          = time;
	my $find_time    = $self->_recidive_find_time;
	my $recidive_kur = defined( $self->{recidive} ) ? $self->{recidive}{kur} : '';

	my $rule    = defined($context) && defined( $context->{rule_name} ) ? $context->{rule_name} : '';
	my $watcher = defined($context) && defined( $context->{watcher} )   ? $context->{watcher}   : '';

	my $path = $self->ledger_path;
	try {
		open( my $fh, '+>>', $path ) || die( 'open failed... ' . $! );
		flock( $fh, LOCK_EX )        || die( 'lock failed... ' . $! );

		# with recidive off nothing ever reads the tally, so the row is
		# purely appended and the ledger is never even read here
		if ($find_time) {
			$self->_ledger_fold( $fh, $now, $find_time, $recidive_kur );
		}

		# a fresh ledger gets its header ahead of the first row... the
		# append mode writes land at EOF regardless of the read position
		if ( ( stat($fh) )[7] == 0 ) {
			print( $fh "epoch,kur,ip,rule,watcher\n" ) || die( 'write failed... ' . $! );
		}
		# a newline in the rule or watcher would split the row for the
		# line-wise readers, so it is dropped rather than quoted
		my @row = ( $now, $self->{name}, $ip, map { s{[\r\n]}{}gr } ( $rule, $watcher ) );
		$csv->combine(@row);
		print( $fh $csv->string . "\n" ) || die( 'write failed... ' . $! );
		if ($find_time) {
			$self->{ledger_offset} = tell($fh);
			$self->{ledger_tail}   = _ledger_tail( $fh, $self->{ledger_offset} );
		}

		close($fh) || die( 'close failed... ' . $! );
	} catch ($caught) {
		log_drek( 'err', 'the banishment ledger "' . $path . '" could not be updated... ' . $caught,
			undef, 'galla-' . $self->{name} );
		return undef;
	}

	if ( !$find_time ) {
		return 0;
	}

	# the just-chiseled row counts too, folded straight into the tally...
	# unless this galla is the recidive kur, whose rows never count
	if ( $self->{name} ne $recidive_kur ) {
		push( @{ $self->{ledger_tally}{$ip} }, $now );
	}

	my $count = 0;
	if ( defined( $self->{ledger_tally}{$ip} ) ) {
		@{ $self->{ledger_tally}{$ip} } = grep { ( $now - $_ ) < $find_time } @{ $self->{ledger_tally}{$ip} };
		$count = scalar( @{ $self->{ledger_tally}{$ip} } );
		if ( !$count ) {
			delete( $self->{ledger_tally}{$ip} );
		}
	}

	return $count;
} ## end sub _ledger_append_and_count

# prunes the shared ledger to ledger_keep under the exclusive lock, rows
# inside the recidive window surviving whatever ledger_keep says... ran on
# the checkpoint cadence rather than per ban, and a no-op when ledger_keep
# is 0, keep forever. unfolded rows are folded first so the offset landing
# at the rewritten EOF loses nothing. a missing ledger is left be, and a
# failure is logged, never thrown
#
# args:
#   none
#
# returns:
#   nothing
#
# example:
#   $self->_ledger_compact;
sub _ledger_compact {
	my ($self) = @_;

	if ( !$self->{ledger_keep} ) {
		return;
	}

	my $now          = time;
	my $find_time    = $self->_recidive_find_time;
	my $recidive_kur = defined( $self->{recidive} ) ? $self->{recidive}{kur} : '';

	my $keep = max( $self->{ledger_keep}, $find_time );

	my $path = $self->ledger_path;
	if ( !-f $path ) {
		return;
	}
	try {
		open( my $fh, '+<', $path ) || die( 'open failed... ' . $! );
		flock( $fh, LOCK_EX )       || die( 'lock failed... ' . $! );

		if ($find_time) {
			$self->_ledger_fold( $fh, $now, $find_time, $recidive_kur );
		}

		seek( $fh, 0, 0 ) || die( 'seek failed... ' . $! );
		my @kept;
		while ( my $line = <$fh> ) {
			chomp($line);
			if ( !$csv->parse($line) ) {
				next;
			}
			my ( $epoch, undef, $row_ip ) = $csv->fields;
			if ( !defined($epoch) || $epoch !~ /^[0-9]+$/ || !defined($row_ip) || $row_ip eq '' ) {
				next;
			}
			if ( ( $now - $epoch ) >= $keep ) {
				next;
			}
			push( @kept, $line );
		} ## end while ( my $line = <$fh> )

		seek( $fh, 0, 0 )                                        || die( 'seek failed... ' . $! );
		truncate( $fh, 0 )                                       || die( 'truncate failed... ' . $! );
		print( $fh "epoch,kur,ip,rule,watcher\n" )               || die( 'write failed... ' . $! );
		print( $fh join( "\n", @kept ) . ( @kept ? "\n" : '' ) ) || die( 'write failed... ' . $! );
		if ($find_time) {
			$self->{ledger_offset} = tell($fh);
			$self->{ledger_tail}   = _ledger_tail( $fh, $self->{ledger_offset} );
		}

		close($fh) || die( 'close failed... ' . $! );
	} catch ($caught) {
		log_drek( 'err', 'compacting the banishment ledger "' . $path . '" failed... ' . $caught,
			undef, 'galla-' . $self->{name} );
	}

	return;
} ## end sub _ledger_compact

# ran every ten seconds via the sweeper... retries pending bans and drops
# counter entries that have entirely aged out. in order it drains both
# pending queues, trims the pressure meter, drops per-IP, subnet, and
# distinct entries past the keep_window (real and shadow), ages the recidive tally,
# reloads any namtar list whose file changed, syncs the fleet marks, expires
# marks and tracked records, and sweeps each rule's correlation state once
#
# args:
#   none
#
# returns:
#   nothing
#
# example:
#   $self->_sweep;
sub _sweep {
	my ($self) = @_;

	$self->_drain_pending_group( $self->{pending_bans},      0 );
	$self->_drain_pending_group( $self->{pending_cidr_bans}, 1 );

	# so counters for IPs never seen again don't linger forever... any
	# still-relevant entry gets re-pruned properly on its next hit. the
	# shadow families of observe mode are swept the same way
	my $now = time;

	# the spans of the pressure meter no gate reads back as far as
	foreach my $meter ( values( %{ $self->{pressure_meter} } ) ) {
		delete( @{$meter}{ grep { $_ <= $now - $self->{pressure_window} - 10 } keys( %{$meter} ) } );
	}
	foreach my $bucket (
		$self->{counters},        values( %{ $self->{rule_counters} } ),
		$self->{shadow_counters}, values( %{ $self->{shadow_rule_counters} } )
		)
	{
		foreach my $ip ( keys( %{$bucket} ) ) {
			my $newest = $bucket->{$ip}[-1];
			if ( !defined($newest) || ( $now - $newest->[0] ) > $self->{keep_window} ) {
				delete( $bucket->{$ip} );
			}
		}
	} ## end foreach my $bucket ( $self->{counters}, values(...))
	foreach my $rule_counters ( $self->{rule_counters}, $self->{shadow_rule_counters} ) {
		foreach my $rule_name ( keys( %{$rule_counters} ) ) {
			if ( !%{ $rule_counters->{$rule_name} } ) {
				delete( $rule_counters->{$rule_name} );
			}
		}
	}

	# the subnet buckets the same way, per family, real and shadow... a network
	# with no recent deposit is dropped so a quiet CIDR does not linger
	foreach my $store ( $self->{subnet_counters}, $self->{shadow_subnet_counters} ) {
		foreach my $family ( keys( %{$store} ) ) {
			foreach my $network ( keys( %{ $store->{$family} } ) ) {
				my $newest = $store->{$family}{$network}[-1];
				if ( !defined($newest) || ( $now - $newest->[0] ) > $self->{keep_window} ) {
					delete( $store->{$family}{$network} );
				}
			}
		}
	} ## end foreach my $store ( $self->{subnet_counters}, $self...)

	# the distinct-cardinality sets the same way, a coarse cleanup, the register
	# path re-prunes per the effective find_time
	foreach my $dcounters ( $self->{distinct_counters}, $self->{shadow_distinct_counters} ) {
		foreach my $rule_name ( keys( %{$dcounters} ) ) {
			foreach my $ip ( keys( %{ $dcounters->{$rule_name} } ) ) {
				my $set = $dcounters->{$rule_name}{$ip};
				foreach my $value ( keys( %{$set} ) ) {
					if ( ( $now - $set->{$value} ) > $self->{keep_window} ) {
						delete( $set->{$value} );
					}
				}
				if ( !%{$set} ) {
					delete( $dcounters->{$rule_name}{$ip} );
				}
			} ## end foreach my $ip ( keys( %{ $dcounters->{$rule_name...}}))
			if ( !%{ $dcounters->{$rule_name} } ) {
				delete( $dcounters->{$rule_name} );
			}
		} ## end foreach my $rule_name ( keys( %{$dcounters} ) )
	} ## end foreach my $dcounters ( $self->{distinct_counters...})

	# the recidive tally the same way... a subject whose banishments have
	# all aged past the window is dropped rather than lingering
	if ( defined( $self->{recidive} ) && is_plain_hashref( $self->{ledger_tally} ) ) {
		my $find_time = $self->_recidive_find_time;
		foreach my $subject ( keys( %{ $self->{ledger_tally} } ) ) {
			@{ $self->{ledger_tally}{$subject} }
				= grep { ( $now - $_ ) < $find_time } @{ $self->{ledger_tally}{$subject} };
			if ( !@{ $self->{ledger_tally}{$subject} } ) {
				delete( $self->{ledger_tally}{$subject} );
			}
		}
	} ## end if ( defined( $self->{recidive} ) && is_plain_hashref...)

	# reload any namtar list slot whose file mtime changed, appeared, or
	# vanished, so a updated feed takes effect within a sweep... _load keys
	# by the same slot, so it overwrites in place
	foreach my $key ( keys( %{ $self->{namtar_files} } ) ) {
		my $rec    = $self->{namtar_files}{$key};
		my $mtime  = ( stat( $rec->{path} ) )[9];
		my $cached = $rec->{mtime};
		if ( ( $mtime // -1 ) != ( $cached // -1 ) ) {
			$self->_load_namtar_file($rec);
		}
	}

	# drain the fleet mark bus into the live marks before expiring, so a
	# freshly gossiped brand is present and then aged by the same pass
	$self->_sync_marks;

	# expire marks whose ttl has run out, so a ttl elapses on time rather
	# than waiting on the next line that would key it
	foreach my $mark_name ( keys( %{ $self->{marks} } ) ) {
		my $store = $self->{marks}{$mark_name};
		foreach my $key ( keys( %{$store} ) ) {
			if ( $store->{$key}{expires} <= $now ) {
				delete( $store->{$key} );
			}
		}
		if ( !%{$store} ) {
			delete( $self->{marks}{$mark_name} );
		}
	} ## end foreach my $mark_name ( keys( %{ $self->{marks}...}))

	# expire tracked records beside the marks, for the same reason... a ttl
	# elapses on time rather than waiting on the next line that would key it
	Log::Gate::Tracks::track_prune( $self->{tracked}, $now );

	# expire the correlation state of the rules... rule objects are shared
	# across watchers, so sweep each once
	my %swept;
	foreach my $watcher_name ( keys( %{ $self->{watchers} } ) ) {
		foreach my $binding ( @{ $self->{watchers}{$watcher_name}{bindings} } ) {
			my $rule_obj = $binding->{rule};
			if ( !$swept{$rule_obj} ) {
				$swept{$rule_obj} = 1;
				$rule_obj->sweep_state($now);
			}
		}
	}

	return;
} ## end sub _sweep

#
# JSONUnix command handlers
#

# the per-watcher journal-or-files rendering shared by status and
# watching... status names the file specs logs where watching names them
# globs, a wire shape kept as chiseled, so the key is the caller's
#
# args:
#   $watcher  :: the watcher's hash ref from $self->{watchers}
#   $spec_key :: the key to put a file watcher's log specs under, 'logs' or
#                'globs'
#
# returns:
#   a list of key/value pairs... journal and journal_running (0 or 1) for a
#   journal watcher, else $spec_key and following, the sorted files with a
#   tail now
#
# example:
#   my %shown = $self->_watcher_following( $watcher, 'globs' );
#   # ( 'globs' => [ '/var/log/auth.log*' ], 'following' => [ '/var/log/auth.log' ] )
sub _watcher_following {
	my ( $self, $watcher, $spec_key ) = @_;

	if ( $watcher->{is_journal} ) {
		return (
			'journal'         => $watcher->{journal_matches},
			'journal_running' => defined( $watcher->{journal_helper} ) && defined( $watcher->{journal_helper}->pid ) ? 1 : 0,
		);
	}
	return (
		$spec_key   => $watcher->{log_spec},
		'following' => [ defined( $watcher->{tail} ) ? $watcher->{tail}->files : () ],
	);
} ## end sub _watcher_following

# the status command... the galla's own report, the shape the manager
# folds into its status_all and status_galla
#
# args:
#   none
#
# returns:
#   a hash ref of name, pid, uptime (seconds, 0 before start_server),
#   watchers (per watcher its parser, rules, settings, and what
#   _watcher_following gives under logs), stats, tracked_ips (IPs with
#   live hits in any bucket, each once), tracked_subnets (v4 and v6 networks
#   with live tallies), pending_bans and pending_cidr_bans (sorted array
#   refs of subjects awaiting retry), and recidive (the recidive kur, or
#   undef)
#
# example:
#   my $status = $self->_cmd_status;
#   # { 'name' => 'sshd', 'pid' => 4242, 'uptime' => 3600, 'tracked_ips' => 3, ... }
sub _cmd_status {
	my ($self) = @_;

	my $watchers = {};
	foreach my ( $watcher_name, $watcher ) ( %{ $self->{watchers} } ) {
		$watchers->{$watcher_name} = {
			'parser'   => $watcher->{parser},
			'rules'    => [ map { $_->{name} } @{ $watcher->{bindings} } ],
			'settings' => $watcher->{settings},
			$self->_watcher_following( $watcher, 'logs' ),
		};
	}

	# a IP may live in the shared bucket and per-rule buckets at once...
	# count each defendant once. hits are held in time order, so the last says
	# if any still counts
	my $now = time;
	my %tracked;
	foreach my $counted ( $self->_counting_buckets(0) ) {
		foreach my ( $ip, $hits ) ( %{ $counted->{hits} } ) {
			if ( @{$hits} && $hits->[-1][0] > $now - $counted->{window} ) {
				$tracked{$ip} = 1;
			}
		}
	}
	my $tracked_subnets = grep { @{$_} && $_->[-1][0] > $now - $self->{subnet_window} }
		map { values( %{$_} ) } values( %{ $self->{subnet_counters} } );

	return {
		'name'              => $self->{name},
		'pid'               => $$,
		'uptime'            => defined( $self->{started} ) ? time - $self->{started} : 0,
		'watchers'          => $watchers,
		'stats'             => $self->{stats},
		'tracked_ips'       => scalar( keys(%tracked) ),
		'tracked_subnets'   => $tracked_subnets,
		'pending_bans'      => [ sort( keys( %{ $self->{pending_bans} } ) ) ],
		'pending_cidr_bans' => [ sort( keys( %{ $self->{pending_cidr_bans} } ) ) ],
		'recidive'          => defined( $self->{recidive} ) ? $self->{recidive}{kur} : undef,
	};
} ## end sub _cmd_status

# makes the EVE log's dir if it is missing, best effort... telemetry
# should never take the galla down, so a failure is logged and swallowed
#
# args:
#   none... eve_log is read off $self
#
# returns:
#   nothing
#
# example:
#   $self->_ensure_eve_dir;
sub _ensure_eve_dir {
	my ($self) = @_;

	# parent is "." for a bare filename, and mkpath makes every missing level
	# and is a no-op for a dir that already exists
	try {
		path( $self->{eve_log} )->parent->mkpath;
	} catch ($caught) {
		log_drek( 'err', 'making the dir for the EVE log "' . $self->{eve_log} . '" failed... ' . $caught,
			undef, 'galla-' . $self->{name} );
	}

	return;
} ## end sub _ensure_eve_dir

# renders a port for the EVE event... a number where it reads as one, and
# whatever it was otherwise.
#
# a JSON schema hands a port over as a native integer while a regexp capture
# hands over the string "22", and the two land in the one EVE field. left
# alone, whichever arrives at a dynamic mapping first decides the type, and a
# port stored as a keyword loses every range query over it.
#
# args:
#   $port :: the found var's value, or undef where the rule named a var the
#            line did not carry
#
# returns undef for undef, the value as a number where it is all digits, and
# the value untouched otherwise... a var pointed at something that is not a
# port is written as it is rather than dropped, so the rule bug surfaces
# instead of hiding.
#
# example:
#   _eve_port('22')     # 22, a number
#   _eve_port(22)       # 22
#   _eve_port(undef)    # undef
#   _eve_port('imaps')  # 'imaps', the rule naming the wrong var
sub _eve_port {
	my ($port) = @_;

	if ( !defined($port) || $port !~ /^[0-9]+$/ ) {
		return $port;
	}

	return $port + 0;
}

# sums the weights of a bucket's [epoch, weight] entries into its score...
# a plain function, not a method
#
# args:
#   $entries :: a array ref of hit entries, each a array ref whose second
#               element is the weight... [ $epoch, $weight, ... ]
#
# returns:
#   the sum of the weights, 0 for a empty bucket
#
# example:
#   my $score = _score_of( [ [ 1700000000, 1 ], [ 1700000005, 2.5 ] ] );    # 3.5
sub _score_of {
	my ($entries) = @_;

	return sum0( map { $_->[1] } @{$entries} );
}

# the accused command... every IP with live hits that has not yet crossed,
# real buckets only, the shadow ones of observe mode left out
#
# args:
#   none
#
# returns:
#   a hash ref of name and accused, accused keyed by IP, each a hash of
#   hits (the live hit count), score (their weighted sum, what races
#   max_score), first and last (the epochs of the oldest and newest hit),
#   and, for a IP in a rule's own bucket, rules keyed by rule name with
#   those same four for that bucket alone
#
# example:
#   my $accused = $self->_cmd_accused;
#   # { 'name' => 'sshd', 'accused' => { '192.0.2.7' => { 'hits' => 2, 'score' => 2,
#   #     'first' => 1700000000, 'last' => 1700000030 } } }
sub _cmd_accused {
	my ($self) = @_;

	# every live hit per IP, the shared bucket and any per-rule buckets
	# together... the per-rule buckets also broken out under rules, as each
	# is racing its own thresholds. each hit is a [epoch, weight] pair, so a
	# defendant carries both a raw hit count and the weighted score that is
	# what actually races max_score
	my $now = time;
	my %all;
	my %by_rule;
	foreach my $counted ( $self->_counting_buckets(0) ) {
		foreach my ( $ip, $hits ) ( %{ $counted->{hits} } ) {
			my @live = grep { $_->[0] > $now - $counted->{window} } @{$hits};
			if ( !@live ) {
				next;
			}
			push( @{ $all{$ip} }, @live );
			if ( defined( $counted->{rule} ) ) {
				$by_rule{$ip}{ $counted->{rule} } = {
					'hits'  => scalar(@live),
					'score' => _score_of( \@live ),
					'first' => $live[0][0],
					'last'  => $live[-1][0],
				};
			}
		} ## end foreach my ( $ip, $hits ) ( %{ $counted->{hits}...})
	} ## end foreach my $counted ( $self->_counting_buckets(...))

	my $accused = {};
	foreach my $ip ( keys(%all) ) {
		my @hits = sort { $a->[0] <=> $b->[0] } @{ $all{$ip} };
		$accused->{$ip} = {
			'hits'  => scalar(@hits),
			'score' => _score_of( \@hits ),
			'first' => $hits[0][0],
			'last'  => $hits[-1][0],
			defined( $by_rule{$ip} ) ? ( 'rules' => $by_rule{$ip} ) : (),
		};
	} ## end foreach my $ip ( keys(%all) )

	return {
		'name'    => $self->{name},
		'accused' => $accused,
	};
} ## end sub _cmd_accused

# the marked command... the live marks, any expired but not yet swept left
# out
#
# args:
#   none
#
# returns:
#   a hash ref of name and marks, marks keyed by mark name then branded key,
#   each a hash of expires (epoch), key (the branded key as it was before
#   it was joined, the list of its parts for a compound one), hosts (from
#   mark_hosts, how many hosts of the fleet set it), and value when the mark
#   stores one
#
# example:
#   my $marked = $self->_cmd_marked;
#   # { 'name' => 'sshd', 'marks' => { 'banished' => { '192.0.2.7' =>
#   #     { 'expires' => 1700003600, 'key' => '192.0.2.7', 'hosts' => 1 } } } }
sub _cmd_marked {
	my ($self) = @_;

	# the live marks store, per name a hash of branded keys, each with its
	# expiry and the harvested value when there is one
	my $now   = time;
	my $marks = {};
	foreach my ( $mark_name, $store ) ( %{ $self->{marks} } ) {
		foreach my $key ( keys( %{$store} ) ) {
			if ( $store->{$key}{expires} <= $now ) {
				next;
			}
			$marks->{$mark_name}{$key} = {
				'expires' => $store->{$key}{expires},
				'key'     => Log::Gate::Tracks::track_render($key),
				'hosts'   => Log::Gate::Marks::mark_hosts( $store->{$key} ),
				exists( $store->{$key}{value} ) ? ( 'value' => $store->{$key}{value} ) : (),
			};
		} ## end foreach my $key ( keys( %{$store} ) )
	} ## end foreach my ( $mark_name, $store ) ( %{ $self->{...}})

	return {
		'name'  => $self->{name},
		'marks' => $marks,
	};
} ## end sub _cmd_marked

# the tracked command... the live tracked records, any expired but not yet
# swept left out
#
# args:
#   none
#
# returns:
#   a hash ref of name and tracked, tracked keyed by track name then the
#   stored key, each a hash of expires (epoch), key (the key split, a array
#   for a compound one, a scalar otherwise), and fields (what the
#   transaction has accumulated)
#
# example:
#   my $tracked = $self->_cmd_tracked;
#   # { 'name' => 'postfix', 'tracked' => { 'postfix_queue' => { '4F1A2B3C' =>
#   #     { 'expires' => 1700000600, 'key' => '4F1A2B3C', 'fields' => { 'from' => 'a@example.com' } } } } }
sub _cmd_tracked {
	my ($self) = @_;

	# the live tracked store, per track name a hash of keys, each with its
	# expiry and the fields the transaction has accumulated so far. the
	# compound keys are handed back split, the way the EVE event renders
	# them, rather than carrying the separator they are joined on
	my $now     = time;
	my $tracked = {};
	foreach my ( $track_name, $store ) ( %{ $self->{tracked} } ) {
		foreach my $key ( keys( %{$store} ) ) {
			if ( $store->{$key}{expires} <= $now ) {
				next;
			}
			$tracked->{$track_name}{$key} = {
				'expires' => $store->{$key}{expires},
				'key'     => Log::Gate::Tracks::track_render($key),
				'fields'  => $store->{$key}{fields},
			};
		} ## end foreach my $key ( keys( %{$store} ) )
	} ## end foreach my ( $track_name, $store ) ( %{ $self->...})

	return {
		'name'    => $self->{name},
		'tracked' => $tracked,
	};
} ## end sub _cmd_tracked

# the watching command... per watcher, what it is set to watch and what it
# follows now
#
# args:
#   none
#
# returns:
#   a hash ref of name and watchers, watchers keyed by watcher name, each
#   what _watcher_following gives under globs... globs and following for a
#   file watcher, journal and journal_running for a journal one
#
# example:
#   my $watching = $self->_cmd_watching;
#   # { 'name' => 'sshd', 'watchers' => { 'auth' => { 'globs' => [ '/var/log/auth.log*' ],
#   #     'following' => [ '/var/log/auth.log' ] } } }
sub _cmd_watching {
	my ($self) = @_;

	# per watcher, what it was set to watch versus what it is watching now...
	# for file watchers the log specs are the literal paths and globs it hunts
	# by, while following is the concrete files a spec has resolved to and has
	# a tail on right now. for journal watchers the journalctl matches
	# stand in for the specs, with journal_running saying whether it is up
	my $watchers = {};
	foreach my ( $watcher_name, $watcher ) ( %{ $self->{watchers} } ) {
		$watchers->{$watcher_name} = { $self->_watcher_following( $watcher, 'globs' ) };
	}

	return {
		'name'     => $self->{name},
		'watchers' => $watchers,
	};
} ## end sub _cmd_watching

# the stop command... marks the galla stopping, shuts the kur client,
# checkpoints, posts stop_tails, answers, and has the server shut down a
# second later. shutting the client errors every in-flight ban back into the
# pending queues, but not till this has returned, so it is the checkpoint
# start_server ends on that puts those on the tablet for the next start to
# retry
#
# args:
#   $ctx :: the JSONUnix request context, answered and closed here
#
# returns:
#   undef, the reply { stopping => 1 } having gone out through $ctx
#
# example:
#   'stop' => sub { my ( undef, undef, $ctx ) = @_; return $self->_cmd_stop($ctx); },
sub _cmd_stop {
	my ( $self, $ctx ) = @_;

	my $ident = 'galla-' . $self->{name};

	log_drek( 'info', 'stop requested', undef, $ident );

	# keeps the sweeper from rescheduling so its session can end
	$self->{stopping} = 1;

	# drop the kur client... every in-flight ban is answered with an error once
	# this has returned, landing back in the pending queues for the checkpoint
	# start_server ends on to persist
	if ( defined( $self->{kur_client} ) ) {
		$self->{kur_client}->shutdown;
		$self->{kur_client} = undef;
	}

	# leave fresh tablets behind, while the wheels still exist to snapshot
	# their positions from
	$self->checkpoint;

	$poe_kernel->post( 'galla-tails-' . $self->{name}, 'stop_tails' );

	$ctx->respond_result( { 'stopping' => 1 } );
	$ctx->close;

	# the current session is the JSONUnix server session, so this fires its
	# shutdown state after the response has had time to flush
	$poe_kernel->delay( 'shutdown', 1 );

	return undef;
} ## end sub _cmd_stop

=head1 ERROR CODES / ERROR FLAGS

Error handling is provided by L<Error::Helper>. All errors
are considered fatal.

=head2 1, configLoadFailed

Failed to read or parse the config file, or the C<digest_key> it names could
not be read.

=head2 2, noSuchKur

The config has no kur of the specified name.

=head2 3, invalidKurDef

The def of the kur is invalid. See L<App::Baphomet::Config>.

=head2 4, NErunBaseDir

The run base dir or the galla dir under it does not exist or is not a
directory.

=head2 5, nonRWrunBaseDir

The run base dir or the galla dir under it is not readable or writable by
the current user.

=head2 6, rulesLoadFailed

Failed to load a rule referenced by a watcher... no such rule, unparsable,
uncompilable, or its embedded tests failing. Or one that loaded can not be used
by the watcher... its parser makes no lines for it, or the rule names a list,
window, or munger set there is none of. Or a C<rule_config> names a rule that
is not listed where it could apply.

=head2 7, tabletStoreError

The state tablet store could not be set up... the file backend's base dir is
not read/writable, a configured backend would not load, or a store such as the
redis backend's could not be reached. See L<App::Baphomet::ClayTablet>.

=cut

1;
