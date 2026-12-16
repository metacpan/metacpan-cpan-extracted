# vim: set ts=8 sts=2 sw=2 tw=100 et :
use strictures 2;
use 5.020;
use stable 0.031 'postderef';
use experimental 'signatures';
no autovivification warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';
no feature 'switch';
use utf8;
use open ':std', ':encoding(UTF-8)'; # force stdin, stdout, stderr into utf8

use lib 't/lib';
use Helper;
use JSON::Schema::Modern::Utilities 'jsonp';
use Clone 'clone';

my $doc_uri_rel = Mojo::URL->new('/api');
my $doc_uri = $doc_uri_rel->to_abs(Mojo::URL->new('http://example.com'));
$::TYPE = 'mojo';

subtest 'basic request validation with a v3.0.x OAD' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(<<'YAML'));
openapi: 3.0.3
info:
  title: Test API
  version: 1.2.3
components:
  schemas:
    basic_subschema:
      type: string
      enum: [ '20' ]
paths:
  /foo:
    post:
      parameters:
        - name: q
          in: query
          schema:
            $ref: '#/components/schemas/basic_subschema'
      requestBody:
        required: true
        content:
          '*/*':
            schema:
              not: {}
          application/json:
            schema:
              type: object
              properties:
                not_nullable:
                  type: string
                  nullable: false
                nullable:
                  type: string
                  nullable: true
      responses:      # required in 3.0, not in 3.1
        2XX:
          description: success
YAML

  my $request = request('POST', 'http://example.com/foo?q=1',
    [ 'Content-Type' => 'application/json' ], '{"nullable":1,"not_nullable":null}');
  is_equal(
    $openapi->validate_request($request)->TO_JSON,
    {
      valid => false,
      errors => [
        {
          instanceLocation => '/request/uri/query/q',
          keywordLocation => jsonp(qw(/paths /foo post parameters 0 schema $ref enum)),
          absoluteKeywordLocation => $doc_uri->clone->fragment('/components/schemas/basic_subschema/enum')->to_string,
          error => 'value does not match (from enum 0: strings not equal)',
        },
        {
          instanceLocation => '/request/body/content/not_nullable',
          keywordLocation => jsonp(qw(/paths /foo post requestBody content application/json schema properties not_nullable type)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo post requestBody content application/json schema properties not_nullable type)))->to_string,
          error => 'got null, not string',
        },
        {
          instanceLocation => '/request/body/content/nullable',
          keywordLocation => jsonp(qw(/paths /foo post requestBody content application/json schema properties nullable type)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo post requestBody content application/json schema properties nullable type)))->to_string,
          error => 'got integer, not string or null',
        },
        {
          instanceLocation => '/request/body/content',
          keywordLocation => jsonp(qw(/paths /foo post requestBody content application/json schema properties)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo post requestBody content application/json schema properties)))->to_string,
          error => 'not all properties are valid',
        },
      ],
    },
    'custom nullable handling in "type" keyword is correct',
  );

  $request = request('POST', 'http://example.com/foo',
    [ 'Content-Type' => 'application/json' ], '{"nullable":null,"not_nullable":"foo"}');
  is_equal(
    $openapi->validate_request($request)->TO_JSON,
    { valid => true },
    'all body properties are the correct type',
  );
};

