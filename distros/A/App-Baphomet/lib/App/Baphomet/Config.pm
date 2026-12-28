package App::Baphomet::Config;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Ref::Util  qw( is_plain_arrayref is_plain_coderef is_plain_hashref );
use Exporter   qw( import );
use Path::Tiny qw( path );
use TOML::Tiny qw( from_toml );
# the int and severity checks are the ones a rule def is vetted with, so a
# setting and the rule key it stands in for are held to the same thing
use Log::Gate::Shape qw( is_kind is_non_negative_int is_positive_int );
use Log::Gate::IP    qw( compile_networks );

=pod

=head1 NAME

App::Baphomet::Config - Config loading and checking shared by the baphomet manager and galla workers.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

our @EXPORT_OK
	= qw( load_config kur_split check_kur_def resolve_settings resolve_country_codes resolve_asn_lists resolve_namtar_lists resolve_active_time resolve_rule_config check_rule_config_names read_digest_key watcher_rules watcher_logs watcher_journal watcher_is_journal watcher_join pidfile_or_daemonize known_command );

# the manager commands a per-command authorization rule may name... the one
# authority the config checks validate against, so the config and the
# manager can not drift on what commands exist. App::Baphomet guards its own
# handler table against this list at startup
our @COMMANDS = qw( status status_all status_galla accused marked tracked watching banished digest stop );
my %command_set = map { $_ => 1 } @COMMANDS;

=head1 SYNOPSIS

    use App::Baphomet::Config qw( load_config kur_split check_kur_def resolve_settings );

    my $config = load_config('/usr/local/etc/baphomet/config.toml');

    foreach my $name ( keys( %{ $config->{kur} } ) ) {
        check_kur_def( $name, $config->{kur}{$name} );
        my ( $settings, $watchers ) = kur_split( $config->{kur}{$name} );
    }

=head1 DESCRIPTION

Both the C<baphomet> manager and the C<galla> workers read the same TOML
config file, so the loading, defaulting, and checking live here instead of
each carrying their own copy.

The config file is TOML. Hashes under C<kur> define kurs, with the name of
the hash being the kur name, which must match a kur name over on the
Ereshkigal side as it is what ban requests are targeted at. Scalar keys
inside a kur hash are settings for that kur while hash keys inside it are
watchers, each binding a log file to a parser and a rule.

    # the base kur config for sshd
    [kur.sshd]
    max_score=5
    ban_time=300
    # read authlog
    # the key for the hash under sshd is just a freeform name
    [kur.sshd.authlog]
    log="/var/log/auth.log"
    parser="bsd_syslog"
    rule="syslog/sshd"

Top level keys are as below.

    - run_base_dir :: Base dir for run files.
        Default :: /var/run/baphomet

    - tablet_base_dir :: Base dir for the state tablets a galla writes so
          its counters, pending bans, correlation context, and log
          positions survive a restart. This is the ClayTablet file
          backend's base dir; it also still holds the shared banishment
          ledger, which is not a per-galla tablet.
        Default :: /var/db/baphomet

    - ClayTablet :: The pluggable store the per-galla state tablets go to.
          A table with two keys, both optional. Absent, the file backend
          is used, which is the current on-disk system.
        - backend :: The backend name, resolved to a module under
              C<App::Baphomet::ClayTablet::>, ucfirst'd when all
              lowercase and used as written when carrying capitals.
              C<file> is the default and C<redis> ships. Matches
              /^[A-Za-z][A-Za-z0-9]*$/.
        - options :: A free-form table the chosen backend interprets. The
              file backend takes an optional C<base_dir> (else
              tablet_base_dir); the redis backend takes its own set, from
              C<server>/C<sock> to C<scope>, C<mark_max_ttl>, and C<local>,
              documented in full in L<App::Baphomet::ClayTablet::Redis>.
        Default :: undef (the file backend)

    - checkpoint :: Seconds between periodic rewrites of the state
          tablets. 0 disables the periodic rewrite... a checkpoint on stop
          still happens.
        Default :: 60

    - rescan_start :: Where a log that starts matching a glob of a watcher
          while it is running is read from, C<top> or C<end>. With C<top>
          nothing written to a new log is missed, but a old one moved to where
          a glob matches it is read in full, and what is in it counted as
          happening now. With C<end>, what was written to a new log before it
          was found, up to ten seconds of it, is missed. A log that has been
          followed before carries on from where it was read to either way.
        Default :: top

    - ledger_keep :: How long rows are kept in the shared banishment
          ledger, in seconds, read by the recidive gate and the ledger
          command. 0 means keep forever. Rows still inside the recidive
          find_time are always kept, whatever this says.
        Default :: 2592000

    - rules_dir :: The site override dir for rules, searched ahead of the
          rules shipped with the dist. A rule of C<syslog/sshd> is the file
          C<syslog/sshd.yaml> under here, shadowing the shipped rule of the
          same name. It need not exist... a name absent here falls through to
          the shipped rules.
        Default :: /usr/local/etc/baphomet/rules

    - groups_dir :: The site override dir for rule groups, searched ahead of
          the groups shipped with the dist, exactly as rules_dir is for rules.
          A group C<%json/suricata-all%> is the file C<json/suricata-all>
          under here (no extension), shadowing the shipped group of the same
          name. It need not exist. See L<App::Baphomet::Rules/expand_rules>.
        Default :: /usr/local/etc/baphomet/groups

    - ereshkigal_socket :: The Ereshkigal manager socket bans are sent to.
        Default :: /var/run/ereshkigal/socket

    - galla_bin :: The galla bin to spawn workers with. A bare name is
          looked for beside the baphomet script, then on the PATH.
        Default :: galla

    - journalctl_bin :: The journalctl to read journal watchers with.
        Default :: journalctl

    - timeout :: Timeout in seconds used when talking to sockets, both
          galla ones and the Ereshkigal one.
        Default :: 30

    - max_score :: How many matches within find_time seconds it takes
          for a IP to be banned. May be overridden per kur and per watcher.
        Default :: 5

    - find_time :: The window in seconds matches are counted across.
          Matches older than this no longer count towards max_score.
          May be overridden per kur and per watcher.
        Default :: 600

    - ban_time :: Ban time in seconds forwarded with ban requests, with 0
          meaning never time out. If not set anywhere, it is left out of
          the request and the Ereshkigal side default applies. May be
          overridden per kur and per watcher.
        Default :: undef

    - allow_per_rule_thresholds :: Whether the thresholds a rule carries
          (max_score/find_time/ban_time and weight) are honored. May be
          overridden per kur and per watcher.
        Default :: 0

    - ban_subnet_v4 :: A IPv4 prefix length, turning on subnet bucketing
          for v4 offenders... beside its own tally each offender also
          feeds a bucket for its /prefix CIDR, and the bucket crossing
          subnet_max_score within subnet_find_time banishes the whole
          CIDR. May be overridden per kur and per watcher.
        Default :: undef, off

    - ban_subnet_v6 :: The same for IPv6 offenders.
        Default :: undef, off

    - subnet_max_score :: The score a subnet bucket must reach for its
          CIDR to be banished. May be overridden per kur and per watcher.
        Default :: undef, meaning the effective max_score

    - subnet_find_time :: The window in seconds subnet deposits are
          counted across. May be overridden per kur and per watcher.
        Default :: undef, meaning the effective find_time

    - eve_only :: Observe mode... a matching rule writes EVE and counts
          into shadow buckets, alerting where it would banish, but nothing
          is ever sent to Kur. May be overridden per kur, per watcher, and
          per rule, most specific winning, so a deployment can observe
          globally while trusted rules opt back in.
        Default :: 0

    - track_only_eve_store :: Whether a track_only rule's own EVE events are
          written. Off by default, a harvest rule's found being largely
          monitoring noise... a track_only rule never counts, so found,
          noted, and sighting are the only events it can raise and gating
          those is complete. The rule that reads the record and fires still
          carries its full payload. May be overridden per kur and per
          watcher, so it can be switched on for the one watcher whose track
          is not filling.
        Default :: 0

    - observe_ignored :: Whether observe mode also scores what ignore_ips
          would drop. May be overridden per kur and per watcher.
        Default :: 0

    - overlap :: How a record matching more than one rule of a watcher's
          list is judged. C<first> is first-match-wins... the first rule
          to fire consumes the record and the later rules never see it.
          C<shadow> keeps the real judgment on the first rule to fire and
          demotes every later one that also fires to observe mode for
          that hit... the demoted rule still runs its gates and still
          brands its marks, but its counting rides the same shadow
          buckets observe mode fills, where it can neither cause nor
          delay a real ban, its match surfacing as a noted and a
          crossing as a alert. C<all> judges every firing rule for real,
          the Suricata way, each depositing toward the one judgment. May
          be overridden per kur and per watcher.
        Default :: first

    - default_severity :: The severity stamped on EVE events for rules
          that do not carry their own... one of info, low, medium, high,
          or critical. May be overridden per kur and per watcher.
        Default :: undef

    - ignore_ips :: A array of IPv4/IPv6 addresses and CIDRs that are
          never banished, no matter what the rules say. A kur may carry
          its own ignore_ips, which extends this list for that kur rather
          than replacing it. Hostnames are not accepted... resolving
          config at load time is a trust decision this declines to make.
        Default :: []

    - internal :: A array of IPv4/IPv6 addresses and CIDRs that are your
          own hosts. Rules with the C<ban_not_internal> option banish the
          end of a flow that is not internal, for cases like Suricata
          alerts where the offender may be the src or the dest depending
          on where in the stream it fired. A kur may carry its own
          internal, extending this. Where not set it defaults to the
          ignore_ips, so what you ignore is also treated as yours.
        Default :: undef, meaning the same as ignore_ips

    - socket_group :: Group ownership of the manager socket.
        Default :: the default group of the root user

    - socket_mode :: Perms for the manager socket. A octal string such as
          "0660", processed via oct. Galla sockets are always 0600 and not
          configurable.
        Default :: 0660

    - enable_auth :: Opens the Neti gate... the
          L<POE::Component::Server::JSONUnix> unix ownership auth challenge
          on the manager socket, so who may drive the manager, ask its
          status, or stop it is gated by authed_users and authed_groups.
          UID 0 always passes. With it off, the socket perms alone gate
          access.
        Default :: 0

    - authed_users :: A array of users allowed past the Neti gate. An
          all-digit entry matches by UID rather than by name.
        Default :: []

    - authed_groups :: A array of groups whose members are allowed past
          the Neti gate, secondary group memberships included. An all-digit
          entry matches by GID rather than by name. Membership is resolved
          once per connection, so a database change applies on the next
          connection... which, for the one-shot CLI clients, is the next
          command.
        Default :: []

    - auth_temp_dir :: Dir used for the ownership challenge cookie files,
          passed to L<POE::Component::Server::JSONUnix>. Not used where that
          goes by the peer credentials of the kernel.
        Default :: undef

    - command_perms :: Per command authorization for the Neti gate, layered
          over authed_users and authed_groups. Only consulted with
          enable_auth on. A command named here is judged by its own rule
          alone; every command not named falls to the baseline built from
          authed_users and authed_groups. The commands that may be named are
          status, status_all, status_galla, accused, marked, tracked,
          watching, banished, digest, and stop. Keys...

              default :: The verdict for whoever a rule of only denials does
                  not name, one of C<allow> or C<deny>.
                  Default :: deny

              commands :: A table keyed by command name, or the catch-all
                  C<%DEFAULT%> that stands in for the baseline. Each value is
                  C<"allow">, C<"deny">, or a table of C<users>, C<groups>,
                  C<deny_users>, and C<deny_groups> arrays. An all-digit entry
                  matches by UID or GID, everything else by name. Explicit
                  denials win over allowals. A rule naming only denials leaves
                  whoever it does not name to the default verdict. UID 0 (root)
                  is threaded into any rule that names allowed users or groups,
                  so root passes it just as it passes the baseline... a rule of
                  only denials, or a bare C<"deny">, is left as written.

              [command_perms]
              default = "deny"

              # nanni may read status
              [command_perms.commands.status]
              users = [ "nanni" ]

              # stop is held tight, and ea-nasir is turned away outright
              [command_perms.commands.stop]
              users = [ "nanni" ]
              groups = [ "ops" ]
              deny_users = [ "ea-nasir" ]

        Default :: undef, off... the baseline alone gates every command

    - recidive :: A table turning on repeat offender escalation. When set,
          every banishment is recorded to a shared ledger, and a IP
          banished across any kurs max_score times within find_time is
          dragged through a further gate... banished to the recidive
          C<kur> for ban_time seconds, which should be long. Keys...

              kur :: The kur recidivists are banished to. Required.
                  There must be a matching kur on the Ereshkigal side
                  covering everything worth protecting.

              max_score :: Banishments before a IP is a recidivist.
                  Default :: 5

              find_time :: The window the banishments are counted over.
                  Default :: 604800, a week

              ban_time :: How long a recidivist is held, 0 being eternal.
                  Default :: 0
        Default :: undef, off

    - eve_log :: Path of the EVE event log, the NDJSON record of what the
          gallas do... found and banish events, in the Suricata eve.json
          shape. Shared by all the gallas.
        Default :: /var/log/baphomet/eve.json

    - eve_enable :: Whether to actually write the EVE log. The path is set
          by default but nothing is written unless this is turned on. A
          galla with a detection rule turns it on for itself.
        Default :: 0

    - geoip_db :: Path to a MaxMind GeoIP2/GeoLite2 country database, for
          rules with a country gate. Read via the optional
          IP::Geolocation::MMDB module. Unset or unloadable, and every
          country gate fails closed.
        Default :: undef

    - geoip_asn_db :: Path to a MaxMind GeoLite2 ASN database, for rules
          with a asn gate. Read via the same optional module. Unset or
          unloadable, and every asn gate fails closed.
        Default :: undef

    - geoip_city_db :: Path to a MaxMind GeoLite2 City database, for rules
          with a travel gate. Read via the same optional module. Unset or
          unloadable, and no travel gate ever holds.
        Default :: undef

    - banished_history :: How many of a address's bans the galla remembers
          under the C<banishments> brand, the newest kept. A C<banished>
          gate's C<times> can be no more than this, and a rule asking more
          does not load.
        Default :: 20

    - digest_key :: Path to a file holding the key a rule's digest gate
          hashes values under, 16 bytes or more. Every galla of a fleet
          needs the one key. Unset, and a rule with a digest gate does not
          load.
        Default :: undef

    - enable_dns :: The consent for DNS resolution. With out it any
          usedns is treated as no, loudly. Resolution rides the optional
          Net::DNS and POE::Component::Client::DNS modules... set but
          either unloadable, and usedns behaves as no,
          also loudly.
        Default :: 0

    - usedns :: How a hostname offender, a ban_var value that is not an
          IP, is handled. C<no> drops it (it still writes to EVE, it
          counts and banishes nothing), C<resolve_seen> resolves it at
          match time and buckets by the addresses beside direct hits, and
          C<resolve_ban> buckets by the name and resolves only when the
          threshold trips. May be overridden per kur and per watcher.
          The names are hostile input... see the usedns section of the
          configuration doc before turning a resolve mode on.
        Default :: no

    - usedns_timeout :: Seconds a DNS query may take before being given
          up on. Under a running galla queries go through a background
          engine, so a hostile name never stalls the event loop at all...
          with resolve_seen a cold name's first sighting counts nobody
          (the fail-closed posture) and the answer is warm for the next,
          while a resolve_ban threshold crossing simply banishes when the
          answer lands. This bounds each query either way.
        Default :: 2

    - usedns_max_addrs :: The most addresses a hostname may resolve to
          and still be acted on... more and the whole resolution is
          refused rather than trimmed, failing closed. A name resolving
          wide is a CDN or a deliberate spray, neither of which should be
          banished on a hostname's word.
        Default :: 4

    - enable_rdns :: Whether the reverse_dns rule gate may look things
          up. A separate consent from enable_dns on purpose... the gate
          only refines matches and never redirects a ban, so it is safe
          by default. Off, reverse_dns gates fail closed and count
          nothing, loudly. Rides the optional Net::DNS and
          POE::Component::Client::DNS modules, only loaded when some rule
          carries the gate.
        Default :: 1

    - rdns_timeout :: Seconds a reverse_dns gate query may take before
          being given up on. A lookup that fails is judged by the entry's
          on_servfail knob (default fail), so a slow resolver slows
          detection, never misaims it. Under a running galla the lookups
          go through the background engine... a cold address's first line
          is judged as a lookup failure while the PTR (and its forward
          confirmations, warmed proactively) resolve, the chain answering
          from the cache on the next line.
        Default :: 2

    - enable_dnsbl :: Whether the dnsbl rule gate may look things up. A
          consent of its own, and off by default, as every lookup tells
          whoever runs the blocklist which address this host was talking
          to. Off, dnsbl gates fail closed and count nothing, loudly. It
          rides the machinery of the reverse_dns gate, rdns_timeout
          included, and so the same two optional modules.
        Default :: 0

    - country_codes :: A hash of named ISO 3166 code lists a rule's country
          gate can import. Global here, and also per kur and per watcher,
          merged per name.
        Default :: {}

    - asn_lists :: A hash of named AS number lists a rule's asn gate can
          import, each number bare or written AS64496. Global here, and
          also per kur and per watcher, merged per name.
        Default :: {}

    - namtar_lists :: A hash of named lists a rule's namtar_list gate can
          check against, each a path or array of paths (a cidr list) or a
          {type, files, nocase} table (cidr, or a string list). Global,
          per kur, and per watcher, merged per name.
        Default :: {}

    - active_time :: A hash of named time windows a rule's active_time gate
          can reference, each a {days, hours} spec or a array of them.
          Global, per kur, and per watcher, merged per name.
        Default :: {}

