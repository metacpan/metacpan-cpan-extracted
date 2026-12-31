#!/usr/bin/env perl

use strict;
use warnings;

use Amazon::S3::Lite;
use Digest::MD5 qw(md5);
use English qw(-no_match_vars);
use JSON::PP;
use MIME::Base64 qw(encode_base64);
use Test::More;

my $s3 = Amazon::S3::Lite->new(
  region                => 'us-east-1',
  aws_access_key_id     => 'test',
  aws_secret_access_key => 'test',
);

my $bucket = 'example-bucket';
my $size   = 'x-amz-transition-default-minimum-object-size';

# A bucket that behaves like S3: a PUT replaces everything.
my ( %stored, @calls, $error );

########################################################################
sub request {
########################################################################
  my ( $self, $method, $url, $headers, $body ) = @_;

  push @calls, { method => $method, url => $url, headers => $headers, body => $body };

  return $error
    if $error;

  if ( $method eq 'PUT' ) {
    %stored = ( body => $body, headers => { $headers->{$size} ? ( $size => $headers->{$size} ) : () } );
    return { status => 200, reason => 'OK' };
  }

  if ( $method eq 'DELETE' ) {
    %stored = ();
    return { status => 204, reason => 'No Content' };
  }

  return { status => 200, reason => 'OK', content => $stored{body}, headers => $stored{headers} }
    if %stored;

  return { status => 404, reason => 'Not Found', content => '<Error><Code>NoSuchLifecycleConfiguration</Code></Error>' };
}

no warnings 'redefine';
local *Amazon::S3::Lite::_request = \&request;

my $mail = {
  ID         => 'expire-mail',
  Status     => 'Enabled',
  Filter     => { Prefix => 'incoming/' },
  Expiration => { Days   => 30 },
};

# Uses everything that AWS supports
my @others = (
  { ID     => 'archive & keep <all>',
    Status => 'Disabled',
    Filter => {
      And => {
        Prefix                => 'logs/' . chr 0xe9,
        Tags                  => [ { Key => 'a', Value => '1' }, { Key => 'b', Value => q{} } ],
        ObjectSizeGreaterThan => 500,
      },
    },
    Transitions => [ { Days => 30, StorageClass => 'STANDARD_IA' }, { Days => 90, StorageClass => 'GLACIER' } ],
    NoncurrentVersionTransitions => [ { NoncurrentDays => 5, NewerNoncurrentVersions => 2, StorageClass => 'GLACIER' } ],
    NoncurrentVersionExpiration    => { NoncurrentDays      => 60 },
    AbortIncompleteMultipartUpload => { DaysAfterInitiation => 7 },
  },
  { ID => 'one tag', Status => 'Enabled', Filter => { Tag => { Key => 'k', Value => 'v' } }, Expiration => { Days => 1 } },
  { ID => 'markers', Status => 'Enabled', Filter => {}, Expiration => { ExpiredObjectDeleteMarker => 'true' } },
  { ID => 'old style', Status => 'Enabled', Prefix => q{}, Expiration => { Date => '2027-01-01T00:00:00.000Z' } },
);

########################################################################
subtest 'configuration' => sub {
########################################################################
  is( $s3->get_bucket_lifecycle_configuration($bucket), undef, 'none yet' );
  is( $calls[-1]->{url}, "https://s3.amazonaws.com/$bucket?lifecycle=", 'url' );

  my $configuration = { Rules => [ @others, $mail ], TransitionDefaultMinimumObjectSize => 'varies_by_storage_class' };
  ok( $s3->put_bucket_lifecycle_configuration( $bucket, $configuration ), 'put' );

  my ( $headers, $body ) = @{ $calls[-1] }{qw(headers body)};
  is( $headers->{'Content-Length'}, length $body, 'length in bytes' );
  is( $headers->{'Content-MD5'}, encode_base64( md5($body), q{} ), 'digest' );
  like( $body, qr/<ID>archive\s&amp;\skeep\s&lt;all&gt;<\/ID>/xsm, 'escaped' );
  like( $body, qr/logs\/\xc3\xa9/xsm,                              'UTF-8' );

  is_deeply( $s3->get_bucket_lifecycle_configuration($bucket), $configuration, 'nothing is lost when it is read back' );

  ok( $s3->delete_bucket_lifecycle_configuration($bucket), 'delete' );
  is( $calls[-1]->{method}, 'DELETE', 'request' );

  done_testing;
};

