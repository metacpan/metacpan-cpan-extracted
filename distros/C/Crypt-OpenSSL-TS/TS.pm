package Crypt::OpenSSL::TS;

use strict;
use Carp;

use vars qw($VERSION @ISA @EXPORT @EXPORT_OK $AUTOLOAD);

require Exporter;
require DynaLoader;
use AutoLoader;

use constant {
	# query flags
	TS_NONONCE	=> 0,
	TS_NONCE	=> 1,
	TS_NOCERTS	=> 0,
	TS_CERTS	=> 1,

	# verify flags
	TS_VFY_DIGEST	=> 0,
	TS_VFY_QUERY	=> 1,

	# reply status codes
	TS_STATUS_GRANTED					=> 0,
	TS_STATUS_GRANTED_WITH_MODS			=> 1,
	TS_STATUS_REJECTION					=> 2,
	TS_STATUS_WAITING					=> 3,
	TS_STATUS_REVOCATION_WARNING		=> 4,
	TS_STATUS_REVOCATION_NOTIFICATION	=> 5,

	# openssl config defaults
	OPENSSL_CONFIG_DEFAULTS	=> {	
		signer_digest 			=> "sha256",
		default_policy			=> "1.2.3.4.1",
		other_policies			=> "1.2.3.4.5.6, 1.2.3.4.5.7",
		digests					=> "sha1, sha256, sha384, sha512",
		accuracy				=> "secs:1, millisecs:500, microsecs:100",
		clock_precision_digits	=> 0,
		ordering				=> "yes",
		tsa_name				=> "yes",
		ess_cert_id_chain		=> "no",
		ess_cert_id_alg			=> "sha1",
	},
};

@ISA = qw(Exporter DynaLoader);

our @CONSTANTS = qw( 
	TS_NONONCE 
	TS_NONCE 
	TS_NOCERTS 
	TS_CERTS 
	TS_VFY_DIGEST 
	TS_VFY_QUERY
	TS_STATUS_GRANTED 
	TS_STATUS_GRANTED_WITH_MODS
	TS_STATUS_REJECTION
	TS_STATUS_WAITING
	TS_STATUS_REVOCATION_WARNING
	TS_STATUS_REVOCATION_NOTIFICATION
);

@EXPORT_OK = ( qw{
	&query
	&reply
	&verify
	&get_error
	&openssl_get_errors
	&reply_status
	&config_reset
	&config_get
	&config_set
}, @CONSTANTS );

our %EXPORT_TAGS = (
	const => \@CONSTANTS,
);

our $VERSION = '0.05';
our $openssl_config;

sub config_reset {
	$openssl_config = {};
	$openssl_config->{$_} = OPENSSL_CONFIG_DEFAULTS->{$_} 
		for (keys %{+OPENSSL_CONFIG_DEFAULTS});
}

sub config_get {
	my ($name) = @_;
	my $copy = {};

	return $openssl_config unless ($name);
	return $openssl_config->{$name};
}

sub config_set {
	my ($name, $value) = @_;

	return 0 unless (defined $value);
	return 0 unless (exists $openssl_config->{$name});
	$openssl_config->{$name} = $value;
	return 1;
}

config_reset();
bootstrap Crypt::OpenSSL::TS $VERSION;

1;
__END__

=head1 NAME

Crypt::OpenSSL::TS - an XS wrapper for TS (Time Stamping - RFC-3161)
functions of the OpenSSL library.

=head1 SYNOPSIS

 use Crypt::OpenSSL::TS
     qw( query reply verify get_error openssl_errors :const );
 use Digest::SHA qw(sha256 );
 
 # building a query
 $digest = sha256("the quick brown fox jumps over the lazy dog 1234567890"); 
 $query = query($digest, TS_NONONCE, TS_CERTS);
 
 # reply to a query
 $pass = "private_key_password";
 $reply = reply($query, "serial.txt", $pass, "private/sigkey.pem",
     "sigcert.pem", "chain.pem");
 unless ($reply) {
     print "openssl errors: " . openssl_errors . "\n";
     print "error: " . get_error . "\n";
 }
 
 # verifying a TSA reply
 $res = verify($reply, TS_VFY_QUERY, $query, "cacert.pem");
 print "verify: ' . (($res) ? "SUCCESS" : "FAILURE") . "\n"; 
 
 # see B<EXAMPLES> for some more complete examples

