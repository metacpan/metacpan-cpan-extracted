use Test::Lib;
use Test::JSON::API::v1;

foreach my $name (qw(id type links relationships)) {
    throws_ok(
        sub { new_attribute()->set_attribute($name => 'x') },
        qr/reserved keyword '$name'/,
        "$name cannot be an attribute",
    );
}

done_testing;