Watcher hashes take the keys below.

    - log :: The log file, or a array of them, to follow. Entries
          containing glob metacharacters are expanded, and re-expanded
          every ten seconds while running, so new matches get picked up
          and vanished ones dropped. Literal entries are kept even if the
          file does not exist yet.

          log = "/var/log/auth.log"
          log = "/jails/*/var/log/auth.log"
          log = [ "/var/log/maillog", "/var/log/mail/*.log" ]

    - parser :: The parser for lines of that log. See
          L<Log::Parser> for the known parsers.
        Default :: syslog

    - rule :: The rule, or a array of rules, to match parsed lines
          against, relative to rules_dir, in the form C<type/name>. An entry
          wrapped in percent signs, C<%json/suricata-all%>, is a rule group
          that expands in place to its member rules. With a array, rules
          (post-expansion) are checked in order and, under the default
          overlap of first, the first to match a line wins, which suits logs
          carrying several daemons, like a maillog.
          See L<App::Baphomet::Rules> and L<App::Baphomet::Rules/expand_rules>.

    - journal :: Follow the journal instead of a log... a journalctl
          match, a array of them, or true to follow the whole journal.
          False means no journal at all. Mutually exclusive with log. The
          parser defaults to C<journal> for a journal watcher.

    - join :: A table describing the joining of physical continuation
          lines onto their head line ahead of the parser. See
          L</watcher_join> for the keys.

    - max_score / find_time / ban_time :: Optional per watcher overrides.

    - ban_subnet_v4 / ban_subnet_v6 / subnet_max_score / subnet_find_time ::
          Optional per watcher subnet bucketing overrides.

    - allow_per_rule_thresholds :: Whether this watcher honors thresholds a
          rule carries. Per watcher, kur, and global.

    - eve_only / observe_ignored :: Optional per watcher observe mode
          overrides.

    - track_only_eve_store :: Optional per watcher override of whether a
          track_only rule's own EVE events are written.

    - overlap :: Optional per watcher override of how a record matching
          more than one rule is judged... first, shadow, or all.

    - usedns :: Optional per watcher override of the hostname offender
          handling.

    - default_severity :: Optional per watcher override of the EVE
          severity fallback.

    - country_codes :: Named country-code lists overriding the kur's and
          global's for this watcher's rules.

    - asn_lists :: Named AS number lists overriding the kur's and global's
          for this watcher's rules.

    - namtar_lists :: Named lists (cidr or string) overriding the kur's and
          global's for this watcher's rules.

    - active_time :: Named time windows overriding the kur's and global's
          for this watcher's rules.

    - rule_config :: Per-rule overrides keyed by rule name (C<type/name>) or
          by group (C<%type/name%>, the same spelling the rule list uses),
          each a table of any of max_score, find_time, ban_time, weight,
          eve_only, and severity. Tunes a named rule, or a whole family at
          once, from the config with no rule file touched, layered watcher
          over kur, beating the rule file's own numbers and honored
          regardless of allow_per_rule_thresholds.
          See L</resolve_rule_config>.

The effective settings for a watcher are watcher over kur over global over
default. C<rule_config> is per kur and per watcher only, with no global level.

=head1 EXPORTS

Nothing is exported by default. Everything below is available via
C<@EXPORT_OK>.

=head1 FUNCTIONS

=head2 load_config

Reads and parses the config file, merging in defaults. Will die on read or
parse failure or on invalid top level settings. Does not check the kur
defs... that is what L</check_kur_def> is for.

    my $config = load_config($path);

=cut

