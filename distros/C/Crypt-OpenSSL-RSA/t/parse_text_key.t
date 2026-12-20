use strict;
use warnings;

use Crypt::OpenSSL::RSA;
use File::Temp qw/tempfile/;
use Test::More;
use Crypt::OpenSSL::Guess qw(find_openssl_prefix find_openssl_exec);

my $openssl = find_openssl_exec(find_openssl_prefix());

diag ("Version: $Crypt::OpenSSL::RSA::VERSION");

SKIP: {
    skip "unable to find openssl, are you sure you have it installed", 1
        unless defined $openssl;

    my ($priv_fh, $priv_file) = tempfile(UNLINK => 1);

    my $priv = `"$openssl" genrsa -out "$priv_file" 2>&1`;
    skip "openssl genrsa failed (exit @{[$? >> 8]})", 1 if $?;

    my $priv_text = `"$openssl" rsa -in "$priv_file" -text 2>&1`;
    skip "openssl rsa -text failed (exit @{[$? >> 8]})", 1 if $?;

    my $rsa = eval {
        Crypt::OpenSSL::RSA->new_private_key ($priv_text);
    };

    ok (defined ($rsa), "Able to load PEM file from file output by -text") or diag ($@);
}

# A DER key is binary and may contain the bytes "-----" anywhere in its
# key material. That must not send it to the PEM loader.
SKIP: {
    my $der = Crypt::OpenSSL::RSA->generate_key(2048)->get_private_key_string();
    $der =~ s/^-----.*\n//mg;
    require MIME::Base64;
    $der = MIME::Base64::decode_base64($der);

    # Overwrite five bytes inside the final INTEGER (iqmp) with "-----".
    substr($der, length($der) - 20, 5) = '-----';

    skip "DER loader rejects the modified key", 1
        unless eval { Crypt::OpenSSL::RSA->_new_private_key_der($der); 1 };

    my $der_rsa = eval { Crypt::OpenSSL::RSA->new_private_key($der) };
    ok (defined ($der_rsa), "DER key containing '-----' loads as DER") or diag ($@);
}

done_testing;
