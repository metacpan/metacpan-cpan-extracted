#!perl
use 5.010;
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use JSON;
use Crypt::JSON::Sign;

ok( !eval { Crypt::JSON::Sign->new( key_types => [] ); 1 },      'key_types must be a hash' );
ok( !eval { Crypt::JSON::Sign->new( namespace => 'a,b' ); 1 },     'namespace with a comma refused' );
ok( !eval { Crypt::JSON::Sign->new( namespace => 'a "b' ); 1 },    'namespace with a quote refused' );
ok( !eval { Crypt::JSON::Sign->new( namespace => '' ); 1 },        'empty namespace refused' );
ok( !eval { Crypt::JSON::Sign->new( namespace => ['x'] ); 1 },     'namespace must be a string' );

my $signer = Crypt::JSON::Sign->new;

# documents, no ssh-keygen needed
ok( !eval { Crypt::JSON::Sign->new( payload => { a => 1 }, json => '{}' ); 1 }, 'payload and json refused' );
ok( !eval { Crypt::JSON::Sign->new( payload => 'nope' ); 1 },                  'payload must be a ref' );
ok( !eval { Crypt::JSON::Sign->new( payload => { a => 1 }, signatures => [] ); 1 },
	'signatures only with payload_json' );
ok( !eval { Crypt::JSON::Sign->new( json => 'nope' ); 1 },                      'json must be JSON' );
ok( !eval { Crypt::JSON::Sign->new( json => '{"payload":{"a":1}}' ); 1 },       'json payload must be a string' );
ok( !eval { Crypt::JSON::Sign->new( json => '{"payload":"{}","signatures":[{}]}' ); 1 },
	'json signatures must be strings' );
ok( !eval { Crypt::JSON::Sign->new->payload_json; 1 }, 'payload_json without a payload refused' );

my $document = Crypt::JSON::Sign->new( payload => { b => 1, a => "caf\x{e9}" } );
is( $document->{payload_json}, undef,                       'not encoded till needed' );
is( $document->payload_json,   '{"a":"caf\\u00e9","b":1}', 'payload_json' );
is( $document->json, '{"payload":"{\\"a\\":\\"caf\\\\u00e9\\",\\"b\\":1}","signatures":[]}', 'json' );
my $loaded = Crypt::JSON::Sign->new( json => $document->json );
is( $loaded->{payload}, undef, 'not decoded till fetched' );
is_deeply( $loaded->payload, { a => "caf\x{e9}", b => 1 }, 'payload decoded when fetched' );
is( $loaded->payload_json, $document->payload_json, 'payload_json kept as given' );
my $spaced = Crypt::JSON::Sign->new( payload_json => '{ "b": 1, "a": 2 }' );
is( $spaced->payload_json, '{ "b": 1, "a": 2 }', 'a loaded payload is never re-encoded' );
ok( !eval { Crypt::JSON::Sign->new( payload_json => 'nope' )->payload; 1 }, 'bad payload JSON refused when fetched' );
is_deeply( $spaced->payload( [ 1, 2 ] ), [ 1, 2 ], 'payload set' );
is( $spaced->payload_json, '[1,2]', 'and re-encoded' );
ok( !eval { $spaced->payload('nope'); 1 }, 'payload set must be a ref' );
ok( !eval { Crypt::JSON::Sign->new( payload_json => '{}', signatures => ['x'] )->payload( {} ); 1 },
	'payload set once signed refused' );
like( $EVAL_ERROR, qr/is signed/, 'says it is signed' );
ok( !eval { $document->verify('/usr/local/etc/allowed_signers'); 1 }, 'verify wants lines, not a file' );

my $payload = $signer->encode( { b => [ 2, 1 ], a => "caf\x{e9}" } );
is( $payload, '{"a":"caf\\u00e9","b":[2,1]}', 'encoded ASCII with keys sorted' );
is( Crypt::JSON::Sign->encode( { b => 1, a => 2 } ), '{"a":2,"b":1}', 'encode on the class' );
is( JSON->new->decode($payload)->{a}, "caf\x{e9}", 'non-ASCII survives' );

my $armored = "-----BEGIN SSH SIGNATURE-----\r\nU1NIU0lH\r\n-----END SSH SIGNATURE-----\r\n\r\n";
is(
	$signer->tidy_signature($armored),
	"-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----\n",
	'tidy_signature'
);
ok( !eval { $signer->tidy_signature('nope'); 1 }, 'tidy_signature refuses junk' );
ok( !eval { Crypt::JSON::Sign->new( max_signature => 10 )->tidy_signature($armored); 1 },
	'max_signature honored' );

