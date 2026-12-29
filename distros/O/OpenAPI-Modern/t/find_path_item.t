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
use JSON::Schema::Modern::Utilities qw(jsonp get_type);
use OpenAPI::Modern::Utilities qw(uri_encode elem);
use Mojo::Util 'punycode_encode';

# the absolute uri we will see in errors
my $doc_uri_rel = Mojo::URL->new('/api.json');
my $doc_uri = $doc_uri_rel->to_abs(Mojo::URL->new('http://example.com'));

subtest 'invalid request type, bad conversion to Mojo::Message::Request' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE."\npaths: {}\n"),
  );

  ok(!$openapi->find_path_item(my $options = { request => bless({}, 'Bespoke::Request') }),
    'lookup failed');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'Failed to parse request: unknown type Bespoke::Request',
        }),
      ],
    },
    'invalid request object is detected early',
  );

  for (my $type_index = 0; $::TYPE = $::TYPES[$type_index]; $type_index++) {
    my $todo = todo 'Mojolicious does not parse an %ENV with method of 0: see https://github.com/mojolicious/mojo/pull/2280' if elem($::TYPE, [qw(plack catalyst dancer2)]);

    my $request = request('0', 'http://example/nothing');
    ok(!$openapi->find_path_item($options = { request => $request }), to_str($request).': lookup failed');
    cmp_result(
      $options,
      {
        request => isa('Mojo::Message::Request'),
        uri => isa('Mojo::URL'),
        method => '0',
        errors => [
          methods(TO_JSON => {
            instanceLocation => '/request',
            keywordLocation => '/paths',
            absoluteKeywordLocation => $doc_uri.'#/paths',
            error => 'no match found for request 0 http://example/nothing',
          }),
        ],
      },
      $::TYPE.': 0 method is correctly parsed',
    );
  }
};

$::TYPE = 'mojo';

subtest 'mismatched or invalid options' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE."\npaths: {}\n"),
  );

  my $request = request('GET', 'http://example.com/foo');

  ok(!$openapi->find_path_item(my $options = { request => $request, method => 'POST' }),
    to_str($request).': lookup failed');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      uri => isa('Mojo::URL'),
      method => 'POST',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/method',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'wrong HTTP method "GET"',
        }),
      ],
    },
    'request HTTP method does not match method option',
  );

  ok(!$openapi->find_path_item($options = { request => $request, method => '0' }),
    to_str($request).': lookup failed');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      uri => isa('Mojo::URL'),
      method => '0',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/method',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'wrong HTTP method "GET"',
        }),
      ],
    },
    'request method is not consistent with provided method, where the method is a numeric zero',
  );

  ok(!$openapi->find_path_item($options = { request => $request, uri => 'http://example.com/bar' }),
    to_str($request).': lookup failed');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      uri => 'http://example.com/bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'mismatched uri "http://example.com/foo"',
        }),
      ],
    },
    'request uri is not consistent with provided uri',
  );

  ok(!$openapi->find_path_item($options = { request => $request, path_captures => { foo => true } }),
    to_str($request).': lookup failed');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      path_captures => { foo => true },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'provided path_captures values must be strings',
        }),
      ],
    },
    'bad path_captures',
  );
};

subtest 'missing options' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE."\npaths: {}\n"),
  );

  ok(!$openapi->find_path_item(my $options = { path_template => '/foo' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo',
      errors => my $errors = [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'at least one of $options->{request}, ($options->{uri} and $options->{method}), ($options->{path_template} and $options->{method}), or $options->{operation_id} must be provided',
        }),
      ],
    },
    'method can only be derived from request or operation_id',
  );

  ok(!$openapi->find_path_item($options = { path_captures => {} }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_captures => {},
      errors => $errors,
    },
    'method can only be derived from request or operation_id',
  );

  ok(!$openapi->find_path_item($options = { method => 'GET' }), 'lookup failed');
  cmp_result(
    $options,
    {
      method => 'GET',
      errors => $errors,
    },
    'path_template can only be derived from request or operation_id',
  );

  ok(!$openapi->find_path_item($options = {}), 'lookup failed');
  cmp_result(
    $options,
    {
      errors => $errors,
    },
    'cannot do any lookup when provided no options',
  );
};

my $lots_of_options;  # populated lower down, and used in multiple subtests

subtest 'request is parsed to get path information' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /bar:
    post: {}
  /blech/bar:
    post: {}
  /foo/bar:
    get:
      operationId: my_get_operation
    post:
      operationId: my_post_operation
    additionalOperations:
      PoST:
        operationId: my_new_post_operation
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    post:
      operationId: another_post_operation
    delete:
      operationId: another_delete_operation
    additionalOperations:
      PoST:
        operationId: another_new_post_operation
  /nothing:
    delete:
      operationId: nothing_operation
