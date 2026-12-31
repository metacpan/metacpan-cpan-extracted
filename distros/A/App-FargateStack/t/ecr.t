#!/usr/bin/env perl

use strict;
use warnings;

use App::ECR;
use English qw(-no_match_vars);
use JSON;
use List::Util qw(any);
use Test::More;

my $latest = {
  imageDigest   => 'sha256:latest',
  imageTags     => [qw(v3 latest)],
  imagePushedAt => 1700000000.125,
};

my $versioned = {
  imageDigest => 'sha256:versioned',
  imageTags   => [qw(v2 1.2.3)],
};

my $images = {
  imageDetails => [
    { imageDigest => 'sha256:untagged' },
    { imageDigest => 'sha256:null',  imageTags => undef },
    { imageDigest => 'sha256:empty', imageTags => [] },
    { imageDigest => 'sha256:other', imageTags => [qw(v1 latest-dev)] },
    $versioned,
    $latest,
  ],
};

my $repositories = { repositories => [ { repositoryName => 'test' }, { repositoryName => 'team/web' } ] };

my ( @credentials, @clients, @calls );
my $error;
my $response = $images;

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %options ) = @_;

    push @credentials, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::ECR::new = sub {
    my ( $class, %options ) = @_;

    push @clients, \%options;

    return bless {}, $class;
  };

  local *Amazon::API::ECR::DescribeImages = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ DescribeImages => $parameters ];

    die $error
      if $error;

    if ( $parameters->{imageIds} && ref $response eq 'HASH' ) {
      my ($id) = @{ $parameters->{imageIds} };

      my @matches = grep {
        my $image = $_;

        exists $id->{imageTag}
          ? any { $_ eq $id->{imageTag} } @{ $image->{imageTags} // [] }
          : ( $image->{imageDigest} // q{} ) eq $id->{imageDigest}
      } @{ $response->{imageDetails} };

      return { imageDetails => \@matches };
    }

    return $response;
  };

  local *Amazon::API::ECR::DescribeRepositories = sub {
    my ( $self, $parameters ) = @_;

    push @calls, [ DescribeRepositories => $parameters ];

    die $error
      if $error;

    return $repositories;
  };

  local *App::ECR::execute = sub { die 'unexpected AWS CLI invocation'; };
  local $ENV{AWS_PROFILE} = 'environment-profile';

  my $ecr = App::ECR->new( profile => 'sandbox', region => 'us-east-1', log_level => 'debug' );

  subtest 'native requests and credentials' => sub {
    is_deeply $ecr->describe_images('test'), $images, 'full image response';
    is_deeply $calls[-1], [ DescribeImages => { repositoryName => 'test' } ], 'native image request';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'explicit credentials';
    is $clients[-1]->{log_level}, 'debug', 'log level';
    is $clients[-1]->{raise_error}, 1, 'API errors raised';
    is $clients[-1]->{print_error}, 0, 'API errors not printed twice';
    is $clients[-1]->{use_paginator}, 1, 'native automatic pagination enabled';

    is_deeply $ecr->describe_images( 'test', 'imageDetails' ), $images->{imageDetails}, 'select imageDetails';
    is_deeply decode_json( $ecr->get_last_result ), $images->{imageDetails}, 'JSON result retained';
    ok $ecr->check_result, 'successful operation';

    is_deeply $ecr->describe_repositories, $repositories, 'full repository response';
    is_deeply $calls[-1], [ DescribeRepositories => {} ], 'native repository request';
    is_deeply $ecr->describe_repositories('repositories'), $repositories->{repositories}, 'select repositories';
    is scalar @clients, 1, 'client reused across operations';

    $ecr->set_profile('other-profile');
    $ecr->describe_images('test');
    is $credentials[-1]->{profile}, 'other-profile', 'revised profile';
    is scalar @clients, 2, 'recreate client on profile change';

    $ecr->set_region('us-west-2');
    $ecr->describe_images('test');
    is $credentials[-1]->{region}, 'us-west-2', 'revised region';
    is scalar @clients, 3, 'recreate client on region change';

    my $ambient = App::ECR->new( no_profile => 1, profile => 'ignored', region => 'us-west-2' );
    $ambient->describe_repositories;
    is_deeply $credentials[-1], { region => 'us-west-2' }, 'ambient credential chain';

    my $default = App::ECR->new;
    $default->describe_repositories;
    is_deeply $credentials[-1], { profile => 'environment-profile', region => 'us-east-1' }, 'environment profile';
  };

  subtest 'configured image selection' => sub {
    my @result = $ecr->get_latest_image('123456789012.dkr.ecr.us-west-2.amazonaws.com/test:latest');

    is_deeply \@result, [$latest], 'explicit latest tag';
    is_deeply $calls[-1], [ DescribeImages => { repositoryName => 'test', imageIds => [ { imageTag => 'latest' } ] } ],
      'strip registry and request tag';
    is_deeply decode_json( $ecr->get_last_result ), [$latest], 'JSON result';

    is $clients[-1]->{use_paginator}, 0, 'single image lookup does not paginate';

    @result = $ecr->get_latest_image('123456789012.dkr.ecr.us-west-2.amazonaws.com/team/web:v2');

    is_deeply \@result, [$versioned], 'configured tag differs from latest';
    is_deeply $calls[-1], [ DescribeImages => { repositoryName => 'team/web', imageIds => [ { imageTag => 'v2' } ] } ],
      'preserve repository namespace and tag';

    @result = $ecr->get_latest_image('test:1.2.3');

    is_deeply \@result, [$versioned], 'versioned shorthand';
    is_deeply $calls[-1], [ DescribeImages => { repositoryName => 'test', imageIds => [ { imageTag => '1.2.3' } ] } ],
      'request versioned tag';

    is scalar $ecr->get_latest_image('team/web'), 1, 'scalar context returns match count';
    is_deeply $calls[-1], [ DescribeImages => { repositoryName => 'team/web', imageIds => [ { imageTag => 'latest' } ] } ],
      'default to latest';

    @result = $ecr->get_latest_image('123456789012.dkr.ecr.us-west-2.amazonaws.com/team/web@sha256:versioned');

    is_deeply \@result, [$versioned], 'digest reference';
    is_deeply $calls[-1],
      [ DescribeImages => { repositoryName => 'team/web', imageIds => [ { imageDigest => 'sha256:versioned' } ] } ],
      'request digest rather than tag';

    @result = $ecr->get_latest_image('test:missing');

    is_deeply \@result, [], 'missing tag does not fall back to latest';
    is $ecr->get_last_result, '[]', 'empty selection recorded';
    ok $ecr->check_result, 'empty selection is not an API error';

    $response = { imageDetails => [] };

    is scalar $ecr->get_latest_image('test'), 0, 'empty repository';

    $response = $images;
  };

  subtest 'error handling' => sub {
    $error = "simulated ECR failure\n";

    ok !defined $ecr->describe_images('test'), 'API failure';
    is $ecr->get_last_result, q{}, 'stale result cleared';
    is $ecr->get_error_code, 1, 'error code';
    like $ecr->get_error, qr/simulated ECR failure/sm, 'underlying error retained';
    eval { $ecr->check_result( message => 'Could not describe images' ); };
    like $EVAL_ERROR, qr/Could not describe images.*simulated ECR failure/sm, 'check_result contract';
    is scalar $ecr->get_latest_image('test'), 0, 'latest lookup failure returns no matches';
    is $ecr->get_last_result, q{}, 'filter does not overwrite failure';

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $ecr->validate_images('test');
    like $warnings[-1], qr/could not inspect ECR image.*simulated ECR failure/sm, 'validation reports actual failure';

    $error = undef;
    is_deeply $ecr->describe_images('test'), $images, 'subsequent success';
    is $ecr->get_error, q{}, 'error cleared';
    is $ecr->get_error_code, 0, 'error code cleared';

    $response = { imageDetails => [] };
    $ecr->validate_images('test');
    like $warnings[-1], qr/image not found in ECR/sm, 'missing image warning';

    $response = $images;
    @warnings = ();
    $ecr->validate_images('test:1.2.3');
    is_deeply \@warnings, [], 'valid versioned image produces no warning';
    is_deeply $calls[-1], [ DescribeImages => { repositoryName => 'test', imageIds => [ { imageTag => '1.2.3' } ] } ],
      'validation checks configured tag';

    my $before = scalar @calls;
    ok !defined $ecr->describe_images( 'test', 'imageDetails[0]' ), 'unsupported query';
    is scalar @calls, $before, 'unsupported query never reaches AWS';
    like $ecr->get_error, qr/Unsupported ECR query/sm, 'query diagnostic';

    $response = [];
    ok !defined $ecr->describe_images('test'), 'invalid response rejected';
    like $ecr->get_error, qr/Invalid ECR response/sm, 'response diagnostic';
  };
}

done_testing;

1;
