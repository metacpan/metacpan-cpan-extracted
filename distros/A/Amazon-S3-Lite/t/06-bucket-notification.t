#!/usr/bin/env perl

use strict;
use warnings;

use Amazon::S3::Lite;
use Digest::MD5 qw(md5);
use Encode qw(encode);
use English qw(-no_match_vars);
use MIME::Base64 qw(encode_base64);
use Test::More;

my $s3 = Amazon::S3::Lite->new(
  region                => 'us-east-1',
  aws_access_key_id     => 'test',
  aws_secret_access_key => 'test',
);

my $bucket = 'example-bucket';
my $xmlns  = 'xmlns="http://s3.amazonaws.com/doc/2006-03-01/"';
my $skip   = 'x-amz-skip-destination-validation';
my $empty  = qq{<?xml version="1.0" encoding="UTF-8"?>\n<NotificationConfiguration $xmlns/>};

# A bucket that behaves like S3: a PUT replaces everything.
my ( $stored, @calls, $error ) = ($empty);

########################################################################
sub request {
########################################################################
  my ( $self, $method, $url, $headers, $body ) = @_;

  push @calls, { method => $method, url => $url, headers => $headers, body => $body };

  return $error
    if $error;

  if ( $method eq 'PUT' ) {
    $stored = $body;
    return { status => 200, reason => 'OK' };
  }

  return { status => 200, reason => 'OK', content => $stored };
}

no warnings 'redefine';
local *Amazon::S3::Lite::_request = \&request;

