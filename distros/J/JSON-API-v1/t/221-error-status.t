use Test::Lib;
use Test::JSON::API::v1;

my $json = JSON::XS->new->utf8(0)->convert_blessed->canonical;

like(
    $json->encode(new_error(status => 404)),
    qr/"status":"404"/,
    "The status of an error is a string",
);

done_testing;
