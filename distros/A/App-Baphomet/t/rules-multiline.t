#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp           qw( tempdir );
use File::Path           qw( make_path );
use Log::Parser          ();
use App::Baphomet::Rules ();

my $rules_dir = tempdir( CLEANUP => 1 );
make_path( $rules_dir . '/raw' );
make_path( $rules_dir . '/syslog' );

sub write_rule {
	my ( $name, $yaml ) = @_;
	open( my $fh, '>', $rules_dir . '/' . $name . '.yaml' ) || die($!);
	print $fh $yaml;
	close($fh);
	return;
}

sub raw_line {
	my ($line) = @_;
	return Log::Parser::parse( 'raw', $line );
}

#
# offense first, address later... the mongodb shape, with defer
#

write_rule( 'raw/defer', <<'EOR' );
---
rule_gates:
  - capture_regexp:
      - regexp: '^\[conn(?<KEY>\d+)\] end connection %%%%SRC%%%%:\d+'
        key: KEY
        ttl: 60
  - message_regexp:
      - regexp: '^\[conn(?<KEY>\d+)\] auth failed'
        key: KEY
        defer: 60
  - ban_var:
      - SRC
tests:
  positive:
    - messages:
        - "[conn7] auth failed"
        - "[conn7] end connection 192.0.2.35:53276"
      found: 1
      data:
        SRC: "192.0.2.35"
    # several offenses on one connection all complete at once
    - messages:
        - "[conn8] auth failed"
        - "[conn8] auth failed"
        - "[conn8] end connection 192.0.2.36:53277"
      found: 2
      data:
        SRC: "192.0.2.36"
  negative:
    - message: "[conn9] auth failed"
      found: 0
    # key mismatch never completes
    - messages:
        - "[conn10] auth failed"
        - "[conn11] end connection 192.0.2.37:53278"
      found: 0
EOR

my $rules = App::Baphomet::Rules->new( rules_dir => $rules_dir, shipped => 0 );
my $defer = $rules->load('raw/defer');
ok( defined($defer), 'defer rule loaded, embedded sequence tests passed' );

# the same by hand, checking the found shapes and the more array
my $found = $defer->check( raw_line('[conn1] auth failed'), 'scope-a' );
ok( !defined($found), 'deferred offense not found yet' );
$found = $defer->check( raw_line('[conn1] auth failed'), 'scope-a' );
ok( !defined($found), 'second deferred offense not found yet' );
$found = $defer->check( raw_line('[conn1] end connection 192.0.2.5:1234'), 'scope-a' );
ok( defined($found), 'capture line completes' );
is( $found->{data}{SRC},           '192.0.2.5', 'completion carries the address' );
is( scalar( @{ $found->{more} } ), 1,           'second completion in more' );
is( $found->{more}[0]{data}{SRC},  '192.0.2.5', 'more completion carries the address too' );

# scope isolation... conn1 in another scope knows nothing
$found = $defer->check( raw_line('[conn1] end connection 192.0.2.9:1234'), 'scope-b' );
ok( !defined($found), 'a different scope has no pendings for the same key' );

# TTL expiry via sweep_state
$found = $defer->check( raw_line('[conn2] auth failed'), 'scope-a' );
$defer->sweep_state( time + 120 );
$found = $defer->check( raw_line('[conn2] end connection 192.0.2.6:1234'), 'scope-a' );
ok( !defined($found), 'a swept pending does not complete' );

#
# address first, offense later... the sendmail shape, no defer needed
#

write_rule( 'raw/lookup', <<'EOR' );
---
rule_gates:
  - capture_regexp:
      - regexp: '^(?<QID>\w+): from someone relay \[%%%%SRC%%%%\]'
        key: QID
        ttl: 60
  - message_regexp:
      - regexp: '^(?<QID>\w+): user unknown'
        key: QID
  - ban_var:
      - SRC
tests:
  positive:
    - messages:
        - "q123AB: from someone relay [192.0.2.44]"
        - "q123AB: user unknown"
      found: 1
      data:
        SRC: "192.0.2.44"
  negative:
    # the offense with out the earlier context is unresolvable
    - message: "q999ZZ: user unknown"
      found: 0