YAML

  my @request = (method => 'GET', uri => 'http://example.com/foo/bar');
  ok(!$openapi->find_path_item(my $options = { @request, path_template => '/blurp' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/blurp',
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'missing path "/blurp"',
        }),
      ],
    },
    'provided path_template does not exist in /paths',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/foo/bar'),
      path_template => '/foo/baz' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/baz',
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'missing path "/foo/baz"',
        }),
      ],
    },
    'provided path_template does not exist in /paths, even if request matches something else',
  );

  @request = (method => 'GET', uri => 'http://example.com/foo/bar');
  ok(!$openapi->find_path_item($options = { @request, operation_id => 'bloop' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'bloop',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'unknown operation_id "bloop"',
        }),
      ],
    },
    'operation_id does not exist',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'PUT', uri => 'http://example.com/foo/bloop') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'PUT',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'the operation does not exist under the matching path-item',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'Post', uri => 'http://example.com/foo/bloop') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'Post',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'Post does not map to post, only POST does, so the operation does not exist under the matching path-item',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'PoST', uri => 'http://example.com/foo/bar') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'PoST',
      path_template => '/foo/bar',
      path_captures => {},
      uri_captures => {},
      _path_item => { map +($_ => ignore), qw(get post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/PoST',
      operation_id => 'my_new_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar additionalOperations PoST)))),
      errors => [],
    },
    'found an operation from request alone using new-style method',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'DELETE', uri => 'http://example.com/foo/bar') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'DELETE',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/delete',
      operation_id => 'another_delete_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} delete)))),
      errors => [],
    },
    'concrete path doesn\'t match where the method does not exist, but it does exist in another matching path lower down',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'PUT', uri => 'http://example.com/blech/bar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'PUT',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'matching does not stop for a matching template when operation does not exist',
  );

  ok(!$openapi->find_path_item($options = { @request, path_template => '/blech/bar' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'PUT',
      path_template => '/blech/bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /blech/bar)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /blech/bar)))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/blech/bar"',
        }),
      ],
    },
    'path matching still fails on a suffix match when method is missing',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/bar'),
      path_template => '/foo/{foo_id}', operation_id => 'my_get_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/method',
          keywordLocation => jsonp(qw(/paths /foo/bar get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar get operationId)))->to_string,
          error => 'operation at operation_id does not match request method "POST"',
        }),
      ],
    },
    'request method does not match operation at operationId',
  );

  ok(!$openapi->find_path_item($options = { @request,
      path_template => '/foo/{foo_id}', operation_id => 'my_post_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      operation_id => 'my_post_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} post operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post operationId)))->to_string,
          error => 'provided path_template and operation_id do not match request POST http://example.com/foo/bar',
        }),
      ],
    },
    'path_template and operation_id are inconsistent, even if path_template at provided operation_id would match',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'PoST', uri => 'http://example.com/foo/bar'),
      path_template => '/foo/{foo_id}', operation_id => 'my_new_post_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'PoST',
      path_template => '/foo/{foo_id}',
      operation_id => 'my_new_post_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} additionalOperations PoST operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} additionalOperations PoST operationId)))->to_string,
          error => 'provided path_template and operation_id do not match request PoST http://example.com/foo/bar',
        }),
      ],
    },
    'path_template and operation_id are inconsistent, even if path_template at provided operation_id would match',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/bar'),
      path_template => '/foo/bar', operation_id => 'another_post_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/bar',
      operation_id => 'another_post_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/bar post operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar post operationId)))->to_string,
          error => 'provided path_template and operation_id do not match request POST http://example.com/foo/bar',
        }),
      ],
    },
    'path_template and operation_id are inconsistent, even if path_template at provided operation_id would match',
  );

  ok(!$openapi->find_path_item($options = { @request, operation_id => 'my_get_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/method',
          keywordLocation => jsonp(qw(/paths /foo/bar get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar get operationId)))->to_string,
          error => 'operation at operation_id does not match request method "POST"',
        }),
      ],
    },
    'request HTTP method does not match operation',
  );

  ok($openapi->find_path_item($options = { @request, method => 'POST' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/bar',
      path_captures => {},
      uri_captures => {},
      _path_item => { map +($_ => ignore), qw(get post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'my_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar post)))),
      errors => [],
    },
    'method option is uppercased',
  );

  ok(!$openapi->find_path_item($options = { @request,
        path_template => '/foo/{foo_id}', path_captures => { bloop => 'bar' } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      path_captures => { bloop => 'bar' },
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_captures names do not match path template "/foo/{foo_id}"',
        }),
      ],
    },
    'provided path template names do not match path capture names',
  );

  ok(!$openapi->find_path_item($options = { @request, path_captures => { bloop => 'bar' } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/bar',
      path_captures => { bloop => 'bar' },
      _path_item => { map +($_ => ignore), qw(get post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'my_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar post)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/bar)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar)))->to_string,
          error => 'provided path_captures names do not match path template "/foo/bar"',
        }),
      ],
    },
    'inferred path template does not match path captures',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'Get', uri => 'http://example.com/foo/bloop'), operation_id => 'my_get_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'Get',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/method',
          keywordLocation => jsonp(qw(/paths /foo/bar get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar get operationId)))->to_string,
          error => 'operation at operation_id does not match request method "Get"',
        }),
      ],
    },
    'request HTTP method does not match operation',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/foo/bar'),
      path_template => '/foo/bar', method => 'GET', operation_id => 'my_get_operation', path_captures => {} }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/bar',
      path_captures => {},
      uri_captures => {},
      operation_id => 'my_get_operation',
      _path_item => { map +($_ => ignore), qw(get post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar get)))),
      errors => [],
    },
    'path_template, method, operation_id and path_captures can all be passed, if consistent',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/something/else'),
      path_template => '/foo/bar' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/bar)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar)))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/something/else"',
        }),
      ],
    },
    'concrete path_template does not match this request URI (no captures)',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/something/else'),
      path_template => '/foo/{foo_id}', path_captures => { foo_id => 123 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 123 },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/something/else"',
        }),
      ],
    },
    'path_template with variables does not match this request URI (with captures)',
  );

  ok(!$openapi->find_path_item($options = { @request, path_template => '/foo/{foo_id}' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/something/else"',
        }),
      ],
    },
    'path_template with variables does not match this request URI (no captures)',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/foo/123'), path_template => '/foo/bar' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/bar)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar)))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/foo/123"',
        }),
      ],
    },
    'a path matches this request URI, but not the path_template we provided',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/123'), path_template => '/foo/bar', operation_id => 'another_post_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/bar)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar)))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/foo/123"',
        }),
      ],
    },
    'operation id matches URI, and a path matches this request URI, but not the path_template we provided',
  );

  ok(!$openapi->find_path_item($options = { @request, path_template => '/foo/{foo_id}', operation_id => 'my_post_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      operation_id => 'my_post_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} post operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post operationId)))->to_string,
          error => 'provided path_template and operation_id do not match request '.to_str(@request),
        }),
      ],
    },
    'path_template matches URI, but the operation_id does not map to this operation',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/something/else'),
      operation_id => 'my_get_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation_id is not consistent with request',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/123'),
      operation_id => 'my_post_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => 'my_post_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation_id is not consistent with request URI, but the real operation does exist (with the same method)',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => '0', uri => 'http://example/nothing'), operation_id => 'nothing_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => '0',
      operation_id => 'nothing_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/method',
          keywordLocation => jsonp(qw(/paths /nothing delete operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /nothing delete operationId)))->to_string,
          error => 'operation at operation_id does not match request method "0"',
        }),
      ],
    },
    'operation_id is not consistent with request method, where the method is a numeric zero',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/hello'),
      operation_id => 'another_post_operation', path_captures => { foo_id => 'goodbye' } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/{foo_id}',
      method => 'POST',
      path_captures => { foo_id => 'goodbye' },
      uri_captures => { foo_id => 'hello' },
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_captures values do not match request URI (value for foo_id differs)',
        }),
      ],
    },
    'path_captures values are not consistent with request URI',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/123'),
      operation_id => 'another_post_operation', path_captures => { foo_id => 123 } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_captures => { foo_id => 123 },
      uri_captures => { foo_id => 123 },
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      errors => [],
    },
    'path_capture values are returned as-is in the provided options hash',
  );
  is(get_type($options->{path_captures}{foo_id}), 'integer', 'passed-in path value is preserved as a number');

  ok($openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/123'),
      path_captures => { foo_id => 123 } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_captures => { foo_id => 123 },
      uri_captures => { foo_id => 123 },
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      errors => [],
    },
    'path_capture values are returned as-is in the provided options hash',
  );
  is(get_type($options->{path_captures}{foo_id}), 'integer', 'passed-in path value is preserved as a number');

  ok($openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_captures => { foo_id => '' },
      uri_captures => { foo_id => '' },
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      errors => [],
    },
    'path_capture value is the empty string',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/bar'),
      path_template => '/foo/{foo_id}' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      method => 'POST',
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      errors => [],
    },
    'can force a lower-priority path-item to match by explicitly passing path_template',
  );

  ok($openapi->find_path_item($options = { @request, operation_id => 'another_post_operation' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      method => 'POST',
      _path_item => { map +($_ => ignore), qw(parameters post delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_id => 'another_post_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} post)))),
      errors => [],
    },
    'can force a lower-priority path-item to match by explicitly passing operation_id',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get:
      operationId: my_get_operation
YAML

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/blah'),
      path_template => '/foo/{foo_id}', path_captures => { foo_id => 'blah' } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'blah' },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/foo/blah"',
        }),
      ],
    },
    'the operation does not exist under the matching path-item',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/foo/123') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    my $expected = {
      uri => isa('Mojo::URL'),
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => '123' },
      uri_captures => { foo_id => '123' },
      method => 'GET',
      operation_id => 'my_get_operation',
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'path_capture values are parsed from the request uri and returned in the provided options hash',
  );
  is(get_type($options->{path_captures}{foo_id}), 'string', 'captured path value is parsed as a string');

  ok($openapi->find_path_item($options = { @request, path_captures => { foo_id => '123' } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'path_capture values are returned as-is in the provided options hash',
  );
  is(get_type($options->{path_captures}{foo_id}), 'string', 'passed-in path value is preserved as a string');

  ok($openapi->find_path_item($options = { @request, path_template => '/foo/{foo_id}', path_captures => { foo_id => 123 } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'path_capture values are returned as-is in the provided options hash',
  );
  is(get_type($options->{path_captures}{foo_id}), 'integer', 'passed-in path value is preserved as a number');

  my $val = 123; my $str = sprintf("%s\n", $val);
  ok($openapi->find_path_item($options = { @request, path_captures => { foo_id => $val } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'path_capture values are returned as-is (even ambiguous type) in the provided options hash',
  );
  ok(Scalar::Util::isdual($options->{path_captures}{foo_id}), 'passed-in path value is preserved as a dualvar');

  ok(!$openapi->find_path_item($options = { @request, path_captures => { foo_id => 'a' } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'a' },
      uri_captures => { foo_id => 123 },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_id => 'my_get_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_captures values do not match request URI (value for foo_id differs)',
        }),
      ],
    },
    'request URI is inconsistent with provided path captures',
  );

  $OpenAPI::Modern::DEBUG = 1;
  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/bloop/blah') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
      debug => { uri_patterns => [ '\/foo\/([^/?#]*)\z' ] },
    },
    'no match for URI against /paths',
  );
  $OpenAPI::Modern::DEBUG = 0;

  my $uri = uri('http://example.com', 'foo', 'hello // there ಠ_ಠ!');
  # note: Mojo::Path::parse does not encode "!", but url_escape does
  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => $uri),
      path_template => '/foo/{foo_id}', path_captures => { foo_id => uri_encode('hello // there ಠ_ಠ!') } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => uri_encode('hello // there ಠ_ಠ!') },
      uri_captures => { foo_id => uri_encode('hello // there ಠ_ಠ!') },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      operation_id => 'my_get_operation',
      errors => [],
    },
    'path_capture values are found to be consistent with the URI when some values are url-escaped',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => $uri) }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'path captures can be properly derived from the URI when some values are url-escaped',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo.bar: # dot sorts higher than /, so this will match if we are sloppy with regexes
    get:
      operationId: dotted_foo_bar
  /foo/bar:
    get:
      operationId: concrete_foo_bar
  /foo/{foo_id}.bar:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get:
      operationId: templated_foo_bar
  /foo/.....:
    get:
      operationId: all_dots
