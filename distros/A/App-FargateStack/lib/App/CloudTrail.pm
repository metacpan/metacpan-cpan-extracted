#!/usr/bin/env perl

package App::CloudTrail;

use strict;
use warnings;

use Amazon::API::CloudTrail;
use Carp;
use JSON;

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

use parent qw(App::Command);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(profile region));

########################################################################
sub _api_class { return 'Amazon::API::CloudTrail'; }
########################################################################

########################################################################
sub lookup_events {
########################################################################
  my ( $self, %args ) = @_;

  my ( $attributes, $start_time, $end_time ) = @args{qw(attributes start_time end_time)};

  my $lookup_attributes = $self->format_attributes($attributes);

  my $result = $self->_request(
    'LookupEvents',
    { @{$lookup_attributes} ? ( LookupAttributes => $lookup_attributes ) : (),
      defined $start_time   ? ( StartTime        => $start_time )        : (),
      defined $end_time     ? ( EndTime          => $end_time )          : (),
    },
  );

  $self->check_result( message => 'ERROR: unable to lookup events' );

  my @events;

  foreach my $event ( @{ $result->{Events} // [] } ) {
    push @events, { %{$event}, CloudTrailEvent => JSON->new->decode( $event->{CloudTrailEvent} ) };
  }

  return \@events;
}

########################################################################
sub format_attributes {
########################################################################
  my ( $self, $attributes ) = @_;

  $attributes //= {};

  # CloudTrail LookupEvents supports a single attribute.
  croak 'ERROR: LookupEvents accepts at most one lookup attribute'
    if keys %{$attributes} > 1;

  return [ map { { AttributeKey => $_, AttributeValue => $attributes->{$_} } } keys %{$attributes} ];
}

1;
