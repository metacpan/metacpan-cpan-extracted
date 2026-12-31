package Amazon::S3::Lite::Lifecycle;

use strict;
use warnings;

use Amazon::S3::Lite::Constants qw(:booleans);
use Carp qw(croak);
use Digest::MD5 qw(md5);
use Encode qw(encode);
use English qw(-no_match_vars);
use JSON::PP;
use MIME::Base64 qw(encode_base64);
use Scalar::Util qw(reftype);
use XML::Twig;

use Readonly;

Readonly::Scalar our $S3_NAMESPACE => 'http://s3.amazonaws.com/doc/2006-03-01/';
Readonly::Scalar our $SIZE_HEADER  => 'x-amz-transition-default-minimum-object-size';
Readonly::Scalar our $SIZE_OPTION  => 'TransitionDefaultMinimumObjectSize';

# AWS uses a plural name for a list, but repeats a singular XML element.
Readonly::Hash our %LISTS => (
  Rules                        => 'Rule',
  Tags                         => 'Tag',
  Transitions                  => 'Transition',
  NoncurrentVersionTransitions => 'NoncurrentVersionTransition',
);

# A filter has one tag, but the And in a filter has a list of them.
Readonly::Hash our %LIST_IN => (
  Rule                        => { LifecycleConfiguration => 'Rules' },
  Tag                         => { And                    => 'Tags' },
  Transition                  => { Rule                   => 'Transitions' },
  NoncurrentVersionTransition => { Rule                   => 'NoncurrentVersionTransitions' },
);

use Role::Tiny;

