# vim: set ts=8 sts=2 sw=2 tw=100 et :
use strictures 2;
use stable 0.031 'postderef';
use experimental 'signatures';
no autovivification warn => qw(fetch store exists delete);
use if "$]" < 5.025002, experimental => 'lexical_subs';
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';
no feature 'switch';
use utf8;
use open ':std', ':encoding(UTF-8)'; # force stdin, stdout, stderr into utf8

use Test::Memory::Cycle;
use lib 't/lib';
use Helper;
use JSON::Schema::Modern::Utilities 'jsonp';
use Test::Needs;

subtest 'basic document validation' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => OAD_VERSION,
      info => {
        title => 'my title',
        version => '1.2.3',
        contact => { url => 'ಠ_ಠ' },
      },
      map +($_ => 'not an object'), qw(servers security tags externalDocs),
    },
  );
  my $iter = 0;
  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      (map +{
        instanceLocation => '',
        keywordLocation => '/anyOf/'.$iter.'/required',
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{+OAS_VERSION}.'#/anyOf/'.$iter++.'/required',
        error => 'object is missing property: '.$_,
      }, qw(paths components webhooks)),
      {
        instanceLocation => '',
        keywordLocation => '/anyOf',
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{+OAS_VERSION}.'#/anyOf',
        error => 'no subschemas are valid',
      },
      do {
        my @e = (map +{
          instanceLocation => '/'.$_,
          keywordLocation => ignore,  # a $defs somewhere
          absoluteKeywordLocation => ignore,
          error => re(qr/^got string, not (object|array)\z/),
        }, qw(externalDocs security servers tags));
        splice @e, 1, 0,
          {
            instanceLocation => '/info/contact/url',
            keywordLocation => ignore,  # a $defs somewhere
            absoluteKeywordLocation => ignore,
            error => 'not a valid uri-reference string',
          },
          {
            instanceLocation => '/info/contact',
            keywordLocation => ignore,  # a $defs somewhere
            absoluteKeywordLocation => ignore,
            error => 'not all properties are valid',
          },
          {
            instanceLocation => '/info',
            keywordLocation => ignore,  # a $defs somewhere
            absoluteKeywordLocation => ignore,
            error => 'not all properties are valid',
          };
        @e;
      },
      {
        instanceLocation => '',
        keywordLocation => '/properties',
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{+OAS_VERSION}.'#/properties',
        error => 'not all properties are valid',
      },
    ],
    'missing paths (etc), and bad types for top level fields',
  );

  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors');
'': object is missing property: paths
'': object is missing property: components
'': object is missing property: webhooks
'': no subschemas are valid
'/externalDocs': got string, not object
'/info/contact/url': not a valid uri-reference string
'/info/contact': not all properties are valid
'/info': not all properties are valid
'/security': got string, not array
'/servers': got string, not array
'/tags': got string, not array
'': not all properties are valid
ERRORS

  memory_cycle_ok($doc, 'no leaks in the document object');

  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => OAD_VERSION,
      info => {
        title => 'my title',
        version => '1.2.3',
      },
      map +($_ => 'not an object'), qw(paths webhooks components),
    },
  );
  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      (map +{
        instanceLocation => '/'.$_,
        keywordLocation => ignore,  # a $defs somewhere
        absoluteKeywordLocation => ignore,
        error => 'got string, not object',
      }, qw(components paths webhooks)),
      {
        instanceLocation => '',
        keywordLocation => '/properties',
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{+OAS_VERSION}.'#/properties',
        error => 'not all properties are valid',
      },
    ],
    'bad types for paths, webhooks, components',
  );
  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors');
'/components': got string, not object
'/paths': got string, not object
'/webhooks': got string, not object
'': not all properties are valid
ERRORS

  memory_cycle_ok($doc, 'no leaks in the document object');
};

subtest '/paths correctness' => sub {
  my sub p (@names) {
    return +{
      parameters => [
        map +{ in => 'path', name => $_, required => true, schema => {} }, @names,
      ]
    }
  }
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => OAD_VERSION,
      info => {
        title => 'my title',
        version => '1.2.3',
      },
      paths => {
        '/a/{a}' => p('a'),
        '/a/{b}' => p('b'),
        '/b/{a}/hi/{yes}' => p(qw(a yes)),
        '/b/{b}/hi/{yes}' => p(qw(b yes)),
        '/b/{x}/hi/{no}' => p(qw(x no)),
        '/c/{c}/d/{c}/e/{e}/f/{e}' => p(qw(c e)),
        '/d/{d}.d' => p('d'),               # valid
        '/e/{e{}' => {},                    # invalid         } for the editor
        'x-{alpha}' => p('alpha'),
        'x-{beta}' => p('beta'),
        'x-{foo}-{foo}' => p('foo'),
        '/{foo}{bar}' => p(qw(foo bar)),    # valid, but inadvised
        '/{foo}-{bar}' => p(qw(foo bar)),   # valid
        '/{foo}%20{bar}' => p(qw(foo bar)), # valid
        '/f/?/g' => {},                     # invalid
        '/h/#/i' => {},                     # invalid
        '/j/{foo?bar}' => p('foo?bar'),     # valid, but weird
        '/k/{foo#bar}' => p('foo#bar'),     # valid, but weird
        '/läst/{id}' => p('id'),            # invalid
        '/{foo}%2f{bar}' => p(qw(foo bar)), # valid
        '/z%21' => {},                      # invalid (%21 should be unescaped as !)
      },
    },
  );

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/paths/~1a~1{b}',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1a~1{b}')->to_string,
        error => 'duplicate of templated path "/a/{a}"',
      },
      {
        keywordLocation => '/paths/~1b~1{b}~1hi~1{yes}',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1b~1{b}~1hi~1{yes}')->to_string,
        error => 'duplicate of templated path "/b/{a}/hi/{yes}"',
      },
      {
        keywordLocation => '/paths/~1b~1{x}~1hi~1{no}',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1b~1{x}~1hi~1{no}')->to_string,
        error => 'duplicate of templated path "/b/{a}/hi/{yes}"',
      },
      {
        keywordLocation => '/paths/~1c~1{c}~1d~1{c}~1e~1{e}~1f~1{e}',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1c~1{c}~1d~1{c}~1e~1{e}~1f~1{e}')->to_string,
        error => 'duplicate path template variable "c"',
      },
      {
        keywordLocation => '/paths/~1c~1{c}~1d~1{c}~1e~1{e}~1f~1{e}',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1c~1{c}~1d~1{c}~1e~1{e}~1f~1{e}')->to_string,
        error => 'duplicate path template variable "e"',
      },
      (map +{
        keywordLocation => jsonp('/paths', $_),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#'.jsonp('/paths', $_))->to_string,
        error => 'invalid path template "'.$_.'"',
      }, '/e/{e{}', '/f/?/g', '/h/#/i', '/läst/{id}'), # } for the editor
      {
        keywordLocation => '/paths/~1z%21',
        absoluteKeywordLocation => 'http://localhost:1234/api#/paths/~1z%2521',
        error => 'improperly encoded character "%21" in path "/z%21"',
      },
    ],
    'duplicate paths or template variables are not permitted',
  );

  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors');
'/paths/~1a~1{b}': duplicate of templated path "/a/{a}"
'/paths/~1b~1{b}~1hi~1{yes}': duplicate of templated path "/b/{a}/hi/{yes}"
'/paths/~1b~1{x}~1hi~1{no}': duplicate of templated path "/b/{a}/hi/{yes}"
'/paths/~1c~1{c}~1d~1{c}~1e~1{e}~1f~1{e}': duplicate path template variable "c"
'/paths/~1c~1{c}~1d~1{c}~1e~1{e}~1f~1{e}': duplicate path template variable "e"
'/paths/~1e~1{e{}': invalid path template "/e/{e{}"
'/paths/~1f~1?~1g': invalid path template "/f/?/g"
'/paths/~1h~1#~1i': invalid path template "/h/#/i"
'/paths/~1läst~1{id}': invalid path template "/läst/{id}"
'/paths/~1z%21': improperly encoded character "%21" in path "/z%21"
ERRORS
  # } for the editor

  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  parameters:
    a:
      name: a
      in: path
      schema: {}
      required: true
  pathItems:
    d: {}               # no parameters here, but we don't detect this until runtime