is(
	$signer->signers_line(
		principal    => 'jdoe',
		public_key   => 'ssh-ed25519 AAAA',
		valid_after  => '2026-01-01T00:00:00Z',
		valid_before => '2027-01-01T00:00:00Z'
	),
	'jdoe valid-after="20260101000000Z",valid-before="20270101000000Z" ssh-ed25519 AAAA'
		. "\n",
	'signers_line'
);
is(
	$signer->signers_line( principal => 'jdoe', public_key => 'ssh-ed25519 AAAA' ),
	qq{jdoe ssh-ed25519 AAAA\n},
	'signers_line without times'
);
ok( !eval { $signer->signers_line( principal => 'j doe', public_key => 'ssh-ed25519 AAAA' ); 1 },
	'signers_line refuses a principal with a space' );

is( $signer->key_label('/tmp/key'), '/tmp/key', 'key_label for a path' );
is( $signer->key_label( { fingerprint => 'SHA256:x', type => 'ED25519', comment => 'laptop' } ),
	'SHA256:x (ED25519) laptop', 'key_label for a key' );

ok( !eval { $signer->sign_string( { a => 1 }, '/nonexistent' ); 1 }, 'sign_string refuses a ref' );
like( $EVAL_ERROR, qr/see encode/, 'says to encode it' );

my $dir = tempdir( CLEANUP => 1 );
# the throwaway ssh-agent, stopped at the end
my $agent_pid;
END { kill( q{TERM}, $agent_pid ) if defined($agent_pid) }

