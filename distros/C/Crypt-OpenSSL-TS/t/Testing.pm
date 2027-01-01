package Testing;

use strict;
use vars qw($VERSION @ISA @EXPORT @EXPORT_OK $AUTOLOAD);
require Exporter;
require DynaLoader;
#use AutoLoader;

use Carp;
use IPC::Run3;
use Path::Tiny;
use Data::Dumper;
use File::Temp qw( tempfile );

@ISA = qw(Exporter DynaLoader);
@EXPORT_OK = ( qw{
	$NULLDEV
	&create_ts_dir
	&drop_ts_dir
	&create_ts_ca
	&generate_ts_query
	&generate_ts_reply
	&check_ts_query_info
	&check_ts_reply_info
	&check_ts_reply_certs
	&check_ts_serial_file
} );

my $DEBUG = 1;
our $NULLDEV = ($^O eq 'MSWin32') ? 'NUL' : '/dev/null';

sub create_ts_dir {
	my ($t, $w, $fh);

	# create dir
	($t = path('.')->child('t')) || die "***error: testing dir not found\n";
	($w = $t->child('testing')->mkdir) || die "***error: cannot create dir: $!\n";

	# create 'testing.cnf' file
	open $fh, '>', $w->child('testing.cnf');
	print $fh <<'CNF';
[ ca ]
default_ca	= TSA_CA

[ TSA_CA ]
dir = t/testing
new_certs_dir = $dir
database = $dir/index.txt
serial = $dir/serial
policy = tsa_ca_policy
default_days = 1

[ tsa_ca_policy ]
countryName = match
stateOrProvinceName = match
organizationName = match
organizationalUnitName = optional
commonName = supplied
emailAddress = optional

[ v3_intermediate_ca ]
basicConstraints = critical, CA:true
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
    
[ v3_timestamping ]
basicConstraints = critical, CA:false
keyUsage = critical, nonRepudiation
extendedKeyUsage = critical, timeStamping

[ tsa ]
default_tsa = testing_tsa

[ testing_tsa ]
crypto_device = builtin
dir = t/testing
serial = $dir/tsaserial
signer_digest = sha256
default_policy = 1.2.3.4.1
other_policies	= 1.2.3.4.5.6, 1.2.3.4.5.7
digests = sha1, sha256, sha384, sha512
accuracy = secs:1, millisecs:500, microsecs:100
clock_precision_digits = 0
ordering = yes
tsa_name = yes
ess_cert_id_chain = no
ess_cert_id_alg = sha1
CNF
	close $fh;
}