subtest 'upgrading from 3.0' => sub {
  # example taken from https://learn.openapis.org/upgrading/v3.0-to-v3.1.html
  my $doc_3_0 = JSON::Schema::Modern::Document::OpenAPI->new(schema => decode_yaml(<<'YAML'));
---
openapi: 3.0.3
info:
  title: Test API
  version: 1.2.3
paths: {}   # only required in 3.0
components:
  schemas:
    my_schema:
      anyOf:
        - minimum: 1
          maximum: 2
          exclusiveMinimum: true
          exclusiveMaximum: true
          type: string
          nullable: true
          format: binary
        - nullable: false
        - nullable: true
        - type: string
          format: base64
        - enum: [ foo ]
        - enum: [ foo, bar ]
        - example: hello there
        - xml:
            attribute: true
        - xml:
            wrapped: true
        - minLength: 1
          allOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet'
        - minLength: 1
          anyOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet'
        - minLength: 1
          oneOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet'
        - minLength: 1
          anyOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
          oneOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
        - minLength: 1
          allOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
          anyOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
          oneOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet3'
        - minLength: 1
          allOf:
            - minLength: 2
          anyOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
          oneOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
        - minLength: 1
          allOf:
            - minLength: 2
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
          anyOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
          oneOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet3'
        - minLength: 1
          allOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
          anyOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
          oneOf:
            - minLength: 2
            - $ref: 'http://example.com/api#/components/schemas/Pet3'
  responses:
    responseA:
      description: ''    # only required up to 3.1
    responseB:
      description: a non-empty description
  requestBodies:
    file_upload:
      content:
        application/octet-stream:
          schema:
            type: string
            format: binary
YAML

  is_equal([ $doc_3_0->errors ], [], 'no errors in the original 3.0 document');

  like(
    dies { $doc_3_0->upgrade('3.1.foo') },
    qr/^new openapi version must be a dotted tuple or triple/,
    'die on invalid OAS version',
  );

  like(
    dies { $doc_3_0->upgrade('3.3.0') },
    qr/^\Qrequested upgrade to an unsupported version: 3.3.0\E/,
    'die on upgrading to version that is too high',
  );

  like(
    dies {
      my $doc_3_0 = JSON::Schema::Modern::Document::OpenAPI->new(schema => decode_yaml(OPENAPI_PREAMBLE."\npaths: {}\n"));
      $doc_3_0->upgrade('3.0.4');
    },
    qr/^\Qdowngrading is not supported\E/,
    'downgrading is not supported',
  );

  is_equal(
    my $schema_3_1 = $doc_3_0->upgrade('3.1'),
    my $expected_schema_3_1 = decode_yaml(<<'YAML'),
openapi: 3.1.2
info:
  title: Test API
  version: 1.2.3
components:
  schemas:
    my_schema:
      anyOf:
        - exclusiveMinimum: 1
          exclusiveMaximum: 2
          type: [ string, 'null' ]
          contentMediaType: application/octet-stream
        - {}
        - {}
        - type: string
          contentEncoding: base64
        - const: foo
        - enum: [ foo, bar ]
        - example: hello there
        - xml:
            attribute: true
        - xml:
            wrapped: true
        - minLength: 1
          $ref: 'http://example.com/api#/components/schemas/Pet'
        - minLength: 1
          $ref: 'http://example.com/api#/components/schemas/Pet'
        - minLength: 1
          $ref: 'http://example.com/api#/components/schemas/Pet'
        - minLength: 1
          allOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
        - minLength: 1
          allOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
            - $ref: 'http://example.com/api#/components/schemas/Pet3'
        - minLength: 1
          allOf:
            - minLength: 2
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
        - minLength: 1
          allOf:
            - minLength: 2
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
            - $ref: 'http://example.com/api#/components/schemas/Pet3'
        - minLength: 1
          allOf:
            - $ref: 'http://example.com/api#/components/schemas/Pet1'
            - $ref: 'http://example.com/api#/components/schemas/Pet2'
          oneOf:
            - minLength: 2
            - $ref: 'http://example.com/api#/components/schemas/Pet3'
  responses:
    responseA:
      description: ''    # only required up to 3.1
    responseB:
      description: a non-empty description
  requestBodies:
    file_upload:
      content:
        application/octet-stream: {}
YAML
    'upgrade to 3.1',
  );

  my $doc_3_1 = JSON::Schema::Modern::Document::OpenAPI->new(schema => $schema_3_1);
  is_equal([ $doc_3_1->errors ], [], 'no errors in the converted 3.0->3.1 document');

  bail_if_not_passing;

  $expected_schema_3_1->{openapi} = '3.1.1';
  is_equal(
    $doc_3_0->upgrade('3.1.1'),
    $expected_schema_3_1,
    'upgrade to an explicit version less than the current maximum point version',
  );

  my $expected_schema_3_2 = clone($schema_3_1);
  $expected_schema_3_2->{openapi} = SUPPORTED_OAD_VERSIONS->[-1];
  delete $expected_schema_3_2->{components}{responses}{responseA}{description};
  splice $expected_schema_3_2->{components}{schemas}{my_schema}{anyOf}->@*, 6, 3,
    { examples => [ 'hello there' ] },
    { xml => { nodeType => 'attribute' } },
    { xml => { nodeType => 'element' } };

  is_equal(
    my $schema_3_2 = $doc_3_0->upgrade('3.2'),
    $expected_schema_3_2,
    'upgrade to from 3.0 to 3.2',
  );

  my $doc_3_2 = JSON::Schema::Modern::Document::OpenAPI->new(schema => $schema_3_2);
  is_equal([ $doc_3_2->errors ], [], 'no errors in the converted 3.0->3.2 document');

  is_equal(
    $schema_3_2 = $doc_3_1->upgrade('3.2'),
    $expected_schema_3_2,
    'upgrade to from 3.1 to 3.2',
  );

  $doc_3_2 = JSON::Schema::Modern::Document::OpenAPI->new(schema => $schema_3_2);
  is_equal([ $doc_3_2->errors ], [], 'no errors in the converted 3.1->3.2 document');


  $doc_3_0 = JSON::Schema::Modern::Document::OpenAPI->new(schema => decode_yaml(<<'YAML'));
---
openapi: 3.0.3
info:
  title: Test API
  version: 1.2.3
components:
  responses:
    default:              # this MUST NOT be removed
      description: ''
paths:
  /foo:
    get:
      responses:          # this should be removed
        default:
          description: ''
  /bar:
    post:
      responses:          # this could be removed, but we'll leave it
        default:
          description: ''
        '2XX':
          description: ''
YAML

  is_equal([ $doc_3_0->errors ], [], 'no errors in the original 3.0 document');

  is_equal(
    $schema_3_2 = $doc_3_0->upgrade('3.2'),
    decode_yaml(<<'YAML'),
openapi: 3.2.1
info:
  title: Test API
  version: 1.2.3
components:
  responses:
    default: {}
paths:
  /foo:
    get: {}
  /bar:
    post:
      responses:
        default: {}
        '2XX': {}
YAML
    'upgrading "responses" to from 3.0 to 3.2 removes all unnecessary fields',
  );
};

