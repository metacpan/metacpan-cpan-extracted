use Test::More;

use Path::Tiny;
use lib path('.')->child('t')->canonpath;
use Testing qw{ 
	create_ts_dir drop_ts_dir 
	create_ts_ca
	generate_ts_query 
	check_ts_reply_info check_ts_reply_certs 
	check_ts_serial_file
	$NULLDEV
};

BEGIN {
	use_ok( 'Crypt::OpenSSL::TS', qw( 
		reply reply_status
		get_error openssl_get_errors
		config_reset config_get config_set
		:const 
	) ) || BAIL_OUT("failed to load module");
};

my ($ok, $err, $query);

# verify testing requirements
ok( my $ssl = (system('openssl version >' . $NULLDEV . ' 2>&1') == 0), "system env" );  
BAIL_OUT("OpenSSL executable not found or not accessible") unless ($ssl);

# create test env
eval{ create_ts_dir; create_ts_ca };
$@ && BAIL_OUT("***error creating test env: $@");
my $tpath = path('.')->child('t')->child('testing');

# check test env integrity
ok( $ok = 
	-f $tpath->child('sig_cert.pem') && -f $tpath->child('sig_key.pem') &&
	-f $tpath->child('chain.pem'),
	"testing env integrity"
);
BAIL_OUT("some files missing from test environment") unless($ok);

# check module constants
$ok = eval {
	for ( qw( 
		TS_STATUS_GRANTED TS_STATUS_GRANTED_WITH_MODS
    	TS_STATUS_REJECTION TS_STATUS_WAITING
    	TS_STATUS_REVOCATION_WARNING TS_STATUS_REVOCATION_NOTIFICATION
	) ) {
		__PACKAGE__->can($_) || die "constant $_ is missing\n";
	}
	1;
};
chomp $@;
ok( $ok, "module constants");
diag( "failed: $@" ) unless($ok);

# check conf settings
$ok = eval {
	config_reset();
	for ( qw{ default_policy other_policies digests
			accuracy clock_precision_digits ordering
			tsa_name ess_cert_id_chain ess_cert_id_alg
		} ) {
			defined(config_get($_)) || die "conf setting '$_' is missing\n";
	}
	config_set('ess_cert_id_alg', 'cast5') || die "failed to set a config value\n";
	(config_get('ess_cert_id_alg') eq 'cast5') || die "failed verify of a changed config value\n";
	config_reset();
	(config_get('ess_cert_id_alg') eq 'sha1') || die "failed to reset config values\n";
	config_set('dummy', 'sha1') && die "failed to detect an invalid setting on set\n";
	config_get('dummy') && die "failed to detect an invalid setting on get\n";
	my $config = config_get();
	(ref $config == 'HASH') || die "failed to get conf settings hashref\n";
	($config->{ess_cert_id_alg} eq 'sha1') || die "failed to access config values using hashref\n";
	$config->{ess_cert_id_alg} = 'md5';
	(config_get('ess_cert_id_alg') eq 'sha1') && die "writing hash don't affects the settings\n";
	1;
};
chomp $@;
ok( $ok, "module conf settings");
diag( "failed: $@" ) unless($ok);