EOR

my $lookup = $rules->load('raw/lookup');
ok( defined($lookup), 'lookup rule loaded, embedded sequence tests passed' );

$lookup->check( raw_line('qAAA: from someone relay [192.0.2.50]'), 's' );
$found = $lookup->check( raw_line('qAAA: user unknown'), 's' );
ok( defined($found), 'keyed offense resolves through stored context' );
is( $found->{data}{SRC}, '192.0.2.50', 'address from the stored captures' );
is( $found->{regexp},    0,            'offense entry index reported' );

# context expiry
$lookup->check( raw_line('qBBB: from someone relay [192.0.2.51]'), 's' );
$lookup->sweep_state( time + 120 );
$found = $lookup->check( raw_line('qBBB: user unknown'), 's' );
ok( !defined($found), 'expired context does not resolve' );

# asking after a key does not create the scope it asked in, so a lookup that
# found nothing leaves nothing for the context tablet
is( $lookup->dump_state, undef, 'a keyed lookup that missed leaves no state to dump' );

# what is dumped restores into a rule fresh from a restart, less whatever
# expired while it was down
$lookup->check( raw_line('qCCC: from someone relay [192.0.2.52]'), 's' );
my $dumped = $lookup->dump_state;
is_deeply(
	[ sort( keys( %{$dumped} ) ) ],
	[ 'context', 'pending' ],
	'the dumped state is the context and the pendings'
);

my $restarted = App::Baphomet::Rules->new( rules_dir => $rules_dir, shipped => 0 )->load('raw/lookup');
$restarted->restore_state( $dumped, time );
$found = $restarted->check( raw_line('qCCC: user unknown'), 's' );
is( $found->{data}{SRC}, '192.0.2.52', 'dumped context resolves a offense after a restart' );

my $down_too_long = App::Baphomet::Rules->new( rules_dir => $rules_dir, shipped => 0 )->load('raw/lookup');
$down_too_long->restore_state( $dumped, time + 120 );
$found = $down_too_long->check( raw_line('qCCC: user unknown'), 's' );
ok( !defined($found), 'context that expired while down is not restored' );

# plain string entries still work alongside keyed ones
write_rule( 'raw/mixed', <<'EOR' );
---
rule_gates:
  - message_regexp:
      - 'plain bad thing from %%%%SRC%%%%'
      - regexp: '^(?<QID>\w+): keyed bad thing'
        key: QID
  - ban_var:
      - SRC
tests:
  positive:
    - message: "plain bad thing from 192.0.2.60"
      found: 1
      data:
        SRC: "192.0.2.60"
EOR
my $mixed = $rules->load('raw/mixed');
ok( defined($mixed), 'mixed string and hash entries load' );

#
# envelope keys... correlation by the session, no key in the message at all
#

sub syslog_line {
	my ($line) = @_;
	return Log::Parser::parse( 'bsd_syslog', $line );
}

write_rule( 'syslog/session', <<'EOR' );
---
rule_gates:
  - daemons:
      - sshd
  - capture_regexp:
      - regexp: '^Connection from %%%%SRC%%%% port \d+'
        key: [ syslog.host, syslog.daemon, syslog.pid ]
        ttl: 120
  - message_regexp:
      - regexp: '^Too many authentication failures'
        key: [ syslog.host, syslog.daemon, syslog.pid ]
        defer: 60
  - ban_var:
      - SRC
tests:
  positive:
    # address first, the sshd shape
    - messages:
        - "Jul 12 08:15:50 mail01 sshd[100]: Connection from 192.0.2.70 port 40000"
        - "Jul 12 08:15:52 mail01 sshd[100]: Too many authentication failures"
      found: 1
      data:
        SRC: "192.0.2.70"
  negative:
    # a different pid is a different session
    - messages:
        - "Jul 12 08:15:50 mail01 sshd[100]: Connection from 192.0.2.70 port 40000"
        - "Jul 12 08:15:52 mail01 sshd[200]: Too many authentication failures"
      found: 0
EOR