sub create_ts_ca {
	my ($c, $i, $o, $e, $s);
	my ($fh, $fj);
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";

	# creating 'serial' file
	open $fh, '>', $w->child('serial');
	print $fh '00';
	close $fh;

	# creating 'tsaserial' file
	open $fh, '>', $w->child('tsaserial');
	print $fh '00';
	close $fh;

	# creating 'index.txt' file
	open $fh, '>', $w->child('index.txt');
	close $fh;

	# creating RootCA files
	$c = [ 
		qw{
			openssl req -x509 -days 1 -nodes -sha256 -newkey rsa:2048 
		},
		'-config', $w->child('testing.cnf')->canonpath,
	  	'-keyout', $w->child('cakey.pem')->canonpath,
		'-out', $w->child('cacert.pem')->canonpath,
		'-subj', '/C=IT/ST=RM/O=Nowhere Inc./OU=testing dept./CN=Root CA',
		'-addext', 'basicConstraints=critical, CA:true',
		'-addext', 'keyUsage=critical, keyCertSign, cRLSign',
		'-addext', 'subjectKeyIdentifier=hash',	
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: RootCA creation failed w errcode $s\n";

	# creating IntermediateCA files
	$c = [
		qw{ openssl genrsa },
		'-out', $w->child('int_key.pem')->canonpath,
		2048
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: IntermediateCA key creation failed w errcode $s\n";

	$c = [
		qw{ openssl req -new -sha256 },
		'-key', $w->child('int_key.pem')->canonpath,
		'-out', $w->child('int_csr.pem')->canonpath,
		'-subj', '/C=IT/ST=RM/O=Nowhere Inc./OU=testing dept./CN=Timestamping CA',
		'-config', $w->child('testing.cnf'),
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: IntermediateCA CSR creation failed w errcode $s\n";

	$c = [
		qw{ 
			openssl ca -batch -notext -md sha256
			-extensions v3_intermediate_ca
		},
		'-keyfile', $w->child('cakey.pem')->canonpath,
		'-cert', $w->child('cacert.pem')->canonpath,
		'-in', $w->child('int_csr.pem')->canonpath,
		'-out', $w->child('int_cert.pem')->canonpath,
		'-config', $w->child('testing.cnf')->canonpath,
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: IntermediateCA cert signing failed w errcode $s\n";

	# creating TSASigning files
	$c = [
		qw{ openssl genrsa },
		'-out', $w->child('sig_key.pem')->canonpath,
		2048
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: TSASigning key creation failed w errcode $s\n";

	$c = [
		qw{ openssl rsa -aes128 },
		'-in', $w->child('sig_key.pem')->canonpath,
	    '-passout', 'pass:password',
		'-out', $w->child('sig_key_enc.pem')->canonpath,
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: TSASigning encrypted key creation failed w errcode $s\n";

	$c = [
		qw{ openssl req -new -sha256 },
		'-key', $w->child('sig_key.pem')->canonpath,
		'-out', $w->child('sig_csr.pem')->canonpath,
		'-subj', '/C=IT/ST=RM/O=Nowhere Inc./OU=testing dept./CN=TSA Signing',
		'-config', $w->child('testing.cnf')->canonpath,
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: TSASigning CSR creation failed w errcode $s\n";

	$c = [
		qw{ 
			openssl ca -batch -notext -md sha256
			-extensions v3_timestamping
		},
		'-keyfile', $w->child('int_key.pem')->canonpath,
		'-cert', $w->child('int_cert.pem')->canonpath,
		'-in', $w->child('sig_csr.pem')->canonpath,
		'-out', $w->child('sig_cert.pem')->canonpath,
		'-config', $w->child('testing.cnf')->canonpath,
	];
	run3($c, \$i, \$o, \$e);
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: TSASigning cert signing failed w errcode $s\n";

	# generating cert chains
	open($fh, '>', $w->child('chain.pem')->canonpath) || die "***error: cannot create 'chain.pem' file: $!\n";
	open($fj, '<', $w->child('int_cert.pem')->canonpath) || die	"cannot open 'int_cert.pem' file: $!\n";
	print $fh $_ while <$fj>;
	close $fj;
	open($fj, '<', $w->child('cacert.pem')->canonpath) || die	"cannot open 'cacert.pem' file: $!\n";
	print $fh $_ while <$fj>;
	close $fj;
	close $fh;
	
	open($fh, '>', $w->child('untrusted.pem')->canonpath) || die "***error: cannot create 'untrusted.pem' file: $!\n";
	open($fj, '<', $w->child('sig_cert.pem')->canonpath) || die	"cannot open 'sig_cert.pem' file: $!\n";
	print $fh $_ while <$fj>;
	close $fj;
	open($fj, '<', $w->child('int_cert.pem')->canonpath) || die	"cannot open 'int_cert.pem' file: $!\n";
	print $fh $_ while <$fj>;
	close $fj;
	close $fh;
}

sub drop_ts_dir {
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";

	# remove testing dir
	$w->remove_tree({ safe => 0 }) || die "***error: cannot remove dir: $!\n";
}

sub generate_ts_query {
	my ($data, $nonce, $certs, $policy, $md) = @_;
	my ($o, $e , $s, $c);
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";
	$data = 'The quick brown fox jumps over the lazy dog 1234567890' unless ($data);

	#$c = [ qw{ openssl ts -query -data - } ];
	$c = [ 
		qw{ openssl ts -query },
		'-config', $w->child('testing.cnf')->canonpath,
   	];
	push @{$c}, ($md) ? '-' . $md : '-sha256';
	push @{$c}, '-no_nonce' if ($nonce);
	push @{$c}, '-cert' if ($certs);
	push @{$c}, ('-tspolicy', $policy) if ($policy);
	run3($c, \$data, \$o, \$e, { binmode_stdin => 1, binmode_stdout => 1 });
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: generate_ts_query: failed w errcode $s\n";

	return $o;
}

sub generate_ts_reply {
	my ($query) = @_;
	my ($o, $e , $s, $c, $fh, $fn);
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";

	$c = [ qw{ openssl ts -reply } ];
	if ($^O eq 'MSWin32') {
		($fh, $fn) = tempfile;
		binmode $fh;
		print $fh $query;
		close $fh;
		push @{$c}, ( '-queryfile', $fn );
	} else {
		push @{$c}, ( '-queryfile', '/dev/stdin' );
	}
	push @{$c}, (
		'-signer', $w->child('sig_cert.pem')->canonpath,
		'-inkey', $w->child('sig_key.pem')->canonpath,
		'-chain', $w->child('chain.pem')->canonpath,
		'-config', $w->child('testing.cnf')->canonpath,
	);
	
	run3($c, \$query, \$o, \$e, { binmode_stdin => 1, binmode_stdout => 1 });
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	$s = $? >> 8;
	unlink $fn if ($^O eq 'MSWin32');
	$s && die "***error: generate_ts_reply: failed w errcode $s\n";
	
	return $o;
}

sub check_ts_query_info {
	my ($query) = @_;
	my ($o, $e, $s, $r);
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";

	run3([
		qw{ openssl ts -query -in - -text },
		'-config', $w->child('testing.cnf')->canonpath,
	], \$query, \$o, \$e, { binmode_stdin => 1 });
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	($s = $? >> 8) && die "***error: check_ts_query_info: failed w errcode $s\n";

	$r = {};
	if (defined $o) {
		open(my $vh, '<', \$o);
		while(<$vh>) {
			print "DEBUG: $_" if ($DEBUG > 1);
			($r->{version}) = ($_ =~ /^version:\s+(\d+)\s*$/i) if ($_ =~ /^version:/i);
			($r->{algo}) = ($_ =~ /^hash algorithm:\s+(.+)\s*$/i) if ($_ =~ /^hash algorithm:/i);
			($r->{policy}) = ($_ =~ /^policy oid:\s+(.+)\s*$/i) if ($_ =~ /^policy oid:/i);
			($r->{nonce}) = ($_ =~ /^nonce:\s+(.+)\s*$/i) if ($_ =~ /^nonce:/i);
			($r->{cert}) = ($_ =~ /^certificate required:\s+(.+)\s*$/i) if ($_ =~ /^certificate required:/i);
		}
		close $vh;
	}
	print STDERR "***debug: query\n" . Dumper $r if ($DEBUG > 2);
	return $r;
}

sub check_ts_reply_info {
	my ($reply) = @_;
	my ($o, $e, $s, $r, $c, $fh, $fn);
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";

	$c = [ qw{ openssl ts -reply -text } ];
	if ($^O eq 'MSWin32') {
		($fh, $fn) = tempfile;
		binmode $fh;
		print $fh $reply;
		close $fh;
		push @{$c}, ( '-in', $fn );
	} else {
		push @{$c}, ( '-in', '/dev/stdin' );
	}
	push @{$c}, ( '-config', $w->child('testing.cnf')->canonpath );

	run3($c, \$reply, \$o, \$e, { binmode_stdin => 1 });
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	$s = $? >> 8;
	unlink $fn if ($^O eq 'MSWin32');
	$s && die "***error: check_ts_reply_info: failed w errcode $s\n";

	$r = {};
	if (defined $o) {
		open(my $vh, '<', \$o);
		while(<$vh>) {
			print "DEBUG: $_" if ($DEBUG > 1);
			($r->{status}) = ($_ =~ /^status:\s+(.+)\s*$/i) if ($_ =~ /^status:/i);
			($r->{status_descr}) = ($_ =~ /^status description:\s+(.+)\s*$/i) if ($_ =~ /^status description:/i);
			($r->{failure_info}) = ($_ =~ /^failure info:\s+(.+)\s*$/i) if ($_ =~ /^failure info:/i);
			($r->{policy_oid}) = ($_ =~ /^policy oid:\s+(.+)\s*$/i) if ($_ =~ /^policy oid:/i);
			($r->{hash_algo}) = ($_ =~ /^hash algorithm:\s+(.+)\s*$/i) if ($_ =~ /^hash algorithm:/i);
		}
		close $vh;
	}
	print STDERR "***debug: reply\n" . Dumper $r if ($DEBUG > 2);
	return $r;
}

sub check_ts_reply_certs {
	my ($reply) = @_;
	my ($i, $o, $e, $s, $r, $c, $fh, $fn);
	(my $w = path('.')->child('t')->child('testing')) || die "***error: testing dir not found\n";


	$c = [ qw{ openssl ts -reply -token_out -out - } ];
	if ($^O eq 'MSWin32') {
		($fh, $fn) = tempfile;
		binmode $fh;
		print $fh $reply;
		close $fh;
		push @{$c}, ( '-in', $fn );
	} else {
		push @{$c}, ( '-in', '/dev/stdin' );
	}
	push @{$c}, ( '-config', $w->child('testing.cnf')->canonpath );

	run3($c, \$reply, \$i, \$e, { binmode_stdin => 1, binmode_stdout => 1 });
	print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
	$s = $? >> 8;
	unlink $fn if ($^O eq 'MSWin32');
	$s && die "***error: check_ts_reply_certs: failed w errcode $s\n";
	
	if (defined $i) {
		run3([qw{ openssl pkcs7 -inform der -print_certs }], \$i, \$o, \$e, { binmode_stdin => 1 });
		print STDERR "***ERROR: $e\n" if ($DEBUG && $?);
		($s = $? >> 8) && die "***error: check_ts_reply_certs: failed w errcode $s\n";
	}

	$r = [];
	if (defined $o) {
		open(my $vh, '<', \$o);
		while(<$vh>) {
			print "DEBUG: $_" if ($DEBUG > 1);
			next unless ((my $subj) = ($_ =~ /^subject=(.+)/));
			$subj =~ s/\s+=\s+/=/g;
			$subj =~ s/,\s+/\//g;
			push @{$r}, '/' . $subj;
		}
		close $vh;
	}
	print STDERR "***debug: certs\n" . Dumper $r if ($DEBUG > 2);
	return $r;
}

sub check_ts_serial_file {
	my ($serial_file, $exp_val) = @_;
	my $s;

	open(my $fh, '<', $serial_file) || return 0;
	$s .= $_ while(<$fh>);
	close $fh;

	return 1 if (!defined($exp_val) && ($s eq ''));
	return ($exp_val == $s + 0);
}

1;
