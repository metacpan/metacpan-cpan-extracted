#!perl
# the watcher's rule index... the prefilter that walks only the rules a
# record could match instead of calling every rule on the watcher to say no.
# two halves: the daemon, for the syslog type, and a mandatory gate equality
# for the types with no daemon. what is pinned here is that skipping and
# calling are the same judgment... the same rules fire, in the same order,
# a rule that could fire around its gate is never indexed on it, and the
# index can not grow without bound on a log chiselling a fresh value per line
use 5.006;
use strict;
use warnings;
use Test::More;

use App::Baphomet::Galla ();
use App::Baphomet::Rule  ();

my $galla = bless( {}, 'App::Baphomet::Galla' );

# a parsed record of the shape the syslog parsers hand back
sub syslog_record {
	my ( $daemon, $message ) = @_;

	return { 'daemon' => $daemon, 'message' => $message };
}

# a parsed record of the shape Log::Parser::JSON hands back
sub json_record {
	my (%fields) = @_;

	return { 'fields' => \%fields };
}

# a watcher of the shape the galla builds, as far as the index reads one...
# the passed pairs are a rule name and its rule, each becoming a binding
sub watcher_of {
	my ( $index_field, @named_rules ) = @_;

	my @bindings;
	while ( my ( $rule_name, $rule ) = splice( @named_rules, 0, 2 ) ) {
		push( @bindings, { 'name' => $rule_name, 'rule' => $rule } );
	}

	return { 'bindings' => \@bindings, 'index_field' => $index_field, 'rule_index' => {} };
} ## end sub watcher_of

# the names of the rules a record would be offered to, in the order walked
sub candidate_names {
	my ( $watcher, $parsed ) = @_;

	return [ map { $_->{name} } @{ $galla->_rule_candidates( $watcher, $parsed ) } ];
}

#
# accepts_daemon... the rule-side half for syslog. a syslog rule answers off
# the daemons gate that leads its list, a rule of any other type having none
# and so always answering true
#

my $sshd = App::Baphomet::Rule->new(
	'name' => 'syslog/sshd-ish',
	'def'  => {
		'rule_gates' => [
			{ 'daemons'        => [ 'sshd', 'sshd-session' ] },
			{ 'message_regexp' => ['bad thing from %%%%SRC%%%%'] },
			{ 'ban_var'        => ['SRC'] },
		],
	}
);
ok( $sshd->accepts_daemon('sshd'),         'a listed daemon is accepted' );
ok( $sshd->accepts_daemon('sshd-session'), 'each entry of the list is accepted' );
ok( !$sshd->accepts_daemon('otherd'),      'an unlisted daemon is refused' );
ok( !$sshd->accepts_daemon(undef),         'a line with no daemon is refused' );
ok( !$sshd->accepts_daemon(''),            'and so is an empty one' );

my $regexp_daemon = App::Baphomet::Rule->new(
	'name' => 'syslog/dovecot-ish',
	'def'  => {
		'rule_gates' => [
			{ 'daemons'        => ['//^dovecot(?:-auth)?$//'] },
			{ 'message_regexp' => ['bad thing from %%%%SRC%%%%'] },
			{ 'ban_var'        => ['SRC'] },
		],
	}
);
ok( $regexp_daemon->accepts_daemon('dovecot'),      'a //regexp// daemon entry is honored' );
ok( $regexp_daemon->accepts_daemon('dovecot-auth'), 'and matches its whole alternation' );
ok( !$regexp_daemon->accepts_daemon('dovecotd'),    'without matching what it should not' );

my $raw_rule = App::Baphomet::Rule->new(
	'name' => 'raw/anything',
	'def'  =>
		{ 'rule_gates' => [ { 'message_regexp' => ['bad thing from %%%%SRC%%%%'] }, { 'ban_var' => ['SRC'] } ] }
);
ok( $raw_rule->accepts_daemon(undef), 'a raw rule accepts a daemon-less line' );
is_deeply( $raw_rule->gate_discriminators, {}, 'and offers no gate discriminator... its gate is over captures' );