########################################################################
# get_bucket_lifecycle_configuration( $bucket )
#
# Returns undef if the bucket has no lifecycle configuration.
########################################################################
sub get_bucket_lifecycle_configuration {
########################################################################
  my ( $self, $bucket ) = @_;

  my $response = $self->_request( 'GET', $self->_lifecycle_url($bucket) );

  return undef ## no critic (Subroutines::ProhibitExplicitReturnUndef)
    if $response->{status} eq '404' && ( $response->{content} // q{} ) =~ /NoSuchLifecycleConfiguration/xsm;

  $self->_croak_on_error( $response, 'get_bucket_lifecycle_configuration' );

  my $root          = XML::Twig->new->parse( $response->{content} )->root;
  my $configuration = $self->_lifecycle_from_xml($root);

  # A bucket setting that AWS sends as a header. It goes back to the
  # default if it isn't sent again with the rules.
  if ( my $size = ( $response->{headers} // {} )->{$SIZE_HEADER} ) {
    $configuration->{$SIZE_OPTION} = $size;
  }

  return $configuration;
}

########################################################################
# put_bucket_lifecycle_configuration( $bucket, \%configuration )
#
# Replaces all of the bucket's rules.
########################################################################
sub put_bucket_lifecycle_configuration {
########################################################################
  my ( $self, $bucket, $configuration ) = @_;

  my $url = $self->_lifecycle_url($bucket);

  my $rules = ref $configuration && reftype($configuration) eq 'HASH' ? $configuration->{Rules} : undef;

  croak 'configuration must have a list of Rules'
    if !ref $rules || reftype($rules) ne 'ARRAY' || !@{$rules};

  foreach my $rule ( @{$rules} ) {
    $self->_validate_lifecycle_rule($rule);
  }

  my $xml = encode( 'UTF-8', $self->_lifecycle_to_xml( LifecycleConfiguration => { Rules => $rules }, $S3_NAMESPACE ) );

  my %headers = (
    'Content-Type'   => 'application/xml',
    'Content-Length' => length $xml,
    'Content-MD5'    => encode_base64( md5($xml), q{} ),
  );

  if ( $configuration->{$SIZE_OPTION} ) {
    $headers{$SIZE_HEADER} = $configuration->{$SIZE_OPTION};
  }

  my $response = $self->_request( 'PUT', $url, \%headers, $xml );

  $self->_croak_on_error( $response, 'put_bucket_lifecycle_configuration' );

  return $TRUE;
}

########################################################################
sub delete_bucket_lifecycle_configuration {
########################################################################
  my ( $self, $bucket ) = @_;

  my $response = $self->_request( 'DELETE', $self->_lifecycle_url($bucket) );

  $self->_croak_on_error( $response, 'delete_bucket_lifecycle_configuration' );

  return $TRUE;
}

########################################################################
# put_bucket_lifecycle_rule( $bucket, \%rule )
#
# Adds a rule, or replaces the rule with the same ID, and keeps the rest.
########################################################################
sub put_bucket_lifecycle_rule {
########################################################################
  my ( $self, $bucket, $rule ) = @_;

  $self->_validate_lifecycle_rule($rule);

  croak 'the rule must have an ID'
    if !defined $rule->{ID} || !length $rule->{ID};

  my $configuration = $self->get_bucket_lifecycle_configuration($bucket) // {};

  my @others = grep { ( $_->{ID} // q{} ) ne $rule->{ID} } @{ $configuration->{Rules} // [] };

  return $self->put_bucket_lifecycle_configuration( $bucket, { %{$configuration}, Rules => [ @others, $rule ] } );
}

########################################################################
# delete_bucket_lifecycle_rule( $bucket, $id )
#
# Deletes one rule and keeps the rest. Returns false if it isn't there.
########################################################################
sub delete_bucket_lifecycle_rule {
########################################################################
  my ( $self, $bucket, $id ) = @_;

  croak 'id is required'
    if !defined $id || !length $id;

  my $configuration = $self->get_bucket_lifecycle_configuration($bucket) // {};

  my @rules  = @{ $configuration->{Rules} // [] };
  my @others = grep { ( $_->{ID} // q{} ) ne $id } @rules;

  return $FALSE
    if @others == @rules;

  # AWS does not accept a configuration without rules
  return $self->delete_bucket_lifecycle_configuration($bucket)
    if !@others;

  return $self->put_bucket_lifecycle_configuration( $bucket, { %{$configuration}, Rules => \@others } );
}

########################################################################
sub _lifecycle_url {
########################################################################
  my ( $self, $bucket ) = @_;

  croak 'bucket is required'
    if !defined $bucket || !length $bucket;

  return $self->_endpoint($bucket) . q{?lifecycle=};
}

########################################################################
# AWS validates the rest. These two are here because leaving one out by
# mistake is easy and the AWS error doesn't say which.
########################################################################
sub _validate_lifecycle_rule {
########################################################################
  my ( $self, $rule ) = @_;

  croak 'a rule must be a hash reference'
    if !ref $rule || reftype($rule) ne 'HASH';

  croak 'a rule must have a Status (Enabled or Disabled)'
    if !$rule->{Status};

  croak 'a rule must have a Filter - use { Prefix => q{} } for the whole bucket'
    if !exists $rule->{Filter} && !exists $rule->{Prefix};

  return;
}

########################################################################
# Anything we don't know about is copied as it is, so that a rule can be
# read and written back without losing part of it.
########################################################################
sub _lifecycle_from_xml {
########################################################################
  my ( $self, $element ) = @_;

  my @children = $element->children(qr/\A[^#]/xsm);

  if ( !@children ) {
    return $element->tag eq 'Filter' ? {} : $element->text;
  }

  my %data;

  foreach my $child (@children) {
    my $list  = ( $LIST_IN{ $child->tag } // {} )->{ $element->tag };
    my $value = $self->_lifecycle_from_xml($child);

    if ($list) {
      push @{ $data{$list} }, $value;
    }
    else {
      $data{ $child->tag } = $value;
    }
  }

  return \%data;
}

########################################################################
sub _lifecycle_to_xml {
########################################################################
  my ( $self, $name, $value, $namespace ) = @_;

  my $content = q{};

  if ( ref $value && reftype($value) eq 'HASH' ) {
    foreach my $key ( sort keys %{$value} ) {
      next
        if !defined $value->{$key};

      my $element = $LISTS{$key};

      croak "$key must be a list"
        if $element && ( !ref $value->{$key} || reftype( $value->{$key} ) ne 'ARRAY' );

      foreach my $item ( $element ? @{ $value->{$key} } : $value->{$key} ) {
        $content .= $self->_lifecycle_to_xml( $element // $key, $item );
      }
    }
  }
  elsif ( JSON::PP::is_bool($value) ) {
    $content = $value ? 'true' : 'false';
  }
  else {
    croak "$name must not be a list"
      if ref $value;

    my %escape = ( q{&} => '&amp;', q{<} => '&lt;', q{>} => '&gt;' );

    $content = $value =~ s/([&<>])/$escape{$1}/xsmgr;
  }

  return sprintf '<%s%s>%s</%s>', $name, $namespace ? qq{ xmlns="$namespace"} : q{}, $content, $name;
}

1;