=head1 DESCRIPTION

A time-stamping authority is a trusted third party which allows its clients
to prove that specific data existed at a particular point in time. Clients
send time-stamping query requests to the time-stamping server, which reply
with the timestamp token. The related protocol is described in the RFC 3161. 

OpenSSL includes specific functions for this purposes, and this module
provides a simple interface that allows Perl programs to utilize them; it is
therefore quite easy to create TSA client or server applications, while
benefiting from the full speed and reliability of the OpenSSL library. Not
all operational modes of the original functions are available with this
module, which helps keeping things simpler.

This module doesn't contain specific functions to send or receive over the
network; this task may be done using any HTTP/HTTPS library (i.e.LWP) or a
TCP socket (for TSA providers supporting this method). See the B<EXAMPLES>
for some useful tips on using the module with the HTTP/HTTPS protocol.

This module requires the OpenSSL library is installed on the system.

=head2 EXPORT

None by default.

=head1 Static Methods

=over 2

=item B<query>

	$query = query( $digest, $nonce, $certs, $policy, $alg );

This method creates a new query request for the TSA; it returns a binary
block of data (DER-encoded ASN.1) and croaks if any serious error occurs.

The B<$digest> parm contains the binary digest of the data calculated with
the algorithm optionally specified by B<alg> parm, or SHA256 by default.
This parameter is mandatory.

The B<$nonce> parm is a flag (TS_NONCE=1|TS_NONONCE=0) used to include a
NONCE (a sort of salt) in the query; if this numeric value is > 0 then a
64-bit long pseudo-random data block (auto generated from OpenSSL RNG) will
be included in the query; it is recommended to use a nonce to protect
against replay attacks, nevertheless TSAs may do not comply. This parm is
optional, and the default setting is enabled (TS_NONCE).

The B<$certs> parm is a flag (TS_CERTS=1|TS_NOCERTS=0) used for asking the
TSA to include its signing certificate chain in the reply; it is not
guaranteed the TSA will comply, but if available it will make the
verification of the reply a lot easier. This parm is optional, and the
default setting is enabled (TS_CERTS).

The B<$policy> parm defines the policy that the TSA should use for creating
the timestamp token; it may be B<undef> or a string using the dotted OID
notation.  Acceptable policies depend on the specific TSA; if the specified
policy is found to be unacceptable, or simply unspecified, it will be
replaced by the TSA's default policy. This parm is optional, and the default
setting is undefined (usually the best choice).
 
The B<$alg> parm set the hashing algorithm; the allowed values are all those
supported by OpenSSL (the complete list may be retrieved by command:
'openssl dgst -list'); nevertheless the choosen algorithm must be allowed by
the TSA admins; generally one of 'sha256', 'sha384' or 'sha512' is a good
choice. In any case the B<$digest> parm content have to match with this
algorithm, or the module will croak an exception. This parm is optional, and
the default setting is 'sha256'.

=item B<reply>

	$reply = reply( $query, $serial, $pass, $inkey, $signer, $chain, $policy );

This method generate a reply to a TS query; it returns a binary block of
data (DER-encoded ASN.1) and croaks if any serious error occurs. Please see
B<Helper methods> section for some interesting details about how to retrieve
the reply status info from the value returned by this method.

The B<$query> parm is the binary query from TSA client (DER-encoded ASN.1).
This parameter is mandatory.

The B<$serial> parameter contains the path to a local file where the serial
number is stored; this file is used to keep track of the last serial number
employed to generate responses. The module implements a locking mechanism to
prevent concurrent calls to this method from conflicting when attempting to
modify the file simultaneously, making the function safe for multi-process
applications. The file must already exist (it will not be created if it is
missing); it may be empty initially and must persist across multiple uses of
the module. This parameter is mandatory.