paths:
  /a/{a}:
    parameters:
      - name: b         # a is missing; b is extraneous
        in: path
        schema: {}
        required: true
    get: {}
  /b/{b}:               # b is missing
    parameters:
      - name: x
        in: query
        schema: {}
    get: {}
  /c/{c}:               # c is missing
    get:
      parameters: []
  /d/{d}:               # entire parameter structure is missing
    get: {}
  /e/{e}:
    get: {}             # no parameters for get operation
    post:
      parameters:
        - name: e       # this parameter is okay
          in: path
          required: true
          schema: {}
  /f/{f}:
    get: {}             # no parameters for get operation
    additionalOperations:
      FOO:
        parameters:
          - name: f     # this parameter is okay
            in: path
            required: true
            schema: {}
          - name: g     # g is extraneous
            in: path
            schema: {}
            required: true

  # cases we do not check until runtime
  /x/{x}:
    parameters:
      - $ref: '#/components/parameters/a'   # wrong ref, but we don't check it
  /y/{y}:
    $ref: '#/components/pathItems/d'
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => jsonp(qw(/paths /a/{a} parameters)),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1a~1{a}/parameters')->to_string,
        error => 'missing path parameter for template variable "a"',
      },
      {
        keywordLocation => jsonp(qw(/paths /a/{a} parameters 0)),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1a~1{a}/parameters/0')->to_string,
        error => 'parameter "b" has no corresponding path template variable',
      },
      {
        keywordLocation => jsonp(qw(/paths /b/{b} parameters)),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1b~1{b}/parameters')->to_string,
        error => 'missing path parameter for template variable "b"',
      },
      {
        keywordLocation => jsonp(qw(/paths /c/{c})),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1c~1{c}')->to_string,
        error => 'missing path parameter for template variable "c"',
      },
      {
        keywordLocation => jsonp(qw(/paths /d/{d})),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1d~1{d}')->to_string,
        error => 'missing path parameter for template variable "d"',
      },
      {
        keywordLocation => jsonp(qw(/paths /e/{e})),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1e~1{e}')->to_string,
        error => 'missing path parameter for template variable "e"',
      },
      {
        keywordLocation => jsonp(qw(/paths /f/{f})),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1f~1{f}')->to_string,
        error => 'missing path parameter for template variable "f"',
      },
      {
        keywordLocation => jsonp(qw(/paths /f/{f} additionalOperations FOO parameters 1)),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1f~1{f}/additionalOperations/FOO/parameters/1')->to_string,
        error => 'parameter "g" has no corresponding path template variable',
      },
    ],
    'mismatched paths and path parameters are detected, when $refs are not involved',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /a:
    parameters:
      - name: x
        in: query
        schema: {}
      - name: x       # duplicate query
        in: query
        schema: {}
      - name: X       # not a duplicate query
        in: query
        schema: {}
      - name: FOO
        in: header
        schema: {}
      - name: foo      # duplicate header
        in: header
        schema: {}
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => jsonp(qw(/paths /a parameters 1)),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1a/parameters/1')->to_string,
        error => 'duplicate query parameters found with name "x"',
      },
      {
        keywordLocation => jsonp(qw(/paths /a parameters 4)),
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/paths/~1a/parameters/4')->to_string,
        error => 'duplicate header parameters found with name "Foo"',
      },
    ],
    'duplicate parameters are reported when adjacent',
  );
};

subtest 'extract operationIds and identify duplicates' => sub {
  my $yaml = OPENAPI_PREAMBLE.<<'YAML';
components:
  callbacks:
    callback_a:
      $url_a:
        patch:
          operationId: operation_id_a
          callbacks:
            callback_z:
              $url_z:
                delete:
                  operationId: operation_id_z
  pathItems:
    path_item_c:
      get:
        operationId: operation_id_c
        callbacks:
          callback_d:
            $url_d:
              patch:
                operationId: operation_id_d
paths:
  /foo:
    post:
      operationId: operation_id_e
      callbacks:
        callback_f:
          $url_f:
            patch:
              operationId: operation_id_f
webhooks:
  webhook_b:
    put:
      operationId: operation_id_b
YAML

  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml($yaml),
  );

  is_equal([ $doc->errors ], [], 'no errors when parsing this document');
  is_equal(
    $doc->_operationIds,
    {
      operation_id_a => '/components/callbacks/callback_a/$url_a/patch',
      operation_id_b => '/webhooks/webhook_b/put',
      operation_id_c => '/components/pathItems/path_item_c/get',
      operation_id_d => '/components/pathItems/path_item_c/get/callbacks/callback_d/$url_d/patch',
      operation_id_e => '/paths/~1foo/post',
      operation_id_f => '/paths/~1foo/post/callbacks/callback_f/$url_f/patch',
      operation_id_z => '/components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete',
    },
    'extracted the correct location of all operationIds',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml($yaml =~ s/operation_id_[a-z]/operation_id_dupe/gr),
  );

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [ map +{
        keywordLocation => $_.'/operationId',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#'.$_.'/operationId')->to_string,
        error => 'duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete',
      },
      (
        # sorted alphabetically, longer paths before shorter ones
        #'/components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete',
        '/components/callbacks/callback_a/$url_a/patch',
        '/components/pathItems/path_item_c/get/callbacks/callback_d/$url_d/patch',
        '/components/pathItems/path_item_c/get',
        '/paths/~1foo/post/callbacks/callback_f/$url_f/patch',
        '/paths/~1foo/post',
        '/webhooks/webhook_b/put',
      )
    ],
    'duplicate operationIds all identified',
  );

  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors');
'/components/callbacks/callback_a/$url_a/patch/operationId': duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete
'/components/pathItems/path_item_c/get/callbacks/callback_d/$url_d/patch/operationId': duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete
'/components/pathItems/path_item_c/get/operationId': duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete
'/paths/~1foo/post/callbacks/callback_f/$url_f/patch/operationId': duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete
'/paths/~1foo/post/operationId': duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete
'/webhooks/webhook_b/put/operationId': duplicate of operationId at /components/callbacks/callback_a/$url_a/patch/callbacks/callback_z/$url_z/delete
ERRORS


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    path_item:
      get:
        operationId: my_operation_id
  links:
    my_link:
      operationId: my_operation
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/links/my_link/operationId',
        absoluteKeywordLocation => 'http://localhost:1234/api#/components/links/my_link/operationId',
        error => 'operationId "my_operation" is not defined',
      },
    ],
    'unknown link operationId is identified',
  );
};

subtest 'bad subschemas' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  schemas:
    alpha_schema:
      $id: alpha
      not:
        minimum: not a number
YAML

  cmp_result(
    [ $doc->errors ],
    [
      methods(
        keyword_location => '/components/schemas/alpha_schema/not/minimum',
        absolute_keyword_location => str('http://localhost:1234/alpha#/not/minimum'),
        error => 'minimum value is not a number',
        mode => 'traverse',
      ),
    ],
    'subschemas identified during traverse pass, and error found',
  );

  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors use the instance locations');
'/components/schemas/alpha_schema/not/minimum': minimum value is not a number
ERRORS

  memory_cycle_ok($doc, 'no leaks in the document object');
};

subtest 'find identifiers, subschemas and other entities' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  schemas:
    alpha:
      properties:
        alpha1:
          $id: alpha_id
        alpha2:
          $comment: this collision will be found by JSM as it is in the same subschema
          $id: alpha_id
        alpha3:
          $anchor: alpha_anchor
        alpha4:
          $comment: this collision will be found by JSM as it is in the same subschema
          $anchor: alpha_anchor
    beta:
      properties:
        beta1:
          $comment: this collision will not be found until JSMDO combines extracted identifiers together
          $id: alpha_id
        beta2:
          $comment: ditto
          $anchor: alpha_anchor
        beta3:
          $id: beta_id
    gamma:
      properties:
        gamma1:
          $comment: this will collide with beta3
          $id: beta_id
        gamma2:
          $comment: this will collide with alpha3
          $anchor: alpha_anchor