sub load_config {
	my ($path) = @_;

	if ( !defined($path) ) {
		die('No config path specified');
	}

	my $raw_config = eval { path($path)->slurp; };
	if ( !defined($raw_config) ) {
		die( 'Failed to open the config, "' . $path . '"... ' . $@ );
	}

	my ( $parsed, $parse_error ) = from_toml($raw_config);
	if ( !defined($parsed) || !is_plain_hashref($parsed) ) {
		die( 'Failed to parse the config, "' . $path . '"... ' . ( $parse_error // 'parsing did not return a hash' ) );
	}

	my $config = {
		'run_base_dir'              => '/var/run/baphomet',
		'tablet_base_dir'           => '/var/db/baphomet',
		'rules_dir'                 => '/usr/local/etc/baphomet/rules',
		'groups_dir'                => '/usr/local/etc/baphomet/groups',
		'ereshkigal_socket'         => '/var/run/ereshkigal/socket',
		'galla_bin'                 => 'galla',
		'journalctl_bin'            => 'journalctl',
		'timeout'                   => 30,
		'checkpoint'                => 60,
		'rescan_start'              => 'top',
		'ledger_keep'               => 2592000,
		'max_score'                 => 5,
		'find_time'                 => 600,
		'ban_time'                  => undef,
		'ban_subnet_v4'             => undef,
		'ban_subnet_v6'             => undef,
		'subnet_max_score'          => undef,
		'subnet_find_time'          => undef,
		'allow_per_rule_thresholds' => 0,
		'eve_only'                  => 0,
		'track_only_eve_store'      => 0,
		'observe_ignored'           => 0,
		'overlap'                   => 'first',
		'enable_dns'                => 0,
		'usedns'                    => 'no',
		'usedns_timeout'            => 2,
		'usedns_max_addrs'          => 4,
		'enable_rdns'               => 1,
		'rdns_timeout'              => 2,
		'enable_dnsbl'              => 0,
		'default_severity'          => undef,
		'ignore_ips'                => [],
		'internal'                  => undef,
		'socket_group'              => undef,
		'socket_mode'               => '0660',
		'enable_auth'               => 0,
		'authed_users'              => [],
		'authed_groups'             => [],
		'auth_temp_dir'             => undef,
		'command_perms'             => undef,
		'recidive'                  => undef,
		'eve_log'                   => '/var/log/baphomet/eve.json',
		'eve_enable'                => 0,
		'geoip_db'                  => undef,
		'geoip_asn_db'              => undef,
		'geoip_city_db'             => undef,
		'digest_key'                => undef,
		'banished_history'          => 20,
		'country_codes'             => {},
		'asn_lists'                 => {},
		'namtar_lists'              => {},
		'active_time'               => {},
		'ClayTablet'                => undef,
		'kur'                       => {},
	};

	foreach my $item ( keys( %{$parsed} ) ) {
		if ( !exists( $config->{$item} ) ) {
			die( 'Unknown setting "' . $item . '" in the config "' . $path . '"' );
		}
		if ( defined( $parsed->{$item} ) ) {
			$config->{$item} = $parsed->{$item};
		}
	}

	if ( !is_plain_hashref( $config->{kur} ) ) {
		die('kur in the config is defined but not a hash');
	}

	my $times_error = _times_error($config);
	if ( defined($times_error) ) {
		die($times_error);
	}

	if ( !is_positive_int( $config->{timeout} ) ) {
		die( 'timeout, "' . $config->{timeout} . '", is not a positive int of seconds' );
	}

	if ( !is_non_negative_int( $config->{checkpoint} ) ) {
		die( 'checkpoint, "' . $config->{checkpoint} . '", is not a non-negative int of seconds' );
	}

	if ( ref( $config->{rescan_start} ) ne '' || $config->{rescan_start} !~ /^(?:top|end)\z/ ) {
		die('rescan_start is not one of top or end');
	}

	if ( !is_non_negative_int( $config->{ledger_keep} ) ) {
		die( 'ledger_keep, "' . $config->{ledger_keep} . '", is not a non-negative int of seconds' );
	}

	if ( ref( $config->{socket_mode} ) ne '' || $config->{socket_mode} !~ /^[0-7]{3,4}$/ ) {
		die( 'socket_mode, "' . $config->{socket_mode} . '", is not a octal perms string such as "0660"' );
	}
	if ( defined( $config->{socket_group} )
		&& ( ref( $config->{socket_group} ) ne '' || $config->{socket_group} eq '' ) )
	{
		die('socket_group is not a group name');
	}

	# the Neti gate... the auth challenge on the manager socket
	foreach my $item ( 'authed_users', 'authed_groups' ) {
		my $list_error = _authed_list_error( $config->{$item} );
		if ( defined($list_error) ) {
			die( $item . ' is ' . $list_error );
		}
	}
	if ( defined( $config->{auth_temp_dir} )
		&& ( ref( $config->{auth_temp_dir} ) ne '' || $config->{auth_temp_dir} eq '' ) )
	{
		die('auth_temp_dir is not a path');
	}

	# the per-command rules layered over the authed_users/authed_groups
	# baseline... only meaningful with enable_auth on, but checked regardless
	# so a mistake is caught at load rather than lying dormant until auth is
	# turned on
	if ( defined( $config->{command_perms} ) ) {
		_check_command_perms( $config->{command_perms} );
	}

	# dies on anything unusable
	compile_networks( $config->{ignore_ips}, 'The top level ignore_ips' );
	if ( defined( $config->{internal} ) ) {
		compile_networks( $config->{internal}, 'The top level internal' );
	}

	if ( defined( $config->{recidive} ) ) {
		_check_recidive( $config->{recidive} );
	}

	# the booleans, made a plain 0 or 1 once each is seen to be one
	foreach my $item (
		'enable_auth',          'eve_enable',      'allow_per_rule_thresholds', 'eve_only',
		'track_only_eve_store', 'observe_ignored', 'enable_dns',                'enable_rdns',
		'enable_dnsbl'
		)
	{
		if ( !is_kind( $config->{$item}, 'boolean' ) ) {
			die( $item . ' is not true or false' );
		}
		$config->{$item} = $config->{$item} ? 1 : 0;
	} ## end foreach my $item ( 'enable_auth', 'eve_enable',...)

	# usedns... how a hostname offender is handled, gated behind enable_dns
	my $usedns_error = _usedns_error( $config->{usedns} );
	if ( defined($usedns_error) ) {
		die( 'The top level ' . $usedns_error );
	}
	foreach my $item ( 'usedns_timeout', 'usedns_max_addrs', 'rdns_timeout', 'banished_history' ) {
		if ( !is_positive_int( $config->{$item} ) ) {
			die( $item . ', "' . $config->{$item} . '", is not a positive int' );
		}
	}
	my $severity_error = _severity_error( $config->{default_severity} );
	if ( defined($severity_error) ) {
		die( 'The top level ' . $severity_error );
	}
	my $overlap_error = _overlap_error( $config->{overlap} );
	if ( defined($overlap_error) ) {
		die( 'The top level ' . $overlap_error );
	}
	if ( !defined( $config->{eve_log} ) || ref( $config->{eve_log} ) ne '' || $config->{eve_log} eq '' ) {
		die('eve_log is not a path');
	}

	foreach my $item ( 'geoip_db', 'geoip_asn_db', 'geoip_city_db', 'digest_key' ) {
		if ( defined( $config->{$item} ) && ( ref( $config->{$item} ) ne '' || $config->{$item} eq '' ) ) {
			die( $item . ' is not a path' );
		}
	}
	my $codes_error = _country_codes_error( $config->{country_codes}, 'The top level country_codes' );
	if ( defined($codes_error) ) {
		die($codes_error);
	}
	my $asn_error = _asn_lists_error( $config->{asn_lists}, 'The top level asn_lists' );
	if ( defined($asn_error) ) {
		die($asn_error);
	}
	my $namtar_error = _namtar_lists_error( $config->{namtar_lists}, 'The top level namtar_lists' );
	if ( defined($namtar_error) ) {
		die($namtar_error);
	}
	my $active_error = _active_time_error( $config->{active_time}, 'The top level active_time' );
	if ( defined($active_error) ) {
		die($active_error);
	}

	if ( defined( $config->{ClayTablet} ) ) {
		_check_claytablet( $config->{ClayTablet} );
	}

	return $config;
} ## end sub load_config

# checks the ClayTablet table, dying on anything unusable... the backend the
# store is dispatched to, and the free-form options that backend interprets.
# only the shape is vetted here... the store itself is verified later, when
# the galla constructs it, so a unreachable redis is not a config error
#
# args:
#   $ct :: the ClayTablet hash from the config, holding any of backend, a
#          plain name matching /^[A-Za-z][A-Za-z0-9]*$/ such as "File" or
#          "Redis", and options, a hash the backend interprets as it likes
#
# returns:
#   undef on success... dies with a description of the problem otherwise,
#   such as a unknown key, a backend that is not a plain name, options that
#   is not a hash, or a local of the redis backend that is neither a boolean
#   nor a hash
#
# example:
#   _check_claytablet( { 'backend' => 'Redis', 'options' => { 'server' => '127.0.0.1:6379' } } );
sub _check_claytablet {
	my ($ct) = @_;

	if ( !is_plain_hashref($ct) ) {
		die('ClayTablet is not a table');
	}
	foreach my $key ( keys( %{$ct} ) ) {
		if ( $key !~ /^(?:backend|options)$/ ) {
			die( 'ClayTablet has the unknown key "' . $key . '"' );
		}
	}
	if ( defined( $ct->{backend} )
		&& ( ref( $ct->{backend} ) ne '' || $ct->{backend} !~ /^[A-Za-z][A-Za-z0-9]*$/ ) )
	{
		die('ClayTablet backend is not a plain backend name matching /^[A-Za-z][A-Za-z0-9]*$/');
	}
	if ( defined( $ct->{options} ) && !is_plain_hashref( $ct->{options} ) ) {
		die('ClayTablet options is not a table');
	}

	# the options are the backend's to make of what it likes, but this one of
	# the redis backend is on for being any word at all
	my $local = ( $ct->{options} // {} )->{local};
	if (   ( $ct->{backend} // '' ) =~ /^redis\z/i
		&& defined($local)
		&& !is_plain_hashref($local)
		&& !is_kind( $local, 'boolean' ) )
	{
		die('ClayTablet options local is not true, false, or a table');
	}

	return;
} ## end sub _check_claytablet

# checks the recidive table, dying on anything unusable... the kur repeat
# offenders are banished to and the thresholds that decide who is one
#
# args:
#   $recidive :: the recidive hash from the config... kur, required, a kur
#                name matching /^[a-zA-Z0-9\-]+$/; max_score and find_time,
#                optional positive ints, find_time in seconds; ban_time,
#                optional non-negative int of seconds
#
# returns:
#   undef on success... dies with a description of the problem otherwise,
#   such as a unknown key, a missing or malformed kur, or a non-int
#   threshold
#
# example:
#   _check_recidive( { 'kur' => 'recidive', 'max_score' => 3, 'find_time' => 86400 } );
sub _check_recidive {
	my ($recidive) = @_;

	if ( !is_plain_hashref($recidive) ) {
		die('recidive is not a table');
	}
	foreach my $key ( keys( %{$recidive} ) ) {
		if ( $key !~ /^(?:kur|max_score|find_time|ban_time)$/ ) {
			die( 'recidive has the unknown key "' . $key . '"' );
		}
	}
	if ( !defined( $recidive->{kur} ) || ref( $recidive->{kur} ) ne '' || $recidive->{kur} !~ /^[a-zA-Z0-9\-]+$/ ) {
		die('recidive lacks a kur naming where recidivists are banished, matching /^[a-zA-Z0-9\-]+$/');
	}
	if ( defined( $recidive->{max_score} ) && !is_positive_int( $recidive->{max_score} ) ) {
		die('recidive max_score is not a positive int');
	}
	if ( defined( $recidive->{find_time} ) && !is_positive_int( $recidive->{find_time} ) ) {
		die('recidive find_time is not a positive int of seconds');
	}
	if ( defined( $recidive->{ban_time} ) && !is_non_negative_int( $recidive->{ban_time} ) ) {
		die('recidive ban_time is not a non-negative int of seconds');
	}

	return;
} ## end sub _check_recidive

=head2 known_command

Returns true when the passed name is a manager command a per-command
authorization rule may name, false otherwise. The command list lives here so
the config checks and the manager can not drift on what commands exist.

    if ( known_command($name) ) { ... }

=cut

sub known_command {
	my ($name) = @_;

	return ( defined($name) && $command_set{$name} ) ? 1 : 0;
}

# checks the command_perms table, dying on anything unusable... the default
# verdict and the per-command rules the Neti gate lays over the
# authed_users/authed_groups baseline. %DEFAULT% is the catch-all any command
# without its own rule falls to; every other command named must be one the
# manager actually answers, so a typo guards nothing silently. each rule
# itself is handed to _check_command_spec
#
# args:
#   $perms :: the command_perms hash from the config... default, optional,
#             "allow" or "deny"; commands, optional, a hash keyed by a name
#             from @COMMANDS or %DEFAULT%, each value a rule as
#             _check_command_spec takes it
#
# returns:
#   undef on success... dies with a description of the problem otherwise,
#   such as a unknown key, a bad default, a unknown command name, or a
#   malformed rule
#
# example:
#   _check_command_perms(
#       {
#           'default'  => 'deny',
#           'commands' => { 'status' => 'allow', 'stop' => { 'users' => ['operator'] } },
#       }
#   );
sub _check_command_perms {
	my ($perms) = @_;

	if ( !is_plain_hashref($perms) ) {
		die('command_perms is not a table');
	}
	foreach my $key ( keys( %{$perms} ) ) {
		if ( $key !~ /^(?:default|commands)$/ ) {
			die( 'command_perms has the unknown key "' . $key . '"' );
		}
	}
	if ( defined( $perms->{default} )
		&& ( ref( $perms->{default} ) ne '' || $perms->{default} !~ /^(?:allow|deny)$/ ) )
	{
		die('command_perms default is not "allow" or "deny"');
	}
	if ( defined( $perms->{commands} ) ) {
		if ( !is_plain_hashref( $perms->{commands} ) ) {
			die('command_perms commands is not a table');
		}
		foreach my $name ( keys( %{ $perms->{commands} } ) ) {
			if ( $name ne '%DEFAULT%' && !known_command($name) ) {
				die( 'command_perms names the unknown command "' . $name . '"' );
			}
			_check_command_spec( $name, $perms->{commands}{$name} );
		}
	} ## end if ( defined( $perms->{commands} ) )

	return;
} ## end sub _check_command_perms

# checks a single per-command rule... a bare "allow" or "deny", or a table of
# the user and group allow/deny lists JSONUnix understands. the check coderef
# JSONUnix also accepts is code, not config, so it has no place here
#
# args:
#   $name :: the command name the rule is for, such as "stop" or
#            "%DEFAULT%"... only used to lead the error message
#   $spec :: the rule... the string "allow" or "deny", or a hash of any of
#            users, groups, deny_users, and deny_groups, each a array of
#            strings, a all-digit string matching by UID or GID
#
# returns:
#   undef on success... dies with a description of the problem otherwise,
#   such as a string other than allow/deny, a unknown key, or a list that
#   is not a array of strings
#
# example:
#   _check_command_spec( 'stop', { 'users' => [ 'operator', '0' ], 'deny_groups' => ['guests'] } );
sub _check_command_spec {
	my ( $name, $spec ) = @_;

	if ( ref($spec) eq '' ) {
		if ( !defined($spec) || $spec !~ /^(?:allow|deny)$/ ) {
			die( 'command_perms command "' . $name . '" is not "allow", "deny", or a table of rule lists' );
		}
		return;
	}
	if ( !is_plain_hashref($spec) ) {
		die( 'command_perms command "' . $name . '" is not "allow", "deny", or a table of rule lists' );
	}
	foreach my $key ( keys( %{$spec} ) ) {
		if ( $key !~ /^(?:users|groups|deny_users|deny_groups)$/ ) {
			die( 'command_perms command "' . $name . '" has the unknown key "' . $key . '"' );
		}
		my $list_error = _authed_list_error( $spec->{$key} );
		if ( defined($list_error) ) {
			die( 'command_perms command "' . $name . '" ' . $key . ' is ' . $list_error );
		}
	}

	return;
} ## end sub _check_command_spec

=head2 kur_split

Splits a kur def hash into its settings and its watchers. Hash values are
watchers, everything else is a setting... save the hash-valued settings
country_codes, asn_lists, namtar_lists, active_time, and rule_config, which
stay settings.

    my ( $settings, $watchers ) = kur_split($def);

=cut

# settings that are hashes rather than scalars, so kur_split does not
# mistake them for watchers... country_codes, asn_lists, namtar_lists, and
# active_time are hashes of named things, rule_config a hash of per-rule
# override tables
my %hash_settings
	= ( 'country_codes' => 1, 'asn_lists' => 1, 'namtar_lists' => 1, 'active_time' => 1, 'rule_config' => 1 );

# the allowed keys, built once from a shared core so the kur-level and
# watcher-level checks can not drift apart... the kur level adds ignore_ips
# and internal, the watcher level adds the follow keys. a watcher-only key
# sliding into the kur set once let kur-level log/parser/rule pass
# validation silently unapplied
my @shared_setting_keys = qw(
	max_score find_time ban_time ban_subnet_v4 ban_subnet_v6
	subnet_max_score subnet_find_time allow_per_rule_thresholds eve_only track_only_eve_store
	observe_ignored overlap default_severity usedns country_codes asn_lists
	namtar_lists active_time rule_config
);
my %kur_setting_keys     = map { $_ => 1 } ( @shared_setting_keys, qw( ignore_ips internal ) );
my %watcher_setting_keys = map { $_ => 1 } ( @shared_setting_keys, qw( log journal parser rule join ) );

# the reference types a watcher key may hold in place of a plain scalar...
# rule, log, and journal may be arrays, the layered tables hashes, and the
# toggles TOML booleans, which come blessed. any other key is a scalar
my %watcher_key_ref_types = (
	( map { $_ => { 'ARRAY' => 1 } } qw( rule log ) ),
	'journal' => { 'ARRAY' => 1, 'JSON::PP::Boolean' => 1 },
	( map { $_ => { 'HASH' => 1 } } qw( join country_codes asn_lists namtar_lists active_time rule_config ) ),
	(
		map { $_ => { 'JSON::PP::Boolean' => 1 } }
			qw( allow_per_rule_thresholds eve_only track_only_eve_store observe_ignored )
	),
);

# vets a default_severity setting, or a rule_config severity override... the
# levels are the severity kind's, the one scale a rule's own severity is held
# to. the caller supplies its own context lead
#
# args:
#   $value :: the severity to vet, one of info, low, medium, high, or
#             critical, or undef for one left unset
#
# returns:
#   undef when $value is unset or a valid level, else the bare error string
#   'default_severity is not one of info/low/medium/high/critical'
#
# example:
#   my $error = _severity_error('urgent');    # the error string
#   my $none  = _severity_error('high');      # undef
sub _severity_error {
	my ($value) = @_;

	if ( defined($value) && !is_kind( $value, 'severity' ) ) {
		return 'default_severity is not one of info/low/medium/high/critical';
	}

	return undef;
}

# vets a overlap setting, the mode for a line more than one rule fires on...
# first is first-match-wins, shadow keeps the real judgment on the first
# firing rule and forces eve_only (observe mode) on every later one for that
# hit, counting it into the shadow buckets, all judges every firing rule for
# real
#
# args:
#   $value :: the overlap mode to vet, one of first, shadow, or all, or
#             undef for one left unset
#
# returns:
#   undef when $value is unset or a valid mode, else the bare error string
#   'overlap is not one of first/shadow/all'
#
# example:
#   my $error = _overlap_error('every');    # the error string
#   my $none  = _overlap_error('shadow');   # undef
sub _overlap_error {
	my ($value) = @_;

	if ( defined($value) && ( ref($value) ne '' || $value !~ /^(?:first|shadow|all)$/ ) ) {
		return 'overlap is not one of first/shadow/all';
	}

	return undef;
}

sub kur_split {
	my ($def) = @_;

	my $settings = {};
	my $watchers = {};
	foreach my $key ( keys( %{$def} ) ) {
		if ( is_plain_hashref( $def->{$key} ) && !$hash_settings{$key} ) {
			$watchers->{$key} = $def->{$key};
		} else {
			$settings->{$key} = $def->{$key};
		}
	}

	return ( $settings, $watchers );
} ## end sub kur_split

=head2 check_kur_def

Checks a kur def, dying with a description of the problem if it is not
usable... bad name, no watchers, a watcher lacking a log or journal, carrying
both, or lacking a rule, a unknown parser or rule type, or a unknown or
invalid setting.

    check_kur_def( $name, $def );

=cut

sub check_kur_def {
	my ( $name, $def ) = @_;

	if ( !defined($name) || $name !~ /^[a-zA-Z0-9\-]+$/ ) {
		die( 'The kur name, "' . ( $name // 'undef' ) . '", does not match /^[a-zA-Z0-9\-]+$/' );
	}
	if ( !is_plain_hashref($def) ) {
		die( 'The def for the kur "' . $name . '" is not a hash' );
	}

	my ( $settings, $watchers ) = kur_split($def);

	my $settings_error = _settings_error( $settings, \%kur_setting_keys );
	if ( defined($settings_error) ) {
		die( 'The kur "' . $name . '" has a bad setting... ' . $settings_error );
	}

	if ( defined( $settings->{ignore_ips} ) ) {
		compile_networks( $settings->{ignore_ips}, 'The ignore_ips of the kur "' . $name . '"' );
	}
	if ( defined( $settings->{internal} ) ) {
		compile_networks( $settings->{internal}, 'The internal of the kur "' . $name . '"' );
	}

	if ( !keys( %{$watchers} ) ) {
		die( 'The kur "' . $name . '" has no watchers' );
	}

	require Log::Parser;
	require App::Baphomet::Rules;

	foreach my $watcher_name ( sort( keys( %{$watchers} ) ) ) {
		my $watcher = $watchers->{$watcher_name};
		my $where   = 'The watcher "' . $watcher_name . '" of the kur "' . $name . '" ';

		foreach my $key ( keys( %{$watcher} ) ) {
			if ( !$watcher_setting_keys{$key} ) {
				die( $where . 'has the unknown key "' . $key . '"' );
			}
			# a scalar, or one of the ref types %watcher_key_ref_types allows
			my $ref_type = ref( $watcher->{$key} );
			if ( $ref_type ne '' && !( $watcher_key_ref_types{$key} || {} )->{$ref_type} ) {
				die( $where . 'key "' . $key . '" is not a scalar' );
			}
		} ## end foreach my $key ( keys( %{$watcher} ) )

		my $watcher_settings_error = _settings_error( $watcher, \%watcher_setting_keys );
		if ( defined($watcher_settings_error) ) {
			die( $where . 'has a bad setting... ' . $watcher_settings_error );
		}

		# a watcher follows either a log, one or more files, or the
		# journal, a set of journalctl matches... exactly one of the two
		my $is_journal = watcher_is_journal($watcher);
		if ( defined( $watcher->{log} ) && $is_journal ) {
			die( $where . 'has both a log and a journal, which are mutually exclusive' );
		}
		if ( !defined( $watcher->{log} ) && !$is_journal ) {
			die( $where . 'lacks a log or a journal' );
		}

		if ($is_journal) {
			# a lone string is a match for journalctl, a FIELD=VALUE or the path of
			# a program... a word that is neither was meant as true or false
			if (   ref( $watcher->{journal} ) eq ''
				&& !is_kind( $watcher->{journal}, 'boolean' )
				&& $watcher->{journal} !~ m{=|^/} )
			{
				die( $where . 'has a journal that is not true, false, or a match such as "_COMM=sshd"' );
			}
			my @matches = watcher_journal($watcher);
			foreach my $match (@matches) {
				if ( !defined($match) || ref($match) ne '' ) {
					die( $where . 'has a non-string journal match' );
				}
			}
		} else {
			my @logs = watcher_logs($watcher);
			if ( !@logs ) {
				die( $where . 'has a empty log array' );
			}
			foreach my $log (@logs) {
				if ( !defined($log) || ref($log) ne '' || $log eq '' ) {
					die( $where . 'has a empty or non-string log entry' );
				}
			}
		} ## end else [ if ($is_journal) ]

		# a joiner glues physical continuation lines onto their head line
		# ahead of the parser... the journal hands messages over whole, so
		# there is nothing there to glue
		if ( defined( $watcher->{join} ) ) {
			if ($is_journal) {
				die( $where . 'has a join, which a journal watcher can not carry... journal messages arrive whole' );
			}
			watcher_join( $watcher, $where );
		}

		if ( defined( $watcher->{parser} ) && !Log::Parser::is_known( $watcher->{parser} ) ) {
			die( $where . 'has the unknown parser "' . $watcher->{parser} . '"' );
		}
		# journalctl is run with -o json, so what it hands over is JSON with the
		# journal's own field names... any other parser would parse none of it, or
		# parse it with no daemon, and match nothing forever. raw takes any line
		if ( $is_journal && defined( $watcher->{parser} ) && $watcher->{parser} !~ /^(?:journal|json|raw)\z/ ) {
			die(      $where
					. 'pairs a journal with the parser "'
					. $watcher->{parser}
					. '", which can not read what journalctl writes... use journal, or json for json/* rules' );
		}
		if ( !defined( $watcher->{rule} ) ) {
			die( $where . 'lacks a rule' );
		}
		my @rules = watcher_rules($watcher);
		if ( !@rules ) {
			die( $where . 'has a empty rule array' );
		}
		my $parser
			= defined( $watcher->{parser} ) ? $watcher->{parser}
			: $is_journal                   ? 'journal'
			:                                 'syslog';
		foreach my $rule (@rules) {
			if ( !defined($rule) || ref($rule) ne '' ) {
				die( $where . 'has a non-string rule entry' );
			}
			# a %group% entry pulls in a named list of rules from the groups
			# dir... only its token syntax is vetted here, the members and
			# their type/parser pairing checked when the galla expands and
			# loads them, the way a missing rule file is only caught at load
			if ( $rule =~ /^%(.+)%$/ ) {
				my $group = $1;
				if ( !App::Baphomet::Rules::is_rule_name($group) ) {
					die( $where . 'has a invalid rule group, "' . $rule . '"... should be like "%json/suricata-all%"' );
				}
				next;
			}
			if ( !App::Baphomet::Rules::is_rule_name($rule) ) {
				die( $where . 'has a invalid rule, "' . $rule . '"... should be like "syslog/sshd"' );
			}
			my ($rule_type) = split( /\//, $rule );
			if ( !App::Baphomet::Rules::known_type($rule_type) ) {
				die( $where . 'has a rule of the unknown type "' . $rule_type . '"' );
			}
			# a mismatched pairing would parse fine and then match nothing, forever
			if ( !App::Baphomet::Rules::type_accepts_parser( $rule_type, $parser ) ) {
				die(      $where
						. 'pairs the rule "'
						. $rule
						. '" of the type "'
						. $rule_type
						. '" with the parser "'
						. $parser
						. '", whose lines that type can not consume' );
			} ## end if ( !App::Baphomet::Rules::type_accepts_parser...)
		} ## end foreach my $rule (@rules)
	} ## end foreach my $watcher_name ( sort( keys( %{$watchers...})))

	return;
} ## end sub check_kur_def

=head2 resolve_settings

Resolves the effective max_score, find_time, ban_time,
allow_per_rule_thresholds, eve_only, track_only_eve_store, observe_ignored,
overlap, default_severity, ban_subnet_v4, ban_subnet_v6, subnet_max_score,
subnet_find_time, and usedns for a watcher... watcher over kur over global,
each setting documented under L</DESCRIPTION>. The four booleans are
normalized to a plain 0 or 1. The resolved eve_only is only the watcher
default... a rule's own eve_only, and a rule_config one over that, are layered
on by the galla, not here.

    my $settings = resolve_settings( $config, $kur_settings, $watcher );

=cut

sub resolve_settings {
	my ( $config, $kur_settings, $watcher ) = @_;

	my $resolved = {};
	foreach my $item (
		'max_score',            'find_time',       'ban_time',      'allow_per_rule_thresholds',
		'eve_only',             'observe_ignored', 'overlap',       'default_severity',
		'track_only_eve_store', 'ban_subnet_v4',   'ban_subnet_v6', 'subnet_max_score',
		'subnet_find_time',     'usedns'
		)
	{
		if ( defined($watcher) && defined( $watcher->{$item} ) ) {
			$resolved->{$item} = $watcher->{$item};
		} elsif ( defined($kur_settings) && defined( $kur_settings->{$item} ) ) {
			$resolved->{$item} = $kur_settings->{$item};
		} else {
			$resolved->{$item} = $config->{$item};
		}
	} ## end foreach my $item ( 'max_score', 'find_time', 'ban_time'...)
	foreach my $flag ( 'allow_per_rule_thresholds', 'eve_only', 'track_only_eve_store', 'observe_ignored' ) {
		$resolved->{$flag} = $resolved->{$flag} ? 1 : 0;
	}

	return $resolved;
} ## end sub resolve_settings

=head2 watcher_rules

Returns the rules of a watcher as a list, regardless of if its rule key is
a single rule or a array of them.

    my @rules = watcher_rules($watcher);

=cut

sub watcher_rules {
	my ($watcher) = @_;

	if ( is_plain_arrayref( $watcher->{rule} ) ) {
		return @{ $watcher->{rule} };
	}

	return ( $watcher->{rule} );
}

=head2 watcher_logs

Returns the log entries of a watcher as a list, regardless of if its log
key is a single entry or a array of them. Does not expand globs... that is
the galla's business, as it has to redo it while running.

    my @logs = watcher_logs($watcher);

=cut

sub watcher_logs {
	my ($watcher) = @_;

	if ( is_plain_arrayref( $watcher->{log} ) ) {
		return @{ $watcher->{log} };
	}

	return ( $watcher->{log} );
}

=head2 watcher_journal

Returns the journalctl matches of a watcher as a list, regardless of if
its journal key is a single match or a array of them. A empty list means
follow the whole journal.

    my @matches = watcher_journal($watcher);

=cut

sub watcher_journal {
	my ($watcher) = @_;

	if ( is_plain_arrayref( $watcher->{journal} ) ) {
		return @{ $watcher->{journal} };
	}
	if ( defined( $watcher->{journal} ) && $watcher->{journal} ne '' && $watcher->{journal} ne '1' ) {
		return ( $watcher->{journal} );
	}

	return ();
} ## end sub watcher_journal

=head2 pidfile_or_daemonize

The shared startup step of the baphomet and galla bins... with foreground
set, just chisels the current PID into the passed PID file, as something
else is supervising. Else daemonizes via L<Net::Server::Daemonize> as the
current user and group, writing the PID file along the way. Either way a PID
file naming a process that is still alive is fatal, while a stale one is
warned of and overwritten. Dies on a PID file that can not be written.

    pidfile_or_daemonize( $pid_path, $foreground );

=cut

sub pidfile_or_daemonize {
	my ( $pid_path, $foreground ) = @_;

	# only the two entry points ever get here, so the dep loads lazily
	require Net::Server::Daemonize;

	# create_pid_file makes the same check daemonize does before it writes...
	# a file naming a live process is fatal and a stale one is overwritten,
	# so a second foreground start can not quietly take over the PID file of
	# the one still running
	if ($foreground) {
		Net::Server::Daemonize::create_pid_file($pid_path);
		return;
	}

	Net::Server::Daemonize::daemonize( $>, ( split( /\s+/, $) ) )[0], $pid_path );

	return;
} ## end sub pidfile_or_daemonize

=head2 watcher_is_journal

Returns true when a watcher follows the journal rather than a log. A
journal key of false, or of 0, counts as no journal at all, not as follow the
whole journal, so disabling with false does what it says.

    if ( watcher_is_journal($watcher) ) { ... }

=cut

sub watcher_is_journal {
	my ($watcher) = @_;

	if ( !defined( $watcher->{journal} ) ) {
		return 0;
	}

	# TOML booleans arrive as defined blessed objects, so a bare defined
	# check would read journal = false as a journal watcher
	if ( is_kind( $watcher->{journal}, 'boolean' ) && !$watcher->{journal} ) {
		return 0;
	}

	return 1;
} ## end sub watcher_is_journal

=head2 watcher_join

Validates and compiles the join of a watcher, the joiner gluing physical
continuation lines onto their head line ahead of the parser... how a stack
trace or any other one-event-many-lines record becomes a single record for
the rules to judge. Returns undef when the watcher has no join, a hash of
the compiled continuation regexp and the resolved max_lines and flush_after
otherwise. Will die on anything unusable, with the passed $where leading
the error message.

    my $join = watcher_join( $watcher, $where );

The keys of a join table...

    - continuation :: A regexp... a physical line matching it is glued to
          the record being built rather than starting one of its own.
          Required.

    - max_lines :: The most physical lines one record may gather before
          being flushed regardless.
        Default :: 50

    - flush_after :: How many seconds a record waits for another
          continuation line before being flushed... also the longest a
          quiet log holds detection back, so keep it short.
        Default :: 2

=cut

sub watcher_join {
	my ( $watcher, $where ) = @_;

	$where //= 'The watcher ';
	my $join = $watcher->{join};
	if ( !defined($join) ) {
		return undef;
	}
	if ( !is_plain_hashref($join) ) {
		die( $where . 'has a join that is not a hash' );
	}
	foreach my $key ( keys( %{$join} ) ) {
		if ( $key !~ /^(?:continuation|max_lines|flush_after)$/ ) {
			die( $where . 'has the unknown join key "' . $key . '"' );
		}
	}
	if ( !defined( $join->{continuation} ) || ref( $join->{continuation} ) ne '' || $join->{continuation} eq '' ) {
		die( $where . 'has a join lacking a continuation regexp string' );
	}
	my $continuation;
	try {
		$continuation = qr/$join->{continuation}/;
	} catch ($caught) {
		die( $where . 'has a join continuation that does not compile... ' . $caught );
	}
	foreach my $key ( 'max_lines', 'flush_after' ) {
		if ( defined( $join->{$key} ) && !is_positive_int( $join->{$key} ) ) {
			die( $where . 'has a join ' . $key . ' that is not a positive int' );
		}
	}

	return {
		'continuation' => $continuation,
		'max_lines'    => defined( $join->{max_lines} )   ? $join->{max_lines} + 0   : 50,
		'flush_after'  => defined( $join->{flush_after} ) ? $join->{flush_after} + 0 : 2,
	};
} ## end sub watcher_join

# vets a list of user or group names... for authed_users, authed_groups, and
# the users/groups/deny_users/deny_groups lists of a command_perms rule. the
# caller leads the error with its own context
#
# args:
#   $list :: the list to vet, a array of strings, each a name or a all-digit
#            UID or GID
#
# returns:
#   undef when $list is a array of just strings, else a bare error string,
#   'not a array' or 'not a array of just strings'
#
# example:
#   my $error = _authed_list_error( [ 'operator', '0' ] );    # undef
#   my $error = _authed_list_error('operator');               # 'not a array'
sub _authed_list_error {
	my ($list) = @_;

	if ( !is_plain_arrayref($list) ) {
		return 'not a array';
	}
	foreach my $item ( @{$list} ) {
		if ( !defined($item) || ref($item) ne '' ) {
			return 'not a array of just strings';
		}
	}

	return undef;
} ## end sub _authed_list_error

# vets the settings of a kur or a watcher... rejects any key not in the
# allowed set, then checks the booleans, the named-list settings (country_codes,
# asn_lists, namtar_lists, active_time, rule_config), default_severity,
# overlap, and usedns, and lastly the counts, times, and subnet keys via
# _times_error. the first problem found answers
#
# args:
#   $settings     :: the settings hash, a kur's settings from kur_split or a
#                    whole watcher hash
#   $allowed_keys :: optional hash of the key names allowed, a name to true
#                    value... %kur_setting_keys or %watcher_setting_keys,
#                    %kur_setting_keys when not a hash
#
# returns:
#   undef when every setting is usable, else a error string that is a clause
#   of its own, such as '"maxscore" is not a known setting'
#
# example:
#   my $error = _settings_error( $watcher, \%watcher_setting_keys );
#   die( $where . 'has a bad setting... ' . $error ) if defined($error);
sub _settings_error {
	my ( $settings, $allowed_keys ) = @_;

	if ( !is_plain_hashref($allowed_keys) ) {
		$allowed_keys = \%kur_setting_keys;
	}
	foreach my $key ( keys( %{$settings} ) ) {
		if ( !$allowed_keys->{$key} ) {
			return '"' . $key . '" is not a known setting';
		}
	}

	foreach my $flag ( 'allow_per_rule_thresholds', 'eve_only', 'track_only_eve_store', 'observe_ignored' ) {
		if ( defined( $settings->{$flag} ) && !is_kind( $settings->{$flag}, 'boolean' ) ) {
			return $flag . ' is not true or false';
		}
	}

	if ( defined( $settings->{country_codes} ) ) {
		my $codes_error = _country_codes_error( $settings->{country_codes}, 'country_codes' );
		if ( defined($codes_error) ) {
			return $codes_error;
		}
	}
	if ( defined( $settings->{asn_lists} ) ) {
		my $asn_error = _asn_lists_error( $settings->{asn_lists}, 'asn_lists' );
		if ( defined($asn_error) ) {
			return $asn_error;
		}
	}
	if ( defined( $settings->{namtar_lists} ) ) {
		my $namtar_error = _namtar_lists_error( $settings->{namtar_lists}, 'namtar_lists' );
		if ( defined($namtar_error) ) {
			return $namtar_error;
		}
	}
	if ( defined( $settings->{active_time} ) ) {
		my $active_error = _active_time_error( $settings->{active_time}, 'active_time' );
		if ( defined($active_error) ) {
			return $active_error;
		}
	}
	if ( defined( $settings->{rule_config} ) ) {
		my $rule_config_error = _rule_config_error( $settings->{rule_config}, 'rule_config' );
		if ( defined($rule_config_error) ) {
			return $rule_config_error;
		}
	}
	my $severity_error = _severity_error( $settings->{default_severity} );
	if ( defined($severity_error) ) {
		return $severity_error;
	}
	my $overlap_error = _overlap_error( $settings->{overlap} );
	if ( defined($overlap_error) ) {
		return $overlap_error;
	}
	my $usedns_error = _usedns_error( $settings->{usedns} );
	if ( defined($usedns_error) ) {
		return $usedns_error;
	}

	return _times_error($settings);
} ## end sub _settings_error

# vets a usedns setting, how a offender given as a hostname is handled... no
# drops hostname offenders, resolve_seen resolves at match time and buckets
# by the addresses, resolve_ban buckets by the name and resolves at the
# threshold
#
# args:
#   $usedns :: the mode to vet, one of no, resolve_seen, or resolve_ban, or
#              undef for one left unset
#
# returns:
#   undef when $usedns is unset or a valid mode, else the error string,
#   'usedns is not one of no, resolve_ban, or resolve_seen'
#
# example:
#   my $error = _usedns_error('yes');            # the error string
#   my $none  = _usedns_error('resolve_ban');    # undef
sub _usedns_error {
	my ($usedns) = @_;

	if ( !defined($usedns) ) {
		return undef;
	}
	if ( ref($usedns) ne '' || $usedns !~ /^(?:no|resolve_ban|resolve_seen)$/ ) {
		return 'usedns is not one of no, resolve_ban, or resolve_seen';
	}

	return undef;
} ## end sub _usedns_error

=head2 resolve_country_codes

Resolves the effective named country-code lists for a watcher... the global
country_codes overlaid by the kur's, then the watcher's, merged per name so
a deeper level replaces a same-named list while names it does not mention
stay inherited. Codes are uppercased.

    my $lists = resolve_country_codes( $config, $kur_settings, $watcher );

=cut

sub resolve_country_codes {
	my ( $config, $kur_settings, $watcher ) = @_;

	my $resolved = {};
	foreach my $level ( $config, $kur_settings, $watcher ) {
		if ( defined($level) && is_plain_hashref( $level->{country_codes} ) ) {
			foreach my $name ( keys( %{ $level->{country_codes} } ) ) {
				$resolved->{$name} = [ map { uc($_) } @{ $level->{country_codes}{$name} } ];
			}
		}
	}

	return $resolved;
} ## end sub resolve_country_codes

# vets a country_codes setting, the named lists a country gate tests a
# offender's country against
#
# args:
#   $codes :: the country_codes hash, list name to a non-empty array of
#             2-letter country codes, either case
#   $where :: the string leading the error message, such as "country_codes"
#             or "The top level country_codes"
#
# returns:
#   undef when $codes is usable, else a error string led by $where naming
#   the bad list
#
# example:
#   my $error = _country_codes_error( { 'home' => [ 'US', 'ca' ] }, 'country_codes' );    # undef
#   my $error = _country_codes_error( { 'home' => ['USA'] }, 'country_codes' );
#   # 'country_codes list "home" has a entry that is not a 2-letter country code'
sub _country_codes_error {
	my ( $codes, $where ) = @_;

	if ( !is_plain_hashref($codes) ) {
		return $where . ' is not a hash of named code lists';
	}
	foreach my $name ( keys( %{$codes} ) ) {
		if ( !is_plain_arrayref( $codes->{$name} ) || !@{ $codes->{$name} } ) {
			return $where . ' list "' . $name . '" is not a non-empty array';
		}
		foreach my $code ( @{ $codes->{$name} } ) {
			if ( !defined($code) || ref($code) ne '' || $code !~ /^[A-Za-z]{2}$/ ) {
				return $where . ' list "' . $name . '" has a entry that is not a 2-letter country code';
			}
		}
	} ## end foreach my $name ( keys( %{$codes} ) )

	return undef;
} ## end sub _country_codes_error

=head2 read_digest_key

Reads the key a digest gate hashes under out of the file the config's
C<digest_key> names, less a trailing newline. Dies on a file that can not be
read, and on a key shorter than 16 bytes, which is too few to guess at.

    my $key = read_digest_key('/usr/local/etc/baphomet/digest.key');

=cut

sub read_digest_key {
	my ($key_path) = @_;

	my $key = eval { path($key_path)->slurp_raw };
	if ( !defined($key) ) {
		die( 'the digest_key, "' . $key_path . '", could not be read... ' . $@ );
	}
	$key =~ s/\r?\n\z//;
	if ( length($key) < 16 ) {
		die( 'the digest_key, "' . $key_path . '", holds a key of under 16 bytes' );
	}

	return $key;
} ## end sub read_digest_key

=head2 resolve_asn_lists

Resolves the effective named AS number lists for a watcher... the global
asn_lists overlaid by the kur's, then the watcher's, merged per name so a
deeper level replaces a same-named list while names it does not mention
stay inherited. Each number comes back bare, any AS ahead of it off.

    my $lists = resolve_asn_lists( $config, $kur_settings, $watcher );

=cut

sub resolve_asn_lists {
	my ( $config, $kur_settings, $watcher ) = @_;

	my $resolved = {};
	foreach my $level ( $config, $kur_settings, $watcher ) {
		if ( defined($level) && is_plain_hashref( $level->{asn_lists} ) ) {
			foreach my $name ( keys( %{ $level->{asn_lists} } ) ) {
				$resolved->{$name} = [ map { ( $_ =~ s/^[Aa][Ss]//r ) + 0 } @{ $level->{asn_lists}{$name} } ];
			}
		}
	}

	return $resolved;
} ## end sub resolve_asn_lists

# vets a asn_lists setting, the named lists a asn gate tests a offender's AS
# number against
#
# args:
#   $lists :: the asn_lists hash, list name to a non-empty array of AS
#             numbers, each bare like 64496 or written AS64496, either case
#   $where :: the string leading the error message, such as "asn_lists"
#
# returns:
#   undef when $lists is usable, else a error string led by $where naming
#   the bad list
#
# example:
#   my $error = _asn_lists_error( { 'hosters' => [ 'AS64496', 64511 ] }, 'asn_lists' );    # undef
#   my $error = _asn_lists_error( { 'hosters' => [] }, 'asn_lists' );
#   # 'asn_lists list "hosters" is not a non-empty array'
sub _asn_lists_error {
	my ( $lists, $where ) = @_;

	if ( !is_plain_hashref($lists) ) {
		return $where . ' is not a hash of named AS number lists';
	}
	foreach my $name ( keys( %{$lists} ) ) {
		if ( !is_plain_arrayref( $lists->{$name} ) || !@{ $lists->{$name} } ) {
			return $where . ' list "' . $name . '" is not a non-empty array';
		}
		foreach my $number ( @{ $lists->{$name} } ) {
			if ( !defined($number) || ref($number) ne '' || $number !~ /^(?:[Aa][Ss])?[0-9]{1,10}$/ ) {
				return $where . ' list "' . $name . '" has a entry that is not a AS number';
			}
		}
	} ## end foreach my $name ( keys( %{$lists} ) )

	return undef;
} ## end sub _asn_lists_error

=head2 resolve_namtar_lists

Resolves the effective named namtar lists for a watcher... the global
namtar_lists overlaid by the kur's, then the watcher's, merged per name so
a deeper level replaces a same-named list. Each name resolves to a
C<{type, nocase, paths}> spec, the paths a array with scalars normalized to
one element. The bare path or array form is a cidr list, the typed table
form C<{type, files, nocase}> may also be a string list.

    my $lists = resolve_namtar_lists( $config, $kur_settings, $watcher );

=cut

sub resolve_namtar_lists {
	my ( $config, $kur_settings, $watcher ) = @_;

	my $resolved = {};
	foreach my $level ( $config, $kur_settings, $watcher ) {
		if ( defined($level) && is_plain_hashref( $level->{namtar_lists} ) ) {
			foreach my $name ( keys( %{ $level->{namtar_lists} } ) ) {
				$resolved->{$name} = _namtar_list_spec( $level->{namtar_lists}{$name} );
			}
		}
	}

	return $resolved;
} ## end sub resolve_namtar_lists

# normalizes one named namtar list into the one spec shape the namtar gate
# reads, so it never has to care which form the config wrote. the shape is
# already vetted by _namtar_lists_error, so nothing is checked here
#
# args:
#   $value :: the list as the config wrote it... the bare cidr form, a path
#             string or a array of them, or the typed table form, a hash of
#             type ("cidr" or "string", default cidr), files (a path or a
#             array of them), and nocase (a boolean, string lists only)
#
# returns:
#   a hash of...
#     - type :: "cidr" or "string"
#     - nocase :: 1 for a string list matched case-insensitively, else 0
#     - paths :: a array of the list file paths, a lone path made a one
#           element array
#
# example:
#   my $spec = _namtar_list_spec('/usr/local/etc/baphomet/tor.txt');
#   # { 'type' => 'cidr', 'nocase' => 0, 'paths' => ['/usr/local/etc/baphomet/tor.txt'] }
#   my $spec = _namtar_list_spec( { 'type' => 'string', 'files' => 'users.txt', 'nocase' => 1 } );
#   # { 'type' => 'string', 'nocase' => 1, 'paths' => ['users.txt'] }
sub _namtar_list_spec {
	my ($value) = @_;

	if ( is_plain_hashref($value) ) {
		my $type  = $value->{type} // 'cidr';
		my $files = $value->{files};
		return {
			'type'   => $type,
			'nocase' => ( $type eq 'string' && $value->{nocase} ) ? 1 : 0,
			'paths'  => [ is_plain_arrayref($files) ? @{$files} : ($files) ],
		};
	}

	return {
		'type'   => 'cidr',
		'nocase' => 0,
		'paths'  => [ is_plain_arrayref($value) ? @{$value} : ($value) ],
	};
} ## end sub _namtar_list_spec

# vets a namtar_lists setting, the named list files a namtar gate tests a
# value against
#
# args:
#   $lists :: the namtar_lists hash, list name to a path, a non-empty array
#             of paths, or a typed table of type ("cidr" or "string"),
#             files (required, a path or array of paths), and nocase (a
#             boolean, only on a string list)
#   $where :: the string leading the error message, such as "namtar_lists"
#
# returns:
#   undef when $lists is usable, else a error string led by $where naming
#   the bad list
#
# example:
#   my $error = _namtar_lists_error( { 'tor' => '/usr/local/etc/baphomet/tor.txt' }, 'namtar_lists' );    # undef
#   my $error = _namtar_lists_error( { 'tor' => { 'type' => 'cidr', 'nocase' => 1, 'files' => 'tor.txt' } },
#       'namtar_lists' );
#   # 'namtar_lists list "tor" sets nocase on a non-string list'
sub _namtar_lists_error {
	my ( $lists, $where ) = @_;

	if ( !is_plain_hashref($lists) ) {
		return $where . ' is not a hash of named lists';
	}
	foreach my $name ( keys( %{$lists} ) ) {
		my $value = $lists->{$name};
		my $paths;
		if ( is_plain_hashref($value) ) {
			foreach my $key ( keys( %{$value} ) ) {
				if ( $key !~ /^(?:type|files|nocase)$/ ) {
					return $where . ' list "' . $name . '" has the unknown key "' . $key . '"';
				}
			}
			if ( defined( $value->{type} ) && $value->{type} ne 'cidr' && $value->{type} ne 'string' ) {
				return $where . ' list "' . $name . '" has a type that is not "cidr" or "string"';
			}
			if ( defined( $value->{nocase} ) ) {
				if ( !is_kind( $value->{nocase}, 'boolean' ) ) {
					return $where . ' list "' . $name . '" has a nocase that is not true or false';
				}
				if ( !defined( $value->{type} ) || $value->{type} ne 'string' ) {
					return $where . ' list "' . $name . '" sets nocase on a non-string list';
				}
			}
			$paths = $value->{files};
			if ( !defined($paths) ) {
				return $where . ' list "' . $name . '" is missing files';
			}
		} elsif ( ref($value) ne '' && !is_plain_arrayref($value) ) {
			return $where . ' list "' . $name . '" is not a path, a array of paths, or a typed table';
		} else {
			$paths = $value;
		}

		my @paths = is_plain_arrayref($paths) ? @{$paths} : ($paths);
		if ( !@paths ) {
			return $where . ' list "' . $name . '" is a empty array';
		}
		foreach my $path (@paths) {
			if ( !defined($path) || ref($path) ne '' || $path eq '' ) {
				return $where . ' list "' . $name . '" has a entry that is not a non-empty path';
			}
		}
	} ## end foreach my $name ( keys( %{$lists} ) )

	return undef;
} ## end sub _namtar_lists_error

=head2 resolve_active_time

Resolves the effective named time windows for a watcher... the global
active_time overlaid by the kur's, then the watcher's, merged per name so a
deeper level replaces a same-named window. Each name resolves to a array of
specs, a single spec normalized to a one element array.

    my $windows = resolve_active_time( $config, $kur_settings, $watcher );

=cut

sub resolve_active_time {
	my ( $config, $kur_settings, $watcher ) = @_;

	my $resolved = {};
	foreach my $level ( $config, $kur_settings, $watcher ) {
		if ( defined($level) && is_plain_hashref( $level->{active_time} ) ) {
			foreach my ( $name, $window ) ( %{ $level->{active_time} } ) {
				$resolved->{$name} = [ is_plain_arrayref($window) ? @{$window} : ($window) ];
			}
		}
	}

	return $resolved;
} ## end sub resolve_active_time

# vets a active_time setting, the named time windows a active_time gate
# tests the hour of a line against. each spec is handed to
# _active_time_spec_error
#
# args:
#   $windows :: the active_time hash, window name to a spec or a non-empty
#               array of specs, each a hash of days and/or hours as
#               _active_time_spec_error takes it
#   $where   :: the string leading the error message, such as "active_time"
#               or "The top level active_time"
#
# returns:
#   undef when $windows is usable, else a error string led by $where naming
#   the bad window
#
# example:
#   my $error = _active_time_error( { 'office' => { 'days' => [ 1 .. 5 ], 'hours' => '0800-1800' } },
#       'active_time' );    # undef
#   my $error = _active_time_error( { 'office' => [] }, 'active_time' );
#   # 'active_time window "office" is a empty array'
sub _active_time_error {
	my ( $windows, $where ) = @_;

	if ( !is_plain_hashref($windows) ) {
		return $where . ' is not a hash of named windows';
	}
	foreach my $name ( keys( %{$windows} ) ) {
		my $window = $windows->{$name};
		if ( !is_plain_hashref($window) && !is_plain_arrayref($window) ) {
			return $where . ' window "' . $name . '" is not a spec or a array of specs';
		}
		my @specs = is_plain_arrayref($window) ? @{$window} : ($window);
		if ( !@specs ) {
			return $where . ' window "' . $name . '" is a empty array';
		}
		foreach my $spec (@specs) {
			my $spec_error = _active_time_spec_error( $spec, $where . ' window "' . $name . '"' );
			if ( defined($spec_error) ) {
				return $spec_error;
			}
		}
	} ## end foreach my $name ( keys( %{$windows} ) )

	return undef;
} ## end sub _active_time_error

# vets a single active_time spec, one day/hour window of a named window
#
# args:
#   $spec  :: the spec, a hash of days, a non-empty array of day numbers
#             0..6 with 0 sunday, and/or hours, a "HHMM-HHMM" range or a
#             non-empty array of them... at least one of the two present
#   $where :: the string leading the error message, such as
#             'active_time window "office"'
#
# returns:
#   undef when $spec is usable, else a error string led by $where
#
# example:
#   my $error = _active_time_spec_error( { 'hours' => [ '0000-0600', '2200-2359' ] }, $where );    # undef
#   my $error = _active_time_spec_error( { 'days' => [7] }, $where );
#   # $where . ' has a day that is not 0..6'
sub _active_time_spec_error {
	my ( $spec, $where ) = @_;

	if ( !is_plain_hashref($spec) ) {
		return $where . ' has a spec that is not a hash';
	}
	foreach my $key ( keys( %{$spec} ) ) {
		if ( $key !~ /^(?:days|hours)$/ ) {
			return $where . ' has a spec with the unknown key "' . $key . '"';
		}
	}
	if ( !defined( $spec->{days} ) && !defined( $spec->{hours} ) ) {
		return $where . ' has a spec setting neither days nor hours';
	}

	if ( defined( $spec->{days} ) ) {
		if ( !is_plain_arrayref( $spec->{days} ) || !@{ $spec->{days} } ) {
			return $where . ' has a days that is not a non-empty array';
		}
		foreach my $day ( @{ $spec->{days} } ) {
			if ( !defined($day) || ref($day) ne '' || $day !~ /^[0-6]$/ ) {
				return $where . ' has a day that is not 0..6';
			}
		}
	} ## end if ( defined( $spec->{days} ) )

	if ( defined( $spec->{hours} ) ) {
		if ( ref( $spec->{hours} ) ne '' && !is_plain_arrayref( $spec->{hours} ) ) {
			return $where . ' has a hours that is not a range or a array of ranges';
		}
		my @ranges = is_plain_arrayref( $spec->{hours} ) ? @{ $spec->{hours} } : ( $spec->{hours} );
		if ( !@ranges ) {
			return $where . ' has a empty hours array';
		}
		foreach my $range (@ranges) {
			if (  !defined($range)
				|| ref($range) ne ''
				|| $range !~ /^(?:[01][0-9]|2[0-3])[0-5][0-9]-(?:[01][0-9]|2[0-3])[0-5][0-9]$/ )
			{
				return $where . ' has a hours range that is not HHMM-HHMM';
			}
		}
	} ## end if ( defined( $spec->{hours} ) )

	return undef;
} ## end sub _active_time_spec_error

=head2 resolve_rule_config

Resolves the effective per-rule overrides for a watcher... the kur's
C<rule_config> overlaid by the watcher's, merged per rule name and then per
override key, so a watcher can tweak one knob of a rule the kur already tuned
while the rest stays inherited.

A key wrapped in percent signs is a B<group>, and its override table applies
to every rule the group names... C<%syslog/foreign-auth%> tunes the whole
family in one stanza. Within a level the groups are laid down first and the
plain rule names over them, so one rule of a family can be tuned out of step
with its group. Resolving a group needs the third argument, a coderef taking
a group name and returning its member rule names (the galla passes
C<< $rules->group_members >>); a group key with no resolver is fatal rather
than quietly dropped, since an override that silently did not apply is a rule
banning while the operator believes it is only watching.

Returns a hash of rule name to a override
table holding any of C<max_score>, C<find_time>, C<ban_time>, C<weight>,
C<eve_only> (normalized to 0 or 1), and C<severity>. A rule the config never
names resolves to nothing, so the galla falls through to the rule's own
numbers and the watcher settings.

The override table beats the rule file's own numbers and, unlike them, is
honored regardless of C<allow_per_rule_thresholds>... that flag guards against
a shipped rule quietly reshaping the tuning, not against the operator's own
hand. The counting bucket a threshold override forms is keyed by rule name
across the whole galla, so setting a rule's C<max_score>/C<find_time>
differently in two watchers of one kur shares the one bucket... tune such a
rule at the kur level, or alike across its watchers.

    my $rule_config = resolve_rule_config( $kur_settings, $watcher );
    my $rule_config = resolve_rule_config( $kur_settings, $watcher,
        sub { return $rules->group_members( $_[0] ); } );

=cut

sub resolve_rule_config {
	my ( $kur_settings, $watcher, $group_members ) = @_;

	my $resolved = {};
	foreach my $level ( $kur_settings, $watcher ) {
		if ( defined($level) && is_plain_hashref( $level->{rule_config} ) ) {
			# a %group% key stands for every rule the group names. groups are
			# laid down before the plain names so that, within one level, a
			# rule tuned by name beats the group it belongs to... which is the
			# whole point of tuning one out of a family. sorted so two groups
			# naming the same rule resolve the same way every load
			my @keys = (
				sort( grep { /^%.*%$/ } keys( %{ $level->{rule_config} } ) ),
				sort( grep { !/^%.*%$/ } keys( %{ $level->{rule_config} } ) )
			);

			foreach my $key (@keys) {
				my @rule_names;
				if ( $key =~ /^%(.*)%$/ ) {
					my $group = $1;
					if ( !is_plain_coderef($group_members) ) {
						# never silently drop the override... an eve_only that
						# quietly did not apply is a rule banning when the
						# operator believed it was only watching
						die(      'rule_config names the group "'
								. $key
								. '" but no group resolver was given, so its members can not be looked up' );
					}
					@rule_names = $group_members->($group);
				} else {
					@rule_names = ($key);
				}

				my $override = $level->{rule_config}{$key};
				foreach my $rule_name (@rule_names) {
					foreach my $override_key ( keys( %{$override} ) ) {
						my $value = $override->{$override_key};
						if ( $override_key eq 'eve_only' ) {
							$value = $value ? 1 : 0;
						} elsif ( $override_key eq 'weight' ) {
							$value = $value + 0;
						}
						$resolved->{$rule_name}{$override_key} = $value;
					}
				} ## end foreach my $rule_name (@rule_names)
			} ## end foreach my $key (@keys)
		} ## end if ( defined($level) && is_plain_hashref( ...))
	} ## end foreach my $level ( $kur_settings, $watcher )

	return $resolved;
} ## end sub resolve_rule_config

=head2 check_rule_config_names

Checks that every rule a C<rule_config> of a kur names is one it can apply to,
dying with those that are not named. One of a watcher has to name rules that
watcher lists, and one of the kur rules that some watcher of it does. A name
spelled wrong would otherwise tune nothing and say nothing, a rule meant to
only be watched banning all the while.

A group is let by whatever it names, as it is there to tune the whole of a
family and a watcher may well list only some of it. One that does not exist is
refused by L</resolve_rule_config>.

    - name :: The name of the kur.

    - kur_settings :: Hash ref of the settings of the kur, as L</kur_split>
          returns.

    - watchers :: Hash ref of the watchers of the kur, as L</kur_split>
          returns.

    - listed :: Hash ref of watcher name to a array ref of the names of the
          rules it lists, any group among them expanded.

Returns nothing.

    check_rule_config_names( 'sshd', $kur_settings, $watchers, { 'authlog' => [ 'syslog/sshd', 'syslog/dropbear' ] } );

=cut

sub check_rule_config_names {
	my ( $name, $kur_settings, $watchers, $listed ) = @_;

	# each table to check... where it is, the table, the rules it may name, and
	# the words for one it may not
	my @tables = (
		[
			'The rule_config of the kur "' . $name . '"',
			$kur_settings->{rule_config},
			[ map { @{$_} } values( %{$listed} ) ],
			'which no watcher of it lists'
		]
	);
	foreach my $watcher_name ( sort( keys( %{$watchers} ) ) ) {
		push(
			@tables,
			[
				'The rule_config of the watcher "' . $watcher_name . '" of the kur "' . $name . '"',
				$watchers->{$watcher_name}{rule_config},
				$listed->{$watcher_name},
				'which that watcher does not list'
			]
		);
	} ## end foreach my $watcher_name ( sort( keys( %{$watchers...})))

	foreach my $table (@tables) {
		my ( $where, $rule_config, $allowed, $why ) = @{$table};
		my %may_name = map  { $_ => 1 } @{$allowed};
		my @astray   = grep { !/^%.*%$/ && !$may_name{$_} } sort( keys( %{ $rule_config // {} } ) );
		if (@astray) {
			die(      $where
					. ' names '
					. join( ', ', map { '"' . $_ . '"' } @astray ) . ', '
					. $why
					. ', so what it sets would apply to nothing' );
		}
	} ## end foreach my $table (@tables)

	return;
} ## end sub check_rule_config_names

# the keys a per-rule override table may carry... the three counting
# thresholds, the weight, and the two presentation knobs, a strict subset of
# the watcher settings so a whole-watcher key can not slip into a per-rule
# table through a typo
my %rule_config_keys = map { $_ => 1 } qw( max_score find_time ban_time weight eve_only severity );

# vets a rule_config setting, the per-rule override tables. only the key
# spelling is vetted for a %group% key... its members are looked up later,
# by resolve_rule_config
#
# args:
#   $rule_config :: the rule_config hash, a rule name like "syslog/sshd" or
#                   a group like "%syslog/foreign-auth%" to a hash of any of
#                   max_score, find_time, ban_time, weight (a positive
#                   number), eve_only (a boolean), and severity (a level)
#   $where       :: the string leading the error message, such as
#                   "rule_config"
#
# returns:
#   undef when $rule_config is usable, else a error string led by $where
#   naming the bad rule
#
# example:
#   my $error = _rule_config_error( { 'syslog/sshd' => { 'max_score' => 3, 'eve_only' => 1 } },
#       'rule_config' );    # undef
#   my $error = _rule_config_error( { 'syslog/sshd' => { 'usedns' => 'no' } }, 'rule_config' );
#   # 'rule_config rule "syslog/sshd" has the unknown override "usedns"'
sub _rule_config_error {
	my ( $rule_config, $where ) = @_;

	if ( !is_plain_hashref($rule_config) ) {
		return $where . ' is not a hash of per-rule override tables';
	}

	require App::Baphomet::Rules;

	foreach my $rule_name ( keys( %{$rule_config} ) ) {
		# a key is either a rule name or, wrapped in percent signs, a group...
		# the same spelling the watcher's own rule list uses
		my $bare = $rule_name;
		if ( $bare =~ /^%(.*)%$/ ) {
			$bare = $1;
		}
		if ( !App::Baphomet::Rules::is_rule_name($bare) ) {
			return
				  $where
				. ' names the invalid rule "'
				. $rule_name
				. '"... should be like "syslog/sshd", or a group like "%syslog/foreign-auth%"';
		}
		my $override = $rule_config->{$rule_name};
		if ( !is_plain_hashref($override) ) {
			return $where . ' rule "' . $rule_name . '" is not a table of overrides';
		}
		foreach my $key ( keys( %{$override} ) ) {
			if ( !$rule_config_keys{$key} ) {
				return $where . ' rule "' . $rule_name . '" has the unknown override "' . $key . '"';
			}
		}

		# the three thresholds share the whole-watcher checks... _times_error
		# also vets subnet and prefix keys, but a per-rule table can carry none
		# of those, so only max_score/find_time/ban_time ever reach it
		my $times_error = _times_error($override);
		if ( defined($times_error) ) {
			return $where . ' rule "' . $rule_name . '" ' . $times_error;
		}
		if (
			defined( $override->{weight} )
			&& (   ref( $override->{weight} ) ne ''
				|| $override->{weight} !~ /^[0-9]+(?:\.[0-9]+)?$/
				|| !( $override->{weight} + 0 ) )
			)
		{
			return $where . ' rule "' . $rule_name . '" has a weight that is not a positive number';
		}
		if ( defined( $override->{eve_only} ) && !is_kind( $override->{eve_only}, 'boolean' ) ) {
			return $where . ' rule "' . $rule_name . '" has a eve_only that is not true or false';
		}
		if ( defined( _severity_error( $override->{severity} ) ) ) {
			return $where . ' rule "' . $rule_name . '" severity is not one of info/low/medium/high/critical';
		}
	} ## end foreach my $rule_name ( keys( %{$rule_config} ))

	return undef;
} ## end sub _rule_config_error

# vets the count, time, and subnet prefix settings of a hash... max_score,
# find_time, ban_time, subnet_max_score, subnet_find_time, ban_subnet_v4,
# and ban_subnet_v6. the settings are checked in a fixed order and the first
# bad one answers. keys not in that set are ignored
#
# args:
#   $settings :: the hash holding any of those keys... a kur's settings, a
#                watcher, or a rule_config override table. max_score,
#                find_time, subnet_max_score, and subnet_find_time positive
#                ints, ban_time a non-negative int, ban_subnet_v4 a prefix of
#                1..32, ban_subnet_v6 one of 1..128, times in seconds
#
# returns:
#   undef when every one present is usable, else a error string that is a
#   clause of its own, such as 'find_time, "soon", is not a positive int of
#   seconds'
#
# example:
#   my $error = _times_error( { 'max_score' => 5, 'ban_subnet_v4' => 24 } );    # undef
#   my $error = _times_error( { 'ban_subnet_v6' => 129 } );
#   # 'ban_subnet_v6, "129", is not a prefix length of 1..128'
sub _times_error {
	my ($settings) = @_;

	# each count or time setting and what it must be
	my @int_settings = (
		[ 'max_score',        'positive',     'a positive int' ],
		[ 'find_time',        'positive',     'a positive int of seconds' ],
		[ 'ban_time',         'non-negative', 'a non-negative int of seconds' ],
		[ 'subnet_max_score', 'positive',     'a positive int' ],
		[ 'subnet_find_time', 'positive',     'a positive int of seconds' ],
	);
	foreach my $int_setting (@int_settings) {
		my ( $key, $kind, $what ) = @{$int_setting};
		my $value = $settings->{$key};
		if ( !defined($value) ) {
			next;
		}
		my $valid = $kind eq 'positive' ? is_positive_int($value) : is_non_negative_int($value);
		if ( !$valid ) {
			return $key . ', "' . $value . '", is not ' . $what;
		}
	} ## end foreach my $int_setting (@int_settings)

	# the subnet prefix lengths gate which families bucket... a v4 prefix is
	# 1..32, a v6 one 1..128, and naming neither leaves subnet bucketing off
	foreach my $prefix_setting ( [ 'ban_subnet_v4', 32 ], [ 'ban_subnet_v6', 128 ] ) {
		my ( $key, $bits ) = @{$prefix_setting};
		my $value = $settings->{$key};
		if ( defined($value) && !( is_non_negative_int($value) && $value >= 1 && $value <= $bits ) ) {
			return $key . ', "' . $value . '", is not a prefix length of 1..' . $bits;
		}
	}

	return undef;
} ## end sub _times_error

1;