########################################################################
subtest 'one rule' => sub {
########################################################################
  %stored = ();

  ok( $s3->put_bucket_lifecycle_rule( $bucket, $mail ), 'first rule' );
  is_deeply( $s3->get_bucket_lifecycle_configuration($bucket), { Rules => [$mail] }, 'stored' );

  $s3->put_bucket_lifecycle_configuration( $bucket,
    { Rules => [ $mail, @others ], TransitionDefaultMinimumObjectSize => 'varies_by_storage_class' } );

  my $changed = { %{$mail}, Expiration => { Days => 7 } };
  ok( $s3->put_bucket_lifecycle_rule( $bucket, $changed ), 'replace a rule' );
  is_deeply(
    $s3->get_bucket_lifecycle_configuration($bucket),
    { Rules => [ @others, $changed ], TransitionDefaultMinimumObjectSize => 'varies_by_storage_class' },
    'the rest is unchanged'
  );

  ok( $s3->delete_bucket_lifecycle_rule( $bucket, 'expire-mail' ), 'delete a rule' );
  is_deeply( $s3->get_bucket_lifecycle_configuration($bucket)->{Rules}, \@others, 'the rest is unchanged' );

  @calls = ();
  ok( !$s3->delete_bucket_lifecycle_rule( $bucket, 'expire-mail' ), 'already deleted' );
  is( scalar @calls, 1, 'nothing is written' );

  $s3->put_bucket_lifecycle_configuration( $bucket, { Rules => [$mail] } );
  ok( $s3->delete_bucket_lifecycle_rule( $bucket, 'expire-mail' ), 'delete the last rule' );
  is( $calls[-1]->{method}, 'DELETE', 'deletes the configuration' );

  $s3->put_bucket_lifecycle_rule( $bucket, { %{$mail}, Expiration => { ExpiredObjectDeleteMarker => JSON::PP::true } } );
  like( $calls[-1]->{body}, qr/<ExpiredObjectDeleteMarker>true</xsm, 'boolean' );

  done_testing;
};

########################################################################
subtest 'errors' => sub {
########################################################################
  my %without = map {
    my $name = $_;
    ( $name => { map { $_ => $mail->{$_} } grep { $_ ne $name } keys %{$mail} } );
  } qw(ID Status Filter);

  foreach my $name ( sort keys %without ) {
    @calls = ();
    eval { $s3->put_bucket_lifecycle_rule( $bucket, $without{$name} ); };
    like( $EVAL_ERROR, qr/must\shave\san?\s$name/xsm, "no $name" );
    is( scalar @calls, 0, 'nothing is sent' );
  }

  foreach my $configuration ( undef, {}, { Rules => [] }, { Rules => $mail }, [$mail], { Rules => ['x'] } ) {
    @calls = ();
    ok( !eval { $s3->put_bucket_lifecycle_configuration( $bucket, $configuration ); }, 'invalid configuration' );
    is( scalar @calls, 0, 'nothing is sent' );
  }

  ok( !eval { $s3->put_bucket_lifecycle_rule( $bucket, { %{$mail}, Transitions => { Days => 1 } } ); }, 'a list must be a list' );
  ok( !eval { $s3->get_bucket_lifecycle_configuration(q{}); }, 'no bucket' );

  # Reading must not fail quietly, or the other rules would be lost.
  foreach my $response (
    { status => 403, reason => 'Forbidden' },
    { status => 404, reason => 'Not Found', content => '<Error><Code>NoSuchBucket</Code></Error>' },
    )
  {
    $error = $response;
    @calls = ();
    ok( !eval { $s3->put_bucket_lifecycle_rule( $bucket, $mail ); }, "read fails: $response->{status}" );
    is( scalar( grep { $_->{method} ne 'GET' } @calls ), 0, 'nothing is written' );
  }

  done_testing;
};

done_testing;

1;