YAML

  cmp_result(
    [ $doc->errors ],
    [
      methods(
        keyword_location => '/components/schemas/alpha/properties/alpha2/$id',
        error => 'duplicate canonical uri "http://localhost:1234/alpha_id" found (original at path "/components/schemas/alpha/properties/alpha1")',
        mode => 'traverse',
      ),
      methods(
        keyword_location => '/components/schemas/alpha/properties/alpha4/$anchor',
        error => 'duplicate anchor uri "http://localhost:1234/api#alpha_anchor" found (original at path "/components/schemas/alpha/properties/alpha3")',
        mode => 'traverse',
      ),
      methods(
        keyword_location => '/components/schemas/beta/properties/beta1',
        error => 'duplicate canonical uri "http://localhost:1234/alpha_id" found (original at path "/components/schemas/alpha/properties/alpha1")',
        mode => 'traverse',
      ),
      methods(
        keyword_location => '/components/schemas/beta/properties/beta2',
        error => 'duplicate anchor uri "http://localhost:1234/api#alpha_anchor" found (original at path "/components/schemas/alpha/properties/alpha3")',
        mode => 'traverse',
      ),
      methods(
        keyword_location => '/components/schemas/gamma/properties/gamma2',
        error => 'duplicate anchor uri "http://localhost:1234/api#alpha_anchor" found (original at path "/components/schemas/alpha/properties/alpha3")',
        mode => 'traverse',
      ),
      methods(
        keyword_location => '/components/schemas/gamma/properties/gamma1',
        error => 'duplicate canonical uri "http://localhost:1234/beta_id" found (original at path "/components/schemas/beta/properties/beta3")',
        mode => 'traverse',
      ),
    ],
    'identifier collisions within the document are found, even those between subschemas',
  );

  memory_cycle_ok($doc, 'no leaks in the document object');


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    metaschema_uri => DEFAULT_METASCHEMA->{+OAS_VERSION},  # needed to override $schema
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  schemas:                  # entity 0
    beta_schema:
      $id: beta
      not:
        $id: gamma
        $schema: https://json-schema.org/draft/2019-09/schema
    anchor1:
      $anchor: anchor1
    anchor2:
      $anchor: anchor2
  responses:                # entity 1
    my_response4:
      content:
        text/plain:
          schema:
            $comment: nothing to see here
  parameters:               # entity 2
    my_param1:
      name: param1
      in: query
      schema:
        $id: parameter1_id
        properties:
          foo:
            $anchor: anchor3
        additionalProperties: false
      examples:
        my_example:
          $ref: '#/components/examples/my_example'
    my_param2:
      name: param2
      in: query
      content:
        text/plain:
          $ref: '#/components/mediaTypes/media_type_0'
    my_param3:
      name: param3
      in: query
      schema: false
  examples:                 # entity 3
    my_example:
      summary: an example
      value: foo
  requestBodies:            # entity 4
    my_body:
      content:
        text/plain:
          schema:
            $id: pathItem0_get_requestBody_id
  headers:                  # entity 5
    my_header:
      schema: {}
  securitySchemes:          # entity 6
    my_security:
      type: http
      scheme: bearer
  links:                    # entity 7
    my_link:
      operationId: my_operation
  callbacks:                # entity 8
    my_callback:
      '{$request.query.queryUrl}':
        $ref: '#/components/pathItems/path0'
  pathItems:                # entity 9
    path0:
      parameters:
        - name: param0
          in: query
          schema:
            $id: pathItem0_param_id
        # TODO param2 with content/media_type_0
      get:
        operationId: my_operation
        parameters:
          - name: param1
            in: query
            schema:
              $id: pathItem0_get_param_id
        requestBody:
          $ref: '#/components/requestBodies/my_body'
        responses:
          200:
            content:
              text/plain:
                schema:
                  $id: pathItem0_get_responses2_id
              application/json:
                schema: {}
          default:
            $ref: '#/components/responses/my_response4'
        callbacks:
          my_callback:
            '{$request.query.queryUrl}':
              post: {}
  mediaTypes:               # entity 10
    media_type_0:
      schema:
        $id: parameter2_id
paths:
  /foo/alpha: {}
  /foo/beta: {}
webhooks:
  foo: {}
  bar: {}