#
# gate_discriminators... the rule-side half for the types with no daemon.
# only the flat gate form contributes, and only its plain equalities
#

my $alert_scan = App::Baphomet::Rule->new(
	'name' => 'json/scan-ish',
	'def'  => {
		'rule_gates' => [
			{
				'gate' => [
					{ 'field' => 'event_type',     'values' => ['alert'] },
					{ 'field' => 'alert.category', 'values' => ['Detection of a Network Scan'] },
				]
			},
			{ 'ban_var' => ['src_ip'] },
		],
	}
);
is_deeply(
	$alert_scan->gate_discriminators,
	{ 'event_type' => { 'alert' => 1 }, 'alert.category' => { 'Detection of a Network Scan' => 1 } },
	'every plain equality of a gate list is a discriminator'
);
is( $alert_scan->gate_discriminators, $alert_scan->gate_discriminators, 'and the answer is built once and cached' );

my $multi = App::Baphomet::Rule->new(
	'name' => 'json/multi',
	'def'  => {
		'rule_gates' => [
			{ 'gate'    => [ { 'field' => 'event_type', 'values' => [ 'alert', 'anomaly' ] } ] },
			{ 'ban_var' => ['src_ip'] },
		],
	}
);
is_deeply(
	$multi->gate_discriminators,
	{ 'event_type' => { 'alert' => 1, 'anomaly' => 1 } },
	'a values list pins each of its values'
);

my $regexp_gate = App::Baphomet::Rule->new(
	'name' => 'json/regexp-gate',
	'def'  => {
		'rule_gates' =>
			[ { 'gate' => [ { 'field' => 'event_type', 'values' => ['//^al//'] } ] }, { 'ban_var' => ['src_ip'] } ],
	}
);
is_deeply( $regexp_gate->gate_discriminators, {}, 'a //regexp// value pins nothing the index could enumerate' );

my $predicate_gate = App::Baphomet::Rule->new(
	'name' => 'json/predicate-gate',
	'def'  => {
		'rule_gates' => [
			{ 'gate'    => [ { 'field' => 'alert.severity', 'op' => 'lt', 'value' => 3 } ] },
			{ 'ban_var' => ['src_ip'] },
		],
	}
);
is_deeply( $predicate_gate->gate_discriminators, {}, 'a typed predicate pins no exact value' );

my $keyword_gate = App::Baphomet::Rule->new(
	'name' => 'json/keyword-gate',
	'def'  => { 'rule_gates' => [ { 'keywords' => ['bad'] }, { 'ban_var' => ['src_ip'] } ] }
);
is_deeply( $keyword_gate->gate_discriminators, {}, 'a keyword fan pins no one field' );

# selections may sit under an or in the condition, so no arm of one is
# mandatory and none may be indexed
my $selected = App::Baphomet::Rule->new(
	'name' => 'json/selections',
	'def'  => {
		'rule_gates' => [
			{
				'condition' => {
					'condition'  => 'is_alert or is_flow',
					'selections' => {
						'is_alert' => [ { 'field' => 'event_type', 'values' => ['alert'] } ],
						'is_flow'  => [ { 'field' => 'event_type', 'values' => ['flow'] } ],
					},
				}
			},
			{ 'ban_var' => ['src_ip'] },
		],
	}
);
is_deeply( $selected->gate_discriminators, {}, 'a selections arm is not mandatory, so it is never indexed' );

# the contract's second clause... a rule with a path to a result that goes
# around its own gate offers nothing, however plain its gate looks
my $with_capture = App::Baphomet::Rule->new(
	'name' => 'json/with-capture',
	'def'  => {
		'rule_gates' => [
			{
				'capture' =>
					[ { 'key' => 'flow_id', 'gate' => [ { 'field' => 'event_type', 'values' => ['flow'] } ] } ]
			},
			{ 'gate'    => [ { 'field' => 'event_type', 'values' => ['alert'] } ] },
			{ 'key'     => 'flow_id' },
			{ 'ban_var' => ['src_ip'] },
		],
	}
);
is_deeply( $with_capture->gate_discriminators, {}, 'a rule that harvests context offers no discriminator' );