The B<$pass> parm is a string containing the password needed to access the
private key used for TSA signing. This parameter is mandatory, 'undef' is
forbidden; if no password is needed to access the private key then set it to
an empty string (DANGEROUS!).

The B<$inkey> parm contains the pathname of the local file containing the
private key used to sign the query (PEM format). Usually the B<$pass> parm
contains the password needed to decrypt this file. This parameter is
mandatory.

The B<$signer> parm contains the pathname of the local file containing the
TSA signing cert (PEM format) and matching the private key specified by the
B<$inkey> parm. This parameter is mandatory.

The B<$chain> parm contains the pathname of the local file containing a
chain of certs, from the signer cert issuer upwards, and including at least
the root CA cert. This parameter is mandatory.

The B<$policy> parm defines the policy that the TSA should will apply when
creating a reply if the query does not contain such a specification. This
parm is optional, and the default setting is "1.2.3.4.1". 

See the section B<OpenSSL CONF> to deal with some config values that have
an important role for this method.

=item B<verify>
 
	$res = verify( $reply, $type, $data, $cafile, $untrusted );

This method verify accepts a TS reply and checks if it's valid and if it
matches against the CA certificate of the TSA; it returns 1 on success or 0
on failure and croaks if any serious error occurs.

The B<$reply> parm is the binary reply from TSA (DER-encoded ASN.1). This
parameter is mandatory.

The B<$type> parm allow to specify the type of input passed by B<$data>
parm; not all the verify modes of OpenSSL are available using this method,
just the most useful ones: TS_VFY_DIGEST=0 or TS_VFY_QUERY=1. This
parameter is mandatory.

The B<$data> parm contains the data for the verification: if B<$type> was
TS_VFY_DIGEST, this is the binary digest of the original data (same of the
B<digest> parm of the B<query> method); if B<$type> was TS_VFY_QUERY,
this is the binary query as returned from the B<query> method. This
parameter is mandatory.

The B<$cafile> parm contains the pathname of local file of the TSA CA
certificate (PEM format); it can usually be obtained from TSA provider (look
into their support, download or support pages). This parameter is mandatory.

The B<$untrusted> parm is the pathname of other TSA signing related certs
(aka signing certs chain) and should include all certs from signing cert up,
but the root CA cert; the file is in PEM format and may contain several
certs at once.  This parm is optional, but it is required to successfull
verify replies to queries not having the B<$certs> parm enabled
(TS_NOCERTS) or if the TSA didn't comply with the query about that.

=back 

=head1 Helper methods

This module provides some useful helper methods:

=over

=item openssl_get_errors

	$errors = openssl_get_errors();

The OpenSSL library has long been known for its distinctive error messages,
and we see no reasons to break with that tradition. This method returns the
complete OpenSSL errors stack, in the form of a multi-line scalar string
that contains all the library errors occurred during the latest call of any
of the module methods B<query>, B<reply>, B<verify> and B<reply_status>. In
order to work properly, this method must be called immediately after the
call to the method for which error checking is intended, since all the the
methods above will clear the error stack upon entry; moreover this method
clears the errors too. Please note that this method may be useful to find
out the reasons of a failure, but if any error is returned, it does not
necessarily imply that the invoked method failed; this method should be used
exclusively to provide clarity in situations involving complex or ambiguous
error conditions.
If there are no errors this method returns 'undef'.

=item reply_status
 
	$reply_status = reply_status($reply);

This method was meant to briefly inspect a reply from a TSA (or also the
reply generated by the B<$reply> method); it's main purpose is to check if
the query request was granted or not. The result is an hashref containing
several infos about the reply status:

=over

=item status_code

is the status code of the provided reply, a scalar number:

	0	TS_STATUS_GRANTED
	1	TS_STATUS_GRANTED_WITH_MODS
	2	TS_STATUS_REJECTION
	3	TS_STATUS_WAITING
	4	TS_STATUS_REVOCATION_WARNING
	5	TS_STATUS_REVOCATION_NOTIFICATION

usually a status of TS_STATUS_GRANTED or TS_STATUS_GRANTED_WITH_MODS points
to a successfull reply. All the above constants are defined in the module
and can be imported (see B<CONSTANTS> section).