YAML

  is_equal([ $doc->errors ], [], 'no errors when parsing this document');
  cmp_result(
    my $index = { $doc->resource_index },
    {
      'http://localhost:1234/api' => {
        path => '',
        canonical_uri => str('http://localhost:1234/api'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
        anchors => {
          anchor1 => {
            path => '/components/schemas/anchor1',
            canonical_uri => str('http://localhost:1234/api#/components/schemas/anchor1'),
          },
          anchor2 => {
            path => '/components/schemas/anchor2',
            canonical_uri => str('http://localhost:1234/api#/components/schemas/anchor2'),
          },
        },
      },
      'http://localhost:1234/beta' => {
        path => '/components/schemas/beta_schema',
        canonical_uri => str('http://localhost:1234/beta'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
      },
      'http://localhost:1234/gamma' => {
        path => '/components/schemas/beta_schema/not',
        canonical_uri => str('http://localhost:1234/gamma'),
        specification_version => 'draft2019-09',
        vocabularies => bag(map 'JSON::Schema::Modern::Vocabulary::'.$_,
          qw(Core Applicator Validation FormatAnnotation Content MetaData)), # overridden "$schema" keyword
      },
      'http://localhost:1234/parameter1_id' => {
        path => '/components/parameters/my_param1/schema',
        canonical_uri => str('http://localhost:1234/parameter1_id'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
        anchors => {
          anchor3 => {
            path => '/components/parameters/my_param1/schema/properties/foo',
            canonical_uri => str('http://localhost:1234/parameter1_id#/properties/foo'),
          },
        },
      },
      'http://localhost:1234/parameter2_id' => {
        path => '/components/mediaTypes/media_type_0/schema',
        canonical_uri => str('http://localhost:1234/parameter2_id'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
      },
      'http://localhost:1234/pathItem0_param_id' => {
        path => '/components/pathItems/path0/parameters/0/schema',
        canonical_uri => str('http://localhost:1234/pathItem0_param_id'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
      },
      'http://localhost:1234/pathItem0_get_param_id' => {
        path => '/components/pathItems/path0/get/parameters/0/schema',
        canonical_uri => str('http://localhost:1234/pathItem0_get_param_id'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
      },
      'http://localhost:1234/pathItem0_get_requestBody_id' => {
        path => '/components/requestBodies/my_body/content/text~1plain/schema',
        canonical_uri => str('http://localhost:1234/pathItem0_get_requestBody_id'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
      },
      'http://localhost:1234/pathItem0_get_responses2_id' => {
        path => '/components/pathItems/path0/get/responses/200/content/text~1plain/schema',
        canonical_uri => str('http://localhost:1234/pathItem0_get_responses2_id'),
        specification_version => 'draft2020-12',
        vocabularies => bag(OAS_VOCABULARIES->@*),
      },
    },
    'subschema resources are correctly identified in the document',
  );

  is_equal(
    $doc->_entities,
    {
      '/components/headers/my_header/schema' => 0,
      '/components/mediaTypes/media_type_0/schema' => 0,
      '/components/parameters/my_param1/schema' => 0,
      '/components/parameters/my_param1/schema/additionalProperties' => 0,
      '/components/parameters/my_param1/schema/properties/foo' => 0,
      '/components/parameters/my_param3/schema' => 0,
      '/components/pathItems/path0/get/parameters/0/schema' => 0,
      '/components/pathItems/path0/get/responses/200/content/text~1plain/schema' => 0,
      '/components/pathItems/path0/get/responses/200/content/application~1json/schema' => 0,
      '/components/pathItems/path0/parameters/0/schema' => 0,
      '/components/requestBodies/my_body/content/text~1plain/schema' => 0,
      '/components/responses/my_response4/content/text~1plain/schema' => 0,
      '/components/schemas/anchor1' => 0,
      '/components/schemas/anchor2' => 0,
      '/components/schemas/beta_schema' => 0,
      '/components/schemas/beta_schema/not' => 0,
      '/components/pathItems/path0/get/responses/200' => 1,
      '/components/pathItems/path0/get/responses/default' => 1,
      '/components/responses/my_response4' => 1,
      '/components/parameters/my_param1' => 2,
      '/components/parameters/my_param2' => 2,
      '/components/parameters/my_param3' => 2,
      '/components/pathItems/path0/get/parameters/0' => 2,
      '/components/pathItems/path0/parameters/0' => 2,
      '/components/examples/my_example' => 3,
      '/components/parameters/my_param1/examples/my_example' => 3,
      '/components/pathItems/path0/get/requestBody' => 4,
      '/components/requestBodies/my_body' => 4,
      '/components/headers/my_header' => 5,
      '/components/securitySchemes/my_security' => 6,
      '/components/links/my_link' => 7,
      '/components/callbacks/my_callback' => 8,
      '/components/pathItems/path0/get/callbacks/my_callback' => 8,
      '/components/callbacks/my_callback/{$request.query.queryUrl}' => 9,
      '/components/pathItems/path0' => 9,
      '/components/pathItems/path0/get/callbacks/my_callback/{$request.query.queryUrl}' => 9,
      '/paths/~1foo~1alpha' => 9,
      '/paths/~1foo~1beta' => 9,
      '/webhooks/bar' => 9,
      '/webhooks/foo' => 9,
      '/components/mediaTypes/media_type_0' => 10,
      '/components/parameters/my_param2/content/text~1plain' => 10,
      '/components/pathItems/path0/get/responses/200/content/text~1plain' => 10,
      '/components/pathItems/path0/get/responses/200/content/application~1json' => 10,
      '/components/requestBodies/my_body/content/text~1plain' => 10,
      '/components/responses/my_response4/content/text~1plain' => 10,
      '/components/pathItems/path0/get' => 11,
      '/components/pathItems/path0/get/callbacks/my_callback/{$request.query.queryUrl}/post' => 11,
    },
    'all entity locations are identified',
  );

  memory_cycle_ok($doc, 'no leaks in the document object');
};

subtest 'invalid servers entries' => sub {
  my $schema = decode_yaml(<<'YAML');
components:
  links:
    my_link:
      operationId: link_operation
      server:
        url: https://example.com/my_link
servers:
  - url: https://example.com/{version}/{greeting}
    variables:
      version:
        default: v1                       # invalid default
        enum: [v2, v3]
      greeting:
        default: hi
      unused:                             # valid, but inadvised
        default: nope
  - url: https://example.com/{v}/{g}      # invalid: missing 'variables'; duplicate of url 0
  - url: https://example.com/{foo}/{foo}  # invalid: duplicate variable
    variables: {}
  - url: http://example.com/literal
    variables:
      unused:
        default: v1                       # invalid default, even if unused
        enum: [v2, v3]
  - url: http://example.com/literal2      # valid
  - url: http://example.com/              # valid, but inadvised
  - url: http://example.com?foo=1         # invalid
  - url: http://example.com#bar           # invalid
  - url: http://{host}.com/{path1}{path2} # valid, but inadvised
    variables:
      host:
        default: a
      path1:
        default: b
      path2:
        default: c
  - url: http://{host}.com/{pa{th}        # invalid
  - url: http://example.com/^illegal      # invalid
  - url: http://example.com/d/{d}.d       # valid
    variables:
      d:
        default: d
  - url: http://example.com/{foo}%20{bar} # valid
    variables:
      foo:
        default: foo
      bar:
        default: bar
  - url: http://example.com/x/{foo?bar}   # valid, but weird
    variables:
      foo?bar:
        default: foo
  - url: http://example.com/y/{foo#bar}   # valid, but weird
    variables:
      foo#bar:
        default: foo
  - url: http://example.com/y/foo%2fbar   # valid
  - url: http://example.com/name1         # valid
    name: my server
  - url: http://example.com/name2         # invalid
    name: my server
  - url: http://example.com/z%21          # invalid (%21 should be unescaped as !)
YAML

  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      decode_yaml(OPENAPI_PREAMBLE)->%*,
      $schema->%*,
      paths => {
        '/foo' => {
          $schema->%{servers},
          get => { operationId => 'link_operation', $schema->%{servers} },
        },
      },
    },
  );

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    my $expected_errors = [
      map +(
        {
          keywordLocation => $_.'/servers/0/variables/version/default',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/0/variables/version/default',
          error => 'server default is not a member of enum',
        },
        {
          keywordLocation => $_.'/servers/1/url',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/1/url',
          error => 'duplicate of templated server url "https://example.com/{version}/{greeting}"',
        },
        {
          keywordLocation => $_.'/servers/1',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/1',
          error => '"variables" property is required for templated server urls',
        },
        {
          keywordLocation => $_.'/servers/2/url',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/2/url',
          error => 'duplicate of templated server url "https://example.com/{v}/{g}"',
        },
        {
          keywordLocation => $_.'/servers/2/variables',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/2/variables',
          error => 'missing "variables" definition for server template variable "foo"',
        },
        {
          keywordLocation => $_.'/servers/2',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/2',
          error => 'duplicate server template variable "foo"',
        },
        {
          keywordLocation => $_.'/servers/3/variables/unused/default',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/3/variables/unused/default',
          error => 'server default is not a member of enum',
        },
        do {
          my $base = $_;
          map +{
            keywordLocation => $base.'/servers/'.$_.'/url',
            absoluteKeywordLocation => 'http://localhost:1234/api#'.$base.'/servers/'.$_.'/url',
            error => 'invalid server url "'.$doc->schema->{servers}[$_]{url}.'"',
          }, 6,7
        },
        {
          keywordLocation => $_.'/servers/9/url',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/9/url',
          error => 'invalid server url "http://{host}.com/{pa{th}"',
        },
        {
          keywordLocation => $_.'/servers/10/url',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/10/url',
          error => 'invalid server url "http://example.com/^illegal"',
        },
        {
          keywordLocation => $_.'/servers/17/url',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/17/url',
          error => 'server name "my server" is not unique',
        },
        {
          keywordLocation => $_.'/servers/18/url',
          absoluteKeywordLocation => 'http://localhost:1234/api#'.$_.'/servers/18/url',
          error => 'improperly encoded character "%21" in url',
        },
      ), '/paths/~1foo/get', '/paths/~1foo', '',
    ],
    'all issues with server entries found (3.2)',
  );

  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors use the instance locations');
'/paths/~1foo/get/servers/0/variables/version/default': server default is not a member of enum
'/paths/~1foo/get/servers/1/url': duplicate of templated server url "https://example.com/{version}/{greeting}"
'/paths/~1foo/get/servers/1': "variables" property is required for templated server urls
'/paths/~1foo/get/servers/2/url': duplicate of templated server url "https://example.com/{v}/{g}"
'/paths/~1foo/get/servers/2/variables': missing "variables" definition for server template variable "foo"
'/paths/~1foo/get/servers/2': duplicate server template variable "foo"
'/paths/~1foo/get/servers/3/variables/unused/default': server default is not a member of enum
'/paths/~1foo/get/servers/6/url': invalid server url "http://example.com?foo=1"
'/paths/~1foo/get/servers/7/url': invalid server url "http://example.com#bar"
'/paths/~1foo/get/servers/9/url': invalid server url "http://{host}.com/{pa{th}"
'/paths/~1foo/get/servers/10/url': invalid server url "http://example.com/^illegal"
'/paths/~1foo/get/servers/17/url': server name "my server" is not unique
'/paths/~1foo/get/servers/18/url': improperly encoded character "%21" in url
'/paths/~1foo/servers/0/variables/version/default': server default is not a member of enum
'/paths/~1foo/servers/1/url': duplicate of templated server url "https://example.com/{version}/{greeting}"
'/paths/~1foo/servers/1': "variables" property is required for templated server urls
'/paths/~1foo/servers/2/url': duplicate of templated server url "https://example.com/{v}/{g}"
'/paths/~1foo/servers/2/variables': missing "variables" definition for server template variable "foo"
'/paths/~1foo/servers/2': duplicate server template variable "foo"
'/paths/~1foo/servers/3/variables/unused/default': server default is not a member of enum
'/paths/~1foo/servers/6/url': invalid server url "http://example.com?foo=1"
'/paths/~1foo/servers/7/url': invalid server url "http://example.com#bar"
'/paths/~1foo/servers/9/url': invalid server url "http://{host}.com/{pa{th}"
'/paths/~1foo/servers/10/url': invalid server url "http://example.com/^illegal"
'/paths/~1foo/servers/17/url': server name "my server" is not unique
'/paths/~1foo/servers/18/url': improperly encoded character "%21" in url
'/servers/0/variables/version/default': server default is not a member of enum
'/servers/1/url': duplicate of templated server url "https://example.com/{version}/{greeting}"
'/servers/1': "variables" property is required for templated server urls
'/servers/2/url': duplicate of templated server url "https://example.com/{v}/{g}"
'/servers/2/variables': missing "variables" definition for server template variable "foo"
'/servers/2': duplicate server template variable "foo"
'/servers/3/variables/unused/default': server default is not a member of enum
'/servers/6/url': invalid server url "http://example.com?foo=1"
'/servers/7/url': invalid server url "http://example.com#bar"
'/servers/9/url': invalid server url "http://{host}.com/{pa{th}"
'/servers/10/url': invalid server url "http://example.com/^illegal"
'/servers/17/url': server name "my server" is not unique
'/servers/18/url': improperly encoded character "%21" in url
ERRORS

  memory_cycle_ok($doc, 'no leaks in the document object');

  # /servers/../name is not defined in 3.0
  delete $_->{name} foreach $schema->{servers}->@*;
  splice $expected_errors->@*, $_, 1 foreach 37, 24, 11;

  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      decode_yaml(OPENAPI_PREAMBLE)->%*,
      openapi => '3.0.4',
      $schema->%*,
      paths => {
        '/foo' => {
          $schema->%{servers},
          get => {
            operationId => 'link_operation',
            $schema->%{servers},
            responses => { default => { description => '' } },
          },
        },
      },
    },
  );

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    $expected_errors,
    'all issues with server entries found (3.0)',
  );
};

