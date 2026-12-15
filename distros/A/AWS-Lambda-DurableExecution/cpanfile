requires 'perl',            '5.026000';
requires 'HTTP::Tiny',      '0.076';
requires 'IO::Socket::SSL', '1.56';
requires 'Net::SSLeay',     '1.49';
requires 'JSON::XS',        '4.0';
requires 'Digest::SHA';
requires 'Digest::MD5';
requires 'Encode';
requires 'MIME::Base64';
requires 'Storable';
requires 'Time::HiRes';

on 'test' => sub {
    requires 'Test::More', '0.98';
    requires 'Test::Deep', '1.128';
    requires 'Test::TCP',  '2.19';
    requires 'Plack',      '1.0047';
};

on 'develop' => sub {
    requires 'Minilla';
    requires 'Version::Next';
    requires 'CPAN::Uploader';
    requires 'Software::License::MIT';
    requires 'Test::CPAN::Meta';
    requires 'Test::Pod';
    requires 'Test::MinimumVersion::Fast';
};