my $session = $rules->load('syslog/session');
ok( defined($session), 'envelope keyed rule loaded, embedded sequence tests passed' );

# offense first resolves through defer when the capture line lands
$found = $session->check( syslog_line('Jul 12 08:15:52 mail01 sshd[300]: Too many authentication failures'), 'e' );
ok( !defined($found), 'envelope keyed offense defers awaiting its session capture' );
$found
	= $session->check( syslog_line('Jul 12 08:15:53 mail01 sshd[300]: Connection from 192.0.2.71 port 41000'), 'e' );
ok( defined($found), 'session capture completes the deferred offense' );
is( $found->{data}{SRC}, '192.0.2.71', 'completion carries the session address' );

# a different host sharing the log is a different session
$session->check( syslog_line('Jul 12 08:16:00 mail01 sshd[400]: Connection from 192.0.2.72 port 42000'), 'e' );
$found = $session->check( syslog_line('Jul 12 08:16:02 otherhost sshd[400]: Too many authentication failures'), 'e' );
ok( !defined($found), 'the same pid on a different host does not correlate' );

# a pid-less line can not resolve the session key... judged a plain offense
$found = $session->check( syslog_line('Jul 12 08:16:10 mail01 sshd: Too many authentication failures'), 'e' );
ok( defined($found),                 'a line missing a key component is judged a plain unkeyed offense' );
ok( !defined( $found->{data}{SRC} ), 'and carries no correlated address' );

#
# a deferred offense keeps the fields of its own line... message_json here,
# the mungers being the same path. the capture line's fields only fill gaps
#

write_rule( 'syslog/deferfields', <<'EOR' );
---
rule_gates:
  - daemons:
      - appd
  - message_json: true
  - capture_regexp:
      - regexp: '"event":"end","conn":"(?<KEY>\d+)","remote":"%%%%SRC%%%%"'
        key: KEY
        ttl: 60
  - message_regexp:
      - regexp: '"event":"auth failed","conn":"(?<KEY>\d+)"'
        key: KEY
        defer: 60
  - ban_var:
      - SRC
tests:
  positive:
    - messages:
        - 'Jul 12 08:15:50 mail01 appd[100]: {"event":"auth failed","conn":"7","user":"alice"}'
        - 'Jul 12 08:15:51 mail01 appd[100]: {"event":"end","conn":"7","remote":"192.0.2.80","port":"5000"}'
      found: 1
      data:
        SRC: "192.0.2.80"
        user: "alice"
        event: "auth failed"
EOR

my $deferfields = $rules->load('syslog/deferfields');
ok( defined($deferfields), 'deferred message_json rule loaded, embedded sequence tests passed' );

$found = $deferfields->check(
	syslog_line('Jul 12 08:15:50 mail01 appd[100]: {"event":"auth failed","conn":"8","user":"bob"}'), 'f' );
ok( !defined($found), 'the offense defers awaiting its capture line' );
$found = $deferfields->check(
	syslog_line(
		'Jul 12 08:15:51 mail01 appd[100]: {"event":"end","conn":"8","remote":"192.0.2.81","port":"5001"}'),
	'f'
);
ok( defined($found), 'the capture line completes it' );
is( $found->{data}{user},  'bob',         'the offense keeps a field only its own line had' );
is( $found->{data}{event}, 'auth failed', 'its own line wins a field both lines have' );
is( $found->{data}{port},  '5001',        'the capture line fills a field the offense line lacked' );
is( $found->{data}{SRC},   '192.0.2.81',  'and the address comes from the capture' );

#
# json correlation... offense and address on separate events sharing a field
#

make_path( $rules_dir . '/json' );

sub json_line {
	my ($line) = @_;
	return Log::Parser::parse( 'json', $line );
}

write_rule( 'json/conn', <<'EOR' );
---
rule_gates:
  - capture:
      - gate:
          - field: msg
            values: [ "Connection ended" ]
        match:
          - field: attr.remote
            regexp: '^%%%%SRC%%%%:\d+$'
        key: [ ctx ]
        ttl: 60
  - gate:
      - field: c
        values: [ ACCESS ]
      - field: msg
        values: [ "Authentication failed" ]
  - key: { key: [ ctx ], defer: 60 }
  - ban_var:
      - SRC