subtest 'disallowed fields adjacent to $refs in path-items' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo/alpha: {}
  /foo/beta: {}
YAML

  is_equal([ $doc->errors ], [], 'no errors when parsing this document');
  memory_cycle_ok($doc, 'no leaks in the document object');

  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  callbacks:
    my_callback0:
      '{$request.query.queryUrl}':
        description: my callback
        $ref: '#/components/pathItems/path0'
    my_callback1:
      '{$request.query.queryUrl}':
        summary: blah
        parameters: []
        $ref: '#/components/pathItems/path1'
  pathItems:
    path0:
      description: my first path
      $ref: '#/components/pathItems/path1'
    path1:
      description: my second path
    path2:
      x-furble: some extra metadata
      post: {}
      $ref: '#/components/pathItems/path1'
paths:
  /foo/{foo_id}:
    description: a path
    $ref: '#/components/pathItems/path0'
  /bar/{bar_id}:
    servers: []
    $ref: '#/components/pathItems/path1'
webhooks:
  my_webhook0:
    description: my webhook
    $ref: '#/components/pathItems/path0'
  my_webhook1:
    get: {}
    $ref: '#/components/pathItems/path1'
YAML

  is(document_result($doc), substr(<<'ERRORS', 0, -1), 'stringified errors');
'/components/callbacks/my_callback1/{$request.query.queryUrl}': invalid keywords used adjacent to $ref in a path-item: parameters
'/components/pathItems/path2': invalid keywords used adjacent to $ref in a path-item: post, x-furble
'/paths/~1bar~1{bar_id}': invalid keywords used adjacent to $ref in a path-item: servers
'/webhooks/my_webhook1': invalid keywords used adjacent to $ref in a path-item: get
ERRORS

  memory_cycle_ok($doc, 'no leaks in the document object');
};

subtest 'query and querystring' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get:
      parameters:
      - name: q
        in: query
        schema: {}
      - name: qs
        in: querystring
        content:
          application/x-www-form-urlencoded:
            schema: {}
YAML

  is_equal(
    ($doc->errors)[0]->TO_JSON,
    {
      instanceLocation => jsonp(qw(/paths /foo get parameters)),
      keywordLocation => '',
      error => 'cannot use query and querystring together',
    },
    'using query and querystring together gives a user-friendly error',
  );

  is(
    (split(/\R/, document_result($doc)))[0],
    '\'/paths/~1foo/get/parameters\': cannot use query and querystring together',
    'stringified error',
  ),
};

subtest 'extract tags and identify duplicates' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components: {}
tags:
  - name: foo
  - name: bar
    parent: blech
  - name: baz
    parent: foo
  - name: foo
  - name: bar
  - name: alpha
    parent: beta
  - name: beta
    parent: alpha
  - name: foo
    parent: foo
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/tags/1/parent',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/1/parent')->to_string,
        error => 'parent of tag "bar" does not exist: "blech"',
      },
      {
        keywordLocation => '/tags/3/name',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/3/name')->to_string,
        error => 'duplicate of tag at /tags/0: "foo"',
      },
      {
        keywordLocation => '/tags/4/name',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/4/name')->to_string,
        error => 'duplicate of tag at /tags/1: "bar"',
      },
      {
        keywordLocation => '/tags/5/parent',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/5/parent')->to_string,
        error => 'circular reference between tags: "alpha" -> "beta" -> "alpha"',
      },
      {
        keywordLocation => '/tags/6/parent',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/6/parent')->to_string,
        error => 'circular reference between tags: "beta" -> "alpha" -> "beta"',
      },
      {
        keywordLocation => '/tags/7/name',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/7/name')->to_string,
        error => 'duplicate of tag at /tags/0: "foo"',
      },
      {
        keywordLocation => '/tags/7/parent',
        absoluteKeywordLocation => Mojo::URL->new('http://localhost:1234/api#/tags/7/parent')->to_string,
        error => 'circular reference between tags: "foo" -> "foo"',
      },
    ],
    'all tag errors identified: duplicates, missing parents, circular heirarchy',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
tags:
  - name: foo
  - name: bar
    parent: foo
  - name: baz
    parent: bar
  - name: blech
    parent: bar
paths:
  /foo:
    get:
      tags: [foo, blech]
    post:
      tags: [bar, zip, baz]
  /bar:
    get:
      tags: [whee, baz]
YAML

  is_equal([ $doc->errors ], [], 'no errors when parsing this document');

  is_equal(
    $doc->{_tags},
    {
      foo => '/tags/0',
      bar => '/tags/1',
      baz => '/tags/2',
      blech => '/tags/3',
    },
    'all tag object paths',
  );

  is($doc->tag_path('foo'), '/tags/0', 'tag_path for foo');
  is($doc->tag_path('bar'), '/tags/1', 'tag_path for bar');
  is($doc->tag_path('baz'), '/tags/2', 'tag_path for baz');
  is($doc->tag_path('blech'), '/tags/3', 'tag_path for blech');
  is($doc->tag_path('zip'), undef, 'tag_path for zip');

  is_equal(
    $doc->{_operation_tags},
    {
      foo => ['/paths/~1foo/get'],
      bar => ['/paths/~1foo/post'],
      baz => ['/paths/~1bar/get', '/paths/~1foo/post'],
      blech => ['/paths/~1foo/get'],
      zip => ['/paths/~1foo/post'],
      whee => ['/paths/~1bar/get'],
    },
    'all tag operation locations, even those not defined by a tag object',
  );

  is_equal([$doc->operations_with_tag('foo')], ['/paths/~1foo/get'], 'operations_with_tag("foo")');
  is_equal([$doc->operations_with_tag('bar')], ['/paths/~1foo/post'], 'operations_with_tag("bar")');
  is_equal([$doc->operations_with_tag('baz')], ['/paths/~1bar/get', '/paths/~1foo/post'], 'operations_with_tag("baz")');
  is_equal([$doc->operations_with_tag('blech')], ['/paths/~1foo/get'], 'operations_with_tag("blech")');
  is_equal([$doc->operations_with_tag('zip')], ['/paths/~1foo/post'], 'operations_with_tag("zip")');
  is_equal([$doc->operations_with_tag('yup')], [], 'operations_with_tag("yup")');
};

