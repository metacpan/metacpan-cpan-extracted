#!/usr/bin/perl -w
#
# Example program, part of the Crypt::OpenSSL::TS module distribution
#
# Crypt::OpenSSL::TS is free software; you may redistribute it and/or modify
# it under the terms of GNU GPLv3 (or later version) or Artistic License.
#
# The full text of the license can be found in the LICENSE file included with
# this module.
#
# Copyright (C) 2026 R.Scussat <rscussat@dsplabs.net>
##############################################################################
#
# This example is a working TSA client that sends a TS request to a TSA server
# via HTTP/HTTPS, receives the reponse, validates it against the TSA CA cert 
# and saves the reply to a file.
#
# NOTES: 
#
# for this example we are using FreeTSA as a Timestamping Authority, so their 
# CA cert is needed for the verification of the reply; it may be downloaded
# from: https://freetsa.org/files/cacert.pem 
# For your applications, please consider using your preferred TSA instead.
##

use Crypt::OpenSSL::TS qw( query reply_status verify get_error :const );
use Digest::SHA qw ( sha256 );
use LWP::UserAgent;

$url = "https://freetsa.org/tsr";
$cacert_file = "cacert.pem";
$tsr_file = "tsa.tsr";

# provide some data to timestamp
$data = "The quick brown fox jumps over the lazy dog 0123456789";

# build a query
$query = query(sha256 $data);

# send the query and wait for reply, with timeout
$ua = LWP::UserAgent->new(timeout => 10);
$res = $ua->post(
	 $url,
	 'Content-Type'	=> 'application/timestamp-query',
	 'Content' 		=> $query,
);
die "transaction failed: " . $res->status_line . "\n" unless $res->is_success;
$reply = $res->content;
print "transaction successfull.\n";

# verify & save reply
$status = reply_status($reply);
print "status: " . (($status) ? $status->{status} : 'FAILED: ' . get_error) . "\n";
if ($status->{status_code} == TS_STATUS_GRANTED) {
	# verify reply against TSA cacart
	$res = verify($reply, TS_VFY_QUERY, $query, $cacert_file);
	print "verify: " . (($res) ? "SUCCESS" : "FAIL") . "\n";
	# save tsr to file
	if ($res && open $fh, '>', $tsr_file) {
		print $fh $reply;
    	print "saved the timestamp in the '$tsr_file' file.\n";
	}
}

exit 0;