YAML

  @request = (method => 'GET', uri => 'http://example.com/foo/bar');
  ok($openapi->find_path_item($options = { @request }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      path_captures => {},
      uri_captures => {},
      path_template => '/foo/bar',
      method => 'GET',
      operation_id => 'concrete_foo_bar',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar get)))),
      errors => [],
    },
    'paths with dots are not treated as regex wildcards when matching against URIs',
  );

  ok(!$openapi->find_path_item($options = { @request, operation_id => 'dotted_foo_bar' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'dotted_foo_bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'provided operation_id and inferred path_template does not match request',
  );

  ok($openapi->find_path_item($options = { @request, operation_id => 'concrete_foo_bar' }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'inferred (correct) path_template matches request uri',
  );

  @request = (method => 'GET', uri => 'http://example.com/foo/x.bar');
  ok($openapi->find_path_item($options = { @request }), to_str(@request).': lookup succeeded');
  cmp_result(
    my $got_options = $options,
    {
      uri => isa('Mojo::URL'),
      path_captures => { foo_id => 'x' },
      uri_captures => { foo_id => 'x' },
      path_template => '/foo/{foo_id}.bar',
      operation_id => 'templated_foo_bar',
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id}.bar get)))),
      errors => [],
    },
    'capture values are still captured when using dots in path template',
  );

  ok(!$openapi->find_path_item($options = { @request, operation_id => 'all_dots' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'all_dots',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'provided operation_id and inferred path_template does not match request',
  );

  ok($openapi->find_path_item($options = { @request, operation_id => 'templated_foo_bar' }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$got_options,
      uri => isa('Mojo::URL'),
      operation_uri => str($got_options->{operation_uri}),
    },
    'inferred (correct) path_template matches request uri',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get: {}
YAML

  @request = (method => 'GET', uri => 'http://example.com/foo/text%2Fpl%5Dain');
  ok($openapi->find_path_item($options = { @request }), to_str(@request).': lookup succeeded');
  is_equal($options->{path_captures}{foo_id}, 'text%2Fpl%5Dain', 'got path variable, still encoded');

  @request = (method => 'GET', uri => 'http://example.com/foo/bar');
  ok($openapi->find_path_item($options = { @request }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'no path_template provided, but is inferred; no operation_id is recorded, because one does not exist in the schema document',
  );

  ok($openapi->find_path_item($options = { @request, path_template => '/foo/{foo_id}' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'path_template provided; no operation_id is recorded, because one does not exist in the schema document',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => $lots_of_options = decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    my_path_item:
      description: good luck finding a path_template
      post:
        operationId: my_components_pathItem_operation
        callbacks:
          my_callback:
            '{$request.query.queryUrl}': # note this is a path-item
              post:
                operationId: my_components_pathItem_callback_operation
    my_path_item2:
      description: this should be useable, as it is $ref'd by a /paths/<template> path item
      post:
        operationId: my_reffed_component_operation
paths:
  /foo:
    $ref: '#/components/pathItems/my_path_item2'
  /foo/bar:
    post:
      callbacks:
        my_callback:
          '{$request.query.queryUrl}': # note this is a path-item
            post:
              operationId: my_paths_pathItem_callback_operation
webhooks:
  my_hook:  # note this is a path-item
    description: good luck here too
    post:
      operationId: my_webhook_operation
  zero_hook:
    post:
      operationId: '0'
YAML

  @request = (method => 'POST', uri => 'http://example.com/foo/bar');
  ok(!$openapi->find_path_item($options = { @request, operation_id => 'my_components_pathItem_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => 'my_components_pathItem_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation is not under a path-item with a path template',
  );

  ok(!$openapi->find_path_item($options = { @request, path_template => '/foo/bar', operation_id => 'my_components_pathItem_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      path_template => '/foo/bar',
      method => 'POST',
      operation_id => 'my_components_pathItem_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/bar post)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar post)))->to_string,
          error => 'provided path_template and operation_id do not match request '.to_str(@request),
        }),
      ],
    },
    'this operation cannot be reached by using this path template',
  );

  # TODO: no way at present to match a webhook request to its path and path_template (and OpenAPI
  # 3.x does not provide for specifying a path_template for webhooks)
  ok(!$openapi->find_path_item($options = { @request, operation_id => 'my_webhook_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => 'my_webhook_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation is not under a path-item with a path template',
  );

  ok(!$openapi->find_path_item($options = { @request, operation_id => '0' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => '0',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation is not under a path-item with a path template - operation_id is "false"',
  );

  # TODO: no way at present to match a callback request to its path-item embedded under the
  # operation, rather than to the top level /paths/*
  ok(!$openapi->find_path_item($options = { @request, operation_id => 'my_paths_pathItem_callback_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => 'my_paths_pathItem_callback_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation is not directly under a path-item with a path template',
  );

  ok(!$openapi->find_path_item($options = { @request, operation_id => 'my_components_pathItem_callback_operation' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      operation_id => 'my_components_pathItem_callback_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'operation is not under a path-item with a path template',
  );

  @request = (method => 'POST', uri => 'http://example.com/foo');

  ok($openapi->find_path_item($options = { @request }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      operation_id => 'my_reffed_component_operation',
      path_captures => {},
      uri_captures => {},
      path_template => '/foo',
      method => 'POST',
      _path_item => { description => ignore, post => { operationId => 'my_reffed_component_operation' }},
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item2/post'),
      errors => [],
    },
    'found path-item on the far side of a $ref using the request uri',
  );

  ok($openapi->find_path_item($options = { @request, operation_id => 'my_reffed_component_operation' }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      operation_id => 'my_reffed_component_operation',
      path_captures => {},
      uri_captures => {},
      path_template => '/foo',
      method => 'POST',
      _path_item => { description => ignore, post => { operationId => 'my_reffed_component_operation' }},
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item2/post'),
      errors => [],
    },
    'found path-item on the far side of a $ref using an operationId, and verified against the request uri',
  );

  ok($openapi->find_path_item($options = { @request, path_template => '/foo' }), to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      operation_id => 'my_reffed_component_operation',
      path_captures => {},
      uri_captures => {},
      path_template => '/foo',
      method => 'POST',
      _path_item => { description => ignore, post => { operationId => 'my_reffed_component_operation' }},
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item2/post'),
      errors => [],
    },
    'found path-item and method on the far side of a $ref using path_template, and verified against the request uri',
  );

  ok($openapi->find_path_item($options = { @request, path_template => '/foo', operation_id => 'my_reffed_component_operation' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      _path_item => { description => ignore, post => { operationId => 'my_reffed_component_operation' }},
      _operation => ignore,
      _operation_path_suffix => '/post',
      path_template => '/foo',
      path_captures => {},
      uri_captures => {},
      method => 'POST',
      operation_id => 'my_reffed_component_operation',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item2/post'),
      errors => [],
    },
    'can find a path-item by operation_id, and then verify the provided path_template against the request despite there being a $ref in the way',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    bar:
      post: {}
    foo-bar:
      get: {}
paths:
  /bar:
    $ref: '#/components/pathItems/bar'
  /foo/bar:
    $ref: '#/components/pathItems/foo-bar'
YAML

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/blech/bar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'error locations are correct after multiple unanchored matches of uri against paths',
  );

  ok(!$openapi->find_path_item($options = { @request, path_template => '/bar' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /bar)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /bar)))->to_string,
          error => 'provided path_template does not match request URI "http://example.com/blech/bar"',
        }),
      ],
    },
    'error locations are correct after a single unanchored match of uri against paths',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/foo/bar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'error locations are correct after multiple unanchored matches of uri against paths, with bad method',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo!bar:
    get: {}
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get: {}
YAML

  ok($openapi->find_path_item($options = { request => request('GET', 'http://example.com/foo%21bar') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      uri => isa('Mojo::URL'),
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      path_template => '/foo!bar',
      path_captures => {},
      uri_captures => {},
      method => 'GET',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo!bar get)))),
      errors => [],
    },
    'an unnormalized URI will still match, after normalization',
  );

  ok($openapi->find_path_item($options = { request => request('GET', 'http://example.com/foo/a%21%2Fb') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      uri => isa('Mojo::URL'),
      _path_item => { get => ignore, parameters => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'a!%2Fb' },
      uri_captures => { foo_id => 'a!%2Fb' },
      method => 'GET',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'path capture variable characters are normalized',
  );

  ok(!$openapi->find_path_item($options = { request => @request = request('GET', 'http://example.com/foo%2Fbar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      request => isa('Mojo::Message::Request'),
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'an encoded / is not decoded when performing the match',
  );
};

subtest 'matching with server urls' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
servers:
  - url: http://example.com
  - url: http://example2.com/foo
paths:
  /:
    get: {}
YAML

  my @request = (method => 'GET', uri => 'http://example.com');
  ok($openapi->find_path_item(my $options = { @request }), 'lookup succeeded');
  cmp_result(
    $options,
    my $expected = {
      uri => isa('Mojo::URL'),
      path_template => '/',
      path_captures => {},
      uri_captures => {},
      method => 'GET',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths / get)))),
      errors => [],
    },
    'path_template inferred from request uri; empty path maps to /',
  );

  ok($openapi->find_path_item($options = { @request, path_template => '/' }), 'lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'provided path_template verified against request uri with empty path',
  );

  @request = (method => 'GET', uri => 'http://example.com/');
  ok($openapi->find_path_item($options = { @request }), 'lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'path_template inferred from request uri; / path maps to /',
  );

  @request = (method => 'GET', uri => 'http://example2.com/foo');
  ok($openapi->find_path_item($options = { @request }), 'lookup succeeded');
  cmp_result(
    $options,
    $expected,
    'path_template inferred from request uri; empty path (because server url swallows path) maps to /',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    foo-fooid:
      get:
        servers:
          - url: http://dev.example.com
          - url: http://dev.example.com/subdir
          - url: http://{host}.example2.com
            variables:
              host:
                default: prod
                enum: [dev, stg, prod]
      additionalOperations:
        ~FOO-bar:
          servers:
            - url: http://dev.example.com
            - url: http://dev.example.com/subdir
            - url: http://{host}.example2.com
              variables:
                host:
                  default: prod
                  enum: [dev, stg, prod]
    bar-barid:
      servers:
        - url: http://stg.example.com
        - url: http://stg.example.com/subdir
        - url: http://{host}.example2.com
          variables:
            host:
              default: prod
              enum: [dev, stg, prod]
      get: {}
      post:
        servers: []   # overrides the entry at the path-item level, defaulting to [{url=>'/'}]
    qux-quxid:
      get: {}
    bad-dog:
      get:
        servers:
          - url: http://{host}.example2.com
            variables:
              host:
                default: boo
    bad-host:
      get:
        servers:
          - url: http://{host}.example2.com
            variables:
              host:
                default: boo
          - url: http://alternative.{domain}
            variables:
              domain:
                default: example2.com
                enum: [ example2.com ]
      post: {}
      servers:
        - url: http://{host}.example2.com
          variables:
            host:
              default: boo
    worse-host:
      get: {}
servers:
  - url: http://prod.example.com
  - url: http://prod.example.com/subdir
  - url: /subdir
  - url: http://{host}.example2.com
    variables:
      host:
        default: prod
        enum: [dev, stg, prod]
paths:
  /subdir-operation:
    get:
      servers:
        - url: /subdir
  /subdir-path-item:
    get: {}
    servers:
      - url: /subdir
  /subdir-global:
    get: {}
  /foo/{foo_id}:
    $ref: '#/components/pathItems/foo-fooid'    # servers at operation level
  /bar/{bar_id}:
    $ref: '#/components/pathItems/bar-barid'    # servers at path-item level
  /qux/{qux_id}:
    $ref: '#/components/pathItems/qux-quxid'    # no custom servers; fall back to global
  /bad/dog:
    $ref: '#/components/pathItems/bad-dog'      # ""
  /bad/{host}:
    $ref: '#/components/pathItems/bad-host'     # servers at operation level
  /worse/{host}:
    $ref: '#/components/pathItems/worse-host'   # no custom servers; fall back to global
YAML

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://bloop.example.com/foo?x=1') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request) =~ s/\?.+\z//r,
        }),
      ],
    },
    'matching path_template but not any server urls is a match failure',
  );

  local $OpenAPI::Modern::DEBUG = 1;
  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example.com/foo/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 1 },
      uri_captures => { foo_id => 1 },
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [],
      debug => { uri_patterns => [
          '\/bad\/dog\z',
          '\/bad\/([^/?#]*)\z',
          '\/bar\/([^/?#]*)\z',
          '\/foo\/([^/?#]*)\z',
          '^http\:\/\/dev\.example\.com',
        ] },
    },
    'with the correct host, the uri matches on a server url from operation + path_template',
  );
  local $OpenAPI::Modern::DEBUG = 0;

  ok($openapi->find_path_item($options = { @request = (method => '~FOO-bar', uri => 'http://dev.example.com/foo/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => '~FOO-bar',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 1 },
      uri_captures => { foo_id => 1 },
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/~0FOO-bar',
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/additionalOperations/~0FOO-bar'),
      errors => [],
    },
    '..and also when using an unconventional method',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://stg.example.com/bar/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bar/{bar_id}',
      path_captures => { bar_id => 1 },
      uri_captures => { bar_id => 1 },
      _path_item => { get => ignore, post => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/bar-barid/get'),
      errors => [],
    },
    'with the correct host, the uri matches on a server url from path-item + path_template',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://prod.example.com/qux/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/qux/{qux_id}',
      path_captures => { qux_id => 1 },
      uri_captures => { qux_id => 1 },
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/qux-quxid/get'),
      errors => [],
    },
    'with the correct host, the uri matches on a server url from global servers + path_template',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example.com/subdir/foo/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 1 },
      uri_captures => { foo_id => 1 },
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [],
    },
    'the uri can match on a server url with a path prefix, even when another match comes first, servers at operation level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://stg.example.com/subdir/bar/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bar/{bar_id}',
      path_captures => { bar_id => 1 },
      uri_captures => { bar_id => 1 },
      _path_item => { get => ignore, post => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/bar-barid/get'),
      errors => [],
    },
    'the uri can match on a server url with a path prefix, even when another match comes first, servers at path-item level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://prod.example.com/subdir/qux/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/qux/{qux_id}',
      path_captures => { qux_id => 1 },
      uri_captures => { qux_id => 1 },
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/qux-quxid/get'),
      errors => [],
    },
    'the uri can match on a server url with a path prefix, even when another match comes first, servers at global level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/subdir/subdir-operation?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/subdir-operation',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /subdir-operation get)))),
      errors => [],
    },
    'a relative server url is resolved against the absolute retrieval uri to match the request, with servers at operation level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/subdir/subdir-path-item?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/subdir-path-item',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /subdir-path-item get)))),
      errors => [],
    },
    'a relative server url is resolved against the absolute retrieval uri to match the request, with servers at path-item level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/subdir/subdir-global?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/subdir-global',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /subdir-global get)))),
      errors => [],
    },
    'a relative server url is resolved against the absolute retrieval uri to match the request, with servers at global level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://operation.example2.com/bad/operation') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bad/{host}',
      path_captures => { host => 'operation' },
      uri_captures => { host => 'operation' },
      _path_item => ignore,
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/bad-host/get'),
      errors => [],
    },
    'duplicate variable names between server url and path template are acceptable if the values are the same',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://operation.example2.com/bad/operation2') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'server url did not match when {host} is reused in path_template and server url with different concrete values',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://xn--'.punycode_encode('ಠ_ಠ').'.example2.com/bad/'.uri_encode('ಠ_ಠ')) }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bad/{host}',
      path_captures => { host => uri_encode('ಠ_ಠ') },
      uri_captures => { host => 'ಠ_ಠ' },
      _path_item => ignore,
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment('/components/pathItems/bad-host/get')),
      errors => [],
    },
    'duplicate server variable values are handled even when encoded differently',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://operation.example2.com/bad/bar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'no match when using the same template name between a server url and the path template with different values, with operation level servers',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://path-item.example2.com/bad/bar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'no match when using the same template name between a server url and the path template with different values, with path-item level servers',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://global.example2.com/worse/bar') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'no match when using the same template name between a server url and the path template with different values, with global servers',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://zip.example2.com/foo/1', path_template => '/foo/{foo_id}') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} $ref get servers 2 variables host enum)),
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/foo-fooid/get/servers/2/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    'server url templated value must match the enum specification; error from servers at operation',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => '~FOO-bar', uri => 'http://zip.example2.com/foo/1', path_template => '/foo/{foo_id}') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => '~FOO-bar',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/~0FOO-bar',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} $ref additionalOperations ~FOO-bar servers 2 variables host enum)),
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/foo-fooid/additionalOperations/~0FOO-bar/servers/2/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    '...and also when using an unconventional method',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://zip.example2.com/bar/1', path_template => '/bar/{bar_id}') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bar/{bar_id}',
      _path_item => { get => ignore, post => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /bar/{bar_id} $ref servers 2 variables host enum)),
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/bar-barid/servers/2/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    'server url templated value must match the enum specification; error from servers at path-item',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://zip.example2.com/qux/1', path_template => '/qux/{qux_id}') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/qux/{qux_id}',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => '/servers/3/variables/host/enum',
          absoluteKeywordLocation => $doc_uri.'#/servers/3/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    'server url templated value must match the enum specification; error from servers at global level',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://zip.example2.com/foo/1') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'match failed due to server url templated value not matching the enum specification; error from servers at operation',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://alternative.example2.com/bad/bunny') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bad/{host}',
      path_captures => { host => 'bunny' },
      uri_captures => { domain => 'example2.com', host => 'bunny' },
      _path_item => { map +($_ => ignore), qw(get post servers) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/bad-host/get'),
      errors => [],
    },
    'one server url entry fails due to bad enum, but the second succeeds: match succeeds with no errors',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://woof.example2.com/bad/dog') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bad/dog',
      path_captures => {},
      uri_captures => { host => 'woof' },
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/bad-dog/get'),
      errors => [],
    },
    'one path entry fails due to bad server enum, but the second path entry is valid with no errors',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example2.com/foo/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 1 },
      uri_captures => { host => 'dev', foo_id => 1 },
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [],
    },
    'the uri matches on a templated server url from operation + path_template',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://stg.example2.com/bar/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bar/{bar_id}',
      path_captures => { bar_id => 1 },
      uri_captures => { host => 'stg', bar_id => 1 },
      _path_item => { get => ignore, post => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/bar-barid/get'),
      errors => [],
    },
    'the uri matches on a templated server url from path-item + path_template',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://prod.example2.com/qux/1?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/qux/{qux_id}',
      path_captures => { qux_id => 1 },
      uri_captures => { host => 'prod', qux_id => 1 },
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri.'#/components/pathItems/qux-quxid/get'),
      errors => [],
    },
    'the uri matches on a templated server url from global servers + path_template',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'POST', uri => 'http://example.com/bar/1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'POST',
      path_template => '/bar/{bar_id}',
      path_captures => { bar_id => 1 },
      uri_captures => { bar_id => 1 },
      _path_item => { get => ignore, post => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/bar-barid/post'),
      errors => [],
    },
    'operation-level servers object overrides one at path-item; because it is empty the default is used (which resolves to the retrieval uri)',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example2.com/foo/1?x=1'),
        uri_captures => { not_host => 'dev', foo_id => 1 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      uri_captures => { not_host => 'dev', foo_id => 1 },
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} $ref)),
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/foo-fooid',
          error => 'provided uri_captures names do not match extracted values',
        }),
      ],
    },
    'uri_captures names are not correct',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example2.com/foo/1?x=1'),
      uri_captures => { host => 'not_dev', foo_id => 1 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      uri_captures => { host => 'not_dev', foo_id => 1 },
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} $ref)),
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/foo-fooid',
          error => 'provided uri_captures values do not match request URI (value for host differs)'
        }),
      ],
    },
    'uri_captures values are not correct',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example2.com/foo/1?x=1'),
      uri_captures => { host => 'dev', foo_id => 1 }, path_captures => { foo_id => 2 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      uri_captures => { host => 'dev', foo_id => 1 },
      path_captures => { foo_id => 2 },
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} $ref)),
          absoluteKeywordLocation => str($doc_uri.'#/components/pathItems/foo-fooid'),
          error => 'provided path_captures values do not match request URI (value for foo_id differs)'
        }),
      ],
    },
    'path_captures values are inconsistent with uri_captures values',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://dev.example2.com/foo/1?x=1'),
      uri_captures => { host => 'dev', foo_id => 1 }, path_captures => { foo_id => 1 } }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(get additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      uri_captures => { host => 'dev', foo_id => 1 },
      path_captures => { foo_id => 1 },
      operation_uri => str($doc_uri.'#/components/pathItems/foo-fooid/get'),
      errors => [],
    },
    'path_captures and uri_captures are consistent',
  );


  $openapi = OpenAPI::Modern->new(
    debug => 1,
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get:
      servers:
        - url: http://☃.example.com/🦑/foo                  # a concrete variation of last entry
        - url: http://xn--n3h.example.com/%F0%9F%A6%91/bar  # another concrete variation of last entry
        - url: http://{host}.example.com/{subdir}/{subdir2}
          variables:
            host:
              default: prod
              enum: [dev, stg, prod, ☃, 💩🍓]
            subdir:
              default: 🦑
              enum: [🦑, 🦑🦀]
            subdir2:
              default: foo
YAML

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://☃.example.com/🦑/foo/foo/bar') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected = {
      uri => str('http://xn--n3h.example.com/%F0%9F%A6%91/foo/foo/bar'),  # post-normalization
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
      debug => {
        uri_patterns => [
          '\/foo\/([^/?#]*)\z',
          '^http\:\/\/xn\-\-n3h\.example\.com\/\%F0\%9F\%A6\%91\/foo', # <-- we matched servers/0
        ],
      },
    },
    'server urls are normalized so they use the same punycoding and url-escaping as the uri themselves',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://☃.example.com/🦑/bar/foo/bar') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected = {
      uri => str('http://xn--n3h.example.com/%F0%9F%A6%91/bar/foo/bar'),  # post-normalization
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => 'bar' },
      uri_captures => { foo_id => 'bar' },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
      debug => {
        uri_patterns => [
          '\/foo\/([^/?#]*)\z',
          '^http\:\/\/xn\-\-n3h\.example\.com\/\%F0\%9F\%A6\%91\/foo',
          '^http\:\/\/xn\-\-n3h\.example\.com\/\%F0\%9F\%A6\%91\/bar', # <-- we matched servers/1
        ],
      },
    },
    'already-encoded server urls are acceptable as well',
  );

  # ☃⭐️ doesn't punycode-rountrip: see https://github.com/mojolicious/mojo/issues/2287
  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://💩🍓.example.com/🦑🦀/xn--n3h/foo/ಠ_ಠ') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected = {
      uri => str('http://xn--ti8hlv.example.com/%F0%9F%A6%91%F0%9F%A6%80/xn--n3h/foo/%E0%B2%A0_%E0%B2%A0'),  # post-normalization
      method => 'GET',
      path_template => '/foo/{foo_id}',
      path_captures => { foo_id => uri_encode('ಠ_ಠ') },
      uri_captures => { host => '💩🍓', subdir => '🦑🦀', subdir2 => 'xn--n3h', foo_id => uri_encode('ಠ_ಠ') },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
      debug => {
        uri_patterns => [
          '\/foo\/([^/?#]*)\z',
          '^http\:\/\/xn\-\-n3h\.example\.com\/\%F0\%9F\%A6\%91\/foo',
          '^http\:\/\/xn\-\-n3h\.example\.com\/\%F0\%9F\%A6\%91\/bar',
          '^http\:\/\/([^/?#]*)\.example\.com\/([^/?#]*)\/([^/?#]*)',  # <-- we matched servers/2
        ],
      },
    },
    'can properly extract unicode characters with a server url template: punydecoding from the host, and url-unescaping from the path',
  );


  $openapi = OpenAPI::Modern->new(
    debug => 1,
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /:
    get:
      servers:
        - url: http://example1.com/foo%2Fbaz
        - url: http://example2.com/{x}
          variables:
            x:
              default: foo
YAML

  ok($openapi->find_path_item(
      $options = { @request = (method => 'GET', uri => 'http://example1.com/foo%2Fbaz') }),
    to_str(@request).': lookup succeeded');

  ok($openapi->find_path_item(
      $options = { @request = (method => 'GET', uri => 'http://example2.com/foo%2Fbar') }),
    to_str(@request).': lookup succeeded');

  is_equal($options->{uri_captures}{x}, 'foo/bar', 'got server variable, url-decoded');


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri_rel,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    foo:
      get:
        servers:
          - url: /subdir
    bar:
      get: {}
      servers:
        - url: /subdir
    baz:
      get: {}
paths:
  /foo:
    $ref: '#/components/pathItems/foo'
  /bar:
    $ref: '#/components/pathItems/bar'
  /baz:
    $ref: '#/components/pathItems/baz'
servers:
  - url: /subdir
YAML

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/subdir/foo?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri_rel.'#/components/pathItems/foo/get'),
      errors => [],
    },
    'a relative server url is resolved against the relative retrieval uri to match the request, with servers at the operation level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/subdir/bar?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/bar',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri_rel.'#/components/pathItems/bar/get'),
      errors => [],
    },
    'a relative server url is resolved against the relative retrieval uri to match the request, with servers at the path-item level',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/subdir/baz?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/baz',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri_rel.'#/components/pathItems/baz/get'),
      errors => [],
    },
    'a relative server url is resolved against the relative retrieval uri to match the request, with servers at the global level',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri_rel,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get: {}