subtest 'bad references' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'foo/api.json',
    evaluator => my $js = JSON::Schema::Modern->new(strict => 1),
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  schemas:
    schema0:
      type: string
    schema1:
      $ref: '#/components/schemas/does_not_exist'     # does not exist
    schema2:
      $ref: '#/paths/~1foo~1%7Bfoo_id%7D~1bar!bloop'  # exists, but wrong entity
    schema3:
      $ref: 'https://example.com/other_schema'        # target is not local
  responses:
    response0:
      $ref: '#/components/responses/does_not_exist'   # does not exist
    response1:
      $ref: '#/components'                            # exists, but not a referencable entity
    response2:
      $ref: 'https://example.com/other_api#/components/responses/response0' # target is not local
  links:
    my_link:
      operationRef: '#/paths/~1foo~1%7Bfoo_id%7D~1bar!bloop'  # exists, but wrong entity
paths:
  /foo/{foo_id}/bar!bloop:
    $ref: '#/components/pathItems/bloop'              # does not exist
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
       keywordLocation => '/components/links/my_link/operationRef',
       absoluteKeywordLocation => 'foo/api.json#/components/links/my_link/operationRef',
       error => 'operation target "foo/api.json#/paths/~1foo~1%7Bfoo_id%7D~1bar!bloop" is the wrong object type (got path-item)',
      },
      {
        keywordLocation => '/components/responses/response0/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/responses/response0/$ref',
        error => 'response target "foo/api.json#/components/responses/does_not_exist" is a non-existent location',
      },
      {
        keywordLocation => '/components/responses/response1/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/responses/response1/$ref',
        error => 'response target "foo/api.json#/components" is not a referenceable location',
      },
      {
        keywordLocation => jsonp(qw(/paths /foo/{foo_id}/bar!bloop $ref)),
        absoluteKeywordLocation => Mojo::URL->new('foo/api.json')->fragment(jsonp(qw(/paths /foo/{foo_id}/bar!bloop $ref)))->to_string,
        error => 'path-item target "foo/api.json#/components/pathItems/bloop" is a non-existent location'
      },
      {
        keywordLocation => '/components/schemas/schema1/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/schemas/schema1/$ref',
        error => 'schema target "foo/api.json#/components/schemas/does_not_exist" is a non-existent location',
      },
      {
        keywordLocation => '/components/schemas/schema2/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/schemas/schema2/$ref',
        error => 'schema target "'.Mojo::URL->new('foo/api.json')->fragment(jsonp(qw(/paths /foo/{foo_id}/bar!bloop)))->to_string.'" is the wrong object type (got path-item)',
      },
    ],
    'bad references to local destinations are identified',
  );

  cmp_result(
    $doc->_deferred_references,
    [
      # keyword, path_location, abs_target, expected_entity
      [ '$ref', '/components/responses/response2', str('https://example.com/other_api#/components/responses/response0'), 'response' ],
      [ '$ref', '/components/schemas/schema3', str('https://example.com/other_schema'), 'schema' ],
    ],
    'unresolved references to unknown documents are set aside',
  );

  my $doc2 = JSON::Schema::Modern::Document->new(
    canonical_uri => 'https://example.com/other_schema',
    schema => { type => 'string' },
  );

  $js->add_document($doc2);
  is_equal([ map $_->TO_JSON, $doc2->errors ], [], 'no errors when checking this document');

  my $doc3 = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'https://example.com/other_api',
    evaluator => $js,
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  responses:
    response0:
      content:
        application/json: {}
YAML

  $js->add_document($doc3);
  is_equal([ map $_->TO_JSON, $doc3->errors ], [], 'no errors when checking this document');

  $doc->verify_references($js);
  is_equal($doc->_deferred_references, [], 'deferred references are now all undeferred');
};

subtest '3.0 document validation' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => '3.0.4',
      info => {
        title => 'my title',
        version => '1.2.3',
        contact => { url => 'ಠ_ಠ' },
      },
      map +($_ => 'not an array'), qw(servers security tags),
    },
  );
  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        instanceLocation => '',
        keywordLocation => '/required',
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{'3.0'}.'#/required',
        error => 'object is missing property: paths',
      },
      (map +{
        instanceLocation => '/'.$_,
        keywordLocation => '/properties/'.$_.'/type',
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{'3.0'}.'#/properties/'.$_.'/type',
        error => re(qr/^got string, not (object|array)\z/),
      }, qw(security servers tags)),
      {
        instanceLocation => '',
        keywordLocation => "/properties",
        absoluteKeywordLocation => DEFAULT_METASCHEMA->{'3.0'}.'#/properties',
        error => 'not all properties are valid',
      },
    ],
    'missing paths (etc), and bad types for top level fields',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(<<'YAML'));
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
paths: {}
components:
  schemas:
    OAS_3.0_schema:
      exclusiveMinimum: true
      exclusiveMaximum: true
      # missing "minimum" and "maximum"
      type: array
      # missing "items" here
      anyOf:
        - type: array
          # no "items" here either
          exclusiveMinimum: true
          exclusiveMaximum: true
          # no "minimum" or "maximum" here either
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/OAS_3.0_schema/anyOf/0',
        absoluteKeywordLocation => 'http://localhost:1234/api#/components/schemas/OAS_3.0_schema/anyOf/0',
        error => '"items" must be present if type is "array"',
      },
      (map +{
        keywordLocation => '/components/schemas/OAS_3.0_schema/anyOf/0',
        absoluteKeywordLocation => 'http://localhost:1234/api#/components/schemas/OAS_3.0_schema/anyOf/0',
        error => '"m'.$_.'imum" must be present when "exclusiveM'.$_.'imum" is used',
      }, qw(in ax)),
      {
        keywordLocation => '/components/schemas/OAS_3.0_schema',
        absoluteKeywordLocation => 'http://localhost:1234/api#/components/schemas/OAS_3.0_schema',
        error => '"items" must be present if type is "array"',
      },
      (map +{
        keywordLocation => '/components/schemas/OAS_3.0_schema',
        absoluteKeywordLocation => 'http://localhost:1234/api#/components/schemas/OAS_3.0_schema',
        error => '"m'.$_.'imum" must be present when "exclusiveM'.$_.'imum" is used',
      }, qw(in ax)),
    ],
    'missing "items", "minimum", "maximum" keywords are identified',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'foo/api.json',
    evaluator => my $js = JSON::Schema::Modern->new(strict => 1),
    schema => decode_yaml(<<'YAML'));
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
paths: {}
components:
  schemas:
    OAS_3.0_schema:
      type: array
      items:
        type: string
        nullable: 1
YAML

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    superbagof(   # given the gratuitous use of oneOfs, the full error structure is hard to read
      {
        instanceLocation => '/components/schemas/OAS_3.0_schema/items/nullable',
        keywordLocation => re(qr{/\$ref/properties/nullable/type\z}),
        absoluteKeywordLocation => DEFAULT_DIALECT->{'3.0'}.'/properties/nullable/type',
        error => 'got integer, not boolean',
      },
      {
        instanceLocation => '/components/schemas/OAS_3.0_schema/items',
        keywordLocation => re(qr{/\$ref/properties\z}),
        absoluteKeywordLocation => DEFAULT_DIALECT->{'3.0'}.'/properties',
        error => 'not all properties are valid',
      },
    ),
    'errors in a subschema are found before evaluation',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'foo/api.json',
    evaluator => $js = JSON::Schema::Modern->new(strict => 1),
    schema => decode_yaml(<<'YAML'));
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
paths: {}
components:
  schemas:
    'Pet Owner': {}
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/Pet Owner',
        absoluteKeywordLocation => 'foo/api.json#/components/schemas/Pet%20Owner',
        error => 'schema component name "Pet Owner" does not match required syntax',
      },
    ],
    'bad component names are reported',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'foo/api.json',
    evaluator => $js = JSON::Schema::Modern->new(strict => 1),
    schema => decode_yaml(<<'YAML'));
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
paths:
  /foo:
    $ref: '#frag\ment'
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => jsonp(qw(/paths /foo $ref)),
        absoluteKeywordLocation => 'foo/api.json#'.jsonp(qw(/paths /foo $ref)),
        error => 'path-item target "foo/api.json#frag%5Cment" is a non-existent location',
      },
    ],
    'invalid path-item $refs are reported',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'foo/api.json',
    evaluator => $js = JSON::Schema::Modern->new(strict => 1),
    schema => decode_yaml(<<'YAML'));
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
components:
  schemas:
    schema0:
      type: string
    schema1:
      $ref: '#/components/schemas/does_not_exist'     # does not exist
    schema2:
      $ref: '#/paths/~1foo~1{foo_id}~1bar!bloop'      # exists, but wrong entity
    schema3:
      $ref: 'https://example.com/unknown-schema'      # target is not local
  responses:
    response0:
      $ref: '#/components/responses/does_not_exist'   # does not exist
    response1:
      $ref: '#/components'                            # exists, but not a referencable entity