=item status

is the textual representation of the above status code (scalar string).

=item status_descr

it provides (possibly) some additional explanations about the status in case
of a failure, in the form of an arrayref of strings (scalar strings).

=item failure_bitmap

is the failures bitmap string (as defined in the RFC3161), in the form of an
hex value (scalar string).

=item failure_info

is the textual representation of the above bitmap string, in a comma
separated fashion string (scalar string).

=back

This support method is important because a successful outcome for the
B<reply> method does not necessarily mean that everything proceeded as
expected; the internal processing is quite complex, and many things could
easily go nuts. When a query request involves an operation that the TSA
cannot perform, the method returns a value that appears valid but actually
contains a "rejection" response (as defined by RFC3161). This rejection
response must be forwarded to the client that submitted the original request
to indicate that the operation cannot be fullfilled. From the TSA's
perspective, this can be considered a "normal" response; however, upon
analysis, it should be correctly logged as a refusal to provide service. 
To further complicate matters, a local server issue can also result in a
rejection, for instance if the file containing the TSA's serial numbers is
unavailable, unwritable, or affected by other similar problems. It is
therefore useful to have a quick method for checking whether a response
contains a rejection and for understanding the underlying reason; such
rejections should be logged appropriately so that any system issues can be
detected in a timely manner.

=back

=head1 CONSTANTS

All the constants seen in this manpage are defined in the module and can be
optionally imported using the tag ':const' in the use clause.

=head1 OpenSSL CONF

This module uses the functions available from OpenSSL library, and some of
them would require the system's OpenSSL config files to work properly. In
some uses cases this behavior may be considered a limitation, so we got rid
of the OpenSSL CONF mechanism and replaced it with a compatible one, provided
by this module.

Here are the CONF settings supported by this module:

 setting name           default value
 ===========================================================================
 signer_digest          "sha256"
 default_policy         "1.2.3.4.1"
 other_policies         "1.2.3.4.5.6, 1.2.3.4.5.7"
 digests                "sha1, sha256, sha384, sha512"
 accuracy               "secs:1, millisecs:500, microsecs:100"
 clock_precision_digits "0"
 ordering               "yes"
 tsa_name               "yes"
 ess_cert_id_chain      "no"
 ess_cert_id_alg        "sha1"

These settings use the same syntax and produce the same effect as those
found in the 'openssl.cnf' file. While the official OpenSSL documentation is
somewhat vague regarding some of them, further guidance can be gleaned from
the comments within the OpenSSL 'openssl.cnf' configuration file, which is
typically located in your system's configuration directory (usually
/etc/ssl/ on Linux systems). The default values indicated above
are taken from the OpenSSL distribution package.

To manipulate these settings this module provides specialized getter/setter
methods:

=over

=item config_reset

	config_reset();

This method resets the settings to their default values; it is
automatically invoked at module load.

=item config_get

	$value = config_get($name);

This method returns the setting B<$name> value, or undef if it doesn't
exist. If no B<$name> is specified, returns an hashref that contains all the
settings that can be manipulated directly.

=item config_set

	$res = config_set($name, value);

This method sets the setting B<$name> to B<$value>; it returns 1 on success
or 0 on failure. The value is not validated immediately; instead, validation
occurs when a method that uses this setting is called, which could lead to a
failure or even an exception.

=back

=head1 EXAMPLES

We provided some examples that use this module; for simplicity, the
corresponding source files can be found in the B<examples/> directory of
this package and are ready for use. Please refer to the usage notes
contained within the source files. Enjoy!

=head1 SUPPORT

To get some help or report bugs you may try to contact the author.

=head1 AUTHOR

Riccardo Scussat E<lt>rscussat@dsplabs.netE<gt>

=head1 LICENSE

Crypt::OpenSSL::TS is free software; you may redistribute it and/or modify
it under the terms of GNU GPLv3 (or later version) or Artistic License.

The full text of the license can be found in the LICENSE file included with
this module.

=head1 COPYRIGHT

Copyright 2026 R.Scussat.
=cut
