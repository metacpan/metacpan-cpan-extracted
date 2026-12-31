#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder::Cluster;
use Test::More;

my $ARN = 'arn:aws:ecs:us-east-1:1:cluster/web-cluster';

{

  package Local::ECS;

  sub new { my ( $class, %args ) = @_; return bless { calls => [], error => q{}, %args }, $class; }

  sub get_error    { return shift->{error}; }
  sub check_result { return 1; }

  sub cluster_exists { my ($self) = @_; return $self->{exists} ? $ARN : undef; }

  sub create_cluster {
    my ( $self, $name ) = @_;
    push @{ $self->{calls} }, [ create => $name ];
    return { cluster => { clusterArn => $ARN } };
  }

  sub list_tags {
    my ($self) = @_;
    push @{ $self->{calls} }, ['list'];
    $self->{error} = $self->{deny} && $self->{deny} eq 'list' ? 'AccessDenied' : q{};
    return $self->{error} ? undef : $self->{tags};
  }

  sub tag_resource {
    my ( $self, @args ) = @_;
    push @{ $self->{calls} }, [ tag => @args ];
    $self->{error} = $self->{deny} && $self->{deny} eq 'tag' ? 'AccessDenied' : q{};
    return;
  }

  package Local::Builder;

  use Role::Tiny::With;

  with 'App::FargateStack::Builder::Cluster';

  sub fetch_ecs              { return shift->{ecs}; }
  sub get_cache              { return shift->{cache}; }
  sub get_config             { return shift->{config}; }
  sub create_default         { return 'web-cluster'; }
  sub common_args            { my ($self) = @_; return ( $self->{config}, $self->{config}->{cluster}, $self->{dryrun} ); }
  sub inc_existing_resources { return; }
  sub inc_required_resources { my ( $self, %args ) = @_; push @{ $self->{required} }, keys %args; return; }
  sub log_info               { return; }
  sub log_warn               { my ( $self, $format, @args ) = @_; push @{ $self->{warnings} }, sprintf $format, @args; return; }
}

########################################################################
sub build {
########################################################################
  my (%args) = @_;

  my $builder = bless {
    ecs      => Local::ECS->new( %{ $args{ecs} // {} } ),
    config   => { app => { name => 'web' }, $args{cluster} ? ( cluster => $args{cluster} ) : () },
    dryrun   => $args{dryrun} // q{},
    cache    => $args{cache},
    warnings => [],
    required => [],
    },
    'Local::Builder';

  $builder->build_fargate_cluster;

  return $builder;
}

my $tag = [ tag => $ARN, CreatedBy => 'App::FargateStack:web' ];

subtest 'new cluster' => sub {
  my $builder = build();
  is_deeply $builder->{ecs}->{calls}, [ [ create => 'web-cluster' ], ['list'], $tag ], 'created and tagged';
  is $builder->{config}->{cluster}->{arn}, $ARN, 'ARN is recorded';

  $builder = build( dryrun => '(dryrun)' );
  is_deeply $builder->{ecs}->{calls}, [], 'plan does nothing';
};

subtest 'existing cluster' => sub {
  my %saved = ( cluster => { name => 'web-cluster', arn => $ARN }, cache => '(cached)' );

  foreach my $args ( {}, \%saved ) {
    my $builder = build( %{$args}, ecs => { exists => 1, tags => [ { key => 'team', value => 'ops' } ] } );
    is_deeply $builder->{ecs}->{calls}, [ ['list'], $tag ], 'tagged';

    $builder = build( %{$args}, ecs => { exists => 1 }, dryrun => '(dryrun)' );
    is_deeply $builder->{ecs}->{calls}, [], 'plan does nothing';
    is_deeply $builder->{required},     [], 'plan does not report a change';
  }

  foreach my $owner (qw(web other)) {
    my $builder = build( ecs => { exists => 1, tags => [ { key => 'CreatedBy', value => "App::FargateStack:$owner" } ] } );
    is_deeply $builder->{ecs}->{calls}, [ ['list'] ], "keep the tag of [$owner]";
  }

  my $builder = build( cluster => { name => 'shared', arn => $ARN }, cache => '(cached)', ecs => { exists => 1 } );
  is_deeply $builder->{ecs}->{calls}, [], 'may not be ours';
};

subtest 'not allowed' => sub {
  foreach my $deny (qw(list tag)) {
    my $builder = build( ecs => { deny => $deny } );
    like "@{ $builder->{warnings} }", qr/could\snot\stag\scluster.*AccessDenied/xsm, "$deny: warning";
    is $builder->{config}->{cluster}->{arn}, $ARN, "$deny: continues";
  }
};

done_testing;

1;