paths:
  /foo/{foo_id}/bar!bloop:
    $ref: '#/components/pathItems/bloop'              # does not exist
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/responses/response0/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/responses/response0/$ref',
        error => 'response target "foo/api.json#/components/responses/does_not_exist" is a non-existent location',
      },
      {
        keywordLocation => '/components/responses/response1/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/responses/response1/$ref',
        error => 'response target "foo/api.json#/components" is not a referenceable location',
      },
      {
        keywordLocation => '/components/schemas/schema1/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/schemas/schema1/$ref',
        error => 'schema target "foo/api.json#/components/schemas/does_not_exist" is a non-existent location',
      },
      {
        keywordLocation => '/components/schemas/schema2/$ref',
        absoluteKeywordLocation => 'foo/api.json#/components/schemas/schema2/$ref',
        error => 'schema target "'.Mojo::URL->new('foo/api.json')->fragment(jsonp(qw(/paths /foo/{foo_id}/bar!bloop)))->to_string.'" is the wrong object type (got path-item)',
      },
      {
        keywordLocation => '/paths/~1foo~1{foo_id}~1bar!bloop/$ref',
        absoluteKeywordLocation => 'foo/api.json#/paths/~1foo~1%7Bfoo_id%7D~1bar!bloop/$ref',
        error => 'path-item target "foo/api.json#/components/pathItems/bloop" is a non-existent location'
      },
    ],
    'bad $refs to local destinations are identified',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'foo/api.json',
    evaluator => $js = JSON::Schema::Modern->new(strict => 1),
    schema => decode_yaml(<<'YAML'));
openapi: 3.0.4
info:
  title: Test API
  version: 1.2.3
components:
  schemas:                  # entity 0
    OAS_3.0_schema:
      type: array
      items:
        type: string
        nullable: true
    schema1:
      $ref: '#/components/schemas/OAS_3.0_schema'
  responses:                # entity 1
    response0:
      description: foo
    response1:
      $ref: '#/components/responses/response0'
  parameters:               # entity 2
    parameter0:
      name: q
      in: query
      schema: {}
    parameter1:
      $ref: '#/components/parameters/parameter0'
  examples:                  # entity 3
    example0: {}
    example1:
      $ref: '#/components/examples/example0'
  requestBodies:            # entity 4
    request0:
      content:
        text/plain:
          schema: {}
    request1:
      $ref: '#/components/requestBodies/request0'
  headers:                  # entity 5
    header0:
      schema: {}
    header1:
      $ref: '#/components/headers/header0'
  securitySchemes:          # entity 6
    scheme0:
      type: http
      scheme: bearer
    scheme1:
      $ref: '#/components/securitySchemes/scheme0'
  links:                    # entity 7
    link0: {}
    link1:
      $ref: '#/components/links/link0'
  callbacks:                # entity 8
    callback0:
      '{$request.query.queryUrl}':
        $ref: '#/paths/~1foo~1bar'
    callback1:
      $ref: '#/components/callbacks/callback0'
paths:
  /foo/bar:                 # entity 9
    get:
      operationId: foobar
      parameters:
        - name: foo
          in: query
          schema: {}
      responses:
        2XX:
          description: ..
          content:
            application/json:
              schema: {}
  /ref:
    $ref: '#/paths/~1foo~1bar'
YAML

  is_equal([ $doc->errors ], [], 'no errors in a 3.0 OAD');

  is_equal(
    $doc->_entities,
    {
      '/components/headers/header0/schema' => 0,
      '/components/headers/header0/schema' => 0,
      '/components/parameters/parameter0/schema' => 0,
      '/components/requestBodies/request0/content/text~1plain/schema' => 0,
      '/components/schemas/OAS_3.0_schema' => 0,
      '/components/schemas/OAS_3.0_schema/items' => 0,
      '/components/schemas/schema1' => 0,
      '/paths/~1foo~1bar/get/parameters/0/schema' => 0,
      '/paths/~1foo~1bar/get/responses/2XX/content/application~1json/schema' => 0,
      '/components/responses/response0' => 1,
      '/components/responses/response1' => 1,
      '/paths/~1foo~1bar/get/responses/2XX' => 1,
      '/components/parameters/parameter0' => 2,
      '/components/parameters/parameter1' => 2,
      '/paths/~1foo~1bar/get/parameters/0' => 2,
      '/components/examples/example0' => 3,
      '/components/examples/example1' => 3,
      '/components/requestBodies/request0' => 4,
      '/components/requestBodies/request1' => 4,
      '/components/headers/header0' => 5,
      '/components/headers/header1' => 5,
      '/components/securitySchemes/scheme0' => 6,
      '/components/securitySchemes/scheme1' => 6,
      '/components/links/link0' => 7,
      '/components/links/link1' => 7,
      '/components/callbacks/callback0' => 8,
      '/components/callbacks/callback1' => 8,
      '/components/callbacks/callback0/{$request.query.queryUrl}' => 9,
      '/paths/~1foo~1bar' => 9,
      '/paths/~1ref' => 9,
      '/components/requestBodies/request0/content/text~1plain' => 10,
      '/paths/~1foo~1bar/get/responses/2XX/content/application~1json' => 10,
      '/paths/~1foo~1bar/get' => 11,
    },
    'all entities are identified in the document',
  );

  is_equal(
    $doc->_operationIds,
    { foobar => '/paths/~1foo~1bar/get' },
    'extracted the correct location of all operationIds',
  );

  cmp_result(
    $doc->{resource_index},
    {
      'foo/api.json' => {
        canonical_uri => str('foo/api.json'),
        path => '',
        specification_version => 'draft4',
        vocabularies => [ 'JSON::Schema::Modern::Vocabulary::OpenAPI_3_0' ],
      },
    },
    'document uses correct specification version and vocabulary',
  );

  cmp_result(
    $js->{_metaschema_vocabulary_classes},
    superhashof({
      DEFAULT_DIALECT->{'3.0'} => [ 'draft4', [ 'JSON::Schema::Modern::Vocabulary::OpenAPI_3_0' ] ],
    }),
    'OpenAPI 3.0 dialect is registered with its own custom vocabulary',
  );

  $js->add_document($doc);
  is_equal(
    $js->evaluate([ 1 ], 'foo/api.json#/components/schemas/OAS_3.0_schema')->TO_JSON,
    {
      valid => false,
      errors => [
        {
          instanceLocation => '/0',
          keywordLocation => '/items/type',
          absoluteKeywordLocation => 'foo/api.json#/components/schemas/OAS_3.0_schema/items/type',
          error => 'got integer, not string or null',
        },
        {
          instanceLocation => '',
          keywordLocation => '/items',
          absoluteKeywordLocation => 'foo/api.json#/components/schemas/OAS_3.0_schema/items',
          error => 'subschema is not valid against all items',
        },
      ],
    },
    'can evaluate an invalid schema in a 3.0 document',
  );

  is_equal(
    $js->evaluate([ undef ], 'foo/api.json#/components/schemas/OAS_3.0_schema')->TO_JSON,
    { valid => true },
    'can evaluate a valid schema in a 3.0 document',
  );
};

subtest defaults => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    evaluator => JSON::Schema::Modern->new(with_defaults => 1),
    canonical_uri => 'http://localhost:1234/api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  parameters:
    MyParameter:
      name: me
      in: path
      required: true
      schema: {}
YAML

  is_equal(
    $doc->defaults,
    {
      '/components/parameters/MyParameter/allowReserved' => false,
      '/components/parameters/MyParameter/deprecated' => false,
      '/components/parameters/MyParameter/explode' => false,
      '/components/parameters/MyParameter/style' => 'simple',
      '/jsonSchemaDialect' => DEFAULT_DIALECT->{OAS_VERSION()},
      '/servers' => [ { url => '/' } ],
    },
    'can capture and extract all defaults for a document',
  );

  is($doc->default('/components/parameters/MyParameter/style'), 'simple', '..and for a single value');
};