YAML

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com:'.int(300+int(rand(1000))).'/foo?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri_rel->clone->fragment(jsonp(qw(/paths /foo get)))),
      errors => [],
    },
    'the default (relative) server url is resolved against the relative retrieval uri to match the request; request has a custom and unpredictable port',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => '/foo?x=1') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri_rel->clone->fragment(jsonp(qw(/paths /foo get)))),
      errors => [],
    },
    'a relative server url is resolved against the relative retrieval uri to match the request; request has no host or scheme',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get: {}
servers:
  - url: .
  - url: /subdir
  - url: ./subdir2
YAML

  foreach my $server_and_path (
    [ '.', '/foo' ],
    [ '/subdir', '/subdir/foo' ],
    [ './subdir2', '/subdir2/foo' ],
  ) {
    my ($server, $path) = @$server_and_path;
    ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com'.$path) }),
      to_str(@request).': lookup succeeded');
    cmp_result(
      $options,
      {
        uri => isa('Mojo::URL'),
        method => 'GET',
        path_template => '/foo',
        path_captures => {},
        uri_captures => {},
        _path_item => { get => ignore },
        _operation => ignore,
        _operation_path_suffix => '/get',
        operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo get)))),
        errors => [],
      },
      $server.' is a valid server url and is properly normalized',
    );
  }


  $openapi = OpenAPI::Modern->new(
    openapi_uri => Mojo::URL->new('http://example.com/api{foo}/api.json'),
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get: {}
servers:
  - url: .
YAML

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/api{foo}/foo') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => str('http://example.com/api%7Bfoo%7D/foo'),  # post-normalization
      method => 'GET',
      path_template => '/foo',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($openapi->entry_document->canonical_uri->clone->fragment(jsonp(qw(/paths /foo get)))),
      errors => [],
    },
    'braces in the retrieval uri (and therefore in the normalized server url) aren\'t mistaken for template variables',
  );


  $openapi = OpenAPI::Modern->new(
    # note: no retrieval uri
    debug => 1,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
servers:
  - url: /{subdir}
    variables:
      subdir:
        default: x
paths:
  /foo:
    get: {}
YAML

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/x/foo') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/foo',
      debug => {
        uri_patterns => [
          '\\/foo\\z',
          '^http\\:\\/\\/example\\.com\\/([^/?#]*)',
        ],
      },
      path_captures => {},
      uri_captures => { subdir => 'x' },
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str('#'.jsonp(qw(/paths /foo get))), # note: no host for operation uri
      errors => [],
    },
    'when retrieval uri is undefined, the server url is relative and is resolved against the request URI',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/z/foo') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      uri_captures => { subdir => 'z' },
      debug => {
        uri_patterns => [
          '\\/foo\\z',
          '^http\\:\\/\\/example2\\.com\\/([^/?#]*)',
        ],
      },
    },
    '..which also means the request URI can use an arbitrary host',
  );


  $openapi = OpenAPI::Modern->new(
    debug => 1,
    openapi_uri => 'http://example.com/main_api',
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
servers:
  - url: /{host}
    variables:
      host:
        default: zip
        enum: [ zip ]
paths:
  /global:
    $ref: 'http://example2.com/secondary_api#/components/pathItems/global_path'
  /path_item:
    $ref: 'http://example2.com/secondary_api#/components/pathItems/path_item_path'
  /operation:
    $ref: 'http://example2.com/secondary_api#/components/pathItems/operation_path'
YAML

  my $doc2 = JSON::Schema::Modern::Document::OpenAPI->new(
    evaluator => $openapi->evaluator,
    canonical_uri => 'http://example2.com/secondary_api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
servers:    # global servers in secondary document are not used for paths originating in main document
  - url: /zip
components:
  pathItems:
    global_path:
      # servers for this operation come from the entry document
      get: {}
    path_item_path:
      servers:
        - url: /{host}
          variables:
            host:
              default: prod
              enum: [dev, stg, prod]
      get: {}
    operation_path:
      get:
        servers:
          - url: /{host}
            variables:
              host:
                default: prod
                enum: [dev, stg, prod]
YAML

  $openapi->evaluator->add_document($doc2);

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/zip/operation', path_template => '/operation') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/operation',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      debug => {
        uri_patterns => [
          '\\/operation\\z',
          '^http\\:\\/\\/example2\\.com\\/([^/?#]*)',
        ],
      },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /operation $ref get servers 0 variables host enum)),
          absoluteKeywordLocation => 'http://example2.com/secondary_api#/components/pathItems/operation_path/get/servers/0/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    'server url error at operation level is correct after $ref to path-item in another document (failed)',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/dev/operation', path_template => '/operation') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      operation_uri => str('http://example2.com/secondary_api#/components/pathItems/operation_path/get'),
      path_captures => {},
      uri_captures => { host => 'dev' },
      errors => [],
    },
    'server url error at operation level is correct after $ref to path-item in another document (success)',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/zip/path_item', path_template => '/path_item') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/path_item',
      _path_item => { get => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      debug => {
        uri_patterns => [
          '\\/path_item\\z',
          '^http\\:\\/\\/example2\\.com\\/([^/?#]*)',
        ],
      },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /path_item $ref servers 0 variables host enum)),
          absoluteKeywordLocation => 'http://example2.com/secondary_api#/components/pathItems/path_item_path/servers/0/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    'server url error at path-item level is correct after $ref to path-item in another document (failed)',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/dev/path_item', path_template => '/path_item') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      operation_uri => str('http://example2.com/secondary_api#/components/pathItems/path_item_path/get'),
      path_captures => {},
      uri_captures => { host => 'dev' },
      errors => [],
    },
    'server url error at path-item level is correct after $ref to path-item in another document (success)',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/dev/global', path_template => '/global') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/global',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      debug => {
        uri_patterns => [
          '\\/global\\z',
          '^http\\:\\/\\/example\\.com\\/([^/?#]*)',
        ],
      },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/servers 0 variables host enum)),
          absoluteKeywordLocation => 'http://example.com/main_api#/servers/0/variables/host/enum',
          error => 'server url value does not match any of the allowed values',
        }),
      ],
    },
    'server url at the global level uses the document containing the Server Object to determine the full request URI (failed)',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/zip/global', path_template => '/global') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      operation_uri => str('http://example2.com/secondary_api#/components/pathItems/global_path/get'),
      path_captures => {},
      uri_captures => { host => 'zip' },
      errors => [],
    },
    'server url at the global level uses the document containing the Server Object to determine the full request URI (success)',
  );


  $openapi = OpenAPI::Modern->new(
    debug => 1,
    openapi_uri => 'http://example.com/main_api',
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
servers: []
paths:
  /global:
    $ref: 'http://example2.com/secondary_api#/components/pathItems/global_path'
  /path_item:
    $ref: 'http://example2.com/secondary_api#/components/pathItems/path_item_path'
  /operation:
    $ref: 'http://example2.com/secondary_api#/components/pathItems/operation_path'
YAML

  $doc2 = JSON::Schema::Modern::Document::OpenAPI->new(
    evaluator => $openapi->evaluator,
    canonical_uri => 'http://example2.com/secondary_api',
    schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
servers: [] # global servers in secondary document are not used for paths originating in main document
components:
  pathItems:
    global_path:
      # servers for this operation come from the entry document
      get: {}
    path_item_path:
      servers: []
      get: {}
    operation_path:
      get:
        servers: []
YAML

  $openapi->evaluator->add_document($doc2);

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/operation', path_template => '/operation') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/operation',
      debug => {
        uri_patterns => [
          '\\/operation\\z',
          '^http\\:\\/\\/example2\\.com',
        ],
      },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /operation)),
          absoluteKeywordLocation => 'http://example.com/main_api#'.jsonp(qw(/paths /operation)),
          error => 'provided path_template does not match request URI "http://example.com/operation"',
        }),
      ],
    },
    'server url is "/" for operation, resolving to the secondary document, which does not match the request',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/operation', path_template => '/operation') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str('http://example2.com/secondary_api#/components/pathItems/operation_path/get'),
      path_captures => {},
      uri_captures => {},
      errors => [],
    },
    'server url is "/" for operation-, resolving to the secondary document, which matches the request',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/path_item', path_template => '/path_item') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/path_item',
      debug => {
        uri_patterns => [
          '\\/path_item\\z',
          '^http\\:\\/\\/example2\\.com',
        ],
      },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /path_item)),
          absoluteKeywordLocation => 'http://example.com/main_api#'.jsonp(qw(/paths /path_item)),
          error => 'provided path_template does not match request URI "http://example.com/path_item"',
        }),
      ],
    },
    'server url is "/" for path-item, resolving to the secondary document, which does not match the request',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/path_item', path_template => '/path_item') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      _path_item => { get => ignore, servers => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str('http://example2.com/secondary_api#/components/pathItems/path_item_path/get'),
      path_captures => {},
      uri_captures => {},
      errors => [],
    },
    'server url is "/" for path-item, resolving to the secondary document, which matches the request',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/global', path_template => '/global') }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    $expected = {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/global',
      debug => {
        uri_patterns => [
          '\\/global\\z',
          '^http\\:\\/\\/example\\.com',
        ],
      },
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /global)),
          absoluteKeywordLocation => 'http://example.com/main_api#'.jsonp(qw(/paths /global)),
          error => 'provided path_template does not match request URI "http://example2.com/global"',
        }),
      ],
    },
    'server url is "/" for the global object, resolving to the main document, which does not match the request',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/global', path_template => '/global') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      %$expected,
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str('http://example2.com/secondary_api#/components/pathItems/global_path/get'),
      path_captures => {},
      uri_captures => {},
      errors => [],
    },
    'server url is "/" for the global object, resolving to the main document, which matches the request',
  );
};

