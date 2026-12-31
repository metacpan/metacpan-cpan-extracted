#!/usr/bin/env perl

use strict;
use warnings;

use Amazon::S3::Lite;
use Digest::MD5 qw(md5);
use English qw(-no_match_vars);
use MIME::Base64 qw(encode_base64);
use Test::More;
use XML::Twig;

my $s3 = Amazon::S3::Lite->new(
  region                => 'us-east-1',
  aws_access_key_id     => 'test',
  aws_secret_access_key => 'test',
);

my $bucket = 'example-bucket';
my $owner  = '012345678901';
my $tags   = {
  CreatedBy   => 'App::FargateStack:example',
  Environment => 'dev',
  Empty       => q{},
  Unicode     => chr(0x00e9) . q{ & < >},
};

my ( @calls, $response );

########################################################################
sub root {
########################################################################
  my ($xml) = @_;

  return XML::Twig->new->parse($xml)->root;
}

########################################################################
sub parse_tags {
########################################################################
  my ($set) = @_;

  return { map { $_->first_child_text('Key') => $_->first_child('Value')->text } $set->children('Tag') };
}

{
  no warnings 'redefine';

  local *Amazon::S3::Lite::_request = sub {
    my ( $self, $method, $url, $headers, $body, $extra, $region ) = @_;

    push @calls, {
      method  => $method,
      url     => $url,
      headers => $headers,
      body    => $body,
      region  => $region,
    };

    return $response;
  };

  subtest 'tagged creation' => sub {
    $response = { status => 200, reason => 'OK' };

    ok $s3->create_bucket($bucket), 'ordinary us-east-1 create';
    is $calls[-1]->{body}, q{}, 'no untagged default region body';

    ok $s3->create_bucket( $bucket, tags => {} ), 'empty tags accepted';
    is $calls[-1]->{body}, q{}, 'no unnecessary configuration body';

    ok $s3->create_bucket( $bucket, tags => $tags ), 'create with tags in us-east-1';
    my $call = $calls[-1];
    is $call->{method}, 'PUT', 'create request';
    is $call->{url}, "https://s3.amazonaws.com/$bucket", 'bucket endpoint';
    is $call->{region}, 'us-east-1', 'default signing region';
    my $root = root( $call->{body} );
    is $root->gi, 'CreateBucketConfiguration', 'configuration root';
    ok !$root->first_child('LocationConstraint'), 'no us-east-1 location constraint';
    is_deeply parse_tags( $root->first_child('Tags') ), $tags, 'tags serialized without loss';
    ok !utf8::is_utf8( $call->{body} ), 'request body contains bytes';
    is $call->{headers}->{'Content-Length'}, length $call->{body}, 'byte length';

    ok $s3->create_bucket( $bucket, region => 'us-west-2', acl => 'private', tags => $tags ),
      'tagged regional creation';
    $call = $calls[-1];
    $root = root( $call->{body} );
    is $root->first_child_text('LocationConstraint'), 'us-west-2', 'regional constraint';
    is_deeply parse_tags( $root->first_child('Tags') ), $tags, 'regional tags';
    is $call->{headers}->{'x-amz-acl'}, 'private', 'ACL passed through';
    is $call->{region}, 'us-west-2', 'signing region override';

    ok $s3->create_bucket( $bucket, region => 'us-west-2' ), 'untagged regional creation';
    $root = root( $calls[-1]->{body} );
    is $root->first_child_text('LocationConstraint'), 'us-west-2', 'untagged region retained';
    ok !$root->first_child('Tags'), 'no tag element when omitted';
  };

  subtest 'bucket tag operations' => sub {
    $response = { status => 200, reason => 'OK' };
    my $before = scalar @calls;

    ok $s3->put_bucket_tagging( $bucket, $tags, expected_bucket_owner => $owner ), 'put tags';
    is scalar @calls, $before + 1, 'single request, no read or merge';
    my $call = $calls[-1];
    is $call->{method}, 'PUT', 'PUT operation';
    is $call->{url}, "https://s3.amazonaws.com/$bucket?tagging=", 'tagging subresource';
    is $call->{headers}->{'x-amz-expected-bucket-owner'}, $owner, 'owner header';
    is $call->{headers}->{'Content-Type'}, 'application/xml', 'XML content type';
    ok !utf8::is_utf8( $call->{body} ), 'body contains bytes';
    is $call->{headers}->{'Content-Length'}, length $call->{body}, 'byte length';
    is $call->{headers}->{'Content-MD5'}, encode_base64( md5($call->{body}), q{} ), 'MD5 of transmitted bytes';

    my $root = root( $call->{body} );
    is $root->gi, 'Tagging', 'tagging root';
    is_deeply parse_tags( $root->first_child('TagSet') ), $tags, 'encoded tag set';

    $response->{content} = $call->{body};
    is_deeply $s3->get_bucket_tagging( $bucket, expected_bucket_owner => $owner ), $tags, 'parsed tags';
    is $calls[-1]->{method}, 'GET', 'GET operation';
    is $calls[-1]->{url}, $call->{url}, 'same subresource';
    is $calls[-1]->{headers}->{'x-amz-expected-bucket-owner'}, $owner, 'owner header';

    $response->{content} = '<Tagging><TagSet/></Tagging>';
    is_deeply $s3->get_bucket_tagging($bucket), {}, 'empty tag set';
    ok !exists $calls[-1]->{headers}->{'x-amz-expected-bucket-owner'}, 'owner optional';

    $response = { status => 204, reason => 'No Content' };
    ok $s3->delete_bucket_tagging( $bucket, expected_bucket_owner => $owner ), 'delete tags';
    is $calls[-1]->{method}, 'DELETE', 'DELETE operation';
    is $calls[-1]->{url}, $call->{url}, 'only tagging subresource';
    is $calls[-1]->{headers}->{'x-amz-expected-bucket-owner'}, $owner, 'owner header';
  };

  subtest 'tag validation and errors' => sub {
    my $before = scalar @calls;

    foreach my $invalid ( undef, [], { q{} => 'value' }, { key => undef }, { key => [] }, { map { $_ => $_ } 1 .. 51 } ) {
      eval { $s3->put_bucket_tagging( $bucket, $invalid ); };
      like $EVAL_ERROR, qr/tag/xsmi, 'invalid tag set rejected';
    }
    eval { $s3->create_bucket( $bucket, tags => [] ); };
    like $EVAL_ERROR, qr/tag/xsmi, 'invalid create tags rejected';

    foreach my $invalid ( undef, q{}, '1234', '12345678901x', [] ) {
      eval { $s3->delete_bucket( $bucket, expected_bucket_owner => $invalid ); };
      like $EVAL_ERROR, qr/expected_bucket_owner/xsm, 'invalid owner rejected';
    }
    is scalar @calls, $before, 'validation failures issue no requests';

    $response = {
      status  => 404,
      reason  => 'Not Found',
      content => '<?xml version="1.0"?><Error><Code>NoSuchTagSet</Code></Error>',
    };
    is_deeply $s3->get_bucket_tagging($bucket), {}, 'missing tag set is not missing bucket';
    $response->{content} = '<?xml version="1.0"?><Error><Code>NoSuchBucket</Code></Error>';
    ok !defined $s3->get_bucket_tagging($bucket), 'missing bucket';

    $response->{content} = q{};
    eval { $s3->get_bucket_tagging($bucket); };
    like $EVAL_ERROR, qr/HTTP[ ]404/xsm, 'unknown 404 propagates';

    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_; };

    $response->{status} = 403;
    $response->{content} = '<?xml version="1.0"?><Error><Code>AccessDenied</Code></Error>';
    foreach my $operation (
      sub { $s3->get_bucket_tagging($bucket); },
      sub { $s3->put_bucket_tagging( $bucket, $tags ); },
      sub { $s3->delete_bucket_tagging($bucket); },
    ) {
      eval { $operation->(); };
      like $EVAL_ERROR, qr/HTTP[ ]403.*AccessDenied/xsm, 'authorization failure propagates with code';
    }

    is_deeply \@warnings, [], 'error with no Message produces no warnings';

    $response = {
      status  => 200,
      reason  => 'OK',
      content => '<Tagging><TagSet><Tag><Key>k</Key></Tag></TagSet></Tagging>',
    };
    eval { $s3->get_bucket_tagging($bucket); };
    like $EVAL_ERROR, qr/invalid[ ]tag/xsm, 'incomplete tag response rejected';
  };

  subtest 'expected owner on existing bucket methods' => sub {
    $response = {
      status  => 200,
      reason  => 'OK',
      content => '<ListBucketResult><Name>example-bucket</Name><KeyCount>0</KeyCount><MaxKeys>1</MaxKeys><IsTruncated>false</IsTruncated></ListBucketResult>',
    };
    my $listing = $s3->list_objects_v2( $bucket, max_keys => 1, expected_bucket_owner => $owner );
    is_deeply $listing->{objects}, [], 'current objects listed';
    is $calls[-1]->{headers}->{'x-amz-expected-bucket-owner'}, $owner, 'listing owner checked';

    $response = { status => 204, reason => 'No Content' };
    ok $s3->delete_bucket( $bucket, region => 'us-west-2', expected_bucket_owner => $owner ), 'guarded delete';
    is $calls[-1]->{headers}->{'x-amz-expected-bucket-owner'}, $owner, 'delete owner checked';
    is $calls[-1]->{region}, 'us-west-2', 'delete region retained';

    ok $s3->delete_bucket($bucket), 'unguarded delete remains supported';
    is_deeply $calls[-1]->{headers}, {}, 'no owner header when omitted';

    $response = { status => 403, reason => 'Forbidden' };
    eval { $s3->delete_bucket( $bucket, expected_bucket_owner => $owner ); };
    like $EVAL_ERROR, qr/HTTP[ ]403/xsm, 'delete authorization failure propagates';
  };

  subtest 'version listings and pagination' => sub {
    $response = {
      status  => 200,
      reason  => 'OK',
      content => <<'XML',
<ListVersionsResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Name>example-bucket</Name>
  <Prefix>logs/</Prefix>
  <IsTruncated>true</IsTruncated>
  <NextKeyMarker>logs/a&amp;b</NextKeyMarker>
  <NextVersionIdMarker>v+1/2=</NextVersionIdMarker>
  <Version>
    <Key>logs/a&amp;b</Key>
    <VersionId>null</VersionId>
    <IsLatest>false</IsLatest>
    <LastModified>2026-01-01T00:00:00Z</LastModified>
    <ETag>&quot;abc123&quot;</ETag>
    <Size>42</Size>
    <StorageClass>STANDARD</StorageClass>
    <Owner><ID>canonical-owner</ID></Owner>
  </Version>
  <DeleteMarker>
    <Key>logs/a&amp;b</Key>
    <VersionId>v+1/2=</VersionId>
    <IsLatest>true</IsLatest>
    <LastModified>2026-01-02T00:00:00Z</LastModified>
  </DeleteMarker>
  <CommonPrefixes><Prefix>logs/archive/</Prefix></CommonPrefixes>
</ListVersionsResult>
XML
    };

    my $result = $s3->list_object_versions( $bucket, prefix => 'logs/', max_keys => 3,
      expected_bucket_owner => $owner, delimiter => '/' );

    is $calls[-1]->{method}, 'GET', 'read-only operation';
    is $calls[-1]->{url}, "https://s3.amazonaws.com/$bucket?delimiter=%2F&max-keys=3&prefix=logs%2F&versions=", 'encoded query';
    is $calls[-1]->{headers}->{'x-amz-expected-bucket-owner'}, $owner, 'version listing owner checked';
    is $result->{bucket}, $bucket, 'bucket identity';
    is $result->{prefix}, 'logs/', 'prefix';
    is $result->{is_truncated}, 1, 'truncated';
    is_deeply $result->{versions}, [
      {
        key           => 'logs/a&b',
        version_id    => 'null',
        is_latest     => 0,
        last_modified => '2026-01-01T00:00:00Z',
        etag          => 'abc123',
        size          => 42,
        storage_class => 'STANDARD',
        owner_id      => 'canonical-owner',
        owner_name    => undef,
      },
    ], 'version details including null version';
    is_deeply $result->{delete_markers}, [
      {
        key           => 'logs/a&b',
        version_id    => 'v+1/2=',
        is_latest     => 1,
        last_modified => '2026-01-02T00:00:00Z',
      },
    ], 'delete marker distinct from version';
    is_deeply $result->{common_prefixes}, ['logs/archive/'], 'grouped prefixes';

    $response->{content} = '<ListVersionsResult><Name>example-bucket</Name><IsTruncated>false</IsTruncated></ListVersionsResult>';
    my $next = $s3->list_object_versions( $bucket, key_marker => $result->{next_key_marker},
      version_id_marker => $result->{next_version_id_marker}, expected_bucket_owner => $owner );
    is $calls[-1]->{url}, "https://s3.amazonaws.com/$bucket?key-marker=logs%2Fa%26b&version-id-marker=v%2B1%2F2%3D&versions=", 'both markers encoded';
    is_deeply $next->{versions}, [], 'empty version page';
    is_deeply $next->{delete_markers}, [], 'empty marker page';
    is $next->{is_truncated}, 0, 'complete page';
    ok !defined $next->{next_key_marker}, 'no next key marker';
    ok !defined $next->{next_version_id_marker}, 'no next version marker';

    foreach my $xml (
      '<Error><Code>InternalError</Code></Error>',
      '<ListVersionsResult><Name>other-bucket</Name><IsTruncated>false</IsTruncated></ListVersionsResult>',
      '<ListVersionsResult><Name>example-bucket</Name></ListVersionsResult>',
      '<ListVersionsResult><Name>example-bucket</Name><IsTruncated>true</IsTruncated></ListVersionsResult>',
      '<ListVersionsResult><Name>example-bucket</Name><IsTruncated>false</IsTruncated><DeleteMarker/></ListVersionsResult>',
    ) {
      $response->{content} = $xml;
      eval { $s3->list_object_versions($bucket); };
      ok $EVAL_ERROR, 'malformed version response rejected';
    }

    $response = { status => 404, reason => 'Not Found' };
    ok !defined $s3->list_object_versions($bucket), 'missing bucket';
    $response = { status => 403, reason => 'Forbidden' };
    eval { $s3->list_object_versions($bucket); };
    like $EVAL_ERROR, qr/HTTP[ ]403/xsm, 'listing authorization failure propagates';
  };
}

done_testing;

1;