SKIP: {
	skip( 'ssh-keygen not found', 1 )
		if !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' );
	foreach my $key_name (qw(signer other)) {
		system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', $key_name, '-f', "$dir/$key_name" ) == 0
			or die('ssh-keygen failed');
	}
	system( 'ssh-keygen', '-q', '-t', 'rsa', '-b', '2048', '-N', '', '-C', 'small', '-f', "$dir/small" ) == 0
		or die('ssh-keygen failed');
	system( 'ssh-keygen', '-q', '-t', 'rsa', '-b', '3072', '-N', '', '-C', 'big', '-f', "$dir/big" ) == 0
		or die('ssh-keygen failed');
	system( 'ssh-keygen', '-q', '-t', 'ecdsa', '-b', '256', '-N', '', '-C', 'ecdsa', '-f', "$dir/ecdsa" ) == 0
		or die('ssh-keygen failed');
	my %public;
	foreach my $key_name (qw(signer other small big ecdsa)) {
		open( my $pub, '<', "$dir/$key_name.pub" ) or die $OS_ERROR;
		$public{$key_name} = <$pub>;
		close($pub);
	}
	open( my $allowed, '>', "$dir/allowed_signers" ) or die $OS_ERROR;
	print $allowed 'jdoe ' . $public{signer};
	print $allowed 'asmith namespaces="crypt-json-sign" ' . $public{other};
	close($allowed);
	open( $allowed, '>', "$dir/only_signer" ) or die $OS_ERROR;
	print $allowed 'jdoe ' . $public{signer};
	close($allowed);
	open( $allowed, '>', "$dir/other_namespace" ) or die $OS_ERROR;
	print $allowed 'jdoe namespaces="file" ' . $public{signer};
	close($allowed);

	# key_info
	my $info = $signer->key_info( $public{signer} );
	is( $info->{type},    'ED25519', 'key_info type' );
	is( $info->{comment}, 'signer',  'key_info comment' );
	is( $info->{bits},    256,       'key_info bits' );
	like( $info->{fingerprint}, qr/\ASHA256:/,          'key_info fingerprint' );
	like( $info->{public_key},  qr/\Assh-ed25519 \S+\z/, 'key_info drops the comment' );
	ok( !eval { $signer->key_info( $public{small} ); 1 }, 'small RSA refused' );
	like( $EVAL_ERROR, qr/at least 3072 bits/, 'says how big' );
	is( $signer->key_info( $public{big} )->{bits},   3072,    'RSA 3072 allowed' );
	is( $signer->key_info( $public{ecdsa} )->{type}, 'ECDSA', 'ECDSA allowed' );
	ok( !eval { Crypt::JSON::Sign->new( key_types => { RSA => 1024 } )->key_info( $public{signer} ); 1 },
		'type not in key_types refused' );
	ok( Crypt::JSON::Sign->new( key_types => { RSA => 1024 } )->key_info( $public{small} ),
		'key_types honored' );
	ok( !eval { $signer->key_info('nope'); 1 },                     'junk key refused' );
	ok( !eval { $signer->key_info("ssh-ed25519 AAAA a\nb"); 1 }, 'comment with a newline refused' );

	# sign and check
	my $signature = $signer->sign_string( $payload, "$dir/signer" );
	like( $signature, qr/\A-----BEGIN SSH SIGNATURE-----\n/, 'signed' );
	my $checked = $signer->check( $payload, $signature );
	is( $checked->{fingerprint}, $info->{fingerprint}, 'fingerprint' );
	is( $checked->{principals},  undef,                'no principals without allowed_signers' );
	is_deeply( $signer->check( $payload, $signature, "$dir/allowed_signers" )->{principals},
		['jdoe'], 'verified against allowed_signers' );
	ok( !eval { $signer->check( $payload . ' ', $signature ); 1 }, 'changed payload refused' );
	my $other_signature = $signer->sign_string( $payload, "$dir/other" );
	my $other_fingerprint = $signer->key_info( $public{other} )->{fingerprint};
	ok( !eval { $signer->check( $payload, $other_signature, "$dir/only_signer" ); 1 }, 'unknown key refused' );
	like( $EVAL_ERROR, qr/not in allowed_signers/, 'says the key is unknown' );
	ok( !eval { $signer->check( $payload, $signature, "$dir/other_namespace" ); 1 }, 'an entry limited to another namespace refused' );
	like( $EVAL_ERROR, qr/did not verify against allowed_signers/, 'says it did not verify' );

	# namespaces
	my $file_signer    = Crypt::JSON::Sign->new( namespace => 'file' );
	my $file_signature = $file_signer->sign_string( $payload, "$dir/signer" );
	ok( $file_signer->check( $payload, $file_signature ), 'signed and checked under a set namespace' );
	is_deeply( $file_signer->check( $payload, $file_signature, "$dir/other_namespace" )->{principals},
		['jdoe'], 'an entry limited to it verifies' );
	ok( !eval { $signer->check( $payload, $file_signature ); 1 },  'not under the default' );
	ok( !eval { $file_signer->check( $payload, $signature ); 1 }, 'nor the default under it' );
	ok( $file_signer->check_with_key( $payload, $file_signature, $info->{public_key} ), 'check_with_key under it' );
	ok( !eval { $signer->check_with_key( $payload, $file_signature, $info->{public_key} ); 1 },
		'check_with_key under another refused' );

	# several signers
	is_deeply(
		$signer->principals( $payload, [ $signature, $other_signature, $signature ], "$dir/allowed_signers" ),
		{ principals => [ 'asmith', 'jdoe' ], fingerprints => [ $info->{fingerprint}, $other_fingerprint, $info->{fingerprint} ], errors => [] },
		'principals counted once each'
	);
	is_deeply(
		$signer->principals( $payload, [ $signature, 'junk', $other_signature ], "$dir/only_signer" ),
		{
			principals => ['jdoe'],
			fingerprints => [ $info->{fingerprint} ],
			errors     => [ 'signature 2 is not a SSH signature', 'signature 3 is by a key not in allowed_signers' ]
		},
		'principals says why the others failed'
	);
	is_deeply(
		$signer->principals( $payload, [$signature], "$dir/other_namespace" ),
		{ principals => [], fingerprints => [], errors => ['signature 1 did not verify against allowed_signers, check the validity times and any namespaces option of its entry'] },
		'principals honors namespaces options'
	);
	is_deeply( $signer->principals( $payload, undef, "$dir/allowed_signers" ),
		{ principals => [], fingerprints => [], errors => [] }, 'principals of nothing' );

	# documents
	my $doc = Crypt::JSON::Sign->new( payload => { job => 42, note => "caf\x{e9}" } );
	is( $doc->sign("$dir/signer"), $doc->signatures->[0], 'sign returns the signature it adds' );
	$doc->sign("$dir/other");
	is( scalar( @{ $doc->signatures } ), 2, 'two signatures' );
	ok( !eval { $doc->payload( { job => 43 } ); 1 }, 'payload change once signed refused' );
	my @lines = ( 'jdoe ' . $public{signer}, $signer->signers_line( principal => 'asmith', public_key => $public{other} ) );
	my $received = Crypt::JSON::Sign->new( json => $doc->json );
	is_deeply(
		$received->verify( \@lines ),
		{ principals => [ 'asmith', 'jdoe' ], fingerprints => [ $info->{fingerprint}, $other_fingerprint ], errors => [] },
		'verify against lines'
	);
	is_deeply( $received->payload, { job => 42, note => "caf\x{e9}" }, 'payload after verify' );
	is_deeply(
		$received->verify,
		{ principals => undef, fingerprints => [ $info->{fingerprint}, $other_fingerprint ], errors => [] },
		'verify without lines'
	);
	is_deeply(
		$received->verify( [ 'jdoe ' . $public{signer} ] ),
		{ principals => ['jdoe'], fingerprints => [ $info->{fingerprint} ], errors => ['signature 2 is by a key not in allowed_signers'] },
		'verify says why one failed'
	);
	$received->sign("$dir/signer");
	is( scalar( @{ $received->signatures } ), 3, 'a received document signed again' );
	my $tampered_json = $doc->json;
	$tampered_json =~ s/42/43/;
	is_deeply(
		Crypt::JSON::Sign->new( json => $tampered_json )->verify( \@lines ),
		{ principals => [], fingerprints => [], errors => [ 'signature 1 did not verify', 'signature 2 did not verify' ] },
		'a changed payload does not verify'
	);
	is_deeply(
		Crypt::JSON::Sign->new( namespace => 'file', json => $doc->json )->verify,
		{ principals => undef, fingerprints => [], errors => [ 'signature 1 did not verify', 'signature 2 did not verify' ] },
		'nor under another namespace'
	);
	my $apart = Crypt::JSON::Sign->new( payload_json => $doc->payload_json, signatures => $doc->signatures );
	is_deeply( $apart->verify( \@lines )->{principals}, [ 'asmith', 'jdoe' ], 'payload_json and signatures kept apart' );

	# one particular key
	ok( $signer->check_with_key( $payload, $signature, $info->{public_key} ), 'check_with_key' );
	ok( !eval { $signer->check_with_key( $payload, $other_signature, $info->{public_key} ); 1 },
		'check_with_key refuses another key' );
	ok( !eval { $signer->check_with_key( $payload . ' ', $signature, $info->{public_key} ); 1 },
		'check_with_key refuses a changed payload' );

	ok( !eval { Crypt::JSON::Sign->new( ssh_keygen => "$dir/nope" )->check( $payload, $signature ); 1 },
		'missing ssh-keygen refused' );

	# signing via ssh-agent, the normal way
SKIP: {
		skip( 'ssh-agent or ssh-add not found', 1 )
			if !grep { -x "$_/ssh-agent" && -x "$_/ssh-add" } split( /:/, $ENV{PATH} // '' );
		my $agent_output = `ssh-agent -s 2>/dev/null` // '';
		my ($sock)       = $agent_output =~ /SSH_AUTH_SOCK=([^;\s]+);/;
		($agent_pid) = $agent_output =~ /SSH_AGENT_PID=([0-9]+);/;
		skip( 'ssh-agent did not start', 1 ) if !defined($sock) || !defined($agent_pid);
		local $ENV{SSH_AUTH_SOCK} = $sock;

		is_deeply( $signer->agent_keys, [], 'empty agent lists nothing' );
		ok( !eval { $signer->agent_key; 1 }, 'empty agent has nothing to pick' );
		like( $EVAL_ERROR, qr/holds no key/, 'says to load one' );

		system("ssh-add '$dir/signer' >/dev/null 2>&1") == 0 or die('ssh-add failed');
		my $keys = $signer->agent_keys;
		is( scalar( @{$keys} ),  1,        'one key listed' );
		is( $keys->[0]{comment}, 'signer', 'with its comment' );
		is( $signer->agent_key->{fingerprint}, $info->{fingerprint}, 'the only key is picked' );
		my $agent_signature = $signer->sign_string( $payload, $signer->agent_key );
		is_deeply( $signer->check( $payload, $agent_signature, "$dir/allowed_signers" )->{principals},
			['jdoe'], 'signed via the agent' );

		system("ssh-add '$dir/other' '$dir/small' >/dev/null 2>&1") == 0 or die('ssh-add failed');
		is( scalar( @{ $signer->agent_keys } ), 2, 'keys of types not allowed left out' );
		ok( !eval { $signer->agent_key; 1 }, 'two keys need picking' );
		like( $EVAL_ERROR, qr/more than one key, pick one.*signer.*other/s, 'lists what is loaded' );
		is( $signer->agent_key('other')->{comment},               'other',  'picked by comment' );
		is( $signer->agent_key( $info->{fingerprint} )->{comment}, 'signer', 'picked by fingerprint' );
		is( $signer->agent_key('sign')->{comment},                'signer', 'picked by part of the comment' );
		ok( !eval { $signer->agent_key('er'); 1 }, 'a part matching both refused' );
		like( $EVAL_ERROR, qr/more than one key in ssh-agent matches "er"/, 'says so' );
		ok( !eval { $signer->agent_key('nope'); 1 }, 'no match refused' );
		like( $EVAL_ERROR, qr/no key in ssh-agent matches "nope"/, 'says so too' );

		{
			local $ENV{SSH_AUTH_SOCK} = "$dir/no_such_agent";
			ok( !eval { $signer->agent_keys; 1 }, 'agent not answering refused' );
		}
		{
			local $ENV{SSH_AUTH_SOCK};
			delete( $ENV{SSH_AUTH_SOCK} );
			ok( !eval { $signer->agent_keys; 1 }, 'no agent refused' );
			like( $EVAL_ERROR, qr/SSH_AUTH_SOCK is not set/, 'says there is no agent' );
		}

		kill( 'TERM', $agent_pid );
		$agent_pid = undef;
	} ## end SKIP:
} ## end SKIP:

done_testing;
