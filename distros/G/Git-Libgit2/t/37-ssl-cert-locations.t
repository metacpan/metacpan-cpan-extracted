#!/usr/bin/env perl
use Test2::V0;
use Path::Tiny;
use Git::Libgit2 qw(
  init_lib shutdown_lib check_rc
  GIT_OPT_SET_SSL_CERT_LOCATIONS
);
use Git::Libgit2::FFI ();

# Pin libgit2 away from the user's gitconfig — exact bug Git::Raw shipped.
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{GIT_CONFIG_SYSTEM} = '/dev/null';

is GIT_OPT_SET_SSL_CERT_LOCATIONS, 12, 'GIT_OPT_SET_SSL_CERT_LOCATIONS';

init_lib();

# A throwaway self-signed CA certificate, valid until 2126. Its private key was
# never kept.
my $tmp = Path::Tiny->tempdir;
my $ca  = $tmp->child('ca.pem');
$ca->spew_raw(<<'PEM');
-----BEGIN CERTIFICATE-----
MIIDHzCCAgegAwIBAgIUXov7OaODvfQkYj+hk9tPoGJ41QcwDQYJKoZIhvcNAQEL
BQAwHjEcMBoGA1UEAwwTR2l0LUxpYmdpdDIgdGVzdCBDQTAgFw0yNjEyMjIwNDUy
MzdaGA8yMTI2MTEyODA0NTIzN1owHjEcMBoGA1UEAwwTR2l0LUxpYmdpdDIgdGVz
dCBDQTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAKJZdauGHN6gMuBd
Xxo5axyUq4LEYhQ2wr48ZamBZNE2vU6H2akEynmndkzTcT87hzhPssjSKBbG8qTB
C9iwUMr/h6ztYMGLpYt489uQSxvSs0HehBEM9KlWEhTAwbleAzBluuEcd8L5xoOF
c8W3XuUpc4jiDxTCARtsvhwVEf8T87ESzG6h8p/oBK0EEdlsn6fasEiwBjSxXGAn
A+RM8VZsHga4+m0V4XTza7q7UJ4NjM48SA0AUsVUEPQlEsDHF/25MrbW/TIhw9Rz
gER2gANdYQQddOEwDFxp72fqbPQUBWJs/Xveodoj8Gf4h2q/kFZTBvYw4CTC4mgF
uXVtoksCAwEAAaNTMFEwHQYDVR0OBBYEFKbhsoqRuwZPzo/dPrk6Tap4JhiPMB8G
A1UdIwQYMBaAFKbhsoqRuwZPzo/dPrk6Tap4JhiPMA8GA1UdEwEB/wQFMAMBAf8w
DQYJKoZIhvcNAQELBQADggEBAEWYVcSHkwATCUIZb3l0NfhX9ZehCCrG1rAI+5nn
qrnBjycG1YvkgSfuDvzd+4YqMETF1T4nqvRvlQejDwzgYlVhnpx4MgGbs2BkSmfW
PK8l11w5U34FWsFtYbcCInICVGlMVOKdFnzdpGZXTDc1kUkqWhbChNw6xPM+dZHf
kMIQfP/bKGn/lCT/o8fur2qW/JEUN49pkLaYuUUitfZA74/otJxmiUYWOXIGVDkx
dOHVg2cY85pvY9ARv+qP1D5YBMSX8xrFCc4BQDHoLgKbPxKA0BeSZNIG63t8sElk
fHVd6T05ypG/P8mlcRikfOiQamRcHk8QEKLP8TcH1CcR7jE=
-----END CERTIFICATE-----
PEM

sub set_locations {
  my ( $file, $path ) = @_;
  return Git::Libgit2::FFI::git_libgit2_opts_str_str(
    GIT_OPT_SET_SSL_CERT_LOCATIONS, $file, $path );
}

# The SecureTransport and WinHTTP backends (and a build without HTTPS) take no
# certificate locations: libgit2 answers -1 and says so.
SKIP: {
  my $rc      = set_locations( "$ca", undef );
  my $message = $rc < 0 ? Git::Libgit2::Error->last($rc)->message : '';
  if ( $message =~ /doesn't support certificate locations/ ) {
    is $rc, -1, 'a TLS backend without certificate locations answers -1 and says so';
    skip 'TLS backend of this libgit2 takes no certificate locations', 1;
  }

  is $rc, 0, 'a CA file is accepted';
  is set_locations( undef, "$tmp" ), 0, 'a CA directory is accepted';

  # Both failures prove that the variadic strings reach libgit2: it opens the file.
  is set_locations( $tmp->child('missing.pem')->stringify, undef ), -1,
    'a missing CA file is an error';
  like( Git::Libgit2::Error->last(-1)->message, qr/certificate/i,
    'and the error names the certificates' );

  my $junk = $tmp->child('junk.pem');
  $junk->spew_raw("not a certificate\n");
  is set_locations( "$junk", undef ), -1, 'a file without a certificate is an error';
}

shutdown_lib();
done_testing;