my $with_ignore = App::Baphomet::Rule->new(
	'name' => 'json/with-ignore',
	'def'  => {
		'rule_gates' => [
			{ 'ignore'  => [ { 'field' => 'alert.signature', 'regexp' => 'TEST' } ] },
			{ 'gate'    => [ { 'field' => 'event_type',      'values' => ['alert'] } ] },
			{ 'ban_var' => ['src_ip'] },
		],
	}
);
is_deeply( $with_ignore->gate_discriminators, {}, 'and neither does one carrying an ignore' );

# a gate gate only sees the record as it came while nothing above it writes to
# the fields or makes the offense... below that it may be judging a value no
# record has, and a index on it would withhold every line the rule would take
sub json_rule {
	my ( $name, @gates ) = @_;

	return App::Baphomet::Rule->new(
		'name' => 'json/' . $name,
		'def'  => { 'rule_gates' => [ @gates, { 'ban_var' => ['src_ip'] } ] }
	);
}

sub pin {
	my ( $field, @values ) = @_;

	return { 'gate' => [ { 'field' => $field, 'values' => \@values } ] };
}
my $is_alert = pin( 'event_type', 'alert' );
my $dig_user = { 'match' => [ { 'field' => 'msg', 'regexp' => 'user=(?<USER>\S+)' } ] };

# each makes the field its gate then judges, from a record that has it not or
# has it as something else
my %made = (
	'match'   => [ json_rule( 'made-match', $dig_user, pin( 'USER', 'root' ) ), { 'msg' => 'user=root' } ],
	'extract' => [
		json_rule(
			'made-extract',
			{ 'extract' => { 'var' => 'mail', 'regexp' => '@(?<DOMAIN>.+)$' } },
			pin( 'DOMAIN', 'bad.example' )
		),
		{ 'mail' => 'x@bad.example' }
	],
	'normalize' => [
		json_rule(
			'made-normalize',
			{ 'normalize' => { 'var' => 'path', 'into' => 'PATH', 'ops' => ['lower'] } },
			pin( 'PATH', '/admin' )
		),
		{ 'path' => '/ADMIN' }
	],
	'epoch' => [
		json_rule(
			'made-epoch',
			{ 'epoch' => { 'var' => 'at', 'zone' => 'utc', 'hour_into' => 'HOUR' } },
			pin( 'HOUR', 8 )
		),
		{ 'at' => '2026-07-12T08:15:50Z' }
	],
	'epoch written over a field of the record' => [
		json_rule(
			'made-over',
			{ 'epoch' => { 'var' => 'at', 'zone' => 'utc', 'hour_into' => 'hour' } },
			pin( 'hour', 8 )
		),
		{ 'at' => '2026-07-12T08:15:50Z', 'hour' => 'eight' }
	],
);
foreach my $what ( sort( keys(%made) ) ) {
	my ( $rule, $fields ) = @{ $made{$what} };
	my $record = json_record( %{$fields}, 'src_ip' => '192.0.2.7' );
	is_deeply( $rule->gate_discriminators, {}, 'a gate below a ' . $what . ' offers nothing' );
	ok( defined( $rule->check( $record, 'made', {} ) ), '... the rule taking the record' );
	my $watcher = watcher_of(
		undef, $rule->{name} => $rule,
		'json/anomaly' => json_rule( 'anomaly', pin( 'event_type', 'anomaly' ) )
	);
	$watcher->{index_field} = App::Baphomet::Galla::_index_field( $watcher->{bindings} );
	is_deeply( candidate_names( $watcher, $record ), [ $rule->{name} ], '... it is offered it' );
} ## end foreach my $what ( sort( keys(%made) ) )

