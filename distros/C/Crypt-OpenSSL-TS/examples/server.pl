#!/usr/bin/perl -w
#
# Example program, part of the Crypt::OpenSSL::TS module distribution
#
# Crypt::OpenSSL::TS is free software; you may redistribute it and/or
# modify it under the terms of GNU GPLv3 (or later version) or Artistic
# License.
#
# The full text of the license can be found in the LICENSE file included
# with this module.
#
# Copyright (C) 2026 R.Scussat <rscussat@dsplabs.net>
##############################################################################
#
# This example is a simple yet functional TSA server service. It is designed
# to be run as a CGI script within an Apache2 environment. In short, the
# service listens for timestamp requests (TS queries) arriving via
# HTTP/HTTPS and provides the corresponding response (in accordance with the
# RFC 3161 standard); it also includes a basic logging system that saves
# occurring events into a local file.
#
# WARNING
#
# This example is not suitable for use as an actual TSA server in a
# production environment, as it lacks mechanisms for privilege separation
# and measures to protect the private key.
#
# NOTES
#
# In order to make this example to work, you need some files placed in the
# reserved dir 'tsadir/', created under the CGI scripts path (not very
# secure, but it is just an example program):
#
#	sig_cert.pem	this is the signer cert used to sign the received query
#	sig_key.pem		this is the private key of the signer cert above; it is
#					password encrypted (with the password you can see in the
#					$pass var in the script)
#	chain.pem		this file is the certificate chain bundle for the signer
#					cert; it contains all certs from the signing cert issuer
#					up to the root CA (see below).
#	tsaserial		the serial file, initially an empty file 
#	log 			the log	file, initially an empty file
#
# please make these file accessible from the CGI program, assigning proper
# permissions and owner; remember that the serial and log files need write
# access by the user running the webserver.
#
# CERTS CHAIN
#
# For this example we kept the certificates chain simple but significative:
#
# 	RootCA -> IntermediateCA -> SigningCert
#
# where SigningCert is the cert in 'sig_cert.pem' file above, and the
# 'chain.pem' file contains IntermediateCA and RootCA.
# The IntermediateCA is not strictly necessary, but it's presence allows to
# separate the RootCA from timestamping stuff; this way, the TSA has its own
# CA.
# When generating signing cert, please remember to set the attributes:
#
# 	basicConstraints = critical, CA:false
#	keyUsage = critical, nonRepudiation
#	extendedKeyUsage = critical, timeStamping
#
# or the signing cert will be unable to sign the timestamping query.
# 
# Please look at the file README.TSA for some helpful tips on how to use
# OpenSSL to generate the required certificates chain for this example. 
##

use Crypt::OpenSSL::TS qw( reply reply_status get_error :const );
use CGI;
use Convert::ASN1;

# ouch! double ouch! 
# please find a better psw and a more secure way to store it
$pass = "password";	
$tsadir = "./tsadir";
$serial = "$tsadir/tsaserial";
$tsa_key = "$tsadir/sig_key.pem";
$tsa_cert = "$tsadir/sig_cert.pem";
$chain = "$tsadir/chain.pem";
$log = "$tsadir/log";

sub logger { open($fh, ">>", $log) && print $fh shift }

$cgi = CGI->new();
$content_type = $cgi->content_type() || '';
if ($content_type !~ /^application\/timestamp-query$/i) {
	print $cgi->header(
		-status => '415 Unsupported Media Type',
		-type => 'text/plain'
	);
	print "Unsupported Content-Type\n";
	exit 0;
}
logger "request received from: " . $cgi->remote_addr . "\n";

# reply to the query
$reply = eval {	reply($cgi->param('POSTDATA'), $serial, $pass, $tsa_key,
		$tsa_cert, $chain) };

# error handling
if ($@) {
	logger "exception: $@";
} elsif ($reply) {
	$status = reply_status($reply);
	logger (($status->{status_code} eq TS_STATUS_REJECTION) ? 
		"rejected: " . join(', ', @{$status->{status_descr}}) . ".\n" :
		"granted\n"
	);
} else {
	logger "error: " . get_error . "\n";
}

# no request received or reply method failed/croaked;
# mock a reject instead of replying with a lousy HTTP errorcode
unless ($reply) {
	$asn1 = Convert::ASN1->new();
	$asn1->prepare(q{
		TimeStampResp ::= SEQUENCE {
			status SEQUENCE {
				status_code INTEGER,
				status_descr SEQUENCE OF UTF8String OPTIONAL,
				failure_info BIT STRING OPTIONAL
			}
		}
	}) || die "ASN.1 schema error\n";
	$data = {
		status => {
			status_code		=> TS_STATUS_REJECTION,
			status_descr	=> [ "something bad happened, call marines" ],
			failure_info	=> pack('B*', '0' x 25 . '1'),
		},
	};
	$reply = $asn1->encode($data) || die "DER encoding failed\n";
	logger "rejected (mocked): " . 
		join(', ', @{$data->{status}->{status_descr}}) . "\n";
}

print $cgi->header(
	 -status => '200 OK',
	 -type => 'application/timestamp-reply'
);
print $reply;

exit 0;