# check reply: default parms
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should not be included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: default parms");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: query w certs
$query = generate_ts_query(undef, 0, 1);
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) || die "certs should be included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: query w certs");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: query w valid policy
$query = generate_ts_query(undef, 0, 0, '1.2.3.4.5.6');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should not be included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: query w valid policy");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: query w invalid policy
$query = generate_ts_query(undef, 0, 0, '1.2.3.4.55');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Rejected.' ) && ($dump->{status_descr} eq 'Requested policy is not supported.') && 
		($dump->{failure_info} eq 'the requested TSA policy is not supported by the TSA')
	) || die "reply details\n";
	check_ts_serial_file($tpath->child('tsaserial'), undef) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: query w invalid policy");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: custom default policy
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'), '1.2.3.4.88')) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && ($dump->{policy_oid} eq '1.2.3.4.88') &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should be not included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: custom default policy");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: custom default policy and query w policy match
$query = generate_ts_query(undef, 0, 0, '1.2.3.4.88');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'), '1.2.3.4.88')) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && ($dump->{policy_oid} eq '1.2.3.4.88') &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should be not included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: custom default policy and query policy match");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: query w valid digest
$query = generate_ts_query(undef, 0, 0, undef, 'sha512');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'sha512')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should be not included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: query w valid digest");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: query w invalid digest
$query = generate_ts_query(undef, 0, 0, undef, 'md5');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Rejected.' ) && ($dump->{status_descr} eq 'Message digest algorithm is not supported.') && 
		($dump->{failure_info} eq 'unrecognized or unsupported algorithm identifier')
	) || die "reply details\n";
	check_ts_serial_file($tpath->child('tsaserial'), undef) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: query w invalid digest");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: new allowed digests and query w a new digest added to allowed list
$query = generate_ts_query(undef, 0, 0, undef, 'md5');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	config_set('digests', 'sha1, sha256, sha384, sha512, md5');
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'md5')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should be not included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: new allowed digests and query w new digest added");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: missing serial file
$query = generate_ts_query();
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Rejected.' ) && ($dump->{status_descr} eq 'error during serial number generation') && 
		($dump->{failure_info} eq 'the additional information requested could not be understood or is not available')
	) || die "reply details\n";
	1;
};
chomp $@;
ok( $ok, "reply: missing serial file");
diag( "failed: $@" ) unless($ok);

# check reply: serial file w invalid content
{ open my $fh, '>', $tpath->child('tsaserial'); print $fh "TEST\nDUMMY\n" }
$query = generate_ts_query();
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should not be included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: invalid serial file w invalid content");
diag( "failed: $@" ) unless($ok);