# and the record's own fields still index it, from above
is_deeply(
	json_rule( 'above-and-below', $is_alert, $dig_user, pin( 'USER', 'root' ) )->gate_discriminators,
	{ 'event_type' => { 'alert' => 1 } },
	'a gate above the match still indexes a rule with a other below it'
);
is_deeply(
	json_rule( 'below-the-same', pin( 'event_type', 'alert', 'flow' ), $dig_user, $is_alert )->gate_discriminators,
	{ 'event_type' => { 'alert' => 1, 'flow' => 1 } },
	'a gate below does not narrow what the one above pins'
);
is_deeply(
	json_rule( 'two-above', pin( 'event_type', 'alert', 'flow' ), $is_alert )->gate_discriminators,
	{ 'event_type' => { 'alert' => 1 } },
	'two above pin the values both take'
);
is_deeply(
	json_rule( 'past-judges', { 'startup' => { 'grace' => 60 } }, { 'keywords' => ['bad'] }, $is_alert )
		->gate_discriminators,
	{ 'event_type' => { 'alert' => 1 } },
	'gates that only judge do not get in the way'
);
is_deeply(
	App::Baphomet::Rule->new(
		'name' => 'json/named-first',
		'def'  => {
			'rule_gates' => [ { 'ban_var' => ['src_ip'] }, { 'mark' => { 'name' => 'x', 'ttl' => 60 } }, $is_alert ]
		}
	)->gate_discriminators,
	{ 'event_type' => { 'alert' => 1 } },
	'nor do the offense gates, all asked after the line ones wherever they are written'
);

#
# _index_field... which field a watcher keys on
#

is(
	App::Baphomet::Galla::_index_field(
		watcher_of( undef, 'syslog/a' => $sshd, 'syslog/b' => $regexp_daemon )->{bindings}
	),
	'%%%DAEMON%%%',
	'a watcher whose rules gate on a daemon keys on the daemon'
);
is(
	App::Baphomet::Galla::_index_field(
		watcher_of( undef, 'json/a' => $keyword_gate, 'json/b' => $selected, 'json/c' => $regexp_gate )->{bindings}
	),
	undef,
	'a watcher whose rules pin nothing keys on nothing'
);

# the election takes the most selective field, not the most popular one...
# both rules pin event_type, but between them they pin only the two values
# alert and anomaly, where the two alert.category values are one each. so
# event_type hands a line both rules and alert.category hands it one
{
	my $scan_two = App::Baphomet::Rule->new(
		'name' => 'json/scan-two',
		'def'  => {
			'rule_gates' => [
				{
					'gate' => [
						{ 'field' => 'event_type',     'values' => [ 'alert', 'anomaly' ] },
						{ 'field' => 'alert.category', 'values' => ['Attempted Administrator Privilege Gain'] },
					]
				},
				{ 'ban_var' => ['src_ip'] },
			],
		}
	);
	my $both = watcher_of( undef, 'json/scan' => $alert_scan, 'json/scan-two' => $scan_two )->{bindings};
	is( App::Baphomet::Galla::_index_field($both), 'alert.category', 'the most selective field wins the election' );

	# and it is really the values that decide... give the two rules the same
	# category and alert.category stops thinning anything, so event_type,
	# which still separates them, takes it
	my $same_category = App::Baphomet::Rule->new(
		'name' => 'json/same-category',
		'def'  => {
			'rule_gates' => [
				{
					'gate' => [
						{ 'field' => 'event_type',     'values' => ['anomaly'] },
						{ 'field' => 'alert.category', 'values' => ['Detection of a Network Scan'] },
					]
				},
				{ 'ban_var' => ['src_ip'] },
			],
		}
	);
	is(
		App::Baphomet::Galla::_index_field(
			watcher_of( undef, 'json/scan' => $alert_scan, 'json/same-category' => $same_category )->{bindings}
		),
		'event_type',
		'a field every rule pins the same way thins nothing and loses'
	);
}