subtest 'proof of concept for a null definition in 3.0' => sub {
  # see https://github.com/OAI/OpenAPI-Specification/issues/1368
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(<<'YAML'));
---
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
paths:
  /test1:
    post:
      requestBody:
        required: true
        content:
          application/json:
            schema:
              $ref: '#/components/schemas/NullablePet_1'
      responses:
        2XX:
          description: success
  /test2:
    post:
      requestBody:
        required: true
        content:
          application/json:
            schema:
              $ref: '#/components/schemas/NullablePet_2'
      responses:
        2XX:
          description: success
components:
  schemas:
    Pet:
      type: object
      properties:
        id:
          type: integer
    null_1:
      allOf:
        - type: string
          nullable: true
        - type: object
          nullable: true
    null_2:
      enum: [ null ]
    NullablePet_1:
      anyOf:
        - $ref: "#/components/schemas/Pet"
        - $ref: "#/components/schemas/null_1"
    NullablePet_2:
      anyOf:
        - $ref: "#/components/schemas/Pet"
        - $ref: "#/components/schemas/null_2"
YAML

  my $request = request('POST', 'http://example.com/test1',
    [ 'Content-Type' => 'application/json' ], 'null');

  is_equal(
    $openapi->validate_request($request)->TO_JSON,
    { valid => true },
    'null is an acceptable payload with the first null type',
  );

  $request = request('POST', 'http://example.com/test2',
    [ 'Content-Type' => 'application/json' ], 'null');

  is_equal(
    $openapi->validate_request($request)->TO_JSON,
    { valid => true },
    'null is an acceptable payload with the second null type',
  );
};

done_testing;