subtest 'some esoteric match cases' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /user/{id}:
    parameters:
      - name: id
        required: true
        in: path
        schema: {}
    get:
      operationId: user_get
  /company/acme:
    $ref: '#/paths/~1animal~1giraffe'
  /company/{id}:
    $ref: '#/paths/~1user~1%7Bid%7D'
  /animal/giraffe:
    # note: no operation_id
    get: {}
  /animal/tiger:
    get:
      operationId: tiger_get
  /animal/{name}:
    parameters:
      - name: name
        in: path
        required: true
        schema: {}
    get:
      operationId: animal_get
  /empty/operation/id:
    get:
      operationId: ''
YAML

  my @request = (method => 'GET', uri => 'http://example.com/user/1');
  ok($openapi->find_path_item(my $options = { @request, operation_id => 'user_get' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'user_get',
      path_template => '/user/{id}',
      path_captures => { id => 1 },
      uri_captures => { id => 1 },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /user/{id} get)))),
      errors => [],
    },
    'found the right path-item for an operation shared by multiple paths, no $refs',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/company/2'), operation_id => 'user_get' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'user_get',
      path_template => '/company/{id}',
      path_captures => { id => 2 },
      uri_captures => { id => 2 },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /user/{id} get)))),
      errors => [],
    },
    'found the right path-item for an operation shared by multiple paths, $ref from the path to the path-item',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/company/acme'), operation_id => 'tiger_get' }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'tiger_get',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'two URI matches through a $ref do not match provided operation_id',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/animal/giraffe'), operation_id => 'animal_get' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'animal_get',
      path_template => '/animal/{name}',
      path_captures => { name => 'giraffe' },
      uri_captures => { name => 'giraffe' },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /animal/{name} get)))),
      errors => [],
    },
    'can force a match to a lower-priority path by providing the operation_id (where first match has no operationId',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/animal/tiger'), operation_id => 'animal_get' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'animal_get',
      path_template => '/animal/{name}',
      path_captures => { name => 'tiger' },
      uri_captures => { name => 'tiger' },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /animal/{name} get)))),
      errors => [],
    },
    'can force a match to a lower-priority path by providing the operation_id (where first match does have an operationId',
  );

  ok(!$openapi->find_path_item($options = { @request, operation_id => 'user_get' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'user_get',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'provided operation_id does not match any request',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/company/2'), path_template => '/company/{id}', operation_id => 'user_get' }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'user_get',
      path_template => '/company/{id}',
      path_captures => { id => 2 },
      uri_captures => { id => 2 },
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /user/{id} get)))),
      errors => [],
    },
    'found the right path-item with path_template for an operation shared by multiple paths, $ref from the path to the path-item',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/animal/giraffe'), path_template => '/animal/giraffe', operation_id => 'animal_get' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => 'animal_get',
      path_template => '/animal/giraffe',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /animal/giraffe get)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /animal/giraffe get)))->to_string,
          error => 'provided path_template and operation_id do not match request '.to_str(@request),
        }),
      ],
    },
    'cannot match path and path_template when the path-item does not have an operationId',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/animal/tiger'), path_template => '/animal/{name}', operation_id => 'tiger_get' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/animal/{name}',
      operation_id => 'tiger_get',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /animal/{name} get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /animal/{name} get operationId)))->to_string,
          error => 'provided path_template and operation_id do not match request '.to_str(@request),
        }),
      ],
    },
    'cannot match path and path_template when the path-item has the wrong operationId',
  );

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/animal/giraffe'), operation_id => '' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      operation_id => '',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'no match found for request '.to_str(@request),
        }),
      ],
    },
    'requesting an empty-string operation_id without path_template does not match an operation with no operationId',
  );

  ok(!$openapi->find_path_item($options = { @request, path_template => '/animal/giraffe', operation_id => '' }), 'lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/animal/giraffe',
      operation_id => '',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /animal/giraffe get)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /animal/giraffe get)))->to_string,
          error => 'provided path_template and operation_id do not match request '.to_str(@request),
        }),
      ],
    },
    'requesting an empty-string operation_id with path_template does not match an operation with no operationId',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /login/{username}:  # { ascii-sorts ahead of ~, so a simple string comparison would match this first }
    parameters:
      - name: username
        in: path
        required: true
        schema: {}
    get: {}
  /login/~ether:      # concrete components should always match first ahead of templated ones
    get: {}