# a rule whose entries want two values of the one field can match nothing, and
# is left to that rather than being the end of the galla
{
	my $impossible = json_rule( 'impossible', pin( 'event_type', 'alert' ), pin( 'event_type', 'flow' ) );
	is_deeply(
		$impossible->gate_discriminators,
		{ 'event_type' => {} },
		'two values at once leave a field none it may be'
	);
	my $alone = watcher_of( undef, 'json/impossible' => $impossible );
	$alone->{index_field} = eval { App::Baphomet::Galla::_index_field( $alone->{bindings} ) };
	is( $@, '', 'a watcher of only such a rule still picks its field' );
	is_deeply( candidate_names( $alone, json_record( 'event_type' => 'alert' ) ), [], 'and offers it nothing' );
}

#
# _rule_candidates, the daemon half
#

my $syslog_watcher
	= watcher_of( '%%%DAEMON%%%', 'syslog/a' => $sshd, 'syslog/b' => $regexp_daemon, 'syslog/c' => $sshd );

is_deeply(
	candidate_names( $syslog_watcher, syslog_record( 'sshd', 'x' ) ),
	[ 'syslog/a', 'syslog/c' ],
	'only the rules the daemon could match'
);
is_deeply( candidate_names( $syslog_watcher, syslog_record( 'dovecot', 'x' ) ),
	['syslog/b'], 'the regexp-gated rule answers for its own' );
is_deeply( candidate_names( $syslog_watcher, syslog_record( 'nobody', 'x' ) ),
	[], 'a daemon no rule wants yields nothing to walk' );
is_deeply( candidate_names( $syslog_watcher, syslog_record( undef, 'x' ) ),
	[], 'and neither does a line with no daemon' );

# the config's rule order is what the overlap semantics rest on, so the
# candidates must come back in it however the index was filled
my $ordered = App::Baphomet::Rule->new(
	'name' => 'syslog/ordered',
	'def'  => {
		'rule_gates' => [
			{ 'daemons'        => ['shared'] },
			{ 'message_regexp' => ['bad thing from %%%%SRC%%%%'] },
			{ 'ban_var'        => ['SRC'] },
		],
	}
);
my $five = watcher_of(
	'%%%DAEMON%%%',
	'syslog/r0' => $ordered,
	'syslog/r1' => $sshd,
	'syslog/r2' => $ordered,
	'syslog/r3' => $sshd,
	'syslog/r4' => $ordered
);
is_deeply(
	candidate_names( $five, syslog_record( 'shared', 'x' ) ),
	[ 'syslog/r0', 'syslog/r2', 'syslog/r4' ],
	'candidates keep the config rule order'
);

#
# _rule_candidates, the gate half
#

my $anomaly = App::Baphomet::Rule->new(
	'name' => 'json/anomaly',
	'def'  => {
		'rule_gates' =>
			[ { 'gate' => [ { 'field' => 'event_type', 'values' => ['anomaly'] } ] }, { 'ban_var' => ['src_ip'] } ],
	}
);
my $json_watcher = watcher_of(
	'event_type',
	'json/scan'    => $alert_scan,
	'json/multi'   => $multi,
	'json/anomaly' => $anomaly,
	'json/keyword' => $keyword_gate
);

is_deeply(
	candidate_names( $json_watcher, json_record( 'event_type' => 'alert' ) ),
	[ 'json/scan', 'json/multi', 'json/keyword' ],
	'an alert reaches the rules pinning alert, and the rule pinning nothing'
);
is_deeply(
	candidate_names( $json_watcher, json_record( 'event_type' => 'anomaly' ) ),
	[ 'json/multi', 'json/anomaly', 'json/keyword' ],
	'a values list makes its rule a candidate for each value it names'
);
is_deeply( candidate_names( $json_watcher, json_record( 'event_type' => 'flow' ) ),
	['json/keyword'], 'a flow reaches only the rule that pins no event_type at all' );
