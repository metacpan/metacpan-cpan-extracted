requires 'perl', '5.010';

requires 'HTTP::Request';
requires 'JSON::MaybeXS';
requires 'Log::Any';
requires 'LWP::Protocol::https';
requires 'LWP::UserAgent';
requires 'Moo', '2.000000';
requires 'namespace::clean';
requires 'URI';

on test => sub {
    # done_testing arrived in 0.88; the tests use no subtest and nothing newer
    requires 'Test::More', '0.88';
};
