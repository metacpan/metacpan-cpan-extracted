use Test::More;
use Digest::SHA qw ( sha256 );

use Path::Tiny;
use lib path('.')->child('t')->canonpath;
use Testing qw{ 
	create_ts_dir drop_ts_dir 
	create_ts_ca
	generate_ts_query generate_ts_reply
	$NULLDEV
};

BEGIN {
	use_ok( 'Crypt::OpenSSL::TS', qw( verify get_error :const ) ) || 
		BAIL_OUT("failed to load module");
};

my ($ok, $err, $query, $reply, $digest);
my $data = 'The quick brown fox jumps over the lazy dog 1234567890';

# verify testing requirements
ok( my $ssl = (system('openssl version >' . $NULLDEV . ' 2>&1') == 0), "system env" );  
BAIL_OUT("OpenSSL executable not found or not accessible") unless ($ssl);

# create test env
eval{ create_ts_dir; create_ts_ca };
$@ && BAIL_OUT("***error creating test env: $@");
my $tpath = path('.')->child('t')->child('testing');

# check test env integrity
ok( $ok = 
	-f $tpath->child('sig_cert.pem') && $tpath->child('sig_key.pem') &&	
	-f $tpath->child('cacert.pem') && -f $tpath->child('tsaserial') && 
	-f $tpath->child('chain.pem') && -f $tpath->child('untrusted.pem') &&
	-f $tpath->child('testing.cnf'),
	"testing env integrity"
);
BAIL_OUT("some files missing from test environment") unless($ok);

# check module constants
$ok = eval {
	for ( qw( TS_VFY_DIGEST TS_VFY_QUERY ) ) {
		__PACKAGE__->can($_) || die "constant $_ is missing\n";
	}
	1;
};
chomp $@;
ok( $ok, "module constants");
diag( "failed: $@" ) unless($ok);

# check verify: query w certs
$query = generate_ts_query($data, 0, 1);
$reply = generate_ts_reply($query);
$ok = eval {
	verify($reply, TS_VFY_QUERY, $query, $tpath->child('cacert.pem')) || die "wrong outcome\n";
	defined(get_error) && die "invalid error\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: query w certs");
diag( "failed: $@" ) unless($ok);

# check verify: query w/o certs
$query = generate_ts_query($data);
$reply = generate_ts_reply($query);
$ok = eval {
	verify($reply, TS_VFY_QUERY, $query, $tpath->child('cacert.pem'), $tpath->child('untrusted.pem')) || die "wrong outcome\n";
	defined(get_error) && die "invalid error\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: query w/o certs");
diag( "failed: $@" ) unless($ok);

# check verify: digest w certs 
$query = generate_ts_query($data, 0, 1);
$reply = generate_ts_reply($query);
$digest = sha256 $data;
$ok = eval {
	verify($reply, TS_VFY_DIGEST, $digest, $tpath->child('cacert.pem')) || die "wrong outcome\n";
	defined(get_error) && die "invalid error\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: digest w certs");
diag( "failed: $@" ) unless($ok);

# check verify: digest w/o certs
$query = generate_ts_query($data);
$reply = generate_ts_reply($query);
$digest = sha256 $data;
$ok = eval {
	verify($reply, TS_VFY_DIGEST, $digest, $tpath->child('cacert.pem'), $tpath->child('untrusted.pem')) || die "wrong outcome\n";
	defined(get_error) && die "invalid error\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: digest w/o certs");
diag( "failed: $@" ) unless($ok);

# check verify missing cafile
$query = generate_ts_query($data);
$reply = generate_ts_reply($query);
$ok = eval {
	verify($reply, TS_VFY_REQ, $query, undef) && die "wrong outcome\n";
	(get_error eq 'no cafile specified') || die "wrong error message\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: missing cafile");
diag( "failed: $@" ) unless($ok);

# check verify missing type
$query = generate_ts_query($data);
$reply = generate_ts_reply($query);
$ok = eval {
	verify($reply, undef, $query, 't/cacert.pem') && die "wrong outcome\n";
	(get_error eq 'no data type specified') || die "wrong error message\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: missing type");
diag( "failed: $@" ) unless($ok);

# check verify wrong type
$query = generate_ts_query($data);
$reply = generate_ts_reply($query);
$ok = eval {
 	verify($reply, "WRONG", $query, 't/cacert.pem') && die "wrong outcome\n";
	(get_error eq 'tsa_verify: failed to create verify ctx') || die "wrong error message\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: wrong type");
diag( "failed: $@" ) unless($ok);

# check verify negative type
$query = generate_ts_query($data);
$reply = generate_ts_reply($query);
$ok = eval {
	verify($reply, -1, $query, 't/cacert.pem') && die "wrong outcome\n";
	(get_error eq 'tsa_verify: failed to create verify ctx') || die "wrong error message\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: negative type");
diag( "failed: $@" ) unless($ok);

# check verify no parms
$ok = eval {
	eval { verify(); 1 } && die "wrong outcome\n";
	chomp $@;
	($@ =~ /^Usage: Crypt::OpenSSL::TS::verify/) || die "wrong exception\n"; 
	1;
};
chomp $@;
ok( $ok, "verify: no parms");
diag( "failed: $@" ) unless($ok);

eval{ drop_ts_dir };
$@ && BAIL_OUT("***error dropping test env: $@");

done_testing();