YAML

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/login/~ether') }),
    to_str(@request).': lookup succeeded');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      path_template => '/login/~ether',
      path_captures => {},
      uri_captures => {},
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /login/~ether get)))),
      errors => [],
    },
    'correct sort order is used when finding the first matching path-item',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    debug => 1,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo/.+:  # will match "/foo/1" iff the template is not properly escaped
    get: {}
YAML

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/foo/1') }),
    to_str(@request).': lookup failed');

  cmp_result(
    $options->{debug}{uri_patterns},
    [
     '\/foo\/\.\+\z',
    ],
    'the path template is properly escaped when used as a regular expression',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example.com/foo/.+') }),
    to_str(@request).': lookup succeeded when matching against a literal regex in path template');


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    debug => 1,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get:
      servers:
        - url: http://example2+.com  # will match example2.com iff the template is not properly escaped
YAML

  ok(!$openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2.com/foo') }),
    to_str(@request).': lookup failed');

  cmp_result(
    $options->{debug}{uri_patterns},
    [
      '\/foo\z',
      '^http\:\/\/example2\+\.com'
    ],
    'the server url is properly escaped when used as a regular expression',
  );

  ok($openapi->find_path_item($options = { @request = (method => 'GET', uri => 'http://example2+.com/foo') }),
    to_str(@request).': lookup succeeded when matching against a literal regex in server url');
};