# check reply: missing key file
{ open my $fh, '>', $tpath->child('tsaserial') }
$query = generate_ts_query();
$ok = eval {
	config_reset();
	reply($query, $tpath->child('tsaserial'), '', $tpath->child('dummy.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem')) && die "wrong outcome\n";
   	(get_error eq "create_reply: failed to load private key") || die "wrong error message\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	1;
};
chomp $@;
ok( $ok, "reply: missing key file");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: missing cert file
{ open my $fh, '>', $tpath->child('tsaserial') }
$query = generate_ts_query();
$ok = eval {
	config_reset();
	reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('dummy.pem'), $tpath->child('chain.pem')) && die "wrong outcome\n";
	(get_error eq "create_reply: failed to load signer cert") || die "wrong error message\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	1;
};
chomp $@;
ok( $ok, "reply: missing cert file");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: missing chain file
{ open my $fh, '>', $tpath->child('tsaserial') }
$query = generate_ts_query();
$ok = eval {
	config_reset();
	reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('dummy.pem')) && die "wrong outcome\n";
	(get_error eq "create_reply: failed to import certs chain") || die "wrong error message\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	1;
};
chomp $@;
ok( $ok, "reply: missing chain file");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: undef pass
{ open my $fh, '>', $tpath->child('tsaserial') }
$query = generate_ts_query();
$ok = eval {
	config_reset();
	reply($query, $tpath->child('tsaserial'), undef, $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('dummy.pem')) && die "wrong outcome\n";
	(get_error eq "no pass specified") || die "wrong error message\n";
	defined(openssl_get_errors) && die "openssl errors\n";	# should not return errors (undef parms checking is done at entry)
	1;
};
chomp $@;
ok( $ok, "reply: undef pass");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: wrong pass
{ open my $fh, '>', $tpath->child('tsaserial') }
$query = generate_ts_query();
$ok = eval {
	config_reset();
	reply($query, $tpath->child('tsaserial'), '1234', $tpath->child('sig_key_enc.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem')) && die "wrong outcome\n";
	(get_error eq "create_reply: failed to import private key") || die "wrong error message\n";
	defined(openssl_get_errors) || die "openssl errors\n";	# should return errors
	1;
};
chomp $@;
ok( $ok, "reply: wrong pass");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: correct pass
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), 'password', $tpath->child('sig_key_enc.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	defined(openssl_get_errors) && die "openssl errors\n";
	my $dump = check_ts_reply_info($reply);
	(scalar %{$dump} > 0) || die "query dump failed\n";
	(
		($dump->{status} eq 'Granted.' ) && ($dump->{status_descr} eq 'unspecified') && 
		($dump->{failure_info} eq 'unspecified') && defined($dump->{policy_oid}) &&
		($dump->{hash_algo} eq 'sha256')
	) || die "reply details\n";
	(scalar @{check_ts_reply_certs($reply)} > 0) && die "certs should not be included\n";
	check_ts_serial_file($tpath->child('tsaserial'), 1) || die "invalid serial\n";
	1;
};
chomp $@;
ok( $ok, "reply: correct pass");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: undef query
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	reply(undef, $tpath->child('tsaserial'), '1234', $tpath->child('sig_key_enc.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem')) && die "wrong outcome\n";
	(get_error eq "no query specified") || die "wrong error message\n";
	defined(openssl_get_errors) && die "openssl errors\n";	# should not return errors (undef parms checking is done 1st)
	1;
};
chomp $@;
ok( $ok, "reply: undef query");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: no parms at all
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	eval { reply(); 1 } && die "wrong outcome\n";
	chomp $@;
	($@ =~ /^Usage: Crypt::OpenSSL::TS::reply/) || die "wrong exception\n";
	defined(openssl_get_errors) && die "openssl errors\n";	# should not return errors (undef parms checking is done 1st)
	1;
};
chomp $@;
ok( $ok, "reply: no parms");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: reply status, granted
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	(my $status = reply_status($reply)) || die "status is not available\n";
	( ($status->{status} eq 'Granted') && ($status->{status_code} == TS_STATUS_GRANTED) ) || die "wrong status infos\n";
	1;
};
chomp $@;
ok( $ok, "reply: reply status, granted");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: reply status, rejected
$query = generate_ts_query(undef, 0, 0, undef, 'md5');
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) || 
		die 'error: ' . get_error . "\n";
	(my $status = reply_status($reply)) || die "status is not available\n";
	( 
		($status->{status} eq 'Rejected') && ($status->{status_code} == TS_STATUS_REJECTION) &&
		($status->{status_descr}->[0] eq 'Message digest algorithm is not supported.') && 
		($status->{failure_info} eq 'unrecognized or unsupported algorithm identifier')
	) || die "wrong status infos\n";
	1;
};
chomp $@;
ok( $ok, "reply: reply status, rejected");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: dropped config value
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	my $config = config_get;
	delete $config->{digests};
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) &&
		die "should have failed\n";
	(get_error eq "missing or invalid config value 'digests'") || die "invalid error condition\n";
	1;
};
chomp $@;
ok( $ok, "reply: dropped config value");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: undef config value
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	my $config = config_get;
	$config->{digests} = undef;
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) &&
		die "should have failed\n";
	(get_error eq "missing or invalid config value 'digests'") || die "invalid error condition\n";
	1;
};
chomp $@;
ok( $ok, "reply: undef config value");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

# check reply: invalid config value type
$query = generate_ts_query();
{ open my $fh, '>', $tpath->child('tsaserial') }
$ok = eval {
	config_reset();
	my $config = config_get;
	$config->{digests} = {};
	(my $reply = reply($query, $tpath->child('tsaserial'), '', $tpath->child('sig_key.pem'), $tpath->child('sig_cert.pem'), $tpath->child('chain.pem'))) &&
		die "should have failed\n";
	(get_error eq "missing or invalid config value 'digests'") || die "invalid error condition\n";
	1;
};
chomp $@;
ok( $ok, "reply: invalid config value type");
diag( "failed: $@" ) unless($ok);
unlink $tpath->child('tsaserial');

eval{ drop_ts_dir };
$@ && BAIL_OUT("***error dropping test env: $@");

done_testing();