tests:
  positive:
    # offense first, the mongod shape, resolved by the later capture
    - messages:
        - '{"c":"ACCESS","ctx":"conn7","msg":"Authentication failed"}'
        - '{"c":"NETWORK","ctx":"conn7","msg":"Connection ended","attr":{"remote":"192.0.2.90:5555"}}'
      found: 1
      data:
        SRC: "192.0.2.90"
    # address first works the same
    - messages:
        - '{"c":"NETWORK","ctx":"conn8","msg":"Connection ended","attr":{"remote":"192.0.2.91:5556"}}'
        - '{"c":"ACCESS","ctx":"conn8","msg":"Authentication failed"}'
      found: 1
      data:
        SRC: "192.0.2.91"
  negative:
    # a different ctx is a different connection
    - messages:
        - '{"c":"ACCESS","ctx":"conn9","msg":"Authentication failed"}'
        - '{"c":"NETWORK","ctx":"conn10","msg":"Connection ended","attr":{"remote":"192.0.2.92:5557"}}'
      found: 0
EOR

my $conn = $rules->load('json/conn');
ok( defined($conn), 'json correlation rule loaded, embedded sequence tests passed' );

# the found shape by hand... the offense's fields win, the capture's SRC rides in
$conn->check( json_line('{"c":"NETWORK","ctx":"connA","msg":"Connection ended","attr":{"remote":"192.0.2.93:1"}}'),
	'j' );
$found = $conn->check( json_line('{"c":"ACCESS","ctx":"connA","msg":"Authentication failed"}'), 'j' );
ok( defined($found), 'keyed json offense resolves through stored context' );
is( $found->{data}{SRC}, '192.0.2.93',            'address from the stored capture' );
is( $found->{data}{msg}, 'Authentication failed', 'the offense own fields are authoritative' );

# scope isolation
$found = $conn->check( json_line('{"c":"ACCESS","ctx":"connA","msg":"Authentication failed"}'), 'j2' );
ok( !defined($found), 'a different scope has no context for the same key' );

# several deferred offenses on one connection all complete at once
$conn->check( json_line('{"c":"ACCESS","ctx":"connB","msg":"Authentication failed"}'), 'j' );
$conn->check( json_line('{"c":"ACCESS","ctx":"connB","msg":"Authentication failed"}'), 'j' );
$found
	= $conn->check(
		json_line('{"c":"NETWORK","ctx":"connB","msg":"Connection ended","attr":{"remote":"192.0.2.94:2"}}'), 'j' );
ok( defined($found), 'capture completes the deferred offenses' );
is( $found->{data}{SRC},           '192.0.2.94', 'completion carries the address' );
is( scalar( @{ $found->{more} } ), 1,            'second completion in more' );

# TTL expiry via sweep_state
$conn->check( json_line('{"c":"ACCESS","ctx":"connC","msg":"Authentication failed"}'), 'j' );
$conn->sweep_state( time + 120 );
$found
	= $conn->check(
		json_line('{"c":"NETWORK","ctx":"connC","msg":"Connection ended","attr":{"remote":"192.0.2.95:3"}}'), 'j' );
ok( !defined($found), 'a swept pending does not complete' );

# a keyed rule with out defer... unresolved is not judged an offense
write_rule( 'json/nodefer', <<'EOR' );
---
rule_gates:
  - capture:
      - gate:
          - field: msg
            values: [ "Connection ended" ]
        match:
          - field: attr.remote
            regexp: '^%%%%SRC%%%%:\d+$'
        key: [ ctx ]
        ttl: 60
  - gate:
      - field: msg
        values: [ "Authentication failed" ]
  - key: [ ctx ]
  - ban_var:
      - SRC
tests:
  positive:
    - messages:
        - '{"ctx":"c1","msg":"Connection ended","attr":{"remote":"192.0.2.96:4"}}'
        - '{"ctx":"c1","msg":"Authentication failed"}'
      found: 1
      data:
        SRC: "192.0.2.96"
  negative:
    - message: '{"ctx":"c2","msg":"Authentication failed"}'
      found: 0