subtest 'bad security entries' => sub {
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => my $schema = decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  securitySchemes:
    basic0:
      type: http
      scheme: basic
    basic1:
      type: http
      scheme: basic
paths:
  /pets:
    get:
      security:
        - {}  # no security required
        - basic0:
            - write:pets
            - read:pets
        - basic1: []
        - '#/components/securitySchemes/basic0': []
        - unknown: []                                 # looks like a component name
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    my $expected_errors = [
      {
        keywordLocation => jsonp(qw(/paths /pets get security 4 unknown)),
        absoluteKeywordLocation => 'http://localhost:1234/api#'.jsonp(qw(/paths /pets get security 4 unknown)),
        error => 'security scheme "unknown" does not exist at "/components/securitySchemes"',
      },
    ],
    'missing security scheme is found (3.2)',
  );

  $schema->{paths}{'/pets'}{get}{responses} = { default => { description => '' }};
  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      $schema->%*,
      openapi => '3.0.4',
    },
  );

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    $expected_errors,
    'missing security scheme is found (3.0)',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => $schema = decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /pets:
    get:
      security:
        - '#/components/securitySchemes/unknown': []  # looks like a URI
security:
  - 'unknown/foo': []                                 # looks like a URI
YAML

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    $expected_errors = [
      {
        keywordLocation => jsonp(qw(/paths /pets get security 0), '#/components/securitySchemes/unknown'),
        absoluteKeywordLocation => 'http://localhost:1234/api#'.jsonp(qw(/paths /pets get security 0), '%23/components/securitySchemes/unknown'),
        error => 'security-scheme target "http://localhost:1234/api#/components/securitySchemes/unknown" is a non-existent location',
      },
    ],
    'a bad reference to security scheme is found (3.2)',
  );

  cmp_result(
    $doc->_deferred_references,
    my $deferred_references = [
      [ undef, jsonp(qw(/security 0 unknown/foo)), str('http://localhost:1234/unknown/foo'), 'security-scheme' ],
    ],
    'second unknown security scheme reference points to another document (3.2)',
  );


  $schema->{paths}{'/pets'}{get}{responses} = { default => { description => '' }};
  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      $schema->%*,
      openapi => '3.0.4',
    },
  );

  is_equal(
    [ map $_->TO_JSON, $doc->errors ],
    $expected_errors,
    'a bad reference to security scheme is found (3.0)',
  );

  cmp_result(
    $doc->_deferred_references,
    $deferred_references,
    'second unknown security scheme reference points to another document (3.0)',
  );
};

subtest 'encoding contentTypes' => sub {
  # contentType string => string that is reported in the error
  my %bad_content_types = (
    'text/a,' => '',
    'text/b,x' => 'x',
    'text/c,charset=UTF-8' => 'charset=UTF-8',
    'text/d; x=a,b,c,d' => 'b,c,d',
    'text/e; x=a b c d' => ' b c d',
  );

  # contentType string => cached contentTypes after splitting on ,
  my %good_content_types = (
    '*/*' => [ '*/*' ],
    'text/*' => [ 'text/*' ],
    'text/plain' => [ 'text/plain' ],
    'image/jpg, image/*' => [ 'image/jpg', 'image/*' ],
    'text/plain; charset=UTF-8' => [ 'text/plain; charset=UTF-8' ],
    'text/plain ; x="a"' => [ 'text/plain ; x="a"' ],
    'text/plain ; x="a,b,c,d"' => [ 'text/plain ; x="a,b,c,d"' ],
    'text/plain, application/json, image/*' => [ 'text/plain', 'application/json', 'image/*' ],
    'text/plain ; x="a",text/html; y=b' => [ 'text/plain ; x="a"', 'text/html; y=b' ],
    'text/plain ; x="a, b, c, d", text/html; y="l,m,n,o"' => [ 'text/plain ; x="a, b, c, d"', 'text/html; y="l,m,n,o"' ],
  );

  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => my $schema = {
      openapi => OAD_VERSION,
      info => {
        title => 'my title',
        version => '1.2.3',
      },
      components => { mediaTypes => { my_media_type => { prefixEncoding => [
        map +{ contentType => $_ }, sort keys %bad_content_types,
      ] } } },
    },
  );

  my $idx = 0;
  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      map +{
        keywordLocation => '/components/mediaTypes/my_media_type/prefixEncoding/'.$idx.'/contentType',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/mediaTypes/my_media_type/prefixEncoding/'.$idx++.'/contentType'),
        error => '"'.$bad_content_types{$_}.'" is not a valid media-range',
      }, sort keys %bad_content_types,
    ],
    'invalid contentType strings are detected',
  );


  $schema->{components}{mediaTypes}{my_media_type}{prefixEncoding} =
    [ map +{ contentType => $_ }, (sort keys %good_content_types) ];

  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => $schema,
  );

  is_equal([ map $_->TO_JSON, $doc->errors ], [], 'no errors with good contentTypes');

  is_equal(
    $doc->{_encoding_contentTypes},
    \%good_content_types,
    'all valid contentTypes were extracted and cached',
  );
};

subtest 'more OpenAPI dialect schema tests' => sub {
  my $thing = 'foo';
  my $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
openapi => '3.2.0',
info => { title => 'Test API', version => '1.2.3' },
components => { schemas => { my_schema => { examples => [ bless(\$thing, 'Foo') ] } } },
  });

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/my_schema/examples/0',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/examples/0'),
        error => 'got Foo, not one of null, boolean, number, string, object, array',
      },
    ],
    'error in "example" is detected',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => '3.2.0',
      info => { title => 'Test API', version => '1.2.3' },
      components => { schemas => { my_schema => { externalDocs => { url => 'http://example.com/foobar\.txt' } } } },
    });

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/my_schema/externalDocs/url',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/externalDocs/url'),
        error => 'not a valid uri-reference string',
      },
    ],
    'error in "externalDocs" is detected',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => '3.1.2',
      info => { title => 'Test API', version => '1.2.3' },
      components => { schemas => { my_schema => { xml => { nodeType => 'wrapped' } } } },
    });

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/my_schema/xml/nodeType',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/xml/nodeType'),
        error => 'property is not permitted',
      },
    ],
    '"nodeType" is not recognized in 3.1',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => '3.2.1',
      info => { title => 'Test API', version => '1.2.3' },
      components => { schemas => { my_schema => { xml => { nodeType => {} } } } },
    });

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/my_schema/xml/nodeType',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/xml/nodeType'),
        error => 'nodeType is not a string',
      },
    ],
    '"nodeType" must be a string',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => '3.2.1',
      info => { title => 'Test API', version => '1.2.3' },
      components => { schemas => { my_schema => { xml => { namespace => 'http://example.com/foobar\.txt' } } } },
    });

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/my_schema/xml/namespace',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/xml/namespace'),
        error => 'not a valid uri string',
      },
    ],
    '"namespace" must be a uri',
  );


  $doc = JSON::Schema::Modern::Document::OpenAPI->new(
    canonical_uri => 'http://localhost:1234/api',
    schema => {
      openapi => '3.2.1',
      info => { title => 'Test API', version => '1.2.3' },
      components => { schemas => { my_schema => { xml => {
        attribute => true,
        wrapped => false,
        nodeType => 'foo',
      } } } },
    });

  cmp_result(
    [ map $_->TO_JSON, $doc->errors ],
    [
      {
        keywordLocation => '/components/schemas/my_schema/xml/nodeType',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/xml/nodeType'),
        error => 'value does not match allowed values',
      },
      {
        keywordLocation => '/components/schemas/my_schema/xml/attribute',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/xml/attribute'),
        error => 'value should not be present when nodeType is present',
      },
      {
        keywordLocation => '/components/schemas/my_schema/xml/wrapped',
        absoluteKeywordLocation => str('http://localhost:1234/api#/components/schemas/my_schema/xml/wrapped'),
        error => 'value should not be present when nodeType is present',
      },
    ],
    'nodeType and deprecated fields are validated',
  );
};

done_testing;
