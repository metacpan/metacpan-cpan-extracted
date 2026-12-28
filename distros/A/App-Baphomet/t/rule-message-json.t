#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp           qw( tempdir );
use File::Path           qw( make_path );
use MIME::Base64         qw( encode_base64 );
use Log::Parser          ();
use App::Baphomet::Rules ();

# the message_json flag... a syslog rule whose daemon logs a JSON object as its
# message decodes it into fields the gate tests, with the envelope under
# syslog.* keys. message_regexp becomes optional, the gate matching

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/syslog' );

sub write_rule {
	my ( $name, $yaml ) = @_;
	open( my $fh, '>', $dir . '/' . $name . '.yaml' ) || die($!);
	print $fh $yaml;
	close($fh);
	return;
}

my $rules = App::Baphomet::Rules->new( 'rules_dir' => $dir, shipped => 0 );

sub found {
	my ( $name, $line ) = @_;
	my $parsed = Log::Parser::parse( 'bsd_syslog', $line );
	my $rule   = $rules->load($name);
	return $rule->check($parsed);
}
sub matches { return defined( found(@_) ) ? 1 : 0; }

my $stamp = 'Jul 16 08:15:50 mail01';

# --- gate over json fields, no message_regexp ---
write_rule( 'syslog/jgate', <<'EOR' );
---
rule_gates:
  - daemons:
      - myapp
  - message_json: true
  - gate:
      - field: event
        op: eq
        value: auth_fail
  - ban_var:
      - src
EOR
is( matches( 'syslog/jgate', "$stamp myapp[1]: {\"event\":\"auth_fail\",\"src\":\"1.2.3.4\"}" ),
	1, 'a json message field passes the gate' );
is( matches( 'syslog/jgate', "$stamp myapp[1]: {\"event\":\"login\",\"src\":\"1.2.3.4\"}" ),
	0, 'a json message that misses the gate is not an offense' );
is( matches( 'syslog/jgate', "$stamp myapp[1]: just plain text, not json at all" ),
	0, 'a non-json message is refused outright' );

# the offender comes out of a json field via ban_var
my $f = found( 'syslog/jgate', "$stamp myapp[1]: {\"event\":\"auth_fail\",\"src\":\"9.9.9.9\"}" );
is( $f->{data}{src}, '9.9.9.9', 'ban_var resolves against a json field' );

# --- the envelope under reserved syslog.* keys ---
write_rule( 'syslog/jenv', <<'EOR' );
---
rule_gates:
  - daemons:
      - myapp
  - message_json: true
  - gate:
      - field: syslog.daemon
        op: eq
        value: myapp
      - field: event
        op: eq
        value: hit
  - ban_var:
      - src
EOR
is( matches( 'syslog/jenv', "$stamp myapp[1]: {\"event\":\"hit\",\"src\":\"1.1.1.1\"}" ),
	1, 'a gate can test the envelope daemon and a json field together' );

# --- decode over a json field ---
write_rule( 'syslog/jdecode', <<'EOR' );
---
rule_gates:
  - daemons:
      - myapp
  - message_json: true
  - gate:
      - field: cmd
        op: contains
        value: mimikatz
        decode: [ base64 ]
  - ban_var:
      - src
EOR
my $b64 = encode_base64( 'go run mimikatz', '' );
is( matches( 'syslog/jdecode', "$stamp myapp[1]: {\"cmd\":\"$b64\",\"src\":\"2.2.2.2\"}" ),
	1, 'decode runs on a json field, matching the plaintext needle' );

# --- message_json plus message_regexp: the regexp is the matcher ---
write_rule( 'syslog/jboth', <<'EOR' );
---
rule_gates:
  - daemons:
      - combined
  - message_json: true
  - message_regexp:
      - 'authentication'
  - gate:
      - field: user
        op: eq
        value: admin
  - ban_var:
      - src
EOR
is( matches( 'syslog/jboth', "$stamp combined[1]: {\"msg\":\"authentication failed\",\"user\":\"admin\",\"src\":\"5.5.5.5\"}" ),
	1, 'message_regexp matches the raw line and the gate refines on a json field' );
is( matches( 'syslog/jboth', "$stamp combined[1]: {\"msg\":\"authentication failed\",\"user\":\"guest\",\"src\":\"5.5.5.5\"}" ),
	0, 'the json-field gate can still veto a regexp match' );
is( matches( 'syslog/jboth', "$stamp combined[1]: {\"msg\":\"login ok\",\"user\":\"admin\",\"src\":\"5.5.5.5\"}" ),
	0, 'no regexp match means no offense even if the gate would pass' );

# --- the decode is the first judgment after the daemon gate... a raw text
# line never reaches a message_json rule's regexps or gates, even ones
# that would hit it (the regexp on the raw text, the gate on the envelope)
write_rule( 'syslog/jstrict', <<'EOR' );
---
rule_gates:
  - daemons:
      - combined
  - message_json: true
  - message_regexp:
      - 'authentication'
  - gate:
      - field: syslog.daemon
        op: eq
        value: combined
  - ban_var:
      - src
EOR
is( matches( 'syslog/jstrict', "$stamp combined[1]: {\"msg\":\"authentication failed\",\"src\":\"6.6.6.6\"}" ),
	1, 'a json line runs the regexp and envelope gate normally' );
is( matches( 'syslog/jstrict', "$stamp combined[1]: authentication failed for admin" ),
	0, 'a raw text line is not this rule\'s shape, whatever the regexp says' );

# --- a gateless syslog rule is unchanged (message_json off) ---
write_rule( 'syslog/plain', <<'EOR' );
---
rule_gates:
  - daemons:
      - sshd
  - message_regexp:
      - 'bad from %%%%SRC%%%%'
  - ban_var:
      - SRC
EOR
is( matches( 'syslog/plain', "$stamp sshd[1]: bad from 1.2.3.4" ), 1, 'a normal syslog rule is untouched' );

# --- load errors ---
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
	load_error( 'syslog/jbad', "  - daemons: [ x ]\n  - message_json: true\n  - ban_var: [ src ]\n" ),
	qr/The rule "syslog\/jbad" has no gate that makes a offense of a line or judges one/,
	'message_json with no message_regexp and no gate is a load error'
);
like(
	load_error( 'syslog/jbadtype', <<'EOR' ),
  - daemons: [ x ]
  - message_json: [ 1 ]
  - gate: [ { field: a, op: eq, value: b } ]
  - ban_var: [ src ]
EOR
	qr/The message_json gate of the rule "syslog\/jbadtype" \(rule_gates entry 1\) is not true or false/,
	'a non-boolean message_json is a load error'
);

done_testing;
