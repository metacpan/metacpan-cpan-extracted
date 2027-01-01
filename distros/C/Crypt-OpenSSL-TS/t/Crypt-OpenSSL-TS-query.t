use Test::More;
use Digest::SHA qw ( sha256 sha512 );

use Path::Tiny;
use lib path('.')->child('t')->canonpath;
use Testing qw{ 
	create_ts_dir drop_ts_dir
	generate_ts_query 
	check_ts_query_info 
	$NULLDEV
};

BEGIN {
	use_ok( 'Crypt::OpenSSL::TS', qw( query get_error :const ) ) || 
		BAIL_OUT("failed to load module");
};

my ($ok, $err);
my $data = "the quick brown fox jumps over the lazy dog 1234567890\n";
my $digest = sha256 $data;

# verify testing requirements
ok( my $ssl = (system('openssl version >' . $NULLDEV . ' 2>&1') == 0), "system env" );  
BAIL_OUT("OpenSSL executable not found or not accessible") unless ($ssl);

# create test env
eval{ create_ts_dir };
$@ && BAIL_OUT("***error creating test env: $@");
my $tpath = path('.')->child('t')->child('testing');

# check module constants
$ok = eval {
	for ( qw( TS_NONONCE TS_NONCE TS_NOCERTS TS_CERTS ) ) {
		__PACKAGE__->can($_) || die "constant $_ is missing\n";
	}
	1;
};
chomp $@;
ok( $ok, "module constants");
diag( "failed: $@" ) unless($ok);

# check query: default parms
$ok = eval {
	(my $query = query($digest)) || die 'error: ' . get_error . "\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "wrong query content\n";
	1;
};
chomp $@;
ok( $ok, "query: default parms");
diag( "failed: $@" ) unless($ok);

# check query: all undef parms
$ok = eval {
	(my $query = query($digest, undef, undef, undef)) || die 'error: ' . get_error . "\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "wrong query content\n";
	1;
};
chomp $@;
ok( $ok, "query: all undef parms");
diag( "failed: $@" ) unless($ok);

# check query: policy parm
$ok = eval {
	(my $query = query($digest, undef, undef, '1.2.3.4.5')) || die 'error: ' . get_error . "\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq '1.2.3.4.5') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "wrong query content\n";
	1;
};
chomp $@;
ok( $ok, "query: policy parm");
diag( "failed: $@" ) unless($ok);

# check query: nonce parm 
$ok = eval {
	(my $query = query($digest, TS_NONCE)) || die 'error: ' . get_error . "\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "on: wrong query content\n";
	($query = query($digest, TS_NONONCE)) || die "on, result\n";
	$dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} eq 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "off: wrong query content\n";
	1;
};
chomp $@;
ok( $ok, "query: nonce parm");
diag( "failed: $@" ) unless($ok);

# check query: cert parm
$ok = eval {
	(my $query = query($digest, undef, TS_CERTS)) || die 'error: ' . get_error . "\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "on: wrong query content\n";
	($query = query($digest, undef, TS_NOCERTS)) || die "on, result\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha256') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'no')) || 
   		die "off: wrong query content\n";
	1;
};
chomp $@;
ok( $ok, "query: cert parm");
diag( "failed: $@" ) unless($ok);

# check query: alg parm
$ok = eval {
	(my $query = query(sha512($data), undef, undef, undef, 'sha512')) || die 'error: ' . get_error . "\n";
	my $dump = check_ts_query_info($query);
	(scalar %{$dump} > 0) || die "dump failed\n";
	(($dump->{version} == 1) && ($dump->{algo} eq 'sha512') && ($dump->{policy} eq 'unspecified') && ($dump->{nonce} ne 'unspecified') && ($dump->{cert} eq 'yes')) || 
   		die "wrong query content\n";
	1;
};
chomp $@;
ok( $ok, "query: alg parm");
diag( "failed: $@" ) unless($ok);

# check query: wrong alg parm
$ok = eval {
	(!defined(query($digest, undef, undef, undef, 'sha512')) && (get_error eq 'invalid hash length')) || die "wrong hash detection\n";
	1;
};
chomp $@;
ok( $ok, "query: wrong alg parm");
diag( "failed: $@" ) unless($ok);

eval{ drop_ts_dir };
$@ && BAIL_OUT("***error dropping test env: $@");

done_testing();