# Set up by someone else, with things that this module can't create
my $others = encode( 'UTF-8', <<"END_XML" =~ s/\n\s*//xsmgr );
<TopicConfiguration><Id>topic &amp; more</Id><Topic>arn:aws:sns:us-east-1:1:t</Topic><Event>s3:ObjectRemoved:*</Event></TopicConfiguration>
<CloudFunctionConfiguration><Id>other</Id><CloudFunction>arn:other</CloudFunction><Event>s3:ObjectCreated:*</Event>
<Filter><S3Key><FilterRule><Name>Prefix</Name><Value>caf\x{e9}/ </Value></FilterRule>
<FilterRule><Name>Suffix</Name><Value> </Value></FilterRule></S3Key></Filter></CloudFunctionConfiguration>
<QueueConfiguration><Id>queue</Id><Queue>arn:queue</Queue><Event>s3:ObjectRestore:*</Event><Unknown a="1">x</Unknown></QueueConfiguration>
<EventBridgeConfiguration/>
END_XML

my $before = "<NotificationConfiguration $xmlns>$others</NotificationConfiguration>";

my %mine = (
  id         => 'mine',
  type       => 'lambda',
  lambda_arn => 'arn:aws:lambda:us-east-1:1:function:mine',
  events     => 's3:ObjectCreated:*',
  filters    => { prefix => 'incoming/' },
);

########################################################################
sub ids {
########################################################################
  return join q{ }, map { $_->{id} } @{ $s3->get_bucket_notification_configuration($bucket) };
}

########################################################################
subtest 'first notification' => sub {
########################################################################
  ok( $s3->put_bucket_notification( $bucket, %mine ), 'put' );

  my ( $url, $headers, $body ) = @{ $calls[-1] }{qw(url headers body)};

  is( $url,                         "https://s3.amazonaws.com/$bucket?notification=", 'url' );
  is( $headers->{'Content-Length'}, length $body,                                     'length in bytes' );
  is( $headers->{'Content-MD5'},    encode_base64( md5($body), q{} ),                 'digest' );
  ok( !exists $headers->{$skip}, 'AWS checks the target' );
  like( $body, qr/\A<NotificationConfiguration\s\Q$xmlns\E>/xsm, 'namespace' );

  is_deeply(
    $s3->get_bucket_notification_configuration($bucket),
    [ { id         => 'mine',
        lambda_arn => $mine{lambda_arn},
        queue_arn  => q{},
        topic_arn  => q{},
        events     => ['s3:ObjectCreated:*'],
        filters    => [ { name => 'prefix', value => 'incoming/' } ],
      }
    ],
    'stored'
  );

  ok( $s3->delete_bucket_notification( $bucket, 'mine' ), 'delete the last one' );
  like( $calls[-1]->{body}, qr/\A<NotificationConfiguration\s\Q$xmlns\E(?:\/>|><\/NotificationConfiguration>)\z/xsm, 'an empty configuration' );

  done_testing;
};

########################################################################
subtest 'keep the others' => sub {
########################################################################
  $stored = $before;

  $s3->put_bucket_notification( $bucket, %mine );
  is( index( $stored, "<NotificationConfiguration $xmlns>$others<CloudFunctionConfiguration><Id>mine</Id>" ),
    0, 'unchanged by put' );

  $s3->put_bucket_notification( $bucket, %mine, events => [qw(s3:ObjectCreated:Put s3:ObjectCreated:Copy)], filters => undef );
  is( ids(), 'topic & more other queue mine', 'replaced' );
  like( $stored,
    qr/<Event>s3:ObjectCreated:Put<\/Event><Event>s3:ObjectCreated:Copy<\/Event><\/CloudFunctionConfiguration>/xsm, 'changed' );

  ok( $s3->delete_bucket_notification( $bucket, 'mine' ), 'delete' );
  is( $stored,                        $before, 'unchanged by delete' );
  is( $calls[-1]->{headers}->{$skip}, 'true',  'the others are not checked' );

  @calls = ();
  ok( !$s3->delete_bucket_notification( $bucket, 'mine' ), 'already deleted' );
  is( scalar @calls, 1, 'nothing is written' );

  # one request, because the old and the new one may overlap
  @calls = ();
  $s3->put_bucket_notification( $bucket, %mine, replaces => [qw(other missing)] );
  is( ids(),                                           'topic & more queue mine', 'take the place of another one' );
  is( scalar( grep { $_->{method} eq 'PUT' } @calls ), 1,                         'in one request' );

  done_testing;
};

########################################################################
subtest 'queue and special characters' => sub {
########################################################################
  $stored = $empty;

  my $prefix = "a & b <c>/\x{e9}\x{20ac}";

  $s3->put_bucket_notification(
    $bucket,
    id        => 'q',
    type      => 'sqs',
    queue_arn => 'arn:queue',
    events    => 's3:ObjectCreated:*',
    filters   => { suffix => '.pdf', prefix => $prefix },
  );

  is_deeply(
    $s3->get_bucket_notification_configuration($bucket),
    [ { id         => 'q',
        lambda_arn => q{},
        queue_arn  => 'arn:queue',
        topic_arn  => q{},
        events     => ['s3:ObjectCreated:*'],
        filters    => [ { name => 'prefix', value => $prefix }, { name => 'suffix', value => '.pdf' } ],
      }
    ],
    'stored'
  );

  $s3->put_bucket_notification( $bucket, %mine, filters => { prefix => q{} } );
  unlike( $stored, qr/<Id>mine.*<Filter>/xsm, 'an empty prefix is not sent' );

  done_testing;
};

########################################################################
subtest 'errors' => sub {
########################################################################
  $stored = $before;

  my %errors = (
    'id is required'             => { id         => undef },
    'type must be lambda or sqs' => { type       => 'sns' },
    'lambda_arn is required'     => { lambda_arn => undef },
    'queue_arn is required'      => { type       => 'sqs' },
    'events is required'         => { events     => [] },
    'replaces must be a list'    => { replaces   => 'other' },
  );

  foreach my $message ( sort keys %errors ) {
    @calls = ();
    eval { $s3->put_bucket_notification( $bucket, %mine, %{ $errors{$message} } ); };
    like( $EVAL_ERROR, qr/\A\Q$message\E/xsm, $message );
    is( scalar @calls, 0, 'nothing is sent' );
  }

  ok( !eval { $s3->put_bucket_notification( q{}, %mine ); }, 'no bucket' );
  ok( !eval { $s3->delete_bucket_notification($bucket); },   'no id' );

  # Reading must not fail quietly, or the others would be lost.
  foreach my $response (
    { status => 403, reason => 'Forbidden' },
    { status => 404, reason => 'Not Found' },
    { status => 200, reason => 'OK', content => q{} },
    { status => 200, reason => 'OK', content => '<html/>' },
  ) {
    $error = $response;
    @calls = ();
    my $name = join q{ }, @{$response}{qw(status reason)};
    ok( !eval { $s3->put_bucket_notification( $bucket, %mine ); },      "put: $name" );
    ok( !eval { $s3->delete_bucket_notification( $bucket, 'other' ); }, "delete: $name" );
    is( scalar( grep { $_->{method} ne 'GET' } @calls ), 0, 'nothing is written' );
  }

  done_testing;
};

done_testing;

1;