subtest 'no uri is provided: other values are relied on as the sole source of truth' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    my_path_item:
      post:
        operationId: my_operation_id
YAML

  ok(!$openapi->find_path_item(my $options = { path_template => '/foo', method => 'GET' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo',
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'missing path "/foo"',
        }),
      ],
    },
    'no /paths in this document',
  );

  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
components:
  pathItems:
    my_path_item:
      post:
        operationId: my_reffed_component_operation
      additionalOperations:
        GeT:
          operationId: my_new_component_operation
    additionalOperations:
      post:
        operationId: my_weird_component_operation
      additionalOperations:
        GeT:
          operationId: my_new_and_weird_component_operation
paths:
  /foo:
    $ref: '#/components/pathItems/my_path_item'
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get:
      operationId: my_get_operation
    delete:
      operationId: '0'
    additionalOperations:
      post:
        operationId: my_new_post_operation
      0:
        operationId: my_0_operation
      zero:
        operationId: my_zero_operation
  /nothing:
    delete:
      operationId: nothing_operation
YAML

  ok($openapi->find_path_item($options = { operation_id => '0' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      # no path_template
      method => 'DELETE',
      operation_id => '0',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/delete',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} delete)))),
      errors => [],
    },
    'operation can be found via numeric zero operation_id',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'nothing_operation', method => '0' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => '0',
      operation_id => 'nothing_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /nothing delete operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /nothing delete operationId)))->to_string,
          error => 'operation at operation_id does not match provided HTTP method "0"',
        }),
      ],
    },
    'operation_id is not consistent with request method, where the method is a numeric zero',
  );

  ok($openapi->find_path_item($options = { path_template => '/foo/{foo_id}', method => '0' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      method => '0',
      operation_id => 'my_0_operation',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/0',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} additionalOperations 0)))),
      errors => [],
    },
    'path_template and method can be used for lookup, even when the method is numerically zero',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_0_operation' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      # no path_template
      method => '0',
      operation_id => 'my_0_operation',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/0',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} additionalOperations 0)))),
      errors => [],
    },
    'operation with numeric zero as method can still be found via operation_id',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_zero_operation', method => '0' }), 'lookup failed');
  cmp_result(
    $options,
    {
      method => '0',
      operation_id => 'my_zero_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} additionalOperations zero operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} additionalOperations zero operationId)))->to_string,
          error => 'operation at operation_id does not match provided HTTP method "0"',
        }),
      ],
    },
    'method mismatch is reported, even with numeric zero method',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_get_operation', method => 'POST' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => 'POST',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get operationId)))->to_string,
          error => 'operation at operation_id does not match provided HTTP method "POST"',
        }),
      ],
    },
    'passed-in method does not match operation at operationId',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_reffed_component_operation', method => 'GET' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => 'GET',
      operation_id => 'my_reffed_component_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '/components/pathItems/my_path_item/post/operationId',
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/my_path_item/post/operationId',
          error => 'operation at operation_id does not match provided HTTP method "GET"',
        }),
      ],
    },
    'passed-in method does not match operation at operationId under /components',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_reffed_component_operation', method => 'POST' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      # no path_template
      method => 'POST',
      operation_id => 'my_reffed_component_operation',
      _path_item => { map +($_ => ignore), qw(post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item/post'),
      errors => [],
    },
    'operation outside /paths can be found with operation_id and method'
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_get_operation', method => 'Get' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => 'Get',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get operationId)))->to_string,
          error => 'operation at operation_id does not match provided HTTP method "Get"',
        }),
      ],
    },
    'wrongly-cased method does not match operation at operationId',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_get_operation', method => 'get' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => 'get',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id} get operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get operationId)))->to_string,
          error => 'operation at operation_id does not match provided HTTP method "get" (should be GET)',
        }),
      ],
    },
    'wrongly-cased method does not match operation at operationId (with extra hint)',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_new_component_operation', method => 'GeT' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      # no path_template
      method => 'GeT',
      operation_id => 'my_new_component_operation',
      _path_item => { map +($_ => ignore), qw(post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/GeT',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item/additionalOperations/GeT'),
      errors => [],
    },
    'operation outside /paths can be found with operation_id and new-style method'
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_new_component_operation', method => 'bloop' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => 'bloop',
      operation_id => 'my_new_component_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '/components/pathItems/my_path_item/additionalOperations/GeT/operationId',
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/my_path_item/additionalOperations/GeT/operationId',
          error => 'operation at operation_id does not match provided HTTP method "bloop"',
        }),
      ],
    },
    'wrongly-cased new-style method does not match operation at operationId',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_weird_component_operation', method => 'POST' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      # no path_template
      method => 'POST',
      operation_id => 'my_weird_component_operation',
      _path_item => { map +($_ => ignore), qw(post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/additionalOperations/post'),
      errors => [],
    },
    'operation outside /paths is not confused by a path-item called additionalOperations',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_new_and_weird_component_operation', method => 'GeT' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      # no path_template
      method => 'GeT',
      operation_id => 'my_new_and_weird_component_operation',
      _path_item => { map +($_ => ignore), qw(post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/additionalOperations/GeT',
      operation_uri => str($doc_uri.'#/components/pathItems/additionalOperations/additionalOperations/GeT'),
      errors => [],
    },
    'new-style operation outside /paths is not confused by a path-item called additionalOperations',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_get_operation', method => 'GET' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_get_operation',
      method => 'GET',
      # note: no path_template
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'operation can be found with operation_id and exact-cased method',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'my_reffed_component_operation', method => 'get' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      method => 'get',
      operation_id => 'my_reffed_component_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '/components/pathItems/my_path_item/post/operationId',
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/my_path_item/post/operationId',
          error => 'operation at operation_id does not match provided HTTP method "get"',
        }),
      ],
    },
    'wrongly-cased method does not match operation at operationId (mismatched, so no hint)',
  );

  ok(!$openapi->find_path_item($options = { path_template => '/blurp', method => 'GET' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/blurp',
      method => 'GET',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '/paths',
          absoluteKeywordLocation => $doc_uri.'#/paths',
          error => 'missing path "/blurp"',
        }),
      ],
    },
    'path template cannot be found under /paths',
  );

  ok(!$openapi->find_path_item($options = { path_template => '/foo/{foo_id}', path_captures => {}, method => 'GET' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      path_captures => {},
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_id => 'my_get_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'provided path_captures names do not match path template "/foo/{foo_id}"',
        }),
      ],
    },
    'path template does not match path captures',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_get_operation', path_captures => { foo_id => 'a' } }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_get_operation',
      path_captures => { foo_id => 'a' },
      # note: no path_template
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'path_captures and method are derived from operation_id',
  );

  ok($openapi->find_path_item($options = { method => 'GET', path_template => '/foo/{foo_id}', path_captures => { foo_id => 'a' } }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_get_operation',
      path_captures => { foo_id => 'a' },
      path_template => '/foo/{foo_id}',
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'operation_id is derived from method and path_template',
  );

  ok($openapi->find_path_item($options = { method => 'GET', path_template => '/foo/{foo_id}' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_get_operation',
      path_template => '/foo/{foo_id}',
      # note: no path_captures
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'path_captures is not required for verification',
  );

  ok(!$openapi->find_path_item($options = { method => 'get', path_template => '/foo/{foo_id}' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      method => 'get',
      errors => [ methods(
        TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'missing operation for HTTP method "get" under "/foo/{foo_id}" (should be GET)',
        },
        recommended_response => [ 405, 'Method Not Allowed' ],
      )],
    },
    'operation does not exist for path-item when provided method is wrongly cased (with extra hint)',
  );

  ok(!$openapi->find_path_item($options = { method => 'Get', path_template => '/foo/{foo_id}' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      method => 'Get',
      errors => [ methods(
        TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'missing operation for HTTP method "Get" under "/foo/{foo_id}"',
        },
        recommended_response => [ 405, 'Method Not Allowed' ],
      )],
    },
    'operation does not exist for path-item when provided method is wrongly cased',
  );

  ok(!$openapi->find_path_item($options = { method => 'PosT', path_template => '/foo/{foo_id}' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      method => 'PosT',
      errors => [ methods(
        TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'missing operation for HTTP method "PosT" under "/foo/{foo_id}"',
        },
        recommended_response => [ 405, 'Method Not Allowed' ],
      )],
    },
    'operation does not exist for path-item when provided method is wrongly cased',
  );

  ok(!$openapi->find_path_item($options = { path_template => '/foo/{foo_id}', method => 'POST' }), 'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      method => 'POST',
      errors => [ methods(
        TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/{foo_id})),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id})))->to_string,
          error => 'missing operation for HTTP method "POST" under "/foo/{foo_id}"',
        },
        recommended_response => [ 405, 'Method Not Allowed' ],
      )],
    },
    'operation does not exist for path-item',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_get_operation' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_get_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      _path_item => { map +($_ => ignore), qw(parameters get delete additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      # note: no path_template or path_captures
      method => 'GET',
      errors => [],
    },
    'method and path_item are derived from operation_id; path_captures cannot be determined without request',
  );

  ok(!$openapi->find_path_item($options = { operation_id => 'bloop' }), 'lookup failed');
  cmp_result(
    $options,
    {
      operation_id => 'bloop',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => '',
          absoluteKeywordLocation => $doc_uri->to_string,
          error => 'unknown operation_id "bloop"',
        }),
      ],
    },
    'operation id does not exist',
  );

  ok(!$openapi->find_path_item($options = { path_template => '/foo', operation_id => 'my_get_operation' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo',
      method => 'GET',
      operation_id => 'my_get_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo $ref)),
          absoluteKeywordLocation => $doc_uri.'#/components/pathItems/my_path_item',
          error => 'missing operation for HTTP method "GET" under "/foo"',
        }),
      ],
    },
    'path_template and operation_id are inconsistent',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_reffed_component_operation' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_reffed_component_operation',
      # note: no path_captures or path_template
      method => 'POST',
      _path_item => { map +($_ => ignore), qw(post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item/post'),
      errors => [],
    },
    'found path_item on the far side of a $ref using operation_id',
  );

  ok($openapi->find_path_item($options = { path_template => '/foo', method => 'POST' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      operation_id => 'my_reffed_component_operation',
      # note: no path_captures
      path_template => '/foo',
      method => 'POST',
      _path_item => { map +($_ => ignore), qw(post additionalOperations) },
      _operation => ignore,
      _operation_path_suffix => '/post',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item/post'),
      errors => [],
    },
    'found path_item on the far side of a $ref using path_template and method',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo/{foo_id}:
    parameters:
      - name: foo_id
        in: path
        required: true
        schema: {}
    get: {}
YAML

  ok($openapi->find_path_item($options = { method => 'GET', path_template => '/foo/{foo_id}' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      path_template => '/foo/{foo_id}',
      method => 'GET',
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'no operation_id is recorded, because one does not exist in the schema document',
  );

  ok($openapi->find_path_item(
      $options = { method => 'GET', path_template => '/foo/{foo_id}' }), 'lookup succeeded');
  cmp_result(
    $options,
    {
      method => 'GET',
      path_template => '/foo/{foo_id}',
      _path_item => { map +($_ => ignore), qw(parameters get) },
      _operation => ignore,
      _operation_path_suffix => '/get',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/{foo_id} get)))),
      errors => [],
    },
    'method option is uppercased',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => $lots_of_options,
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_components_pathItem_operation' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      method => 'POST',
      _path_item => $lots_of_options->{components}{pathItems}{my_path_item},
      _operation => $lots_of_options->{components}{pathItems}{my_path_item}{post},
      _operation_path_suffix => '/post',
      operation_id => 'my_components_pathItem_operation',
      operation_uri => str($doc_uri.'#/components/pathItems/my_path_item/post'),
      errors => [],
    },
    'operation is not under a path-item with a path template, but still exists',
  );

  ok(!$openapi->find_path_item($options = { path_template => '/foo/bar', operation_id => 'my_components_pathItem_operation' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo/bar',
      method => 'POST',
      operation_id => 'my_components_pathItem_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo/bar post)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar post)))->to_string,
          error => 'templated operation does not match provided operation_id',
        }),
      ],
    },
    'this operation cannot be reached by using this path template (no operationId)',
  );

  ok(!$openapi->find_path_item($options = { path_template => '/foo', operation_id => 'my_components_pathItem_operation' }),
    'lookup failed');
  cmp_result(
    $options,
    {
      path_template => '/foo',
      method => 'POST',
      operation_id => 'my_components_pathItem_operation',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /foo $ref post operationId)),
          absoluteKeywordLocation => $doc_uri->clone->fragment('/components/pathItems/my_path_item2/post/operationId')->to_string,

          error => 'templated operation does not match provided operation_id',
        }),
      ],
    },
    'this operation cannot be reached by using this path template (there is an operationId)',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_webhook_operation' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      method => 'POST',
      _path_item => $lots_of_options->{webhooks}{my_hook},
      _operation => $lots_of_options->{webhooks}{my_hook}{post},
      _operation_path_suffix => '/post',
      operation_id => 'my_webhook_operation',
      operation_uri => str($doc_uri.'#/webhooks/my_hook/post'),
      errors => [],
    },
    'operation is not under a path-item with a path template, but still exists',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_paths_pathItem_callback_operation' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      method => 'POST',
      _path_item => $lots_of_options->{paths}{'/foo/bar'}{post}{callbacks}{my_callback}{'{$request.query.queryUrl}'},
      _operation => $lots_of_options->{paths}{'/foo/bar'}{post}{callbacks}{my_callback}{'{$request.query.queryUrl}'}{post},
      _operation_path_suffix => '/post',
      operation_id => 'my_paths_pathItem_callback_operation',
      operation_uri => str($doc_uri->clone->fragment(jsonp(qw(/paths /foo/bar post callbacks my_callback {$request.query.queryUrl} post)))),
      errors => [],
    },
    'operation is not directly under a path-item with a path template, but still exists',
  );

  ok($openapi->find_path_item($options = { operation_id => 'my_components_pathItem_callback_operation' }),
    'lookup succeeded');
  cmp_result(
    $options,
    {
      method => 'POST',
      _path_item => $lots_of_options->{components}{pathItems}{my_path_item}{post}{callbacks}{my_callback}{'{$request.query.queryUrl}'},
      _operation => $lots_of_options->{components}{pathItems}{my_path_item}{post}{callbacks}{my_callback}{'{$request.query.queryUrl}'}{post},
      _operation_path_suffix => '/post',
      operation_id => 'my_components_pathItem_callback_operation',
      operation_uri => str($doc_uri->clone->fragment('/components/pathItems/my_path_item/post/callbacks/my_callback/{$request.query.queryUrl}/post')),
      errors => [],
    },
    'operation is not under a path-item with a path template, but still exists',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /animal/giraffe:
    # note: no operation_id
    get: {}
  /empty/operation/id:
    get:
      operationId: ''
YAML

  ok(!$openapi->find_path_item($options = { path_template => '/animal/giraffe', operation_id => '' }), 'lookup failed');
  cmp_result(
    $options,
    {
      method => 'GET',
      path_template => '/animal/giraffe',
      operation_id => '',
      errors => [
        methods(TO_JSON => {
          instanceLocation => '',
          keywordLocation => jsonp(qw(/paths /animal/giraffe get)),
          absoluteKeywordLocation => $doc_uri->clone->fragment(jsonp(qw(/paths /animal/giraffe get)))->to_string,
          error => 'templated operation does not match provided operation_id',
        }),
      ],
    },
    'requesting an empty-string operation_id with path_template does not match an operation with no operationId',
  );
};

