#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use JSON;
use Test::More;

use App::STS;

my $identity = {
  Account => '123456789012',
  Arn     => 'arn:aws:iam::123456789012:role/test',
  UserId  => 'test-user',
};

my ( @credentials, @clients, @requests );
my $response = $identity;
my $error;

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::STS::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::STS::GetCallerIdentity = sub {
    my ( $self, @args ) = @_;

    push @requests, \@args;

    die $error
      if $error;

    return $response;
  };

  local *App::STS::execute = sub { die 'unexpected AWS CLI invocation'; };

  local $ENV{AWS_PROFILE} = 'environment-profile';

  subtest 'identity and credential selection' => sub {
    my $sts = App::STS->new( profile => 'sandbox', region => 'us-east-1', log_level => 'debug' );

    is_deeply $sts->get_caller_identity, $identity, 'full identity';
    is_deeply $requests[-1], [], 'parameterless STS request';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'explicit profile and region';
    is $clients[-1]->{log_level}, 'debug', 'log level passed through';
    is $clients[-1]->{raise_error}, 1, 'API errors raised';
    is $clients[-1]->{print_error}, 0, 'API errors not printed twice';
    ok $sts->check_result, 'successful result';
    is_deeply decode_json( $sts->get_last_result ), $identity, 'last result retains JSON form';

    foreach my $field (qw(Account Arn UserId)) {
      is $sts->get_caller_identity($field), $identity->{$field}, "$field projection";
    }

    is scalar @clients, 1, 'client reused';

    $sts->set_profile('other-profile');
    is $sts->get_caller_identity('Account'), $identity->{Account}, 'identity after profile change';
    is $credentials[-1]->{profile}, 'other-profile', 'client uses revised profile';
    is scalar @clients, 2, 'new client for new profile';

    my $ambient = App::STS->new( profile => 'ignored', no_profile => 1, region => 'us-west-2' );
    is_deeply $ambient->get_caller_identity, $identity, 'ambient credential chain';
    is_deeply $credentials[-1], { region => 'us-west-2' }, 'no explicit profile passed';

    my $default = App::STS->new;
    is_deeply $default->get_caller_identity, $identity, 'environment profile';
    is_deeply $credentials[-1], { profile => 'environment-profile', region => 'us-east-1' }, 'default region and environment profile';
  };

  subtest 'error handling' => sub {
    my $sts = App::STS->new( profile => 'sandbox' );

    is $sts->get_caller_identity('Account'), $identity->{Account}, 'initial successful result';

    $error = "simulated STS failure\n";

    ok !defined $sts->get_caller_identity, 'API failure';
    is $sts->get_last_result, q{}, 'stale result cleared';
    is $sts->get_error_code, 1, 'nonzero error code';
    like $sts->get_error, qr/simulated STS failure/sm, 'underlying error retained';

    eval { $sts->check_result( message => 'Could not determine identity' ); };
    like $EVAL_ERROR, qr/Could not determine identity.*simulated STS failure/sm, 'existing check_result contract';

    $error = undef;

    is $sts->get_caller_identity('Account'), $identity->{Account}, 'subsequent success';
    is $sts->get_error, q{}, 'stale error cleared';
    is $sts->get_error_code, 0, 'error code reset';

    $response = {};
    ok !defined $sts->get_caller_identity, 'malformed identity rejected';
    like $sts->get_error, qr/missing Account/sm, 'missing required field reported';

    $response = $identity;
    my $before = scalar @requests;
    ok !defined $sts->get_caller_identity('{account:Account}'), 'unsupported query rejected';
    is scalar @requests, $before, 'unsupported query does not reach AWS';
    like $sts->get_error, qr/Unsupported STS identity query/sm, 'query diagnostic';

    local *Amazon::Credentials::new = sub { die "credential lookup failed\n"; };
    my $unavailable = App::STS->new( profile => 'missing' );
    ok !defined $unavailable->get_caller_identity, 'credential lookup failure';
    like $unavailable->get_error, qr/credential lookup failed/sm, 'credential error retained';
  };
}

done_testing;

1;