EOR
my $nodefer = $rules->load('json/nodefer');
ok( defined($nodefer), 'undeferred json correlation rule loaded' );

# a key component that does not resolve leaves the offense standing plain
$found = $nodefer->check( json_line('{"msg":"Authentication failed"}'), 'j' );
ok( defined($found),                 'a offense missing its key field is judged plain' );
ok( !defined( $found->{data}{SRC} ), 'and carries no correlated address' );

#
# invalid defs
#

# writes the passed rule and returns what loading it dies with, or undef when
# it loads
sub load_error {
	my ( $name, $yaml ) = @_;

	write_rule( $name, "---\nrule_gates:\n" . $yaml );
	if ( eval { $rules->load($name); 1 } ) {
		return undef;
	}
	return $@;
} ## end sub load_error

like(
	load_error( 'raw/badcap', <<'EOR' ),
  - capture_regexp:
      - regexp: 'x'
  - message_regexp:
      - 'y'
  - ban_var: [ SRC ]
EOR
	qr/The capture_regexp gate of the rule "raw\/badcap" \(rule_gates entry 0\) entry 0 lacks a key/,
	'capture entry with out a key refuses to load'
);

like(
	load_error( 'raw/badhash', "  - message_regexp:\n      - regexp: 'x'\n  - ban_var: [ SRC ]\n" ),
	qr/The message_regexp gate of the rule "raw\/badhash" \(rule_gates entry 0\) entry 0 lacks a key/,
	'hash message entry with out a key refuses to load'
);

like(
	load_error( 'raw/badenvelope', <<'EOR' ),
  - message_regexp:
      - regexp: 'x'
        key: [ syslog.pid ]
  - ban_var: [ SRC ]
EOR
	qr/entry 0 keys on "syslog\.pid", which is not a envelope field this rule type carries/,
	'a raw rule keying on the envelope refuses to load'
);

like(
	load_error( 'raw/emptykey', "  - message_regexp:\n      - regexp: 'x'\n        key: []\n  - ban_var: [ SRC ]\n" ),
	qr/\(rule_gates entry 0\) entry 0 has a empty key array/,
	'a empty key array refuses to load'
);

like(
	load_error( 'syslog/badenvelope', <<'EOR' ),
  - daemons:
      - x
  - message_regexp:
      - regexp: 'x'
        key: [ syslog.severity ]
  - ban_var: [ SRC ]
EOR
	qr/entry 0 keys on "syslog\.severity", which is not a envelope field this rule type carries/,
	'a unknown envelope field refuses to load'
);

like(
	load_error( 'json/baddefer', <<'EOR' ),
  - gate:
      - field: a
        values: [ b ]
  - key: { defer: 60 }
  - ban_var: [ SRC ]
EOR
	qr/The key gate of the rule "json\/baddefer" \(rule_gates entry 1\) lacks a key/,
	'a json defer with out a key refuses to load'
);

like(
	load_error( 'json/defergate', <<'EOR' ),
  - gate:
      - field: a
        values: [ b ]
  - key: [ x ]
  - defer: 60
  - ban_var: [ SRC ]
EOR
	qr/entry 2 names the gate "defer", which is not a known gate type/,
	'a json defer written as a gate of its own refuses to load'
);

like(
	load_error( 'json/badcapture', <<'EOR' ),
  - capture:
      - key: [ x ]
        ttl: 60
  - gate:
      - field: a
        values: [ b ]
  - key: [ x ]
  - ban_var: [ SRC ]
EOR
	qr/\(rule_gates entry 0\) entry 0 has neither gate nor match, so it would harvest every line/,
	'a json capture with neither gate nor match refuses to load'
);

like(
	load_error( 'json/badkey', <<'EOR' ),
  - gate:
      - field: a
        values: [ b ]
  - key: [ syslog.pid ]
  - ban_var: [ SRC ]
EOR
	qr/The key gate of the rule "json\/badkey" \(rule_gates entry 1\) keys on "syslog\.pid"/,
	'a json rule keying on the reserved syslog namespace refuses to load'
);

done_testing;