subtest 'URI resolution' => sub {
  my $openapi = OpenAPI::Modern->new(
    openapi_uri => $doc_uri_rel,
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get:
      operationId: foo
YAML

  my @request = (method => 'GET', uri => '/foo');
  ok(!$openapi->find_path_item(my $options = { @request, path_captures => { a => 1 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      path_captures => { a => 1 },
      path_template => '/foo',
      operation_id => 'foo',
      operation_uri => str($doc_uri_rel->clone->fragment(jsonp(qw(/paths /foo get)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo)),
          absoluteKeywordLocation => $doc_uri_rel->clone->fragment(jsonp(qw(/paths /foo)))->to_string,
          error => 'provided path_captures names do not match path template "/foo"',
        }),
      ],
    },
    'when request URI is relative, there is no difference to the result',
  );


  @request = (method => 'GET', uri => 'gopher://mycorp.com/foo');
  ok(!$openapi->find_path_item($options = { @request, path_captures => { a => 1 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      path_captures => { a => 1 },
      path_template => '/foo',
      operation_id => 'foo',
      operation_uri => str($doc_uri_rel->clone->fragment(jsonp(qw(/paths /foo get)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo)),
          absoluteKeywordLocation => $doc_uri_rel->clone->fragment(jsonp(qw(/paths /foo)))->to_string,
          error => 'provided path_captures names do not match path template "/foo"',
        }),
      ],
    },
    'scheme and host from URI are irrelevant to error locations and operation_uri, even when openapi document URI is relative',
  );


  $openapi = OpenAPI::Modern->new(
    openapi_uri => Mojo::URL->new('gopher://mycorp.com/api'),
    openapi_schema => decode_yaml(OPENAPI_PREAMBLE.<<'YAML'));
paths:
  /foo:
    get:
      operationId: foo
YAML

  ok(!$openapi->find_path_item($options = { @request, path_captures => { a => 1 } }),
    to_str(@request).': lookup failed');
  cmp_result(
    $options,
    {
      uri => isa('Mojo::URL'),
      method => 'GET',
      _path_item => { get => ignore },
      _operation => ignore,
      _operation_path_suffix => '/get',
      path_captures => { a => 1 },
      path_template => '/foo',
      operation_id => 'foo',
      operation_uri => str(Mojo::URL->new('gopher://mycorp.com/api')->fragment(jsonp(qw(/paths /foo get)))),
      errors => [
        methods(TO_JSON => {
          instanceLocation => '/request/uri',
          keywordLocation => jsonp(qw(/paths /foo)),
          absoluteKeywordLocation => Mojo::URL->new('gopher://mycorp.com/api')->fragment(jsonp(qw(/paths /foo)))->to_string,
          error => 'provided path_captures names do not match path template "/foo"',
        }),
      ],
    },
    'when openapi document URI is absolute, request scheme and host are not used in error locations or operation_uri',
  );
};

done_testing;