is_deeply( candidate_names( $json_watcher, json_record( 'src_ip' => '192.0.2.1' ) ),
	['json/keyword'], 'and so does a record missing the indexed field entirely' );

# a watcher with nothing to index on walks every rule, as it always did
my $unindexed = watcher_of( undef, 'json/keyword' => $keyword_gate, 'json/selections' => $selected );
is_deeply(
	candidate_names( $unindexed, json_record( 'event_type' => 'alert' ) ),
	[ 'json/keyword', 'json/selections' ],
	'a watcher with no index field offers every line to every rule'
);

#
# the index memoises, and is bounded... the value comes off the log line, so
# a hostile producer must not be able to grow it forever
#

my $memo   = watcher_of( '%%%DAEMON%%%', 'syslog/a' => $sshd );
my $first  = $galla->_rule_candidates( $memo, syslog_record( 'sshd', 'x' ) );
my $second = $galla->_rule_candidates( $memo, syslog_record( 'sshd', 'x' ) );
is( $second, $first, 'a repeat value is answered from the index, not rebuilt' );

for ( my $i = 0; $i < 1100; $i++ ) {
	$galla->_rule_candidates( $memo, syslog_record( 'daemon' . $i, 'x' ) );
}
cmp_ok( scalar( keys( %{ $memo->{rule_index} } ) ), '<=', 1024,
	'the index stays bounded under a fresh value per line' );
is_deeply( candidate_names( $memo, syslog_record( 'sshd', 'x' ) ),
	['syslog/a'], 'and still answers correctly after being thrown away' );

#
# the whole point... walking the candidates and walking every rule reach the
# same verdict, which is the invariant both halves rest on
#

sub agrees {
	my ( $watcher, $parsed, $scope, $label ) = @_;

	my @every = map { $_->{name} }
		grep { defined( $_->{rule}->check( $parsed, $scope . '-every', {} ) ) } @{ $watcher->{bindings} };
	my @indexed = map { $_->{name} }
		grep { defined( $_->{rule}->check( $parsed, $scope . '-indexed', {} ) ) }
		@{ $galla->_rule_candidates( $watcher, $parsed ) };
	is_deeply( \@indexed, \@every, 'the same rules fire for ' . $label );

	return;
} ## end sub agrees

agrees( $syslog_watcher, syslog_record( 'sshd',    'bad thing from 1.2.3.4' ), 'sy1', 'a sshd line' );
agrees( $syslog_watcher, syslog_record( 'dovecot', 'bad thing from 5.6.7.8' ), 'sy2', 'a dovecot line' );
agrees( $syslog_watcher, syslog_record( 'otherd',  'bad thing from 9.9.9.9' ), 'sy3', 'an unwanted daemon' );
agrees( $syslog_watcher, syslog_record( undef,     'bad thing from 8.8.8.8' ), 'sy4', 'a line with no daemon' );

agrees(
	$json_watcher,
	json_record(
		'event_type'     => 'alert',
		'src_ip'         => '192.0.2.5',
		'alert.category' => 'Detection of a Network Scan'
	),
	'js1',
	'a scan alert'
);
agrees( $json_watcher, json_record( 'event_type' => 'alert', 'src_ip' => '192.0.2.5', 'alert.category' => 'Other' ),
	'js2', 'an alert of another class' );
agrees( $json_watcher, json_record( 'event_type' => 'anomaly', 'src_ip' => '192.0.2.5' ), 'js3', 'an anomaly' );
agrees( $json_watcher, json_record( 'event_type' => 'flow',    'src_ip' => '192.0.2.5' ), 'js4', 'a flow' );
agrees( $json_watcher, json_record( 'src_ip' => '192.0.2.5' ), 'js5', 'a record with no event_type' );

done_testing();
