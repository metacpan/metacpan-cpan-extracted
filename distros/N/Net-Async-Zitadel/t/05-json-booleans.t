#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use Future;

# JSON::MaybeXS before 1.004 has no true()/false() functions; the documented
# way to get a JSON boolean is JSON->true / JSON->false through the class
# constant. Remove the two functions before any client code compiles, so the
# client is held to the API every JSON::MaybeXS release provides.
use JSON::MaybeXS ();
BEGIN { delete $JSON::MaybeXS::{$_} for qw( true false ) }

ok !JSON::MaybeXS->can('true') && !JSON::MaybeXS->can('false'),
    'JSON::MaybeXS::true/false are gone, as before JSON::MaybeXS 1.004';

unless (ok eval { require Net::Async::Zitadel; 1 },
    'Net::Async::Zitadel compiles without JSON::MaybeXS::true/false') {
    diag $@;
    done_testing;
    exit;
}

{
    package Local::Response;
    sub new { my ($class, %args) = @_; bless \%args, $class }
    sub is_success      { 1 }
    sub status_line     { '200 OK' }
    sub decoded_content { '{}' }
}

{
    package Local::MockHTTP;
    sub new { bless { requests => [] }, $_[0] }
    sub requests { $_[0]->{requests} }
    sub do_request {
        my ($self, %args) = @_;
        push @{ $self->{requests} }, $args{request};
        return Future->done(Local::Response->new);
    }
}

my $http = Local::MockHTTP->new;
my $mgmt = Net::Async::Zitadel::Management->new(
    base_url => 'https://zitadel.example.com',
    token    => 'pat-token',
    http     => $http,
);

$mgmt->list_users_f->get;
$mgmt->list_service_users_f->get;
$mgmt->create_human_user_f(
    user_name  => 'alice',
    first_name => 'Alice',
    last_name  => 'Smith',
    email      => 'alice@example.com',
    phone      => '+491234567',
)->get;

my ($users, $service_users, $human) = map { $_->content } @{ $http->requests };

like $users, qr/"asc"\s*:\s*true\b/, 'list_users_f sends asc as JSON true';
like $service_users, qr/"asc"\s*:\s*true\b/,
    'list_service_users_f sends asc as JSON true';
like $human, qr/"isEmailVerified"\s*:\s*false\b/,
    'create_human_user_f sends isEmailVerified as JSON false';
like $human, qr/"isPhoneVerified"\s*:\s*false\b/,
    'create_human_user_f sends isPhoneVerified as JSON false';

done_testing;
