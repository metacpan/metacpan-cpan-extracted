#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use JSON;
use Test::More;

my ( @credentials, @clients, @requests );
my $response = { Value => 0, Other => 'value' };
my $error;

{
  package Local::NativeAPI;

  sub new {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  }

  sub get_botocore_operations {
    return {
      GetValue => { output => { shape => 'Value' } },
      DeleteValue => {},
      DeleteEmpty => { output => { shape => 'Empty' } },
    };
  }

  sub get_botocore_shapes {
    return {
      Value => { type => 'structure', members => { Value => {} } },
      Empty => { type => 'structure' },
    };
  }

  sub DeleteValue { return shift->GetValue(@_); }

  sub DeleteEmpty { return shift->GetValue(@_); }

  sub GetValue {
    my ( $self, @args ) = @_;

    push @requests, \@args;

    die $error
      if $error;

    return $response;
  }

  package Local::NativeAdapter;

  use parent qw(App::Command);
  use Role::Tiny::With;

  with 'App::AWS';
  with 'App::AWS::Native';

  sub _api_class { return 'Local::NativeAPI'; }

  sub delete_value { return shift->_request('DeleteValue'); }

  sub delete_empty { return shift->_request('DeleteEmpty'); }

  sub get_value {
    my ( $self, $query ) = @_;

    return $self->_request( 'GetValue', undef, $query );
  }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Local::NativeAdapter::execute = sub { die 'unexpected AWS CLI invocation'; };
  local $ENV{AWS_PROFILE} = 'environment-profile';

  subtest 'client context' => sub {
    my $adapter = Local::NativeAdapter->new( profile => 'sandbox', region => 'us-east-1', log_level => 'debug' );

    is scalar @clients, 0, 'client created lazily';

    is_deeply $adapter->get_value, $response, 'native response';
    is_deeply $requests[-1], [], 'parameterless operation';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'explicit credentials';
    is $clients[-1]->{log_level}, 'debug', 'logging passed through';
    is $clients[-1]->{use_paginator}, 1, 'automatic pagination';

    my $initial = $adapter->get_api;

    $adapter->get_value;
    is $adapter->get_api, $initial, 'reuse current client';
    is scalar @clients, 1, 'no additional client';

    $adapter->set_region('us-west-2');
    $adapter->get_value;
    isnt $adapter->get_api, $initial, 'region changes client';
    is $credentials[-1]->{region}, 'us-west-2', 'new region';

    $adapter->set_log_level('info');
    $adapter->get_value;
    is $clients[-1]->{log_level}, 'info', 'new log level';
    is scalar @clients, 3, 'log level changes client';

    $adapter->set_no_profile(1);
    $adapter->get_value;
    is_deeply $credentials[-1], { region => 'us-west-2' }, 'ambient credential chain';

    $ENV{AWS_PROFILE} = 'different-profile';
    $adapter->get_value;
    is scalar @clients, 5, 'environment profile changes client';

    my $other = Local::NativeAdapter->new( profile => 'sandbox' );
    $other->get_value;
    isnt $other->get_api, $adapter->get_api, 'cache is per adapter instance';
  };

  subtest 'credentials with a prefix' => sub {
    local %ENV = (
      %ENV,
      AWS_ACCESS_KEY_ID             => 'stack-id',
      AWS_SECRET_ACCESS_KEY         => 'stack-secret',
      AWS_SESSION_TOKEN             => 'stack-token',
      AWS_ROUTE53_ACCESS_KEY_ID     => 'dns-id',
      AWS_ROUTE53_SECRET_ACCESS_KEY => 'dns-secret',
    );
    delete $ENV{AWS_ROUTE53_SESSION_TOKEN};

    my $adapter = Local::NativeAdapter->new( profile => 'sandbox', region => 'us-east-1' );

    $adapter->set_credentials_prefix('AWS_ROUTE53_');
    $adapter->get_value;

    my %expected = ( region => 'us-east-1', aws_access_key_id => 'dns-id', aws_secret_access_key => 'dns-secret' );
    is_deeply $credentials[-1], { %expected, token => undef }, 'used in place of the profile, without the token of the stack';

    $ENV{AWS_ROUTE53_SESSION_TOKEN} = 'dns-token';
    $adapter = Local::NativeAdapter->new( credentials_prefix => 'AWS_ROUTE53_', region => 'us-east-1' );
    $adapter->get_value;
    is_deeply $credentials[-1], { %expected, token => 'dns-token' }, 'temporary credentials';

    $adapter->set_credentials_prefix(q{});
    $adapter->set_profile('sandbox');
    $adapter->get_value;
    is_deeply $credentials[-1], { region => 'us-east-1', profile => 'sandbox' }, 'prefix changes client';
  };

  subtest 'result contract' => sub {
    my $adapter = Local::NativeAdapter->new;

    is $adapter->get_value('Value'), 0, 'zero response member';
    is $adapter->get_last_result, '0', 'zero retained as JSON';
    ok $adapter->check_result, 'zero is successful';
    is_deeply $adapter->get_last_command, ['GetValue'], 'native operation recorded';

    ok !defined $adapter->get_value('Missing'), 'absent member';
    is $adapter->get_last_result, 'null', 'null retained as JSON';
    ok $adapter->check_result, 'absent member is successful';

    $error = "native failure\n";
    ok !defined $adapter->get_value, 'API error';
    is $adapter->get_last_result, q{}, 'old result discarded';
    is $adapter->get_error_code, 1, 'failure recorded';
    like $adapter->get_error, qr/native failure/sm, 'underlying error retained';

    $error = undef;
    my $before = scalar @requests;

    ok !defined $adapter->get_value('Value[0]'), 'reject unsupported projection';
    is scalar @requests, $before, 'invalid projection does not reach AWS';
    like $adapter->get_error, qr/Unsupported Local::NativeAPI query/sm, 'service diagnostic';

    is_deeply $adapter->get_value, $response, 'successful retry';
    is $adapter->get_error_code, 0, 'failure code cleared';
    is $adapter->get_error, q{}, 'error cleared';

    $response = undef;
    ok !defined $adapter->get_value, 'missing modeled output rejected';
    is $adapter->get_error_code, 1, 'missing data remains a failure';

    is_deeply $adapter->delete_value, {}, 'void operation succeeds';
    is_deeply $adapter->delete_empty, {}, 'empty structure succeeds';
    $response = q{};
    is_deeply $adapter->delete_empty, {}, 'empty body succeeds';
    is $adapter->get_last_result, '{}', 'empty response normalized';
    ok $adapter->check_result, 'empty response is successful';

    $error = "native delete failure\n";
    ok !defined $adapter->delete_empty, 'void operation still propagates errors';
    like $adapter->get_error, qr/native delete failure/sm, 'underlying failure retained';
    $error = undef;

    $response = [];
    ok !defined $adapter->get_value, 'invalid response rejected';
    like $adapter->get_error, qr/Invalid Local::NativeAPI response/sm, 'response diagnostic';
  };
}

done_testing;

1;
