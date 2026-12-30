use 5.016;
use strict;
use warnings;
use Test::More;
use JSON::PP ();
use MIME::Base64 ();
use PDL::ML::Cloud::Pretrained;

my @calls;
my $mock_http = sub {
    my ($method, $url, $opts) = @_;
    push @calls, { method => $method, url => $url, opts => $opts };
    return {
        success => 1,
        status  => 200,
        reason  => 'OK',
        content => JSON::PP::encode_json({ ok => 1 }),
    };
};

my $pre = PDL::ML::Cloud::Pretrained->new(
    project      => 'my-gcp-proj',
    access_token => 'pre-secret-tok',
    http_client  => $mock_http,
);

# annotate_image: gcs_uri, base64, bytes
$pre->annotate_image({ gcs_uri => 'gs://my-bucket/cat.jpg' }, ['LABEL_DETECTION']);
like($calls[-1]{url}, qr{\Ahttps://vision\.googleapis\.com/v1/images:annotate\z}, 'Vision URL');
is($calls[-1]{opts}{headers}{'X-Goog-User-Project'}, 'my-gcp-proj', 'X-Goog-User-Project sent on Vision');
my $body = JSON::PP::decode_json($calls[-1]{opts}{content});
is($body->{requests}[0]{image}{source}{gcsImageUri}, 'gs://my-bucket/cat.jpg', 'gcs_uri mapped');
is($body->{requests}[0]{features}[0]{type}, 'LABEL_DETECTION', 'string feature mapped');

$pre->annotate_image({ bytes => 'PNGDATA' }, [ { type => 'TEXT_DETECTION', maxResults => 5 } ]);
$body = JSON::PP::decode_json($calls[-1]{opts}{content});
is($body->{requests}[0]{image}{content}, MIME::Base64::encode_base64('PNGDATA', ''), 'bytes base64-encoded');

ok(!eval { $pre->annotate_image({ gcs_uri => 'gs://' }, ['LABEL_DETECTION']); 1 }, 'bare gs:// rejected');
ok(!eval { $pre->annotate_image({ gcs_uri => 'gs://b/k', base64 => 'AA' }, ['LABEL_DETECTION']); 1 }, 'multiple image keys rejected');
ok(!eval { $pre->annotate_image({ gcs_uri => 'gs://b/k', extra => 1 }, ['LABEL_DETECTION']); 1 }, 'unknown image key rejected');

# analyze_sentiment & analyze_entities
$pre->analyze_sentiment('PDL is great', language => 'en');
like($calls[-1]{url}, qr{\Ahttps://language\.googleapis\.com/v1/documents:analyzeSentiment\z}, 'analyzeSentiment URL');
is($calls[-1]{opts}{headers}{'X-Goog-User-Project'}, 'my-gcp-proj', 'X-Goog-User-Project sent on NL');
$body = JSON::PP::decode_json($calls[-1]{opts}{content});
is($body->{document}{language}, 'en', 'language forwarded in document');
is($body->{encodingType}, 'UTF8', 'default encodingType is UTF8');

$pre->analyze_entities('Google Cloud');
like($calls[-1]{url}, qr{\Ahttps://language\.googleapis\.com/v1/documents:analyzeEntities\z}, 'analyzeEntities URL');
ok(!eval { $pre->analyze_sentiment('hi', bogus => 1); 1 }, 'unknown analyze_sentiment option croaks');

# translate_text
$pre->translate_text('Hello', 'es', source_language => 'en');
like($calls[-1]{url}, qr{\Ahttps://translation\.googleapis\.com/v3/projects/my-gcp-proj/locations/global:translateText\z},
    'translateText URL uses default global location');
$body = JSON::PP::decode_json($calls[-1]{opts}{content});
is_deeply($body->{contents}, ['Hello'], 'string wrapped in arrayref');
is($body->{targetLanguageCode}, 'es', 'targetLanguageCode set');
is($body->{sourceLanguageCode}, 'en', 'sourceLanguageCode set');

ok(!eval { $pre->translate_text('Hello', 'bad lang!'); 1 }, 'invalid target_lang croaks');
ok(!eval { $pre->translate_text([], 'es'); 1 }, 'empty texts arrayref croaks');
ok(!eval { $pre->translate_text(['ok', undef], 'es'); 1 }, 'undef element in texts croaks');

# Token redaction
my $err_pre = PDL::ML::Cloud::Pretrained->new(
    project      => 'my-gcp-proj',
    access_token => 'pre-secret-xyz',
    http_client  => sub {
        return { success => 0, status => 403, reason => 'Forbidden', content => 'denied pre-secret-xyz' };
    },
);
eval { $err_pre->translate_text('Hi', 'fr') };
like($@, qr/Pretrained HTTP 403/, 'error includes Pretrained label');
unlike($@, qr/pre-secret-xyz/, 'error never leaks access_token');

done_testing;
