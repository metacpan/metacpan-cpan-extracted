use Test2::V0;
use Test2::Require::Module 'Plack::Util';

use lib qw(./t/lib);

use Plack::Util;
use HTTP::SecureHeaders;

use HTTPSecureHeadersTestApply;

subtest 'Tests on Plack::Util::headers' => sub {

    local $HTTPSecureHeadersTestApply::DATA_HEADERS = sub {
        my ($headers) = @_;
        my %data = @{$headers->headers};
        return \%data;
    };

    local $HTTPSecureHeadersTestApply::CREATE_HEADERS = sub {
        my (@args) = @_;
        Plack::Util::headers(\@args);
    };

    HTTPSecureHeadersTestApply::main();
};

subtest 'Disabled headers are not sent' => sub {
    my $secure_headers = HTTP::SecureHeaders->new(
        (map { $_ => undef } keys %HTTP::SecureHeaders::HTTP_FIELD_MAP),
        x_frame_options => 'DENY',
    );

    my $data = [
        'Content-Type'    => 'text/plain',
        'X-Frame-Options' => HTTP::SecureHeaders::OPT_OUT,
    ];

    $secure_headers->apply(Plack::Util::headers($data));
    is $data, [ 'Content-Type' => 'text/plain' ];
};

done_testing;
