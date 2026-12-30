requires 'perl', '5.020';   # Future needs it
requires 'Crypt::JWT', '0.030';   # string verify_iss/verify_aud (0.029), PS* with a JWKS key
requires 'Future';
requires 'HTTP::Request';
requires 'IO::Async';
requires 'IO::Async::SSL';
requires 'JSON::MaybeXS';
requires 'MIME::Base64';
requires 'Moo';
requires 'namespace::clean';
requires 'Net::Async::HTTP';
requires 'URI';
requires 'URI::Escape';

on test => sub {
    requires 'Crypt::PK::ECC';
    requires 'Crypt::PK::RSA';
    requires 'Path::Tiny';
    requires 'Test::Exception';
    requires 'Test::More', '0.96';
};
