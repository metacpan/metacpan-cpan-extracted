use strictures 2;
package OpenAPI::Modern; # git description: v0.157-9-g9b62bddf
# vim: set ts=8 sts=2 sw=2 tw=100 et :
# ABSTRACT: Validate HTTP requests and responses against an OpenAPI v3.0, v3.1 or v3.2 document
# KEYWORDS: validation evaluation JSON Schema OpenAPI v3.0 v3.1 v3.2 Swagger HTTP request response

our $VERSION = '0.158';

use 5.020;
use utf8;
use Moo;
use strictures 2;
use stable 0.031 'postderef';
use experimental 'signatures';
use if "$]" < 5.026, experimental => 'lexical_subs';
no autovivification warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';
no feature 'switch';
use Carp qw(carp croak);
use List::Util qw(first pairs uniq pairkeys pairgrep max);
use if "$]" < 5.041010, 'List::Util' => qw(all any);
use if "$]" >= 5.041010, experimental => qw(keyword_all keyword_any);
use builtin::compat qw(indexed blessed);
use Feature::Compat::Try;
use Encode 2.89 ();
use JSON::Schema::Modern;
use JSON::Schema::Modern::Utilities qw(jsonp unjsonp canonical_uri E abort is_equal is_bool true false get_type is_type jsonp_set jsonp_get jsonp_elements decode_media_type match_media_type);
use OpenAPI::Modern::Utilities qw(add_vocab_and_default_schemas add_formats convert_request convert_response uri_decode intersect_types coerce_primitive uri_encode uri_encode_strict normalize is_header_name is_cookie_name is_cookie_value elem deserialize_multipart);
use JSON::Schema::Modern::Document::OpenAPI;
use MooX::TypeTiny 0.002002;
use Types::Standard qw(ArrayRef InstanceOf Bool);
use Mojo::Util qw(url_unescape punycode_decode);
use Mojo::Message::Request;
use Mojo::Message::Response;
use Clone 'clone';
use namespace::clean;

# the first value is always the entry document
has openapi_documents => (
  is => 'ro',
  isa => ArrayRef[InstanceOf(['JSON::Schema::Modern::Document::OpenAPI'])],
  required => 1,  # populated from 'documents' in BUILDARGS
);

sub entry_document ($self) { $self->{openapi_documents}[0] }

# backcompat aliases; may be removed eventually
my ($warn_openapi_document, $warn_openapi_uri, $warn_openapi_schema, $warn_document_get);
sub openapi_document ($self) {
  carp 'openapi_document is deprecated; use entry_document instead' if not $warn_openapi_document++;
  $self->{openapi_documents}[0];
}
sub openapi_uri ($self) {
  carp 'openapi_uri is deprecated; use entry_document->canonical_uri instead' if not $warn_openapi_uri++;
  $self->{openapi_documents}[0]->canonical_uri;
}
sub openapi_schema ($self) {
  carp 'openapi_schema is deprecated; use entry_document->schema instead' if not $warn_openapi_schema++;
  $self->{openapi_documents}[0]->schema;
}
sub document_get ($self, $path) {
  carp 'document_get is deprecated; use entry_document->get instead' if not $warn_document_get++;
  $self->{openapi_documents}[0]->get($path);
}

has evaluator => (
  is => 'ro',
  isa => InstanceOf['JSON::Schema::Modern'],
  required => 1,
  handles => [ qw(get_media_type add_media_type) ], # deprecated; may be removed
);

our $DEBUG;
has debug => (
  is => 'ro',
  isa => Bool,
  default => $DEBUG,
);

has with_defaults => (
  is => 'ro',
  isa => Bool,
);

around BUILDARGS => sub ($orig, $class, @args) {
  my $args = $class->$orig(@args);

  croak 'cannot provide "openapi_documents"; use "documents" instead'
    if exists $args->{openapi_documents};

  croak 'missing required constructor arguments: either "documents", "openapi_document", or "openapi_schema"'
    if not any { exists $args->{$_} } qw(documents openapi_document openapi_schema);

  croak 'cannot provide both "openapi_document" and "documents"'
    if exists $args->{openapi_document} and exists $args->{documents};

  $args->{documents} = [ delete $args->{openapi_document} ] if exists $args->{openapi_document};

  croak '"documents" must be a non-empty array'
    if exists $args->{documents} and (ref $args->{documents} ne 'ARRAY' or not $args->{documents}->@*);

  my $extra_args = { %$args };
  delete $extra_args->@{qw(documents openapi_schema openapi_uri evaluator debug)};

  $args->{evaluator} //= JSON::Schema::Modern->new(
    validate_formats => 1,
    max_depth => 80,
    %$extra_args, # may include with_defaults, or other arguments recognized by JSM
  );

  if (not (exists $args->{documents} and $args->{documents}->@*)) {
    $args->{documents} = [ JSON::Schema::Modern::Document::OpenAPI->new(
      exists $args->{openapi_uri} ? (canonical_uri => delete $args->{openapi_uri}) : (),
      schema => delete $args->{openapi_schema},
      evaluator => $args->{evaluator},
    ) ];
  }
  else {
    my @documents;

    foreach my $doc ($args->{documents}->@*) {
      next if is_bool($doc);  # a valid schema, but pointless to add as there is no identifier

      if (ref $doc eq 'HASH') {
        my $class = 'JSON::Schema::Modern::Document';
        $class .= '::OpenAPI' if ($doc->{openapi}//'') =~ /^3\.[0-9]+\.[0-9]+(-.+)?\z/;
        $doc = $class->new(evaluator => $args->{evaluator}, schema => $doc);
      }
      elsif (not blessed $doc or not $doc->isa('JSON::Schema::Modern::Document')) {
        croak 'all "documents" must be JSON::Schema::Modern::Document::OpenAPI or JSON::Schema::Modern::Document objects or a hashref representing a valid document'
      }
      elsif ($doc->isa('JSON::Schema::Modern::Document::OpenAPI')) {
        # add the OpenAPI vacabulary, formats and metaschemas to the evaluator if not already there
        add_vocab_and_default_schemas($args->{evaluator}, $doc->oas_version);
        add_formats($args->{evaluator}, $doc->oas_version);
      }

      push @documents, $doc;
    }

    croak 'the first document must be an OpenAPI document'
      if not @documents or not $documents[0]->isa('JSON::Schema::Modern::Document::OpenAPI');

    $args->{documents} = \@documents;
  }

  # if there were errors, this will die with a JSON::Schema::Modern::Result object
  $args->{evaluator}->add_document($_) foreach $args->{documents}->@*;

  foreach my $doc ($args->{documents}->@*) {
    if ($doc->_deferred_references->@*) {
      my @refs = $doc->verify_references($args->{evaluator});
      croak JSON::Schema::Modern::Result->new(
        output_format => $args->{evaluator}->output_format,
        errors => [ $doc->errors ],
        exception => 1,
      ) if $doc->errors;
    }
  }

  $args->{openapi_documents} = [ grep $_->isa('JSON::Schema::Modern::Document::OpenAPI'), $args->{documents}->@* ];
  delete $args->{documents};  # no need to save non-OpenAPI documents; they are in the evaluator

  return $args;
};

sub validate_request ($self, $request, $options = {}) {
  croak 'missing request' if not $request;

  croak '$request and $options->{request} are inconsistent'
    if $options->{request} and $request != $options->{request};

  # mostly populated by find_path_item
  my $state = {
    data_path => '/request',
    $self->with_defaults ? (defaults => {}) : (),
  };

  try {
    $options->{request} //= $request;
    my $path_ok = $self->find_path_item($options, $state);
    delete $options->{errors};

    my $path_item = delete $options->{_path_item};  # after following path-item $refs
    my $operation = delete $options->{_operation};
    my $ops = delete $options->{_operation_path_suffix};   # jsonp-encoded

    # Reporting a failed find_path_item as an exception will result in a recommended response of
    # [ 500, Internal Server Error ], which is warranted if we consider the lack of a specification
    # entry for this incoming request as an unexpected, server-side error.
    # Callers can decide if this should instead be reported as a [ 404, Not Found ], but that sort
    # of response is likely to leave oversights in the specification go unnoticed.
    return $self->_result($state, 1) if not $path_ok;

    my $server = { $options->{uri_captures}->%* };
    delete $server->@{keys $options->{path_captures}->%*};
    $state->{data} = keys %$server ? { request => { uri => { server => $server } } } : {};

    $request = $options->{request};   # now guaranteed to be a Mojo::Message::Request

    # PARAMETERS
    # { $in => { $name => path-item|operation } }  as we process each one.
    my $request_parameters_processed = {};
    my %seen_q;

    # first, consider parameters at the operation level.
    # parameters at the path-item level are also considered, if not already seen at the operation level
    SECTION:
    foreach my $section (qw(operation path-item)) {
      ENTRY:
      foreach my $idx (0 .. (($section eq 'operation' ? $operation : $path_item)->{parameters}//[])->$#*) {
        my $state = { %$state, keyword_path => $state->{keyword_path}.($section eq 'operation' ? $ops : '').'/parameters/'.$idx };
        my $param_obj = ($section eq 'operation' ? $operation : $path_item)->{parameters}[$idx];
        while (defined(my $ref = $param_obj->{'$ref'})) {
          $param_obj = $self->_resolve_ref('parameter', $ref, $state);
        }

        my $fc_name = $param_obj->{in} eq 'header' ? fc($param_obj->{name}) : $param_obj->{name};

        # v3.2.0 §4.12.2.1: "If in is "header" and the name field is "Accept", "Content-Type" or
        # "Authorization", the parameter definition SHALL be ignored."
        next if $param_obj->{in} eq 'header' and elem($fc_name, [map fc, qw(Accept Content-Type Authorization)]);

        # v3.2.0 §4.10.1:"The list MUST NOT include duplicated parameters. A unique parameter is
        # defined by a combination of a name and location."
        # We also check for this at document parse time in the simple case; as the path-item can
        # also be reached via a $ref and the referencing path could be from another document, these
        # are unknowable until runtime.
        abort($state, 'duplicate %s parameter "%s"',
            $param_obj->{in}, $param_obj->{in} eq 'header' ? ucfirst $fc_name : $param_obj->{name})
          if (($request_parameters_processed->{$param_obj->{in}}//{})->{$fc_name} // '') eq $section;

        ++$seen_q{$param_obj->{in}};
        abort({ %$state, data_path => '/request/uri/query' }, 'cannot use query and querystring together')
          if $seen_q{query} and $seen_q{querystring};

        abort({ %$state, data_path => '/request/uri/query' }, 'cannot use more than one querystring')
          if ($seen_q{querystring}//0) >= 2;

        # v3.2.0 §4.10.1: "If a[n operation-level] parameter is already defined at the Path Item,
        # the new definition will override it but can never remove it."
        { use autovivification qw(exists store);
          next ENTRY if exists $request_parameters_processed->{$param_obj->{in}}{$fc_name};
          $request_parameters_processed->{$param_obj->{in}}{$fc_name} = $section;
        }

        my $valid = $self->_validate_parameter({ %$state, depth => $state->{depth}+1,
            data_path => ($param_obj->{in} eq 'path' ? '/request/uri/path'
                        : $param_obj->{in} eq 'query' ? '/request/uri/query'
                        : $param_obj->{in} eq 'header' ? '/request/header'
                        : $param_obj->{in} eq 'cookie' ? '/request/header/Cookie'
                        : $param_obj->{in} eq 'querystring' ? '/request/uri/query' : die) },
          $param_obj,
            $param_obj->{in} eq 'path' ? (path_captures => $options->{path_captures})
          : $param_obj->{in} eq 'query' ? (params => $request->url->query->clone)
          : $param_obj->{in} eq 'header' ? (name => $param_obj->{name}, headers => $request->headers)
          : $param_obj->{in} eq 'cookie' ? (headers => $request->headers)
          : $param_obj->{in} eq 'querystring' ? (params => $request->url->query->clone)
          : die);
      }
    }

    # v3.2.0 §4.8.2, "Path Templating": "Each template expression in the path MUST correspond to a
    # path parameter that is included in the Path Item itself and/or in each of the Path Item’s
    # Operations."
    # We also check for this at document parse time in the simple case; as the path-item can also be
    # reached via a $ref and the referencing path could be from another document, these are
    # unknowable until runtime.
    foreach my $path_name (sort keys $options->{path_captures}->%*) {
      abort({ %$state, data_path => jsonp('/request/uri/path', $path_name) },
          'missing path parameter specification for "%s"', $path_name)
        if not exists(($request_parameters_processed->{path}//{})->{$path_name});
    }

    $state->{keyword_path} .= $ops;

    # RFC9112 §6.2-2: "A sender MUST NOT send a Content-Length header field in any message that
    # contains a Transfer-Encoding header field."
    ()= E({ %$state, data_path => '/request/header/Content-Length', },
        'Content-Length cannot appear together with Transfer-Encoding')
      if defined $request->headers->content_length and $request->content->is_chunked;

    # RFC9112 §6.3-7: "A user agent that sends a request that contains a message body MUST send
    # either a valid Content-Length header field or use the chunked transfer coding."
    ()= E({ %$state, data_path => '/request/header',
        recommended_response => [ 411 ] }, 'missing header: Content-Length')
      if $request->body_size and not $request->headers->content_length
        and not $request->content->is_chunked;

    if (my $body_obj = $operation->{requestBody}) {
      $state->{keyword_path} .= '/requestBody';

      while (defined(my $ref = $body_obj->{'$ref'})) {
        $body_obj = $self->_resolve_ref('request-body', $ref, $state);
      }

      if ($request->body_size) {
        $state->{data_path} = '/request/body';
        $self->_validate_body_content({ %$state, depth => $state->{depth}+1 }, $body_obj->{content}, $request);
      }
      elsif ($body_obj->{required}) {
        ()= E({ %$state, keyword => 'required' }, 'request body is required but missing');
      }
    }
    else {
      $state->{data_path} = '/request/body';
      # we presume that no body specification for GET and HEAD requests -> no body is expected
      ()= E($state, 'unspecified body is present in %s request', $request->method)
        if ($request->method eq 'GET' or $request->method eq 'HEAD')
          and $request->headers->content_length // $request->body_size;
    }
  }
  catch ($e) {
    if (blessed($e) and $e->isa('JSON::Schema::Modern::Result')) {
      return $e;
    }
    elsif (blessed($e) and $e->isa('JSON::Schema::Modern::Error')) {
      push @{$state->{errors}}, $e;
    }
    else {
      ()= E({ %$state, exception => 1 }, 'EXCEPTION: '.$e);
    }
  }

  return $self->_result($state);
}

sub validate_response ($self, $response, $options = {}) {
  croak 'missing response' if not $response;

  # handle the existence of HTTP::Response::request
  if (my $request = $response->can('request') && $response->request) {
    croak '$response->request and $options->{request} are inconsistent'
      if $request and $options->{request} and $request != $options->{request};
    $options->{request} //= $request;
  }

  croak '$response and $options->{response} are inconsistent'
    if $options->{response} and $response != $options->{response};

  # mostly populated by find_path_item
  my $state = {
    data_path => '/response',
    $self->with_defaults ? (defaults => {}) : (),
  };

  try {
    # we only need the operation location, and do not need to verify the request uri, path template
    # and path_captures, so do not pass unnecessary information to find_path_item
    my $fp_options = +{ %$options };
    delete $fp_options->@{qw(request uri method path_template path_captures)} if exists $options->{operation_id};
    delete $fp_options->@{qw(request uri path_captures)} if exists $options->{path_template} and exists $options->{method};
    my $path_ok = $self->find_path_item($fp_options, $state);
    $options->@{keys $fp_options->%*} = values $fp_options->%*;

    delete $options->@{qw(errors _path_item)};
    my $operation = delete $options->{_operation};

    return $self->_result($state, 1, 1) if not $path_ok;

    $state->{data} = {};
    $state->{keyword_path} .= delete $options->{_operation_path_suffix};  # jsonp-encoded

    # now guaranteed to be a Mojo::Message::Response
    $options->{response} = $response = convert_response($response);

    return $self->_result($state, 0, 1) if not exists $operation->{responses};

    if ($response->headers->header('Transfer-Encoding')) {
      ()= E({ %$state, data_path => '/response/header/Transfer-Encoding' },
        'RFC9112 §6.1-10: "A server MUST NOT send a Transfer-Encoding header field in any response with a status code of 1xx (Informational) or 204 (No Content)"')
        if $response->is_info or $response->code == 204;

      ()= E({ %$state, data_path => '/response/header/Transfer-Encoding' },
        'RFC9112 §6.1-10: "A server MUST NOT send a Transfer-Encoding header field in any 2xx (Successful) response to a CONNECT request"')
        if $response->is_success and $options->{method} eq 'CONNECT';
    }

    # RFC9112 §6.2-2: "A sender MUST NOT send a Content-Length header field in any message that
    # contains a Transfer-Encoding header field."
    ()= E({ %$state, data_path => '/response/header/Content-Length' },
        'Content-Length cannot appear together with Transfer-Encoding')
      if defined $response->headers->content_length and $response->content->is_chunked;

    # RFC9112 §6.3-7: "A user agent that sends a request that contains a message body MUST send
    # either a valid Content-Length header field or use the chunked transfer coding."
    ()= E({ %$state, data_path => '/response/header' }, 'missing header: Content-Length')
      if $response->body_size and not $response->headers->content_length
        and not $response->content->is_chunked;

    if (not $response->code) {
      ()= E($state, 'Failed to parse response: %s', $response->error->{message});
      return $self->_result($state, 0, 1);
    }

    my $response_name = first { exists $operation->{responses}{$_} }
      $response->code, substr(sprintf('%03s', $response->code), 0, -2).'XX', 'default';

    if (not $response_name) {
      ()= E({ %$state, keyword => 'responses', data_path => $state->{data_path}.'/code' },
        'no response object found for code %s', $response->code);
      return $self->_result($state, 0, 1);
    }

    my $response_obj = $operation->{responses}{$response_name};
    $state->{keyword_path} = jsonp($state->{keyword_path}, 'responses', $response_name);
    while (defined(my $ref = $response_obj->{'$ref'})) {
      $response_obj = $self->_resolve_ref('response', $ref, $state);
    }

    foreach my $header_name (sort keys(($response_obj->{headers}//{})->%*)) {
      # v3.2.0 §4.17.1: "If a response header is defined with the name "Content-Type", it SHALL be
      # ignored."
      next if fc $header_name eq fc 'Content-Type';

      my $state = { %$state, keyword_path => jsonp($state->{keyword_path}, 'headers', $header_name) };
      my $header_obj = $response_obj->{headers}{$header_name};
      while (defined(my $ref = $header_obj->{'$ref'})) {
        $header_obj = $self->_resolve_ref('header', $ref, $state);
      }

      my $valid = $self->_validate_parameter({ %$state, depth => $state->{depth}+1,
          data_path => '/response/header' },
        $header_obj, name => $header_name, headers => $response->headers);
    }

    # FIXME: can we have a 'required' property here, just like in request?
    # why do we check for the 'content' property here, and Content-Length, but not for request?

    $self->_validate_body_content({ %$state, data_path => '/response/body', depth => $state->{depth}+1 },
        $response_obj->{content}, $response)
      if exists $response_obj->{content} and $response->headers->content_length // $response->body_size;
  }
  catch ($e) {
    if (blessed($e) and $e->isa('JSON::Schema::Modern::Result')) {
      $e->recommended_response(undef);  # responses don't have responses
      return $e;
    }
    elsif (blessed($e) and $e->isa('JSON::Schema::Modern::Error')) {
      push @{$state->{errors}}, $e;
    }
    else {
      ()= E({ %$state, exception => 1 }, 'EXCEPTION: '.$e);
    }
  }

  return $self->_result($state, 0, 1);
}

# deprecated, but we'll continue to support it
*find_path = \&find_path_item;

sub find_path_item ($self, $options, $state = {}) {
  $state->{data_path} //= '';
  # the canonical URI as of the start or last $id, or the last traversed $ref
  $state->{initial_schema_uri} = $self->entry_document->canonical_uri;
  $state->{traversed_keyword_path} = '';   # the accumulated traversal path as of the start, or last $id, or up to the last traversed $ref
  $state->{keyword_path} = '';             # the rest of the path, since the last $id or the last traversed $ref
  $state->{document} = $self->entry_document;
  $state->@{qw(specification_version vocabularies)} =
    $state->{document}->_get_resource($state->{document}->canonical_uri)->@{qw(specification_version vocabularies)};
  $state->{dynamic_scope} = [ $state->{initial_schema_uri} ];
  $state->{errors} = $options->{errors} //= [];
  $state->{annotations} //= [];
  $state->{depth} = 0;
  $state->{debug} = $options->{debug} = {} if $DEBUG or $self->debug;

  return E({ %$state, exception => 1, recommended_response => [ 500 ] },
      'at least one of $options->{request}, ($options->{uri} and $options->{method}), ($options->{path_template} and $options->{method}), or $options->{operation_id} must be provided')
    if not $options->{request}
      and not (exists $options->{uri} and exists $options->{method})
      and not ($options->{path_template} and exists $options->{method})
      and not exists $options->{operation_id};

  return E({ %$state, exception => 1, recommended_response => [ 500 ] },
      'provided path_captures values must be strings')
    if exists $options->{path_captures}
      and any { $_ ne 'string' and $_ ne 'number' and $_ ne 'integer' }
        map get_type($_), values $options->{path_captures}->%*;

  # now guaranteed to be a Mojo::Message::Request
  if ($options->{request}) {
    $options->{request} = convert_request($options->{request});

    # requests don't have response codes, so if 'error' is set, it is some sort of parsing error
    if (my $error = $options->{request}->error) {
      return E({ %$state, data_path => '/request', recommended_response => [ 500 ] }, 'Failed to parse request: %s', $error->{message});
    }

    return E({ %$state, data_path => '/request/uri', recommended_response => [ 500 ] },
        'mismatched uri "%s"', $options->{request}->url)
      if exists $options->{uri} and $options->{request}->url ne $options->{uri};
    $options->{uri} = $options->{request}->url; # a Mojo::URL object

    return E({ %$state, data_path => '/request/method', recommended_response => [ 500 ] },
        'wrong HTTP method "%s"', $options->{request}->method)
      if exists $options->{method} and $options->{request}->method ne $options->{method};
    $options->{method} = $options->{request}->method;
  }
  elsif (exists $options->{uri}) {
    $options->{uri} = Mojo::URL->new($options->{uri}.'')
      if not blessed($options->{uri}) or not $options->{uri}->isa('Mojo::URL');
  }

  # method from operation_id from options
  if (exists $options->{operation_id}) {
    # FIXME: what if the operation is defined in another document? Need to look it up across
    # all documents, and localize $state->{initial_schema_uri}
    my $operation_path = $state->{document}->operationId_path($options->{operation_id});
    return E({ %$state, recommended_response => [ 500 ] }, 'unknown operation_id "%s"', $options->{operation_id})
      if not $operation_path;

    # The path_template cannot be unambiguously found by looking at the path of the operation:
    # the operation path may be under /components/pathItems or /webhooks, or the intended /paths
    # entry might contain a $ref to this location.
    # We can do a URI -> path_template lookup later on, which will succeed if the operation is
    # reachable from a /paths entry, but as this can possibly match more than once, in order to
    # provide an unambiguous result, provide the operation_id as well.

    # the operation path always ends with the method, but casing may vary depending on the parent
    my @parts = unjsonp($operation_path);
    my ($path_item_path, $method) = $parts[-2] ne 'additionalOperations'
          # differentiate between these operation paths:
          # /components/pathItems/additionalOperations/get (method = 'GET') vs
          # /components/pathItems/additionalOperations/additionalOperations/get (method = 'get')
        || $state->{document}->get_entity_at_location(jsonp(@parts[0..$#parts-1])) eq 'path-item'
      ? (jsonp(@parts[0..$#parts-1]), uc($parts[-1]))
      : (jsonp(@parts[0..$#parts-2]), $parts[-1]);

    return E({ %$state, ($options->{uri} ? (data_path => '/request/method') : ()), keyword_path => $operation_path.'/operationId' },
        'operation at operation_id does not match %s method "%s"%s',
          $options->{uri} ? 'request' : 'provided HTTP', $options->{method},
          (!$options->{uri} && $options->{method} eq lc $options->{method}
              && exists $state->{document}->get($path_item_path)->{$options->{method}}
            ? (' (should be '.uc $options->{method}.')') : ''))
      if exists $options->{method} and $options->{method} ne $method;

    $options->{method} = $method;

    if (not $options->{path_template} and not $options->{uri}) {
      # some operations don't live under a /paths/$path_template (even via a $ref), e.g. webhooks or
      # callbacks, but they are still usable via operationId for validating responses
      $state->{keyword_path} = $path_item_path;
      $options->{_path_item} = $state->{document}->get($path_item_path);
      $options->{_operation} = $state->{document}->get($operation_path);
      $options->{_operation_path_suffix} = substr($operation_path, length($path_item_path));

      # FIXME: this is not accurate if the operation lives in another document
      # (and in that case, get_operation_uri_by_id can be returned as-is)
      $options->{operation_uri} = $state->{initial_schema_uri}->clone->fragment($operation_path);
      return 1;
    }
  }

  # path_template from options
  return E({ %$state, ($options->{uri} ? (data_path => '/request/uri') : ()),
        keyword => 'paths' }, 'missing path "%s"', $options->{path_template})
    if exists $options->{path_template}
      and not exists(($state->{document}->schema->{paths}//{})->{$options->{path_template}});

  # hashrefs of template variable names -> concrete values from the uri
  my ($server_captures, $path_captures);

  if (not $options->{path_template} and $options->{uri}) {
    # derive path_template and capture values from the request URI

    my $errors = $state->{errors};  # most likely [], but bound to $options
    foreach my $pt ($state->{document}->path_templates->@*) {
      my $local_state = +{ %$state, errors => [] };   # we do not keep errors from match attempts
      $local_state->{path_item} = $state->{document}->schema->{paths}{$pt};
      $local_state->{keyword_path} = jsonp('/paths', $pt);
      ($server_captures, $path_captures) = $self->_match_uri($options->@{qw(method uri)}, $pt, $local_state);

      if ($path_captures) {
        # a URI can match multiple /paths entries, and an operationId can be reachable from multiple
        # /paths entries, so keep searching until both are a match
        next if exists $options->{operation_id}
          and (not exists $local_state->{operation}{operationId}
            or $local_state->{operation}{operationId} ne $options->{operation_id});

        # preserve location of the match
        %$state = (%$local_state, errors => $errors);
        $options->{path_template} = $pt;
        last;
      }
    }

    return E({ %$state, data_path => '/request', keyword => 'paths' },
        'no match found for request %s %s',
        $options->{method}, $options->{uri}->clone->query('')->fragment(undef))
      if not exists $options->{path_template};
  }

  elsif ($options->{uri}) {
    # we were passed path_template in options, and now we verify it against the request URI
    $state->{path_item} = $state->{document}->schema->{paths}{$options->{path_template}};
    $state->{keyword_path} = jsonp('/paths', $options->{path_template});
    ($server_captures, $path_captures) = $self->_match_uri($options->@{qw(method uri path_template)}, $state);

    if (not $path_captures) {
      #  no path-item and operation found that matches the request's method and uri
      delete $options->{operation_id};

      # the initial match succeeded, but something else went wrong
      if ($state->{errors}->@*) {
        $options->@{qw(_path_item _operation _operation_path_suffix)} = $state->@{qw(path_item operation operation_path_suffix)};
        return;
      }

      return E({ %$state, data_path => '/request/uri', recommended_response => [ 500 ] },
        'provided path_template does not match request URI "%s"',
        $options->{uri}->clone->query('')->fragment(undef));
    }

    if (exists $options->{operation_id}
        and (not exists $state->{operation}{operationId}
          or $state->{operation}{operationId} ne $options->{operation_id})) {
      delete $options->@{qw(_path_item _operation _operation_path_suffix path_captures uri_captures operation_uri)};
      return E({ %$state, keyword_path => $state->{keyword_path}.$state->{operation_path_suffix}
          .(exists $state->{operation}{operationId} ? '/operationId' : ''),
          recommended_response => [ 500 ] },
        'provided path_template and operation_id do not match request %s %s',
        $options->{method}, $options->{uri}->clone->query('')->fragment(undef));
    }
  }

  else {
    # we were provided $options->{path_template}, and we have already confirmed that it exists.
    $state->{path_item} = $state->{document}->schema->{paths}{$options->{path_template}};
    $state->{keyword_path} = jsonp('/paths', $options->{path_template});
    while (defined(my $ref = $state->{path_item}{'$ref'})) {
      $state->{path_item} = $self->_resolve_ref('path-item', $ref, $state);
    }

    $state->@{qw(operation operation_path_suffix)} =
        elem($options->{method}, [qw(GET PUT POST DELETE OPTIONS HEAD PATCH TRACE QUERY)])
      ? ($state->{path_item}{lc $options->{method}}, '/'.lc $options->{method})
      : (($state->{path_item}{additionalOperations}//{})->{$options->{method}}, jsonp('/additionalOperations', $options->{method}));

    return E({ %$state, recommended_response => [ 405 ] },
        'missing operation for HTTP method "%s" under "%s"%s', $options->@{qw(method path_template)},
        exists $options->{method} && $options->{method} eq lc $options->{method}
          && exists $state->{path_item}{$options->{method}} ? (' (should be '.uc $options->{method}.')') : '')
      if not $state->{operation};

    return E({ %$state, keyword_path => $state->{keyword_path}.$state->{operation_path_suffix}
          .(exists $state->{operation}{operationId} ? '/operationId' : ''),
        recommended_response => [ 500 ] },
        'templated operation does not match provided operation_id')
      if exists $options->{operation_id}
        and (not exists $state->{operation}{operationId}
          or $state->{operation}{operationId} ne $options->{operation_id});
  }

  $options->@{qw(_path_item _operation _operation_path_suffix)} = $state->@{qw(path_item operation operation_path_suffix)};

  # if initial_schema_uri still points to the head of the entry document, then we have not followed
  # a $ref and the path-item is located at /paths/<path_template>
  $options->{operation_uri} = $state->{initial_schema_uri}->clone
    ->fragment(($state->{initial_schema_uri}->fragment // $state->{keyword_path}).$options->{_operation_path_suffix});

  $options->{operation_id} = $options->{_operation}{operationId}
    if exists $options->{_operation}{operationId};

  my @path_capture_names = ($options->{path_template} =~ /\{([^{}]+)\}/g);
  return E({ %$state, $options->{uri} ? (data_path => '/request/uri') : (), recommended_response => [ 500 ] }, 'provided path_captures names do not match path template "%s"', $options->{path_template})
    if exists $options->{path_captures}
      and not is_equal([ sort keys $options->{path_captures}->%* ], [ sort @path_capture_names ]);

  return 1 if not $path_captures;

  my @uri_capture_names = uniq keys %$server_captures, keys %$path_captures;

  if (exists $options->{uri_captures}) {
    return E({ %$state, $options->{uri} ? (data_path => '/request/uri') : (), recommended_response => [ 500 ] },
        'provided uri_captures names do not match extracted values')
      if not is_equal([ sort keys $options->{uri_captures}->%* ], [ sort @uri_capture_names ]);

    # $equal_state will contain { path => '/0' } indicating the index of the mismatch
    if (not is_equal([ $options->{uri_captures}->@{@uri_capture_names} ], [ { %$path_captures, %$server_captures }->@{@uri_capture_names} ], my $equal_state = { stringy_numbers => 1 })) {
      return E({ %$state, data_path => '/request/uri', recommended_response => [ 500 ] },
        'provided uri_captures values do not match request URI (value for %s differs)', $uri_capture_names[substr($equal_state->{path}, 1)]);
    }
  }
  else {
    # server capture values are fully decoded and do not need further deserialization, so we will
    # always provide that value here in the case of name reuse; use path_captures if the encoded
    # form is needed
    $options->{uri_captures} = { %$path_captures, %$server_captures };
  }

  if (exists $options->{path_captures}) {
    # $equal_state will contain { path => '/0' } indicating the index of the mismatch
    if (not is_equal([ $options->{path_captures}->@{@path_capture_names} ], [ $path_captures->@{@path_capture_names} ], my $equal_state = { stringy_numbers => 1 })) {
      return E({ %$state, data_path => '/request/uri', recommended_response => [ 500 ] },
        'provided path_captures values do not match request URI (value for %s differs)', $path_capture_names[substr($equal_state->{path}, 1)]);
    }
  }
  else {
    $options->{path_captures} = $path_captures;
  }

  return 1;
}

# TODO: this should (also?) be available at JSON::Schema::Modern
sub recursive_get ($self, $uri_reference, $entity_type = undef) {
  my $base = $self->entry_document->canonical_uri;
  my $ref = $uri_reference;
  my ($depth, $schema);
  my $parent_obj = {};

  while ($ref) {
    croak 'maximum evaluation depth exceeded' if $depth++ > $self->evaluator->max_depth;
    my $uri = Mojo::URL->new($ref)->to_abs($base);

    my $schema_info = $self->evaluator->_fetch_from_uri($uri);

    croak 'unable to find resource "', $uri, '"' if not $schema_info;
    my $this_entity = $schema_info->{document}->get_entity_at_location($schema_info->{document_path});
    croak sprintf('bad $ref to %s: not a%s "%s"', $schema_info->{canonical_uri}, ($entity_type =~ /^[aeiou]/ ? 'n' : ''), $entity_type)
      if $entity_type and $this_entity ne $entity_type;

    $entity_type //= $this_entity;
    $schema = $schema_info->{schema};
    $base = $schema_info->{canonical_uri};
    if (defined($ref = $schema->{'$ref'}) and not elem($this_entity, [qw(schema callbacks)])) {
      # OAS reference object or path-item object: copy summary, description
      $parent_obj->{summary} = $schema->{summary}
        if elem($this_entity, [qw(response example path-item)])
          and exists $schema->{summary} and not exists $parent_obj->{summary};
      $parent_obj->{description} = $schema->{description}
        if exists $schema->{description} and not exists $parent_obj->{description};
    }
  }

  $schema = clone($schema);
  $schema->{$_} = $parent_obj->{$_} foreach keys %$parent_obj;

  return wantarray ? ($schema, $base) : $schema;
}

######## NO PUBLIC INTERFACES FOLLOW THIS POINT ########

# given a request's method and uri, and a path_template, check that these match (taking into
# consideration additional information in the current path-item), and extract capture values.
# returns false on error or no match, possibly adding errors to $state.
sub _match_uri ($self, $method, $uri, $path_template, $state) {
  $uri = $uri->clone->fragment(undef)->query('');
  my $normalized = normalize($uri->path, join('', 0..9, 'A'..'Z', 'a'..'z', ':@!$&\'()*+,;=._~-'));
  $uri->path((length $normalized && substr($normalized, 0, 1) ne '/' ? '/' : '').$normalized);

  # v3.2.0 §4.8.2, "Path Templating": "The value for these path parameters MUST NOT contain any
  # unescaped “generic syntax” characters described by RFC3986 Section 3: forward slashes (/),
  # question marks (?), or hashes (#)."
  # If the path template equals '/' then we should ALWAYS match, and propagate to server url matching
  my $path_pattern = $path_template eq '/' && substr($uri->path, -1, 1) ne '/' ? ''
    : join '', map +(substr($_, 0, 1) eq '{' ? '([^/?#]*)' : quotemeta($_)),
      split /(\{[^{}]+\})/, $path_template;

  # if the uri doesn't match against the path alone, we can immediately bail (and keep looking for
  # another /paths entry that might match)... this also saves us needless parsing of server objects
  do { use autovivification 'store'; push $state->{debug}{uri_patterns}->@*, $path_pattern.'\z' }
    if exists $state->{debug};
  return if $uri !~ m/$path_pattern\z/;

  # identify the unmatched part of the request URI, to be later matched against server urls
  my $uri_prefix = length $& ? substr($uri, 0, -length($&)) : $uri;

  # extract all capture values from path template variables: ($1 .. $n)
  # perldoc perlvar, @-: $n coincides with "substr $_, $-[n], $+[n] - $-[n]" if "$-[n]" is defined
  # We do not url-decode here, because we may need to parse the string for style delimiters first
  my @path_capture_values = map substr($uri, $-[$_], $+[$_]-$-[$_]), 1 .. $#-;

  # we set aside $state for potential restoration because we might still encounter issues later on
  # that require us to keep iterating for another URI match, and we use the original $state for
  # the global servers object
  my $local_state = +{ %$state };

  while (defined(my $ref = $local_state->{path_item}{'$ref'})) {
    $local_state->{path_item} = $self->_resolve_ref('path-item', $ref, $local_state);
  }

  # v3.2.0 §4.8.1, "Patterned Fields": "In case of ambiguous matching, it’s up to the tooling to
  # decide which one to use."
  # There could be another paths entry that matches this URI that does have this method
  # implemented, so we return false and keep searching. Since we may still match to the wrong URI,
  # the correct operation can be forced to match by explicitly passing the corresponding
  # path_template or (preferably) operationId to be used in the search.

  $local_state->@{qw(operation operation_path_suffix)} =
    elem($method, [qw(GET PUT POST DELETE OPTIONS HEAD PATCH TRACE QUERY)])
      ? ($local_state->{path_item}{lc $method}, '/'.lc $method)
      : (($local_state->{path_item}{additionalOperations}//{})->{$method}, jsonp('/additionalOperations', $method));

  return if not $local_state->{operation};

  my $server_state = +{ %$local_state };  # for errors pertaining to the server object

  # we need to keep track of the traversed path to the servers object, as well as its absolute
  # location, for usage in error objects
  my $servers;
  if (exists $local_state->{operation}{servers}) {
    $servers = $local_state->{operation}{servers};
    $server_state->{keyword_path} .= $server_state->{operation_path_suffix}.'/servers';
  }
  elsif (exists $local_state->{path_item}{servers}) {
    $servers = $local_state->{path_item}{servers};
    $server_state->{keyword_path} .= '/servers';
  }
  else {
    # v3.2.1 §4.1.1: "If the servers field is not provided ..., the default value
    # would be an array consisting of a single Server Object with a url value of `/`."
    $servers = $state->{document}->schema->{servers} // [{ url => '/' }];

    # The global server object comes from the document containing the original
    # /paths/<path_template> (via $state), not the document containing the resulting path-item and
    # operation (via $local_state)
    $server_state = +{ %$state };
    $server_state->{initial_schema_uri} = $state->{document}->canonical_uri;
    $server_state->{traversed_keyword_path} = '';
    $server_state->{keyword_path} = exists $state->{document}->schema->{servers} ? '/servers' : '';
  }

  # v3.2.1 §4.1.1: "If the servers field is ... an empty array, the default value
  # would be an array consisting of a single Server Object with a url value of `/`."
  $servers = [{ url => '/' }] if not @$servers;

  my @path_capture_names = ($path_template =~ /\{([^{}]+)\}/g);

  foreach my $index_and_server (pairs indexed @$servers) {
    my ($server_index, $server) = @$index_and_server;

    # v3.2.1 §4.5.1: "This [server] URL ... MAY be relative, to indicate that the host location is
    # relative to the location where the document containing the Server Object is being served."
    # We need a full uri to match against the full uri taken from the request (with scheme and
    # host). If it is unknown, or relative, then we further resolve against the request's scheme,
    # host and port, otherwise the match can never succeed.
    # But before we apply URI logic to the server url, we must first protect any templated sections
    # so they are not altered by normalization. We use NUL, as it is unchanged in the host during
    # punycode-encoding
    my $normalized_server_url = Mojo::URL->new($server->{url} =~ s/\{[^{}]+\}/\x00/gr)
      ->to_abs($server_state->{document}->retrieval_uri//())
      ->to_abs($uri);

    my $normalized_host = $normalized_server_url->host;

    # note: this stringifies the uri.
    # we don't call $uri->path->leading_slash(0) because it normalizes escaped characters like /
    $normalized_server_url =~ s{/\z}{} if $normalized_server_url->path eq '/';

    my $server_pattern = join '',
      map +($_ eq '%00' ? '([^/?#]*)' : quotemeta($_)),
      split /(%00)/, $normalized_server_url;  # all NULs appear as %00 in the stringified form
    do { use autovivification 'store'; push $state->{debug}{uri_patterns}->@*, '^'.$server_pattern }
      if exists $state->{debug};

    next if $uri_prefix !~ m/^$server_pattern\z/;

    # extract all capture values from server variables: ($1 .. $n)...
    # perldoc perlvar, @-: $n coincides with "substr $_, $-[n], $+[n] - $-[n]" if "$-[n]" is defined
    my @server_capture_values = map substr($uri_prefix, $-[$_], $+[$_]-$-[$_]), 1 .. $#-;

    # ...and punycode-decode those from the host, and url-unescape those from the path
    my $host_variable_count = ()= ($normalized_host//'') =~ /\x00/g;
    @server_capture_values = (
      (map +(/^xn--(.+)\z/ ? punycode_decode($1) : $_), @server_capture_values[0 .. $host_variable_count-1]),
      (map uri_decode($_), @server_capture_values[$host_variable_count .. $#server_capture_values]));

    # we have a match, so preserve our new $state values created via _resolve_ref (but do not change
    # values being used specifically for the "server" location)
    %$state = %$local_state;

    my @server_capture_names = ($server->{url} =~ /\{([^{}]+)\}/g);

    next if any {
      my $server_capture_name = $server_capture_names[$_];
      my ($index) = grep $path_capture_names[$_] eq $server_capture_name, 0..$#path_capture_names;
      defined $index && uri_decode($path_capture_values[$index]) ne $server_capture_values[$_];
    } 0..$#server_capture_names;

    my $valid = 1;
    foreach my $name_index (0..$#server_capture_names) {
      my $name = $server_capture_names[$name_index];
      next if not exists((($server->{variables}//{})->{$name}//{})->{enum});

      $valid = E({ %$server_state, data_path => '/request/uri', keyword => 'enum',
            keyword_path => jsonp($server_state->{keyword_path}, $server_index, 'variables', $name) },
          'server url value does not match any of the allowed values')
        if not elem($server_capture_values[$name_index], $server->{variables}{$name}{enum});
    }

    next if not $valid;

    my (%server_captures, %path_captures);
    @server_captures{@server_capture_names} = @server_capture_values;
    @path_captures{@path_capture_names} = @path_capture_values;

    return \%server_captures, \%path_captures;
  }

  # no match against any servers urls
  return;
}

# $param_obj can be a parameter object or a header object
# %args can contain any of:
# - when $param_obj->{in} is 'path': 'path_captures', a hashref
# - when $param_obj->{in} is 'query' or 'querystring': 'params', a Mojo::Parameters object
# - when $param_obj->{in} is 'header' or 'cookie': 'headers', a Mojo::Headers object
# - when $param_obj->{in} is missing (i.e a header object): 'name', the parameter name
sub _validate_parameter ($self, $state, $param_obj, %args) {
  my $in = $param_obj->{in} // 'header';        # header objects do not have an 'in' property
  my $name = $param_obj->{name} // $args{name}; # ..or a 'name' property

  my ($path_captures, $params, $headers) = @args{qw(path_captures params headers)};
  my $error_count = $state->{errors}->@*;

  return E({ %$state, data_path => jsonp($state->{data_path}, $name), keyword => 'content' },
      'multipart content is not permitted outside request and response bodies')
    if exists $param_obj->{content}
      and match_media_type((keys $param_obj->{content}->%*)[0], ['multipart/*']);

  # when $data_ref is false, value is missing; otherwise it is a reference to the deserialized data
  my $data_ref =
      $in eq 'path' ? $self->_deserialize_path_parameter({ %$state }, $param_obj, $path_captures)
    : $in eq 'query' ? $self->_deserialize_query_parameter({ %$state }, $param_obj, $params)
    : $in eq 'header' ? $self->_deserialize_header_parameter({ %$state }, $param_obj, $name, $headers)
    : $in eq 'cookie' ? $self->_deserialize_cookie_parameter({ %$state }, $param_obj, $headers)
    : $in eq 'querystring' ? $self->_deserialize_querystring_parameter({ %$state }, $param_obj, $params)
    : die;

  return if $state->{errors}->@* > $error_count;

  my $obj = $param_obj;  # $obj can be a parameter, header or media-type object; contains 'schema'

  if (exists $obj->{content}) {
    my ($media_type) = keys $obj->{content}->%*;
    $obj = $obj->{content}{$media_type};
    $state->{keyword_path} = jsonp($state->{keyword_path}, 'content', $media_type);
    while (defined(my $ref = $obj->{'$ref'})) {
      $obj = $self->_resolve_ref('media-type', $ref, $state);
    }
  }

  $state->{data_path} = jsonp($state->{data_path}, $name) if $in ne 'querystring';

  if (not $data_ref) {
    # value is missing, but not required - populate defaults
    $state->{defaults}{$state->{data_path}} =
        ref $obj->{schema}{default} ? clone($obj->{schema}{default}) : $obj->{schema}{default}
      if $state->{defaults} and exists $obj->{schema}
        and ref $obj->{schema} eq 'HASH' and exists $obj->{schema}{default};

    return 1;
  }

  jsonp_set($state->{data}, $state->{data_path}, $data_ref->$*);

  my $valid = 1;

  $valid = 0 if exists $obj->{schema} and not $self->_evaluate_subschema($data_ref, $obj->{schema},
    { %$state, depth => $state->{depth}+1, keyword_path => $state->{keyword_path}.'/schema' });

  if (exists $obj->{itemSchema}) {
    return E({ %$state, keyword_path => $state->{keyword_path}.'/itemSchema' },
        'deserialized %s parameter content is not an array', $in)
      if ref $data_ref->$* ne 'ARRAY';

    foreach my $idx (0..$data_ref->$*->$#*) {
      $valid = 0 if not $self->_evaluate_subschema(\ $data_ref->$*->[$idx], $obj->{itemSchema},
      { %$state, depth => $state->{depth}+1, data_path => $state->{data_path}.'/'.$idx,
        keyword_path => $state->{keyword_path}.'/itemSchema' });
    }
  }

  return $valid;
}

# returns false or reference to deserialized data
sub _deserialize_path_parameter ($self, $state, $param_obj, $path_captures) {
  # 'required' is always true for path parameters
  # v3.2.0 §4.12.2.1: "If "in" is "path", the name field MUST correspond to a single template
  # expression occurring within the path field in the Paths Object."
  # If a path parameter value is missing, that means the path template is missing this as a
  # variable. We also check for this at document parse time in the simple case; as the path-item can
  # also be reached via a $ref and the referencing path could be from another document, these are
  # unknowable until runtime.
  return E({ %$state, keyword => 'required' },
      'missing path capture value (incorrect path template "%s"?): %s',
      (unjsonp($state->{traversed_keyword_path}.$state->{keyword_path}))[2], $param_obj->{name})
    if not exists $path_captures->{$param_obj->{name}};

  my $data = $path_captures->{$param_obj->{name}};

  # path parameters are always percent-encoded
  return E({ %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
      'non-ascii character detected in parameter value: not deserializable')
    if ($data//'') =~ /[^\x00-\x7F]/;

  return $self->_deserialize_content(\ uri_decode($data),
      { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
      $param_obj->{content}, ((keys $param_obj->{content}->%*)[0])x2)
    if exists $param_obj->{content};

  return $self->_deserialize_style($data,
    { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
    style => $param_obj->{style}//'simple',
    explode => $param_obj->{explode}//false,
    $param_obj->%{qw(in name schema)},
  );
}

# returns false or reference to deserialized data
sub _deserialize_query_parameter ($self, $state, $param_obj, $params) {
  croak '$params must be a Mojo::Parameters object'
    if not blessed($params) or not $params->isa('Mojo::Parameters');

  if (exists $param_obj->{content}) {
    my $data = $params->param($param_obj->{name});
    if (not defined $data or ($param_obj->{allowEmptyValue} and not length $data)) {
      return E({ %$state, keyword => 'required' }, 'missing query parameter: %s', $param_obj->{name})
        if $param_obj->{required};
      return;
    }

    return $self->_deserialize_content(\$data,
      { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
      $param_obj->{content}, ((keys $param_obj->{content}->%*)[0])x2);
  }

  # Note that since we already percent-decoded all extracted query components via $params->parse
  # (called by param, every_param and pairs), we do not do so again here. If the user wishes to
  # embed delimiter characters (',' or '&') within the value and not have them confused with the
  # chosen style decoding, they must be escaped first and decoded by the application.

  my $style = $param_obj->{style}//'form';
  my $explode = $param_obj->{explode} // ($style eq 'form' ? true : false);

  my $error_count = $state->{errors}->@*;
  my $data_ref = $self->_deserialize_style($params,
    { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
    style => $style,
    explode => $explode,
    allowEmptyValue => $param_obj->{allowEmptyValue}//false,
    $param_obj->%{qw(in name schema)},
  );

  return if $state->{errors}->@* > $error_count;

  if (not $data_ref) {
    if ($param_obj->{required}) {
      my @types = $self->_type_in_schema($param_obj->{schema},
        { %$state, keyword_path => $state->{keyword_path}.'/schema' });
      return E({ %$state, keyword => 'required' },
        $style eq 'form' && $explode && @types != 6 && elem('object', \@types)
          ? 'missing query parameters'
          : ('missing query parameter: %s', $param_obj->{name}));
    }

    return;
  }

  return $data_ref;
}

# validates a header, from either the request or the response
# $header_obj can be a parameter object or a header object ('in' and 'name' might be absent)
# returns false or reference to deserialized data
sub _deserialize_header_parameter ($self, $state, $header_obj, $header_name, $headers) {
  croak '$headers must be a Mojo::Headers object'
    if not blessed($headers) or not $headers->isa('Mojo::Headers');

  # temporary, until the ABNF is enforced in the OAD schema
  return E($state, 'invalid character detected in header name')
    if not is_header_name($header_name);

  if (not $headers->every_header($header_name)->@*) {
    return E({ %$state, keyword => 'required' }, 'missing header: %s', $header_name)
      if $header_obj->{required};
    return;
  }

  # RFC9110 §5.5:
  # field-value    = *field-content
  # field-content  = field-vchar [ 1*( SP / HTAB / field-vchar ) field-vchar ]
  # field-vchar    = VCHAR / obs-text
  # obs-text       = %x80-FF
  return E({ %$state, data_path => jsonp($state->{data_path}, $header_name) },
      'invalid syntax in header value')
    if any { !/^(?:[\x21-\x7E\x80-\xFF](?:[\x09\x20-\x7E\x80-\xFF]+[\x21-\x7E\x80-\xFF])?)*\z/ }
      $headers->every_header($header_name)->@*;

  # validate as a single comma-concatenated string, presumably to be decoded
  return $self->_deserialize_content(\ $headers->header($header_name),
      { %$state, data_path => jsonp($state->{data_path}, $header_name) },
      $header_obj->{content}, ((keys $header_obj->{content}->%*)[0])x2)
    if exists $header_obj->{content};

  # RFC9112 §5.1-3: "The field line value does not include that leading or trailing whitespace: OWS
  # occurring before the first non-whitespace octet of the field line value, or after the last
  # non-whitespace octet of the field line value, is excluded by parsers when extracting the field
  # line value from a field line."

  # RFC9110 §5.3-1: "A recipient MAY combine multiple field lines within a field section that have
  # the same field name into one field line, without changing the semantics of the message, by
  # appending each subsequent field line value to the initial field line value in order, separated
  # by a comma (",") and optional whitespace (OWS, defined in Section 5.6.3). For consistency, use
  # comma SP."

  # In order to deserialize from a single string using the "simple" style, we concatenate all header
  # lines together, after removing leading and trailing whitespace and then pct-encoding the result
  # (as it is decoded again after splitting on delimiters). OWS after commas are parsed out later.

  return $self->_deserialize_style(
    # , and = delimiters are not percent-encoded
    Mojo::Util::url_escape(join(',', $headers->every_header($header_name)->@*),
      '^A-Za-z0-9\-._~:/?#[\]@!$&\'()*+,;='),  # unreserved and reserved
    { %$state, data_path => jsonp($state->{data_path}, $header_name) },
    in => 'header',
    style => $header_obj->{style}//'simple',
    explode => $header_obj->{explode}//false,
    name => $header_name,
    schema => $header_obj->{schema},
    strip_internal_ws => 1,
  );
}

# returns false or reference to deserialized data
sub _deserialize_cookie_parameter ($self, $state, $param_obj, $headers) {
  croak '$headers must be a Mojo::Headers object'
    if not blessed($headers) or not $headers->isa('Mojo::Headers');

  my $cookie = $headers->every_header('Cookie');

  if (not @$cookie) {
    return E({ %$state, keyword => 'required' }, 'missing header: Cookie') if $param_obj->{required};
    return;
  }

  return E($state, 'RFC6265 §5.4: "When the user agent generates an HTTP request, the user agent MUST NOT attach more than one Cookie header field."') if @$cookie > 1;

  my $error_count = $state->{errors}->@*;

  # parse into individual cookie parameters as per RFC6265 (see ABNF in OpenAPI::Modern::Utilities)
  my $data = $cookie->[0];
  my @pairs = map [ split /=/, $_, 2 ], split /; /, $data;

  if (my @missing_values = grep !defined $_->[1], @pairs) {
    ()= E({ %$state, data_path => jsonp($state->{data_path}, $_->[0]) },
      'cookie-string "%s" is missing a value', $_->[0] =~ s/"/\\"/gr) foreach @missing_values;
  }

  if (my @bad_names = grep !is_cookie_name($_), map $_->[0], @pairs) {
    ()= E({ %$state, data_path => jsonp($state->{data_path}, $_) },
      'invalid cookie name: "%s"', s/"/\\"/gr) foreach @bad_names;
  }

  if (my @bad_values = grep defined $_->[1] && !is_cookie_value($_->[1]), @pairs) {
    ()= E({ %$state, data_path => jsonp($state->{data_path}, $_->[0]) },
      'invalid cookie value: "%s"', $_->[1] =~ s/"/\\"/gr) foreach @bad_values;
  }

  return if $state->{errors}->@* > $error_count;

  map do { $_->[1] =~ s/^"//; $_->[1] =~ s/"\z// }, @pairs;

  if (exists $param_obj->{content}) {
    my $data = ((grep +($_->[0] eq $param_obj->{name}), @pairs)[-1]//[])->[1];

    if (not defined $data) {
      return E({ %$state, keyword => 'required' }, 'missing cookie parameter: %s', $param_obj->{name})
        if $param_obj->{required};
      return;
    }

    return $self->_deserialize_content(\$data,
      { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
      $param_obj->{content}, ((keys $param_obj->{content}->%*)[0])x2);
  }

  my $style = $param_obj->{style}//'form';
  my $explode = $param_obj->{explode}//true;

  if ($style eq 'form') {
    my @types = $self->_type_in_schema($param_obj->{schema},
      { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}),
        keyword_path => $state->{keyword_path}.'/schema' });

    if ($explode and @types != 6 and elem('object', \@types)) {
      if (@pairs > 1) {
        return E({ %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}),
            keyword => 'style' },
          'cannot deserialize into an object with style=form, explode=true when multiple cookies are present');
      }

      # deserialize this entire cookie string as form-style-encoded
      $data = Mojo::Parameters->new(@pairs ? join('=', $pairs[0]->@*) : ());
    }
    else {
      # find the matching cookie parameter and parse it as form-style-encoded
      # we construct the object as a string, not as pairs, so any embedded '&' and '=' do not become
      # encoded
      my @data = grep +(uri_decode($_->[0]) eq $param_obj->{name}), @pairs;
      $data = Mojo::Parameters->new(@data ? uri_encode_strict($param_obj->{name}).'='.($data[-1]->[1]//'') : ());
    }
  }

  # for style=cookie, we send the entire header string to be parsed

  die if $error_count != $state->{errors}->@*;
  my $data_ref = $self->_deserialize_style($data,
    { %$state, data_path => jsonp($state->{data_path}, $param_obj->{name}) },
    style => $style,
    explode => $explode,
    $param_obj->%{qw(in name schema)},
  );

  return if $state->{errors}->@* > $error_count;

  if (not $data_ref) {
    if ($param_obj->{required}) {
      my @types = $self->_type_in_schema($param_obj->{schema},
        { %$state, keyword_path => $state->{keyword_path}.'/schema' });
      return E({ %$state, keyword => 'required' },
        $style eq 'form' && $explode && @types != 6 && elem('object', \@types)
          ? 'missing cookie parameters'
          : ('missing cookie parameter: %s', $param_obj->{name}));
    }
  }

  return $data_ref;
}

# returns false or reference to deserialized data
sub _deserialize_querystring_parameter ($self, $state, $param_obj, $params) {
  die '$params must be a Mojo::Parameters object'
    if not blessed($params) or not $params->isa('Mojo::Parameters');

  # note: if something has caused the Mojo::Parameters object to be normalized (e.g. calling
  # 'pairs'), the raw string value is lost -- we could try stringifying it again, but if the
  # data is incompatible with application/x-www-form-urlencoded, we may not be able to recover
  # all the intended data.

  if (not exists $params->{string}) {
    # $params->clone (done above) will create empty pairs if {string} is missing
    carp 'request uri querystring has been lost: see L<OpenAPI::Modern/LIMITATIONS> for how to avoid'
      if exists $params->{pairs} and $params->{pairs}->@*;

    return E({ %$state, keyword => 'required' }, 'missing querystring') if $param_obj->{required};
    return;
  }

  my $data = $params->{string};

  # query parameters are always percent-encoded
  return E($state, 'non-ascii character detected in parameter value: not deserializable')
    if $data =~ /[^\x00-\x7F]/;

  # Replace "+" with whitespace, unescape and decode as in Mojo::Parameters::pairs
  # We do not UTF-8-decode the content: this is the responsibility of the media-type decoder.
  $data = url_unescape($data =~ s/\+/ /gr);

  return $self->_deserialize_content(\$data, $state,
    $param_obj->{content}, ((keys $param_obj->{content}->%*)[0])x2);
}

# Data comes in as a string, or for some styles as a Mojo::Parameters object.
# When parsing fails, $state->{errors} is populated and false is returned;
# otherwise, the return value is a reference to the fully deserialized data, parsed into the correct
# type(s) (which may be undef = null), or undef if no data was extracted
# %opt is (:$in, :$style, :$explode, :$allowEmptyValue, :$name, :$schema, $strip_internal_ws)
sub _deserialize_style ($self, $data, $state, %opt) {
  # numbers and builtin bools can be treated as strings, but reject undef and references
  croak 'only strings can be deserialized' if not defined $data
    or (ref $data and ref $data ne 'Mojo::Parameters');

  my ($in, $style, $explode, $allowEmptyValue, $name, $schema, $strip_internal_ws) =
    @opt{qw(in style explode allowEmptyValue name schema strip_internal_ws)};

  # sometimes the schema is somewhere else; respect it
  $state = { %$state, schema_path => $state->{keyword_path}.'/schema' } if not exists $state->{schema_path};

  my @types = $self->_type_in_schema($schema, { %$state, keyword_path => $state->{schema_path} });

  if ($style eq 'simple' or $style eq 'matrix' or $style eq 'label') {
    # RFC6570 §3.2.1: "A variable that is undefined (§2.3) has no value and is ignored by the
    # expansion process. If all of the variables in an expression are undefined, then the
    # expression's expansion is the empty string."
    if ($data eq '' and ($style ne 'simple' or @types != 6)) {
      if (elem('null', \@types)) {
        return \undef;
      }
      elsif (elem('array', \@types)) {
        # RFC6570 §2.3-6: "A variable defined as a list value is considered undefined if the list
        # contains zero members."
        return \ [];
      }
      elsif (elem('object', \@types)) {
        # RFC6570 §2.3-6: "A variable defined as an associative array of (name, value) pairs is
        # considered undefined if the array contains zero members or if all member names in the
        # array are associated with undefined values."
        return \ {};
      }
    }

    my $prefix =
        $style eq 'simple' ? ''
      : $style eq 'label' ? '\.'
      : $style eq 'matrix' ? ';'
      : die;

    return E({ %$state, keyword => 'style' },
        'data does not match indicated style "%s" (invalid prefix)', $style)
      if length $prefix and $data !~ s/^$prefix//;

    my $delimiter =
        $style eq 'simple' && $strip_internal_ws ? ',(?:%09|%20)*'
      : !$explode ? ','
      : $style eq 'simple' ? ','
      : $style eq 'matrix' ? ';'
      : $style eq 'label' ? '\.'
      : die;

    my @errors;

    # if all types are acceptable, fall through to returning string immediately

    # this block is for:
    # style=simple, explode=true, object
    # style=label, explode=true, object
    # style=matrix, explode=true, object
    # style=matrix, explode=true, array
    # but NOT: explode=false (any style), or style=simple/label, explode=true for arrays.
    if (@types != 6 and $explode
        and ((($style eq 'simple' or $style eq 'label') and elem('object', \@types))
          or ($style eq 'matrix' and elem([qw(object array)], \@types)))) {

      my @values = split($delimiter, $data, -1);

      my $type = elem('object', \@types) ? 'object' : 'array';
      my $idx = -1;

      # we only make one attempt, even if both types are requested, because any errors when
      # deserializing to an object will also occur for array
      # RFC6570 §3.2.1-7: for arrays with style=matrix and explode=true, expand as an object,
      # where the key names are the parameter name

      my @keys_and_values = map uri_decode($_),
        map do {
          ++$idx;
          # RFC6570 §3.2.1-6: empty value does not use '='
          my ($key, $val) = split(/=/, $_, 2);

          ()= E({ %$state, keyword => 'style', errors => \@errors },
              'data does not match indicated style "%s" for %s (invalid separator at %s)',
              $style, $type, $type eq 'object' ? 'key "'.$key.'"' : 'index '.$idx)
            if defined $val and not length $val;
          ($key//'', $val//'');
        },
        @values;

      my $data = $type eq 'object' ? +{ @keys_and_values }
        : [ map do {
            ()= E({ %$state, keyword => 'style', errors => \@errors },
                'data does not match indicated style "matrix" for array (invalid element name%s)',
                defined $_->[0] ? ' at "'.$_->[0].'"' : '')
              if not defined $_->[0] or $_->[0] ne $name;
            $_->[1];
          },
          pairs @keys_and_values
        ];

      if (not @errors) {
        $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} }) if $type eq 'object';
        $self->_coerce_array_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} }) if $type eq 'array';
        return \$data;
      }
    }

    # process matrix prefix for primitives, and for array and object when explode=false
    if ($style eq 'matrix'
        and (not $explode or elem([qw(string number boolean null)], \@types))
        # '=' is included after the name iff the variable's value is not empty; name is still encoded
        and ($data !~ s/^([^{}=]+)(?:=(?=.)|$)// or uri_decode($1) ne $name)) {
      ()= E({ %$state, keyword => 'style', errors => \@errors },
        'data does not match indicated style "matrix" (invalid prefix)');
      push $state->{errors}->@*, @errors;
      return;
    }

    # this block is for:
    # all styles, explode=false, objects
    # style=simple or label, explode=false, array
    # style=simple or label, explode=true, array
    # style=matrix, explode=false, array

    if (@types != 6 and elem([qw(array object)], \@types)) {
      my @values = map uri_decode($_), split($delimiter, $data, -1);

      if (not $explode and elem('object', \@types)) {
        if (not @values % 2) {
          $data = +{ @values };
          $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
          return \$data;
        }
        # fall through to primitive
      }

      if (elem('array', \@types)
          and (elem($style, [qw(simple label)]) or ($style eq 'matrix' and not $explode))) {
        $data = \@values;
        $self->_coerce_array_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return \$data;
      }
    }

    $data = uri_decode($data);
    return \$data if @types == 6 or coerce_primitive(\$data, \@types);

    if (@errors) {
      push $state->{errors}->@*, @errors;
      return;
    }
  }

  elsif ($style eq 'form') {
    # "in" can be "query", "cookie" or "form"
    croak '"', $style, '" style in "', $in, '" requires a Mojo::Parameters object'
      if elem($in, [qw(query cookie)]) and ref $data ne 'Mojo::Parameters';

    # if all types are acceptable, fall through to returning string immediately

    if ($explode and @types != 6) {
      if (elem('object', \@types)) {
        return E({ %$state, keyword => 'explode' }, 'explode=true is not supported for objects using style=form in forms') if $in eq 'form';

        # treat the entire querystring as the hash of keys and values; if duplicate, last entry wins
        $data = +{ $data->pairs->@* };
        delete $data->@{grep +(!length $data->{$_}), keys %$data} if $allowEmptyValue;
        $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return keys %$data ? \$data : ();
      }

      if (elem('array', \@types)) {
        return E({ %$state, keyword => 'explode' }, 'explode=true is not supported for arrays using style=form in forms') if $in eq 'form';

        $data = $data->every_param($name);
        $data = [ grep length, @$data ] if $allowEmptyValue;
        $self->_coerce_array_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return @$data ? \$data : ();
      }
    }

    # single parameter value used for primitives, and for array and object when explode=false
    # (explode=false is not valid with array, object for cookies)
    # if the parameter name appears more than once, the last value will be used
    $data = $in eq 'form' ? Encode::decode('UTF-8', $data, Encode::DIE_ON_ERR) : $data->param($name);
    return if not defined $data or $allowEmptyValue and not length $data;

    if ($in ne 'cookie' and not $explode and @types != 6 and elem([qw(array object)], \@types)) {
      # note: all ',' characters will be seen as delimiters, unless double encoding is done (and an
      # extra encoding pass done in the application). If this is a problem, switch from
      # explode=false to explode=true.
      my @values = split /,/, $data, -1;
      if (not @values % 2 and elem('object', \@types)) {
        $data = +{ @values };
        $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return \$data;
      }
      if (elem('array', \@types)) {
        $data = \@values;
        $self->_coerce_array_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return \$data;
      }
    }

    return \$data if @types == 6 or coerce_primitive(\$data, \@types);
  }

  elsif ($style eq 'spaceDelimited' or $style eq 'pipeDelimited') {
    # "in" can be "query" or "form"
    croak '"', $style, '" style in "', $in, '" requires a Mojo::Parameters object'
      if $in eq 'query' and ref $data ne 'Mojo::Parameters';

    return E({ %$state, keyword => 'explode' }, 'explode=true is not supported for style=%s', $style)
      if $explode;

    return E({ %$state, keyword => 'style' }, '%s style can only deserialize to arrays or objects', $style)
      if not elem([qw(array object)], \@types);

    $data = $in eq 'form' ? Encode::decode('UTF-8', $data, Encode::DIE_ON_ERR) : $data->param($name);
    return if not defined $data or $allowEmptyValue and not length $data;

    # we do NOT perform another decoding pass here:
    # v3.2.0 §E.6 "Percent-Encoding and Illegal or Reserved Delimiters": For maximum
    # interoperability, it is RECOMMENDED to either define and document an additional escape
    # convention while percent-encoding the delimiters for these styles [deepObject, pipeDelimited,
    # and spaceDelimited], or to avoid these styles entirely. The exact method of additional
    # encoding/escaping is left to the API designer, and is expected to be performed before
    # serialization and encoding described in this specification, and reversed after this
    # specification’s encoding and serialization steps are reversed. This keeps it outside of the
    # processes governed by this specification.

    # if the parameter name appears more than once, the last value will be used
    my $delimiter = $style eq 'spaceDelimited' ? ' ' : $style eq 'pipeDelimited' ? '\|' : die;
    my @values = split /$delimiter/, $data, -1;

    if (not @values % 2 and elem('object', \@types)) {
      $data = +{ @values };
      $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
      return \$data;
    }
    if (elem('array', \@types)) {
      $data = \@values;
      $self->_coerce_array_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
      return \$data;
    }
  }

  elsif ($style eq 'deepObject') {
    croak '"', $style, '" style in "', $in, '" requires a Mojo::Parameters object'
      if $in eq 'query' and ref $data ne 'Mojo::Parameters';

    # v3.1.1 §4.8.12.2.2: "Note that despite false being the default for deepObject, the combination
    # of false with deepObject is undefined."
    # v3.2.0 §4.12.2.2: "...when style is "deepObject", [explode] has no effect."
    return E({ %$state, keyword => 'explode' }, '"explode" cannot be false with style=deepObject')
      if not $explode and $state->{document}->oas_version < '3.2';

    return E({ %$state, keyword => 'style' }, 'deepObject style can only deserialize to objects')
      if not elem('object', \@types);

    return E({ %$state, keyword => 'style' }, 'deepObject style cannot be used in forms')
      if $in eq 'form';

    my $params = $data;
    $data = {};
    foreach my $pair (pairs $params->pairs->@*) {
      if ($pair->[0] =~ /^([^\[]*)\[([^\]]*)\]\z/) {
        # we do NOT perform another decoding pass here: see v3.2.0 §E.6 (as above).
        $data->{$2} = $pair->[1] if $1 eq $name and (not $allowEmptyValue or length $pair->[1]);
      }
    }

    $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
    return keys %$data ? \$data : ();
  }

  elsif ($style eq 'cookie') {
    # v3.2.0 §4.12.3 "Analogous to form, but following RFC6265 Cookie syntax rules, meaning that
    # name-value pairs are separated by a semicolon followed by a single space (e.g. n1=v1; n2=v2),
    # and no percent-encoding or other escaping is applied; data values that require any sort of
    # escaping MUST be provided in escaped form."

    my @pairs = map [ split /=/, $_, 2 ], split /; /, $data;

    if (my @missing_values = grep !defined $_->[1], @pairs) {
      ()= E({ %$state, keyword => 'style' }, 'cookie-string "%s" is missing a value', $_->[0])
        foreach @missing_values;
      return;
    }

    # if all types are acceptable, fall through to returning string immediately

    if ($explode and @types != 6) {
      if (elem('object', \@types)) {
        # treat the entire header string as the hash of keys and values; if duplicate, last entry wins
        $data = +{ map @$_, @pairs };
        $self->_coerce_object_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return keys %$data ? \$data : ();
      }

      if (elem('array', \@types)) {
        $data = [ map +($_->[0] eq $name ? $_->[1] : ()), @pairs ];
        $self->_coerce_array_elements($data, $schema, { %$state, keyword_path => $state->{schema_path} });
        return @$data ? \$data : ();
      }
    }

    # single parameter value used for primitives; explode=false is not valid with array, object
    # if the parameter name appears more than once, the last value will be used

    my @every_param = grep +($_->[0] eq $name), @pairs;
    $data = ($every_param[-1]//[])->[1];

    return if not defined $data;
    return \$data if @types == 6 or coerce_primitive(\$data, \@types);
  }

  else {
    die 'unsupported style ', $style;
  }

  return E({ %$state, keyword => 'schema' }, 'cannot deserialize%s to %s type%s%s',
    ($in eq 'header' ? '' : ' as '.$style.' style'),
    !@types ? 'any' : 'requested', @types > 1 ? 's' : '', @types ? ' ('.join(', ', @types).')' : '');
}

sub _validate_body_content ($self, $state, $content_obj, $message) {
  my $content_type = $message->headers->content_type;

  return E({ %$state, data_path => $state->{data_path} =~ s{body\z}{header}r, keyword => 'content' },
      'missing header: Content-Type')
    if not length $content_type;

  # find the best-matching entry under content/ to get the media-type object
  my $media_type = match_media_type($content_type, [ keys $content_obj->%* ]);
  return E({ %$state, keyword => 'content', recommended_response => [ 415 ] },
      'incorrect Content-Type "%s"', $content_type)
    if not defined $media_type;

  # multipart/* messages will be decoded using its Mojo::Content::MultiPart object, not the raw string
  my ($content_ref, $multipart_headers) = $self->_deserialize_content(
    $message->content->is_multipart ? $message->content : \ $message->body,
    { %$state }, $content_obj, $media_type, $content_type);

  return if not $content_ref;

  jsonp_set($state->{data}, $state->{data_path}.'/content', $content_ref->$*);
  jsonp_set($state->{data}, $state->{data_path}.'/header', $multipart_headers)
    if defined $multipart_headers and $multipart_headers->@*;

  my $media_type_obj = $content_obj->{$media_type};
  $state->{data_path} .= '/content';
  $state->{keyword_path} = jsonp($state->{keyword_path}, 'content', $media_type);
  while (defined(my $ref = $media_type_obj->{'$ref'})) {
    $media_type_obj = $self->_resolve_ref('media-type', $ref, $state);
  }

  my $valid = 1;

  if (exists $media_type_obj->{schema}) {
    $valid = $self->_evaluate_subschema($content_ref, $media_type_obj->{schema},
      { %$state, depth => $state->{depth}+1, keyword_path => $state->{keyword_path}.'/schema' });
  }

  if (exists $media_type_obj->{itemSchema}) {
    return E({ %$state, keyword_path => $state->{keyword_path}.'/itemSchema' },
        'deserialized message content is not an array')
      if ref $content_ref->$* ne 'ARRAY';

    foreach my $idx (0..$content_ref->$*->$#*) {
      $valid = 0 if not $self->_evaluate_subschema(\ $content_ref->$*->[$idx],
        $media_type_obj->{itemSchema},
        { %$state, depth => $state->{depth}+1, data_path => $state->{data_path}.'/'.$idx,
          keyword_path => $state->{keyword_path}.'/itemSchema' });
    }
  }

  return $valid;
}

# $content_ref is either a reference to a string, or a Mojo::Content::MultiPart object
# $media_type is the media-type property to be used under the content object;
# $content_type is what is used for the content decoding (the Content-Type header of the message)
# returns false or reference to deserialized data in scalar context;
# returns (false or reference to deserialized data, multipart headers or undef) in list context
sub _deserialize_content ($self, $content_ref, $state, $content_obj, $media_type, $content_type) {
  $state->{keyword_path} = jsonp($state->{keyword_path}, 'content', $media_type);

  my ($deserialized_content_ref, $headers_ref);
  try {
    if (match_media_type($content_type, ['multipart/*'])) {
      ($deserialized_content_ref, $headers_ref) = \ deserialize_multipart($content_ref);
    }
    else {
      # TODO: handle Content-Encoding header(s)

      # case-insensitive, wildcard lookup; text/* supports charset;
      # returns undef if no suitable decoder can be found
      $deserialized_content_ref = decode_media_type($content_type, $content_ref);
    }
  }
  catch ($e) {
    return E($state, 'could not decode content as %s: %s', $content_type, $e =~ s/^(.*)\n/$1/r);
  }

  my $saved_state = { %$state };
  my $media_type_obj = $content_obj->{$media_type};
  while (defined(my $ref = $media_type_obj->{'$ref'})) {
    $media_type_obj = $self->_resolve_ref('media-type', $ref, $state);
  }

  if (not $deserialized_content_ref and not match_media_type($content_type, ['multipart/*'])) {
    # don't fail, and return the original data, if the best-matching media-type object is under */*
    # or the schema would pass on any input
    return $content_ref
      if $media_type eq '*/*'
        or all { ref $_ eq 'HASH' ? !keys %$_ : $_ }
          ($media_type_obj->{schema}//(), $media_type_obj->{itemSchema}//());

    abort($saved_state, 'EXCEPTION: unsupported media type "%s": add support with JSON::Schema::Modern::Utilities::add_media_type(...)', $content_type =~ s/;.*\z//r);
  }

  return wantarray ? ($deserialized_content_ref, undef) : $deserialized_content_ref
    if not match_media_type($content_type, ['application/x-www-form-urlencoded', 'multipart/*']);

  $state->{data_path} .= '/content';

  ()= $self->_decode_content(
    $deserialized_content_ref, $headers_ref,
    exists $media_type_obj->{itemSchema}                    # schema_state, schema
      ? ({ %$state, keyword_path => $state->{keyword_path}.'/itemSchema' }, $media_type_obj)
      : ({ %$state, keyword_path => $state->{keyword_path}.'/schema' }, $media_type_obj->{schema}),
    { %$state,                                              # encoding_state
      $headers_ref ? (header_path => $state->{data_path} =~ s{/content\z}{/header}r) : () },
    # v3.1.2 §4.8.14.1: "The encoding field SHALL only apply to Request Body Objects"
    $state->{data_path} =~ m{^/request/body/} || $state->{document}->oas_version >= '3.2'
      ? $media_type_obj : undef,                            # encoding_parent
    $content_type,                                          # message Content-Type
  );

  return wantarray ? ($deserialized_content_ref, $headers_ref ? $headers_ref->$* : undef) : $deserialized_content_ref;
}

# Use the encoding object for application/x-www-form-urlencoded and multipart/* messages to
# deserialize encoded content
# - $schema represents the schema for the content being passed in $content_ref (or may be the
# media-type object if it contains 'itemSchema')
# - $encoding_parent contains either the 'encoding' or 'prefixEncoding' and/or 'itemEncoding'
#   keywords (which is a media-type object at the first level, and an encoding object thereafter)
# - $content_type is the type of this part or element, from the header on the message or individual
#   part, or as determined by the encoding object for that element
# This is highly recursive, but we have defined conditions for termination:
# - $state->{depth} exceeds max_depth
# - value (of any type) has neither a corresponding encoding object nor a schema
# - value is a primitive with no further decoding indicated
# No return value; decoded content overwrites in place the referenced data that was decoded
sub _decode_content ($self, $content_ref, $headers_ref, $schema_state, $schema, $encoding_state, $encoding_parent, $content_type) {
  foreach my $state ($schema_state, $encoding_state) {
    abort($state, 'EXCEPTION: maximum evaluation depth (%d) exceeded', $self->max_depth)
      if $state->{depth}++ > $self->evaluator->max_depth;
  }

  $encoding_state->{is_form} = match_media_type($content_type, [qw(application/x-www-form-urlencoded multipart/form-data)]);

  my $header_map = {};  # form names to array indices of their originating part

  if (match_media_type($content_type, ['multipart/form-data'])) {
    # RFC7578 §4.6: respect parts named '_charset_'
    foreach my $idx (reverse 0..$content_ref->$*->$#*) {
      my ($name, $value) = $content_ref->$*->[$idx]->%*;
      if ($name eq '_charset_') {
        $encoding_state->{charset} = $value;
        splice($content_ref->$*->@*, $idx, 1);
        splice($headers_ref->$*->@*, $idx, 1);
      }
    }

    # multipart/form-data content can be presented as either an array of objects, or an object with
    # names as the keys and values of the same name collapsed as an array value.
    # If no schema is present indicating the desire for an array, we default to deserializing
    # multipart/form-data as an object.
    if (ref $schema ne 'HASH' or (not exists $schema->{itemSchema}
        and elem('object', [$self->_type_in_schema($schema, { %$schema_state })]))) {
      my $part_hash = {};

      foreach my $idx (0..$content_ref->$*->$#*) {
        my ($name, $value) = $content_ref->$*->[$idx]->%*;

        if (not exists $part_hash->{$name}) { # single string value
          $part_hash->{$name} = $value;
          $header_map->{$name} = $idx;
        }
        else {                                # array of multiple string values
          if (ref $part_hash->{$name} ne 'ARRAY') {
            $part_hash->{$name} = [ $part_hash->{$name} ];
            $header_map->{$name} = [ $header_map->{$name} ];
          }

          push $part_hash->{$name}->@*, $value;
          push $header_map->{$name}->@*, $idx;
        }
      }

      $content_ref->$* = $part_hash;
    }
  }

  my $headers = $headers_ref->$* if $headers_ref;

  # used for handling of objects-in-array content (encoding by name with multipart/form-data)
  # and top-level object content (application/x-www-form-urlencoded)
  state sub _adjust_state_for_object ($self, $property, $schema_state, $schema) {
    $schema_state = { %$schema_state, depth => $schema_state->{depth}+1,
      data_path => jsonp($schema_state->{data_path}, $property) };

    # this is not exhaustive: if a keyword is hidden in an 'allOf', we will not find it
    SCHEMA_LOOP: {
      undef $schema, last SCHEMA_LOOP if not defined $schema or ref $schema ne 'HASH';

      if (exists(($schema->{properties}//{})->{$property})) {
        $schema_state->{keyword_path} = jsonp($schema_state->{keyword_path}, 'properties', $property);
        $schema = $schema->{properties}{$property};
      }
      elsif (my $pattern = first { $property =~ m/(?:$_)/ } keys(($schema->{patternProperties}//{})->%*)) {
        $schema_state->{keyword_path} = jsonp($schema_state->{keyword_path}, 'patternProperties', $pattern);
        $schema = $schema->{patternProperties}{$pattern};
      }
      elsif (exists($schema->{additionalProperties})) {
        $schema_state->{keyword_path} = $schema_state->{keyword_path}.'/additionalProperties';
        $schema = $schema->{additionalProperties};
      }
      else {
        if (defined(my $ref = $schema->{'$ref'})) {
          $schema = $self->_resolve_ref('schema', $ref, $schema_state);
          redo SCHEMA_LOOP;
        }
        if (defined(my $ref = $schema->{'$dynamicRef'})) {
          $schema = $self->_resolve_dynamicRef('schema', $ref, $schema_state);
          redo SCHEMA_LOOP;
        }

        undef $schema;
      }
    }

    return ($schema_state, $schema);
  }

  # used for handling of arrays-in-object content when encoding by name (duplicate names for values
  # in application/x-www-form-urlencoded and for parts in multipart/form-data) and top-level array
  # content
  state sub _adjust_state_for_array ($self, $idx, $schema_state, $schema) {
    $schema_state = { %$schema_state, depth => $schema_state->{depth}+1,
      data_path => $schema_state->{data_path}.'/'.$idx };

    # this is not exhaustive: if a keyword is hidden in an 'allOf', we will not find it
    SCHEMA_LOOP: {
      undef $schema, last SCHEMA_LOOP if not defined $schema or ref $schema ne 'HASH';

      if (exists $schema->{itemSchema}) {
        # keyword_path is already .../itemSchema
        $schema = $schema->{itemSchema};
      }
      elsif (defined(($schema->{prefixItems}//[])->[$idx])) {
        $schema_state->{keyword_path} = $schema_state->{keyword_path}.'/prefixItems/'.$idx;
        $schema = $schema->{prefixItems}[$idx];
      }
      elsif (exists $schema->{items}) {
        $schema_state->{keyword_path} = $schema_state->{keyword_path}.'/items';
        $schema = $schema->{items};
      }
      else {
        if (defined(my $ref = $schema->{'$ref'})) {
          $schema = $self->_resolve_ref('schema', $ref, $schema_state);
          redo SCHEMA_LOOP;
        }
        if (defined(my $ref = $schema->{'$dynamicRef'})) {
          $schema = $self->_resolve_dynamicRef('schema', $ref, $schema_state);
          redo SCHEMA_LOOP;
        }

        undef $schema;
      }
    }

    return ($schema_state, $schema);
  }

  if (ref $content_ref->$* eq 'HASH') {
    # v3.2.0 §4.14.5.1: "For application/x-www-form-urlencoded, the encoding keys MUST map to
    # parameter names, with the values produced according to the rules of the Encoding Object.
    # For multipart, the encoding keys MUST map to the name parameter of the `Content-Disposition:
    # form-data` header of each part, as is defined for multipart/form-data in RFC7578."
    foreach my $property (sort keys $content_ref->$*->%*) {
      my ($schema_state, $schema) = _adjust_state_for_object($self, $property, $schema_state, $schema);

      my $encoding_state = { %$encoding_state, depth => $encoding_state->{depth}+1,
        data_path => jsonp($encoding_state->{data_path}, $property),
        keyword_path => jsonp($encoding_state->{keyword_path}, 'encoding', $property),
      };
      my $encoding_obj = (($encoding_parent//{})->{encoding}//{})->{$property};

      # v3.2.0 §4.15.5 1: "Array properties MUST be handled by applying the given Encoding Object to
      # produce one encoded value per array item, each with the same name..."
      if ($encoding_state->{is_form}
          and ref((match_media_type($content_type, ['multipart/form-data'])
            ? $header_map : $content_ref->$*)->{$property}) eq 'ARRAY') {

        foreach my $idx (0 .. $content_ref->$*->{$property}->$#*) {
          my ($schema_state, $schema) = _adjust_state_for_array($self, $idx, $schema_state, $schema);

          my $encoding_state = { %$encoding_state, depth => $encoding_state->{depth}+1,
            data_path => $encoding_state->{data_path}.'/'.$idx,
            match_media_type($content_type, ['multipart/form-data'])
              ? (header_path => $encoding_state->{header_path}.'/'.$header_map->{$property}[$idx]) : ()
          };

          ()= $self->_decode_content_element(\ $content_ref->$*->{$property}[$idx],
            $headers ? $headers->[$header_map->{$property}[$idx]] : undef,
            $property, $schema_state, $schema, $encoding_state, $encoding_obj);
        }
      }
      else {
        # we are parsing object-based form data with a string value, or object-based data from some
        # other decoding
        # v3.2.0 §4.15.5 1: "... For all other value types for both top-level non-array properties
        # and for values, including array values, within a top-level array, the Encoding Object
        # MUST be applied to the entire value."
        my $encoding_state = { %$encoding_state,
          match_media_type($content_type, ['multipart/*'])
            ? (header_path => $encoding_state->{header_path}.'/'.$header_map->{$property}) : () };

        ()= $self->_decode_content_element(\ $content_ref->$*->{$property},
          $headers && $encoding_state->{is_form} ? $headers->[$header_map->{$property}] : undef,
          $property, $schema_state, $schema, $encoding_state, $encoding_obj);
      }
    } # end foreach property
  } # end HASH

  elsif (ref $content_ref->$* eq 'ARRAY') {
    foreach my $idx (0 .. $content_ref->$*->$#*) {
      my ($schema_state, $schema) = _adjust_state_for_array($self, $idx, $schema_state, $schema);
      my $encoding_state = { %$encoding_state, depth => $encoding_state->{depth}+1,
        data_path => $encoding_state->{data_path}.'/'.$idx,
        match_media_type($content_type, ['multipart/*']) ? (header_path => $encoding_state->{header_path}.'/'.$idx) : (),
      };
      my $encoding_obj;

      if ((($encoding_parent//{})->{prefixEncoding}//[])->[$idx]) {
        $encoding_state->{keyword_path} = $encoding_state->{keyword_path}.'/prefixEncoding/'.$idx;
        $encoding_obj = $encoding_parent->{prefixEncoding}[$idx];
      }
      elsif (($encoding_parent//{})->{itemEncoding}) {
        $encoding_state->{keyword_path} = $encoding_state->{keyword_path}.'/itemEncoding';
        $encoding_obj = $encoding_parent->{itemEncoding};
      }

      if (match_media_type($content_type, ['multipart/form-data'])) {
        # we are parsing array-based multipart/form-data parts, where the items are hashrefs with a
        # single property
        my $property = (keys($content_ref->$*->[$idx]->%*))[0];
        ($schema_state, $schema) = _adjust_state_for_object($self, $property, $schema_state, $schema);

        $encoding_state = { %$encoding_state,
          data_path => jsonp($encoding_state->{data_path}, $property),
          keyword_path => jsonp($encoding_state->{keyword_path}, 'encoding', $property),
        };

        $encoding_obj = (($encoding_obj//{})->{encoding}//{})->{$property};

        ()= $self->_decode_content_element(\ $content_ref->$*->[$idx]{$property},
          $headers->[$idx], $property, $schema_state, $schema, $encoding_state, $encoding_obj);
      }
      else {
        # we are parsing array-based multipart data (other than multipart/form-data), or data from
        # some other decoding
        ()= $self->_decode_content_element(\ $content_ref->$*->[$idx],
          $headers && match_media_type($content_type, ['multipart/*']) ? $headers->[$idx] : undef,
          $idx, $schema_state, $schema, $encoding_state, $encoding_obj);
      }
    } # end foreach array item
  } # end ARRAY

  else {
    my @types = $self->_type_in_schema($schema, { %$schema_state });
    coerce_primitive($content_ref, \@types);
  }
}

# decode one object property value, or one array item value, while iterating over the entire object
# or array, and continue to recurse on the decoded content
sub _decode_content_element ($self, $element_ref, $headers, $name, $schema_state, $schema, $encoding_state, $encoding_obj) {
  # validate all encoding headers
  if (($encoding_obj//{})->{headers} and defined $encoding_state->{header_path}) {
    my $h;
    foreach my $header_name (sort keys $encoding_obj->{headers}->%*) {
      # v3.2.0 §4.15.1.1: "Content-Type is described separately and SHALL be ignored in this section."
      next if fc $header_name eq fc 'Content-Type';

      my $header_obj = $encoding_obj->{headers}{$header_name};
      my $state = { %$encoding_state, data_path => $encoding_state->{header_path},
        keyword_path => jsonp($encoding_state->{keyword_path}, 'headers', $header_name) };
      while (defined(my $ref = $header_obj->{'$ref'})) {
        $header_obj = $self->_resolve_ref('header', $ref, $state);
      }

      if (not $h) {
        $h = Mojo::Headers->new;
        $h->add($_ => ref $headers->{$_} eq 'ARRAY' ? $headers->{$_}->@* : $headers->{$_})
          foreach keys(($headers//{})->%*);
      }

      if ($self->_validate_parameter({ %$state, depth => $state->{depth}+1 }, $header_obj,
          name => $header_name, headers => $h)) {
        my $path = jsonp($state->{data_path}, $header_name);
        $headers->{$header_name} = jsonp_get($state->{data}, $state->{data_path})->{$header_name}
          if any { m{^$path(?:/|\z)} } keys jsonp_elements($state->{data})->%*;
      }
    }
  }

  my ($element_decoded_ref, $content_type);

  # if this element is not a string, we assume it was already correctly decoded into the correct
  # type (e.g. as or from a nested json structure), and skip the decoding step
  goto RECURSE if not is_type('string', $element_ref->$*);

  my @content_types;  # we will try to decode with these type(s)

  # v3.2.0 §4.15.1.2: "[These fields] SHALL be ignored if the media type is not
  # application/x-www-form-urlencoded or multipart/form-data."
  if ($encoding_state->{is_form} and $encoding_obj
      and any { exists $encoding_obj->{$_} } qw(style explode allowReserved)) {
    my $style = $encoding_obj->{style} // 'form';

    # 3.2.0 §C: "When using style and similar keywords to produce a multipart/form-data body, the
    # query string names are placed in the name parameter of the Content-Disposition part header,
    # and the values are placed in the corresponding part body; the ?, =, and & characters are not
    # used, and URI percent encoding is not applied"
    $element_decoded_ref = $self->_deserialize_style(
      $encoding_state->{is_form} eq 'application/x-www-form-urlencoded'
        ? Mojo::Parameters->new($element_ref->$*) : $element_ref->$*,
      { %$encoding_state, schema_path => $schema_state->{keyword_path}, errors => my $errors = [] },
      in => ($encoding_state->{is_form} eq 'application/x-www-form-urlencoded' ? 'query' : 'form'),
      style => $style,
      explode => $encoding_obj->{explode} // ($style eq 'form' ? true : false),
      name => $name,
      schema => $schema // true,
    );

    if (@$errors) {
      push $encoding_state->{errors}->@*, @$errors;
      return;
    }

    # if false but no error, then no content was extracted
    $element_decoded_ref = '' if not $element_decoded_ref;
  }
  else {
    my $local_state;    # used for media-type decoding

    # prefer Content-Type over encoding/contentType
    if (defined(($headers//{})->{'Content-Type'})) {
      ()= E({ %$encoding_state, data_path => $encoding_state->{header_path}.'/Content-Type',
            keyword_path => $encoding_state->{keyword_path}.'/contentType',
            recommended_response => [ 415 ] },
          'incorrect Content-Type "%s"', $headers->{'Content-Type'})
        if defined(($encoding_obj//{})->{contentType})
          and not match_media_type($headers->{'Content-Type'},
            $encoding_state->{document}->encoding_contentTypes($encoding_obj->{contentType}));

      @content_types = $headers->{'Content-Type'};
      $local_state = $encoding_state;
    }
    elsif (defined(($encoding_obj//{})->{contentType})) {
      # no way to determine which media-type is the correct one; we will try them all
      @content_types = $encoding_state->{document}->encoding_contentTypes($encoding_obj->{contentType})->@*;
      $local_state = { %$encoding_state, keyword_path => $encoding_state->{keyword_path}.'/contentType' };
    }
    elsif (ref $schema eq 'HASH') {
      # v3.2.0 §4.14.1: "If no Encoding Object is provided for a property or item, the behavior is
      # determined by the default values documented for the Encoding Object."
      $local_state = { %$schema_state };  # ends in /schema iff at root
      my @types = $self->_type_in_schema($schema, { %$local_state });
      @content_types =
          @types == 6 || elem([qw(null boolean number)], \@types) ? 'application/octet-stream'
        : elem([qw(object array)], \@types) ? 'application/json'
        : exists(($schema//{})->{contentEncoding}) ? 'application/octet-stream' : 'text/plain';

        # v3.2.0 §4.15.4.2: "Using contentEncoding for a multipart field is equivalent to specifying
        # an Encoding Object with a headers field containing Content-Transfer-Encoding with a schema
        # that requires the value used in contentEncoding. If contentEncoding is used for a
        # multipart field that has an Encoding Object with a headers field containing
        # Content-Transfer-Encoding with a schema that disallows the value from contentEncoding, the
        # result is undefined for serialization and parsing."
    }
    else {
      # no schema, so leave property value alone (the default media-type for unspecified schemas is
      # application/octet-stream, which is an identity function)
      return;
    }

    my (@errors, @unsupported);
    foreach my $ct (@content_types) {
      try {
        $ct .= '; charset='.$encoding_state->{charset}
          if fc($ct) eq 'text/plain' and exists $encoding_state->{charset};

        $element_decoded_ref = decode_media_type($ct, $element_ref);

        if (defined $element_decoded_ref) {
          $content_type = $ct;
          last;
        }
        else {
          push @unsupported, $ct;
        }
      }
      catch ($e) {
        ()= E({ %$local_state, errors => \@errors },
          'could not decode content as %s: %s', $ct, $e =~ s/^(.*)\n/$1/r);
      }
    }

    push $local_state->{errors}->@*, @errors if not defined $content_type and @errors;

    # don't fail, and use the original data, if the schema would pass on any input
    abort($local_state, 'EXCEPTION: unsupported media type%s %s: add support with JSON::Schema::Modern::Utilities::add_media_type(...)',
        @unsupported > 1 ? 's' : '', join(', ', map '"'.$_.'"', @unsupported))
      if not defined $content_type and @unsupported
        and defined $schema and not (ref $schema eq 'HASH' ? !keys %$schema : $schema);

    return if @errors;
  }

  $element_ref->$* = $element_decoded_ref->$* if $element_decoded_ref;

  RECURSE:
  if (defined $schema or defined $encoding_obj
      or $headers and match_media_type($headers->{'Content-Type'}, ['multipart/*'])) {

    # do not apply _charset_ to nested strings
    delete $encoding_state->{charset};

    my @charset_indices = pairkeys
      pairgrep { $a =~ /^[0-9]+\z/ && ($b->{'Content-Disposition'}//'') eq 'form-data; name="_charset_"' }
      ($headers//{})->%*;

    ()= $self->_decode_content(
      $element_ref,   # this may be the original data, if nothing was decoded
      $headers && match_media_type($headers->{'Content-Type'}, ['multipart/*'])
       ? \[ map +(/^[0-9]+\z/ ? $headers->{$_} : ()), sort keys $headers->%* ]  # nested headers
       : undef,
      $schema_state, $schema, $encoding_state, $encoding_obj,
      $content_type // ($headers//{})->{'Content-Type'});

    # find all _charset_ headers from the original headers hash and splice them out
    foreach my $idx (sort { $b <=> $a } @charset_indices) {
      my $max_idx = max(grep /^[0-9]+\z/, keys $headers->%*);
      delete $headers->{$idx};  # remove header for _charset_ part
      foreach my $idx ($idx+1 .. $max_idx) {
        $headers->{$idx-1} = delete $headers->{$idx}; # renumber all subsequent part headers
      }
    }
  }
}

# wrap a result object around the errors
sub _result ($self, $state, $is_exception = 0, $is_response = 0) {
  croak 'no errors provided for exception' if $is_exception and not $state->{errors}->@*;
  return JSON::Schema::Modern::Result->new(
    output_format => $self->evaluator->output_format,
    formatted_annotations => 0,
    valid => !$state->{errors}->@*,
    $is_exception ? (exception => 1) : (), # -> recommended_response: [ 500, 'Internal Server Error' ]
    !$state->{errors}->@*
      ? (annotations => $state->{annotations}//[])
      : (errors => $state->{errors}),
    $is_response ? (recommended_response => undef) : (),  # responses don't have responses
    $state->%{data},
    $state->{defaults} ? $state->%{defaults} : (),
  );
}

sub _resolve_ref ($self, $entity_type, $ref, $state, $keyword = '$ref') {
  $state->{document}->__entity_type->($entity_type);
  my $uri = Mojo::URL->new($ref)->to_abs($state->{initial_schema_uri});

  my $schema_info = $self->evaluator->_fetch_from_uri($uri);
  abort({ %$state, keyword => $keyword }, 'EXCEPTION: unable to find resource "%s"', $uri)
    if not $schema_info;

  abort({ %$state, keyword => $keyword }, 'EXCEPTION: maximum evaluation depth exceeded')
    if $state->{depth}++ > $self->evaluator->max_depth;

  abort({ %$state, keyword => $keyword }, 'EXCEPTION: bad %s to %s: not a "%s"', $keyword, $schema_info->{canonical_uri}, $entity_type)
    if $schema_info->{document}->get_entity_at_location($schema_info->{document_path}) ne $entity_type;

  my $scope_uri = $schema_info->{canonical_uri}->clone->fragment(undef);
  push $state->{dynamic_scope}->@*, $scope_uri if $state->{dynamic_scope}->[-1] ne $scope_uri;

  $state->@{qw(document specification_version vocabularies)} = $schema_info->@{qw(document specification_version vocabularies)};
  $state->{initial_schema_uri} = $schema_info->{canonical_uri};
  $state->{traversed_keyword_path} = $state->{traversed_keyword_path}.$state->{keyword_path}.'/'.$keyword;
  $state->{keyword_path} = '';

  return $schema_info->{schema};
}

# as _resolve_ref, but uses dynamic scope resolution, and only handles schema entities
sub _resolve_dynamicRef ($self, $ref, $state) {
  JSON::Schema::Modern::Vocabulary::Core->VERSION('0.630');
  my $uri = JSON::Schema::Modern::Vocabulary::Core->__resolve_dynamicRef($ref, $state);
  return $self->_resolve_ref('schema', $uri, $state, '$dynamicRef');
}

# determines the type(s) expected in a schema: array, object, null, boolean, string, number
# (integers will be treated as numbers as they are not a distinct core type)
# cache lookup (which may fail for a non-existent schema) can be bypassed by passing boolean true
sub _type_in_schema ($self, $schema, $state) {
  return $schema ? (qw(array object boolean string number), $state->{vocabularies}[0] =~ /::OpenAPI_3_0\z/ ? () : 'null') : ('string')
    if ref $schema ne 'HASH';

  my $schema_info = $self->evaluator->_fetch_from_uri(my $uri = canonical_uri($state));
  abort($state, 'EXCEPTION: unable to find resource "%s"', $uri) if not $schema_info;

  if (my $types = ($schema_info->{document}{_type_in_schema}//={})->{$schema_info->{document_path}}) {
    return @$types;
  }

  # as in __eval_keyword_id...
  my $id_keyword = $state->{specification_version} eq 'draft4' ? 'id' : '$id';
  if (exists $schema->{$id_keyword} and $schema->{$id_keyword} !~ /^#/) {
    # these will all be correct when we are at the schema root, or if we are here via a $ref,
    # but not if we are organically passing through this subschema and pass an '$id'.
    $state->{initial_schema_uri} = $schema_info->{canonical_uri};
    $state->{traversed_keyword_path} = $state->{traversed_keyword_path}.$state->{keyword_path};
    $state->{keyword_path} = '';
    $state->@{qw(specification_version vocabularies)} = $schema_info->@{qw(specification_version vocabularies)};
    push $state->{dynamic_scope}->@*, $state->{initial_schema_uri}
      if $state->{dynamic_scope}->[-1] ne $schema_info->{canonical_uri};
  }
  elsif (exists $schema->{'$schema'}) {
    $state->@{qw(specification_version vocabularies)} = $self->evaluator->_get_metaschema_vocabulary_classes($schema->{'$schema'})->@*;
  }

  my @types;

  if (defined(my $ref = $schema->{'$ref'})) {
    {
      my $schema = $self->_resolve_ref('schema', $ref, my $state = { %$state });
      push @types, [ $self->_type_in_schema($schema, $state) ];
    }

    # no other keywords are valid adjacent to '$ref' in drafts 4-7
    return $types[0]->@* if $state->{specification_version} =~ /^draft[467]\z/;
  }

  if (defined(my $ref = $schema->{'$dynamicRef'}) and $state->{specification_version} !~ /^draft(?:[467]|2019-09)\z/) {
    my $schema = $self->_resolve_dynamicRef($ref, my $state = { %$state });
    push @types, [ $self->_type_in_schema($schema, $state) ];
  }

  # v3.2.0 §4.24.4.2: "When inspecting schemas, given a starting point schema, implementations MUST
  # examine that schema and all schemas that can be reached from it by following only $ref and allOf
  # keywords... When searching schemas for type, if the type keyword’s value is a list of types and
  # the serialized value can be successfully parsed as more than one of the types in the list, and
  # no other findable type keyword disambiguates the actual required type, the behavior is
  # implementation-defined."
  # "Schema Objects that do not contain type MUST be considered to allow all types.."

  if (exists $schema->{type}) {
    push @types, [ ref $schema->{type} eq 'ARRAY' ? ($schema->{type}->@*) : ($schema->{type}),
      $state->{vocabularies}[0] =~ /::OpenAPI_3_0\z/ && $schema->{nullable} ? 'null' : () ]
  }
  else {
    push @types, [ qw(array object boolean string number),
      $state->{vocabularies}[0] =~ /::OpenAPI_3_0\z/ ? () : 'null' ];
  }

  push @types, [ get_type($schema->{const}) ] if exists $schema->{const};

  push @types, [ map get_type($_), $schema->{enum}->@* ] if exists $schema->{enum};

  push @types, map [ $self->_type_in_schema($schema->{allOf}[$_],
      { %$state, keyword_path => $state->{keyword_path}.'/allOf/'.$_ }) ], 0..$schema->{allOf}->$#*
    if exists $schema->{allOf};

  push @types, [ map $self->_type_in_schema($schema->{anyOf}[$_],
      { %$state, keyword_path => $state->{keyword_path}.'/anyOf/'.$_ }), 0..$schema->{anyOf}->$#* ]
    if exists $schema->{anyOf};

  push @types, [ map $self->_type_in_schema($schema->{oneOf}[$_],
      { %$state, keyword_path => $state->{keyword_path}.'/oneOf/'.$_ }), 0..$schema->{oneOf}->$#* ]
    if exists $schema->{oneOf};

  if (exists $schema->{not}) {
    my %not_types; @not_types{qw(array object boolean string number null)} = ()x6;

    delete $not_types{$_} foreach $self->_type_in_schema($schema->{not},
      { %$state, keyword_path => $state->{keyword_path}.'/not' });

    push @types, [ keys %not_types ];
  }

  my @final_types = intersect_types(@types);
  $schema_info->{document}{_type_in_schema}{$schema_info->{document_path}} = \@final_types;

  return @final_types;
}

# given an object, use the subschema for each value to determine the correct type for that value
sub _coerce_object_elements ($self, $data, $schema, $state) {
  return if ref $data ne 'HASH';
  return if ref $schema ne 'HASH';
  return if not keys %$data;

  $state->{_level} //= 0;
  my @object_coercions;

  if (defined(my $ref = $schema->{'$ref'})) {
    {
      my $schema = $self->_resolve_ref('schema', $ref, my $state = { %$state });
      push @object_coercions, $self->_coerce_object_elements($data, $schema, { %$state, _level => $state->{_level}+1 });
    }

    # no other keywords are valid adjacent to '$ref' in drafts 4-7
    return $object_coercions[0] if $state->{specification_version} =~ /^draft[467]\z/;
  }

  if (defined(my $ref = $schema->{'$dynamicRef'}) and $state->{specification_version} !~ /^draft(?:[467]|2019-09)\z/) {
    my $schema = $self->_resolve_dynamicRef($ref, my $state = { %$state });
    push @object_coercions, $self->_coerce_object_elements($data, $schema, { %$state, _level => $state->{_level}+1 });
  }

  if (exists $schema->{allOf}) {
    foreach my $idx (0..$schema->{allOf}->$#*) {
      push @object_coercions, $self->_coerce_object_elements($data, $schema->{allOf}[$idx],
        { %$state, _level => $state->{_level}+1, keyword_path => $state->{keyword_path}.'/allOf/'.$idx });
    }
  }

  # we do not support anyOf, oneOf etc here to combine the sets of property constraints, as the work
  # involved in resolving ambiguities for each subschema as its own dataset is too great.

  my $property_coercions = {};
  foreach my $property (sort keys $data->%*) {
    next if ref $data->{$property};
    my @types;
    my $state = { %$state, data_path => jsonp($state->{data_path}, $property) };

    push @types, [ $self->_type_in_schema($schema->{properties}{$property},
        { %$state, keyword_path => jsonp($state->{keyword_path}, 'properties', $property) }) ]
      if exists(($schema->{properties}//{})->{$property});

    push @types, [ $self->_type_in_schema($schema->{patternProperties},
        { %$state, keyword_path => $state->{keyword_path}.'/patternProperties' }) ]
      if exists $schema->{patternProperties} and $property =~ m/$schema->{patternProperties}/;

    push @types, [ $self->_type_in_schema($schema->{additionalProperties},
        { %$state, keyword_path => $state->{keyword_path}.'/additionalProperties' }) ]
      if exists $schema->{additionalProperties} and @types == 0;

    if (@types) {
      $property_coercions->{$property} = [ intersect_types(@types) ];
    }
  }

  push @object_coercions, $property_coercions;

  # combine hashes together by performing an intersection of types for each individual property
  # consider unevaluatedProperties now for each property that doesn't have representation already.
  my %final_object_coercions;
  foreach my $property (sort keys $data->%*) {
    next if ref $data->{$property};
    if (my @property_coercions = map $_->{$property} // (), @object_coercions) {
      $final_object_coercions{$property} = [ intersect_types(map $_->{$property} // (), @object_coercions) ];
    }
    elsif (exists $schema->{unevaluatedProperties}) {
      $final_object_coercions{$property} = [ $self->_type_in_schema($schema->{unevaluatedProperties},
        { %$state, keyword_path => $state->{keyword_path}.'/unevaluatedProperties' }) ];
    }
  }

  return \%final_object_coercions if delete $state->{_level}; # unwind the recursion by one level

  # we are at the top of the recursion stack.
  foreach my $property (keys %final_object_coercions) {
    # incoercible elements will be left as-is
    coerce_primitive(\$data->{$property}, $final_object_coercions{$property});
  }
}

# given an array, use the subschema for each item to determine the correct type for that value
sub _coerce_array_elements ($self, $data, $schema, $state) {
  return if ref $data ne 'ARRAY';
  return if ref $schema ne 'HASH';
  return if not @$data;

  $state->{_level} //= 0;
  my @array_coercions;

  if (defined(my $ref = $schema->{'$ref'})) {
    {
      my $schema = $self->_resolve_ref('schema', $ref, my $state = { %$state });
      push @array_coercions, $self->_coerce_array_elements($data, $schema, { %$state, _level => $state->{_level}+1 });
    }

    # no other keywords are valid adjacent to '$ref' in drafts 4-7
    return $array_coercions[0] if $state->{specification_version} =~ /^draft[467]\z/;
  }

  if (defined(my $ref = $schema->{'$dynamicRef'}) and $state->{specification_version} !~ /^draft(?:[467]|2019-09)\z/) {
    my $schema = $self->_resolve_dynamicRef($ref, my $state = { %$state });
    push @array_coercions, $self->_coerce_array_elements($data, $schema, { %$state, _level => $state->{_level}+1 });
  }

  if (exists $schema->{allOf}) {
    foreach my $idx (0..$schema->{allOf}->$#*) {
      push @array_coercions, $self->_coerce_array_elements($data, $schema->{allOf}[$idx],
        { %$state, _level => $state->{_level}+1, keyword_path => $state->{keyword_path}.'/allOf/'.$idx });
    }
  }

  # we do not support anyOf, oneOf etc here to combine the sets of property constraints, as the work
  # involved in resolving ambiguities for each subschema as its own dataset is too great.

  my $item_coercions = [];
  foreach my $idx (0..$data->$#*) {
    next if ref $data->[$idx];
    my @types;
    my $state = { %$state, data_path => $state->{data_path}.'/'.$idx };

    my ($array_items, $schema_items) = $state->{specification_version} !~ /^draft(?:[467]|2019-09)\z/
      ? qw(prefixItems items)
      : qw(items additionalItems);

    push @types, [ $self->_type_in_schema($schema->{$array_items}[$idx],
        { %$state, keyword_path => $state->{keyword_path}.'/'.$array_items.'/'.$idx }) ]
      if exists $schema->{$array_items} and $idx <= $schema->{$array_items}->$#*;

    push @types, [ $self->_type_in_schema($schema->{$schema_items},
        { %$state, keyword_path => $state->{keyword_path}.'/'.$schema_items }) ]
      if exists $schema->{$schema_items} and @types == 0;

    if (@types) {
      $item_coercions->[$idx] = [ intersect_types(@types) ];
    }
  }

  push @array_coercions, $item_coercions;

  # combine arrayrefs together by performing an intersection of types for each individual item
  # consider unevaluatedItems now for each property that doesn't have representation already.
  my @final_array_coercions;
  foreach my $idx (0..$data->$#*) {
    next if ref $data->[$idx];
    if (my @item_coercions = map $_->[$idx] // (), @array_coercions) {
      $final_array_coercions[$idx] = [ intersect_types(map $_->[$idx] // (), @array_coercions) ];
    }
    elsif (exists $schema->{unevaluatedItems}) {
      $final_array_coercions[$idx] = [ $self->_type_in_schema($schema->{unevaluatedItems},
        { %$state, keyword_path => $state->{keyword_path}.'/unevaluatedItems' }) ];
    }
  }

  return \@final_array_coercions if delete $state->{_level}; # unwind the recursion by one level

  # we are at the top of the recursion stack.
  foreach my $idx (0..$data->$#*) {
    # incoercible elements will be left as-is
    coerce_primitive(\$data->[$idx], $final_array_coercions[$idx])
      if defined $final_array_coercions[$idx];
  }
}

# evaluates data against the subschema at the current state location
sub _evaluate_subschema ($self, $dataref, $schema, $state) {
  # boolean schema
  if (ref $schema ne 'HASH') {
    return 1 if $schema;

    my @location = unjsonp($state->{data_path});
    my $location =
        $location[-1] eq 'content' ? join(' ', @location[-3..-2])             # request|response body
      : $location[-1] =~ /^[0-9]+\z/ ? 'item'                                 # body item
      : $location[-2] eq 'query' ? 'query parameter'                          # query
      : $location[-2] eq 'path' ? 'path parameter'                            # path
      : $location[-2] eq 'header' ? join(' ', @location[-3..-2])              # header
      : $location[-3] eq 'header' && $location[-2] eq 'Cookie' ? 'cookie parameter' # cookie
      : $location[-1] eq 'query' ? 'query parameter'                          # querystring
      : die 'unknown location';
    return E($state, '%s not permitted', $location);
  }

  return 1 if !keys(%$schema);  # schema is {}

  # this is not necessarily the canonical uri of the location, but it is still a valid location
  my $uri = $state->{initial_schema_uri}->clone;
  $uri->fragment(($uri->fragment//'').$state->{keyword_path});

  my $result = $self->evaluator->evaluate(
    $dataref->$*,
    # reference by uri ensures all schema information is available to the evaluator, e.g. dialect
    $uri,
    {
      data_path => $state->{data_path},
      traversed_keyword_path => $state->{traversed_keyword_path}.$state->{keyword_path},
      $state->{stringy_numbers} ? (stringy_numbers => 1) : (),
      $state->{with_defaults} ? (with_defaults => 1) : (),
    },
  );

  push $state->{errors}->@*, $result->errors;
  push $state->{annotations}->@*, $result->annotations;

  jsonp_set($state->{data}, $state->{data_path}, jsonp_get($result->data, $state->{data_path}));

  $state->{defaults}->%* = (
    $state->{defaults}->%*, $result->defaults->%*
  ) if $state->{defaults} and $result->defaults;

  return $result->valid;
}

# callback hook for Sereal::Encoder
sub FREEZE ($self, $serializer) { +{ %$self } }

# callback hook for Sereal::Decoder
sub THAW ($class, $serializer, $data) {
  my $self = bless($data, $class);

  $self->{openapi_documents} = [ delete $self->{openapi_document} ]
    if exists $self->{openapi_document};

  foreach my $attr (qw(evaluator openapi_documents)) {
    croak "serialization missing attribute '$attr': perhaps your serialized data was produced for an older version of $class?"
      if not exists $self->{$attr};
  }

  my @versions = uniq map $_->oas_version,
    grep $_->isa('JSON::Schema::Modern::Document::OpenAPI'),
    map $_->{document},
    $self->evaluator->_canonical_resources;

  delete $self->evaluator->@{ grep /^__openapi_/, keys $self->evaluator->%* };
  add_formats($self->evaluator, $_) foreach @versions;

  return $self;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

OpenAPI::Modern - Validate HTTP requests and responses against an OpenAPI v3.0, v3.1 or v3.2 document

=head1 VERSION

version 0.158

I use a linearly-increasing version numbering scheme. No meaning should be
presumed or inferred from the version being less than 1.0.

=head1 SYNOPSIS

  my $openapi = OpenAPI::Modern->new(
    openapi_uri => 'https://prod.example.com',  # adjust for each deployment environment
    openapi_schema => YAML::PP->new(boolean => 'JSON::PP')->load_string(<<'YAML'));
  $self: /api         # canonical_uri will become https://prod.example.com/api
  openapi: 3.2.1
  info:
    title: Test API
    version: 1.2.3
  paths:
    /foo/{foo_id}:
      servers:
        - url: https://{host}.example.com
          variables:
            host:
              default: prod
              enum: [dev, stg, prod]
      parameters:
      - name: foo_id
        in: path
        required: true
        schema:
          pattern: ^[a-z]+$
      - name: bar_id
        in: path
        required: true
        schema:
          pattern: ^\d+$
      post:
        operationId: my_foo_request
        parameters:
        - name: My-Request-Header
          in: header
          required: true
          schema:
            pattern: ^[0-9]+$
        requestBody:
          required: true
          content:
            application/json:
              schema:
                type: object
                properties:
                  hello:
                    type: string
                    pattern: ^[0-9]+$
        responses:
          200:
            description: success
            headers:
              My-Response-Header:
                required: true
                schema:
                  pattern: ^[0-9]+$
            content:
              application/json:
                schema:
                  type: object
                  required: [ status ]
                  properties:
                    status:
                      const: ok
  YAML

  say 'request:';
  my $request = Mojo::Message::Request->new;
  $request->url->parse("https://dev.example.com/foo/bar");
  $request->headers('My-Request-Header' => '123');
  $request->headers('Content-Type' => 'application/json');
  $request->body('{"hello": 123}');
  my $results = $openapi->validate_request($request);
  say $results;
  say ''; # newline
  say JSON::MaybeXS->new(convert_blessed => 1, canonical => 1, pretty => 1, indent_length => 2)->encode($results);

  say 'response:';
  my $response = Mojo::Message::Response->new(code => 200, message => 'OK');
  $response->headers->content_type('application/json');
  $response->headers->header('My-Response-Header', '123');
  $response->body('{"status": "ok"}');
  $results = $openapi->validate_response($response, { request => $request });
  say $results;
  say ''; # newline
  say JSON::MaybeXS->new(convert_blessed => 1, canonical => 1, pretty => 1, indent_length => 2)->encode($results);

prints:

  request:
  '/request/body/content/hello': got integer, not string
  '/request/body/content': not all properties are valid

  {
    "errors" : [
      {
        "absoluteKeywordLocation" : "https://production.example.com/api#/paths/~1foo~1%7Bfoo_id%7D~1bar~1%7Bbar_id%7D/post/requestBody/content/application~1json/schema/properties/hello/type",
        "error" : "got integer, not string",
        "instanceLocation" : "/request/body/content/hello",
        "keywordLocation" : "/paths/~1foo~1{foo_id}~1bar~1%7Bbar_id%7D/post/requestBody/content/application~1json/schema/properties/hello/type"
      },
      {
        "absoluteKeywordLocation" : "https://production.example.com/api#/paths/~1foo~1%7Bfoo_id%7D~1bar~1%7Bbar_id%7D/post/requestBody/content/application~1json/schema/properties",
        "error" : "not all properties are valid",
        "instanceLocation" : "/request/body/content",
        "keywordLocation" : "/paths/~1foo~1{foo_id}~1bar~1%7Bbar_id%7D/post/requestBody/content/application~1json/schema/properties"
      }
    ],
    "valid" : false
  }

  response:
  valid

  {
    "valid" : true
  }

=head1 DESCRIPTION

This module provides various tools for working with an
L<OpenAPI Specification v3.0, v3.1 or v3.2 document|https://spec.openapis.org/oas/latest#openapi-document> within
your application. The JSON Schema evaluator is fully specification-compliant; the OpenAPI evaluator
aims to be but some uncommonly-used features are not yet available.

=for Pod::Coverage BUILDARGS FREEZE THAW

=for stopwords schema jsonSchemaDialect metaschema subschema perlish operationId openapi Mojolicious
querystring unencoded

=head1 CONSTRUCTOR ARGUMENTS

If construction of the object is not successful, for example the document has a syntax error, the
call to C<new()> will throw an exception, which will likely be a L<JSON::Schema::Modern::Result>
object containing details.

Unless otherwise noted, these are also available as read-only accessors.

Any additional constructor arguments that are not listed here will be passed along to the evaluator
constructor: see L<JSON::Schema::Modern/CONSTRUCTOR ARGUMENTS>.

=head2 documents

An arrayref of one or more documents (may be L<JSON::Schema::Modern::Document::OpenAPI> or
L<JSON::Schema::Modern::Document> objects, or raw hashrefs representing these documents).
The first document must always be an
L<JSON::Schema::Modern::Document::OpenAPI> object (or a hashref of an OpenAPI document)
and is used as the source of all APIs; the
remaining documents are only used as C<$ref> targets (e.g. to definitions under C</components/...>
for OpenAPI documents, or under C</$defs/...> for JSON Schema documents).

Not available as an accessor; use L</openapi_documents> or L</entry_document> instead.

=head2 evaluator

The L<JSON::Schema::Modern> object to use for all URI resolution and JSON Schema evaluation.
Optional (a default is constructed when omitted).

This must be prepared in advance if custom metaschemas are to be used, as the evaluator is what
holds the information about all available schemas (which are used by keywords such as
C<jsonSchemaDialect> and C<$ref>. See L<JSON::Schema::Modern/add_schema>).

=head2 debug

Boolean; defaults to false (can also be set via C<$DEBUG>).

When set, useful diagnostic information is stored in the C<$options> hash used in public methods
described below.

=head2 with_defaults

When set, missing values from parameter and body schemas that have a corresponding C<default>
keyword will be returned in the L<JSON::Schema::Modern::Result> object under the C<defaults>
property, and are also populated into C<data>. See example in L</validate_request>.

=head2 openapi_uri

Optional.

The URI that identifies the OpenAPI document; as an accessor, is an alias to
C<< ->entry_document->canonical_uri >> (but this will not necessarily be the value passed in to the
constructor, see below).
Ignored if L</documents> is provided.

The value of C<$self> in the document (if present) is resolved against this value and then this
value is reassigned to the result (therefore, if C<$self> is an absolute URI (with host and scheme),
then no parts of the original URI are used).
It is strongly recommended that this resulting URI is absolute.

The resulting URI will be used at runtime to resolve relative URIs used in the OpenAPI document,
such as for C<jsonSchemaDialect> and C<$ref> locations, as well as used for locations in
L<JSON::Schema::Modern::Result> objects (see below).

The originally-provided value is still available as
L<JSON::Schema::Modern::Document::OpenAPI/original_uri> and
L<JSON::Schema::Modern::Document::OpenAPI/retrieval_uri>.
It is used for resolving relative URIs and URI templates used with C<servers url> values for runtime
request URI matching.

The use of this as an accessor is B<deprecated>; use the accessors on the relevant document directly
(see L</entry_document> and L</documents>).

=head2 openapi_schema

The data structure describing the OpenAPI document (as specified at
L<https://spec.openapis.org/oas/latest>; as an accessor, is an alias to
C<< ->entry_document->schema >>.
Ignored if L</documents> is provided, otherwise required.

The use of this as an accessor is B<deprecated>; instead use C<< $openapi->entry_document->schema >>
(See L<JSON::Schema::Modern::Document::OpenAPI/schema>).

=head2 openapi_document

The L<JSON::Schema::Modern::Document::OpenAPI> document that holds the OpenAPI information to be
used for validation. If it is not provided to the constructor, then
L</openapi_schema> B<MUST> be provided, and L</evaluator> will also be used if provided.

B<Deprecated>: instead use L</documents> as a constructor argument, and L</openapi_documents> or
L</entry_document> as an accessor.

=head1 METHODS

=head2 openapi_documents

The list of OpenAPI documents that was provided to the constructor in L</documents>.
See also L</documents> for the list of all documents, including JSON Schemas.

=head2 entry_document

The OpenAPI document used to search for APIs (under C</paths>); this is the first item in the
L</openapi_documents> and L</documents> lists.

=head2 validate_request

  $result = $openapi->validate_request(
    $request,
    # optional second argument can contain any combination of these keys+values:
    my $options = {
      path_template => '/foo/{foo_id}/bar/{bar_id}',
      operation_id => 'my_foo_request',
      path_captures => { foo_id => 'abc', bar_id => 2 },
      method => 'POST',
    },
  );

Validates an L<HTTP::Request>, L<Plack::Request>, L<Catalyst::Request>,
L<Dancer2::Core::Request> or L<Mojo::Message::Request>
object against the corresponding OpenAPI document, returning a
L<JSON::Schema::Modern::Result> object that will also include all the data that was deserialized
from the request object (see example below for structure).

Absolute URIs in the result object are constructed by resolving the openapi document path against
the L</openapi_uri> (which is derived from the document's C<$self> keyword as well as the URI
provided to the document constructor).

The second argument is an optional hashref that contains extra information about the request,
corresponding to the values expected by L</find_path_item> below. The method populates the hashref
with some information about the request:
save it and pass it to a later L</validate_response> call (that corresponds to a response for this request)
to improve performance.

All data deserialized from the request will be recorded in the returned
L<JSON::Schema::Modern::Result> object (some parts may be missing if there were errors);
see L<JSON::Schema::Modern::Result/data>.

They will appear in a nested hashref with this structure (which uses the same layout as the
C<instanceLocation>s in errors in the Result object):

  {
    request => {
      uri => {
        server => {
          <server variable name> => <value from part of the URI scheme, host or path>,
          ...,
        },
        path => {
          <path parameter name> => <deserialized data from part of the URI path>,
          ...,
        },
        query => {
          <query parameter name> => <deserialized data from part of the URI querystring>,
          ...,
          OR
          <deserialized data from the entire URI querystring>,
        },
      },
      header => {
        <header name> => <deserialized data from request header(s)>,
        ...,
        Cookie => {
          <cookie parameter name> => <deserialized data from (a portion of) the Cookie request header>,
          ...,
        },
      },
      body => {
        header => [
          <for multipart media-types, an arrayref of headers, one element per part, possibly nested,
          in the same order as the body parts from the original message>
        ],
        content => <deserialized data from the request body; can be any type>,
      },
    },
  }

Missing parameters or message body will not appear in this structure;
you may wish to treat their value as C<undef>.

=head2 validate_response

  $result = $openapi->validate_response(
    $response,
    {
      request => $request,
    },
  );

Validates an L<HTTP::Response>, L<Plack::Response>, L<Catalyst::Response>,
L<Dancer2::Core::Response> or L<Mojo::Message::Response>
object against the corresponding OpenAPI document, returning a
L<JSON::Schema::Modern::Result> object.

Absolute URIs in the result object are constructed by resolving the openapi document path against
the L</openapi_uri> (which is derived from the document's C<$self> keyword as well as the URI
provided to the document constructor).

The second argument is an optional hashref that contains extra information about the request
corresponding to the response, as in L</validate_request> and L</find_path_item>.

C<request> in the hashref represents the original request object that
corresponds to this response, which can be used to find the appropriate section of the document if
other values (such as C<operationId>) are not known.

These options are supported in addition to those supported by L</find_path_item>:

=over 4

=item *

C<response>: the L<Mojo::Message::Response> object that was provided or converted from the provided response

=back

All data deserialized from the request will be recorded in the returned
L<JSON::Schema::Modern::Result> object (some parts may be missing if there were errors);
see L<JSON::Schema::Modern::Result/data>.

They will appear in a nested hashref with this structure (which uses the same layout as the
C<instanceLocation>s in errors in the Result object):

  {
    response => {
      header => {
        <header name> => <deserialized data from response header(s)>,
        ...,
      },
      body => {
        header => [
          <for multipart media-types, an arrayref of message part headers, one element per part,
          possibly nested, in the same order as the body parts from the original message>
        ],
        content => <deserialized data from the response body; can be any type>,
      },
    },
  }

Missing parameters or message body will not appear in this structure;
you may wish to treat their value as C<undef>.

=head2 find_path_item

=for Pod::Coverage find_path

  $result = $self->find_path_item($options);

Finds the appropriate L<path-item|https://spec.openapis.org/oas/latest#path-item-object> entry
in the OpenAPI document corresponding to a request. Called
internally by both L</validate_request> and L</validate_response>.

The single argument is a hashref that contains information about the request. Various combinations
of values can be provided; possible values are:

=over 4

=item *

C<request>: the object representing the HTTP request. Supported types are: L<HTTP::Request>, L<Plack::Request>, L<Catalyst::Request>, L<Dancer2::Core::Request>, L<Mojo::Message::Request>. Converted to a L<Mojo::Message::Request> (the value in this hashref will be overwritten).

=item *

C<uri>: the URI of the HTTP request. Converted from any string-compatible type to a L<Mojo::URL>.

=item *

C<method>: the HTTP method used by the request (case-sensitive)

=item *

C<path_template>: a string representing the (possibly partial) path portion of the request URI, with placeholders in braces (e.g. C</pets/{petId}>); see L<https://spec.openapis.org/oas/latest#paths-object>.

=item *

C<operation_id>: a string corresponding to the L<operationId|https://learn.openapis.org/specification/paths.html#the-endpoints-list> at a particular path-template and HTTP location under C</paths>. In the case of ambiguous matches (such as the possibility of more than one C<path_template> matching the request URI), providing this value will serve to unambiguously state which path-item and operation are intended, and is also more efficient as not all path-item entries need to be searched to find a match.

=item *

C<path_captures>: a hashref mapping placeholders in the path template to their literal values in the request URI (not percent-decoded; not recommended to be provided for use in path matching due to inconsistencies with url-escaping, and this capability may be removed in the future)

=back

All values are optional, and will be derived from each other as needed (albeit less
efficiently than if they were provided). All provided values MUST be consistent with each other and
the request or the return value from this method is false and appropriate errors will be included
in the C<$options> hash.

When successful, the options hash will be populated (or updated) with all the above values,
and the return value is true.
When not successful, the options hash will be populated with key C<errors>, an arrayref containing
a L<JSON::Schema::Modern::Error> object, and the return value is false (as well as any other values
that were able to be determined from the originally-provided values).

In addition, these values are also populated in the options hash (when available):

=for stopwords punycode

=over 4

=item *

C<uri_captures>: a hashref mapping placeholders in the entire uri template (server url plus path template) to their actual values in the request URI; for values coming from the host, these will be puny-decoded; for values coming from the path via a server url these will be url-unescaped, but path values coming from the path template are B<NOT> url-unescaped.

=item *

C<operation_uri>: a URI indicating the document location of the operation object for the request, after following any references (usually something under C</paths/>, but may be in another document). Use C<< $openapi->evaluator->get($uri) >> to fetch this content (see L<JSON::Schema::Modern/get>). Note that (as long as the operation is in the entry document) this is the same as:

    $openapi->entry_document->get(Mojo::URL->new($openapi->entry_document->canonical_uri)
      ->fragment($path_to_operation));

(See the L<documentation for an operation|https://learn.openapis.org/specification/paths.html#the-endpoints-list>
or in
L<§4.10 of the specification|https://spec.openapis.org/oas/latest#operation-object>.)

=item *

C<debug>: when C<$OpenAPI::Modern::DEBUG> or L</debug> is set on the OpenAPI::Modern object, additional diagnostic information is stored here in separate keys:

=over 4



=back

=item *

C<uri_patterns>: an arrayref of patterns that were attempted to be matched against the URI, in order of application

=back

You can find the associated operation object in the OpenAPI document by using either C<operation_uri>,
or C<< $openapi->entry_document->operationId_path($operation_id) >>
(see L<JSON::Schema::Modern::Document::OpenAPI/operationId_path>) (note that the latter will
be changed in a subsequent release, in order to support operations existing in other documents).

=head2 recursive_get

Given a uri or uri-reference (resolved against the main OpenAPI document's C<canonical_uri>),
get the definition at that location, following any C<$ref>s along the
way. Include the expected definition type
(one of C<schema>, C<response>, C<parameter>, C<example>, C<request-body>, C<header>,
C<security-scheme>, C<link>, C<callbacks>, C<path-item>, or C<media-type>)
for validation of the entire reference chain.

Returns the data in scalar context, or a tuple of the data and the canonical URI of the
referenced location in list context.

If the provided location is relative, the main OpenAPI document is used for the base URI.
If you have a local json pointer you want to resolve, you can turn it into a uri-reference by
prepending C<#> and url-encoding it, e.g. C<< Mojo::URL->new->fragment($jsonp) >>.

  my $param = $openapi->recursive_get('#/components/parameters/Content-Encoding', 'parameter');
  my $operation_schema = $openapi->recursive_get(Mojo::URL->new('https://example.com/api.json')
    ->fragment(jsonp(qw(/paths /foo/{foo_id} get requestBody content application/json schema)));

=head2 document_get

  $parameter_data = $openapi->document_get('/paths/~1foo~1{foo_id}~1bar~1{bar_id}/post/parameters/0');
  # or:
  $parameter_data = $openapi->document_get(jsonp(qw(/paths/ foo/{foo_id} bar/{bar_id} post parameters 0)));

Fetches the portion of the main OpenAPI document located at the provided JSON pointer.
Proxies to L<JSON::Schema::Modern::Document::OpenAPI/get>.
This is not recursive (does not follow C<$ref> chains) -- for that, use
C<< $openapi->recursive_get(Mojo::URL->new->fragment($json_pointer)) >>, see
L</recursive_get>.

B<Deprecated>: use C<< $openapi->entry_document->get(...) >> or C<< $document->get(...) >> instead.

=head1 CACHING

=for stopwords preforking

Very large OpenAPI documents may take a noticeable time to be
loaded and parsed. You can reduce the impact to your preforking application by loading all necessary
documents at startup, and impact can be further reduced by saving objects to cache and then
reloading them (perhaps by using a timestamp or checksum to determine if a fresh reload is needed).

  sub get_openapi (...) {
    my $serialized_file = Mojo::File->new($serialized_filename);
    my $openapi_file = Mojo::File->new($openapi_filename);
    my $openapi;
    if ($serialized_file->stat->mtime < $openapi_file->stat->mtime)) {
      $openapi = OpenAPI::Modern->new(
        openapi_uri => '/api',
        openapi_schema => decode_json($openapi_file->slurp_raw), # your openapi document
      );
      $openapi->evaluator->add_schema(decode_json(...));  # any other needed schemas
      my $frozen = Sereal::Encoder->new({ freeze_callbacks => 1 })->encode($openapi);
      $serialized_file->spew($frozen);
    }
    else {
      my $frozen = $serialized_file->slurp;
      $openapi = Sereal::Decoder->new->decode($frozen);
    }

    # add custom format validations and encodings here
    $openapi->evaluator->add_format_validation(...);

    return $openapi;
  }

See also L<JSON::Schema::Modern/CACHING>.

=head1 BUNDLED SCHEMA DOCUMENTS

This distribution comes bundled with all the metaschema documents you need to build your
application, or build custom schemas on top of. These can be referenced via constants in
L<OpenAPI::Modern::Utilities> if you are building complex cross-referencing documents.
We always use the latest versions of the documents that are published for each minor specification
version; if you need earlier versions (but you should ask yourself why), you can find them at
L<https://spec.openapis.org/#openapi-specification-schemas>.

The default metaschema used by this tool does not permit the use of C<$schema> keywords
in subschemas (unless the value is equal to the default OAS dialect), but a more permissive
dialect is also available (or you can define your own), which you declare by providing the
L<C<jsonSchemaDialect>|https://spec.openapis.org/oas/latest#openapi-object> property in your OpenAPI
Document.

The schemas are also available under the URIs C<< s/<date>/latest/ >> so you don't have to change your
code or configurations to keep pace with internal changes.

An even stricter schema and dialect are available, via the metaschema_uri
C<https://raw.githubusercontent.com/karenetheridge/OpenAPI-Modern/master/share/3.2/strict-schema.json>,
which treats the `format` keyword as an assertion, and also prevents any unknown keywords from being
used in JSON Schemas. This is useful to avoid
spelling mistakes from going unnoticed and resulting in false positive results.

The OpenAPI v3.0 schema document is also available; its JSON Schema dialect can be used directly as
a schema (e.g. by using its URI in a C<$schema> or C<$ref> keyword) after calling
L<JSON::Schema::Modern::Utilities/load_cached_document>, e.g.:

  ...
  "$schema": "https://spec.openapis.org/oas/3.0/schema/2024-10-18#/definitions/Schema",
  ...

=head1 ON THE USE OF JSON SCHEMAS

Embedded JSON Schemas, through the use of the C<$schema> keyword, are fully draft2020-12-compliant,
as per the spec, and implemented with L<JSON::Schema::Modern>. Unless overridden with the use of the
L<jsonSchemaDialect|https://spec.openapis.org/oas/latest#specifying-schema-dialects> keyword, their
metaschema is the "dialect" schema listed at L<https://spec.openapis.org/oas/#schema-iterations>, which allows for use of the
OpenAPI-specific keywords (C<discriminator>, C<xml>, C<externalDocs>, and C<example>), as defined in
L<the specification|https://spec.openapis.org/oas/latest#schema-object>. Format validation is turned
B<on>, and the use of content* keywords is off (see
L<JSON::Schema::Modern/validate_content_schemas>).

As references (with the C<$ref> keyword) may reference any position within the entire OpenAPI
document, json pointers are relative to the B<root> of the document, not the root of the subschema
itself. References to other documents are also permitted, provided those documents have been loaded
into the evaluator in advance (see L<JSON::Schema::Modern/add_schema>).

When deserializing parameter values (whose decoding is not strictly defined with a media-type),
values are treated as strings by default. However, if the schema contains a C<type>, C<const> or
C<enum> keyword, the value will
(attempted to be) coerced into that type before being passed to the JSON Schema evaluator. C<allOf>,
C<anyOf>, C<oneOf>, C<not>, C<$ref> and C<$dynamicRef> keywords are also followed in an attempt to
infer the correct desired type, and C<$id> and C<$schema> are respected.
This process includes inspection of subschemas for object values or array items, for parameter
values that are deserialized into those types.
When no type constraint is present, the value will remain as a string; otherwise when multiple types
are permitted, deserialization is attempted in this order: C<object>, C<array>, C<null>, C<boolean>,
C<number>, C<string>.

=head1 MULTIPART MESSAGES

C<multipart/form-data> messages can be deserialized into either an array or an object; the default,
when not specified with a C<type> keyword in the body schema, or the use of C<itemSchema>, is object.
To specify the encoding mechanism to use for each of the parts, use C<encoding> or
C<prefixEncoding> and C<itemEncoding>. For more information, see:

=over 4

=item *

L<v3.2.0 §4.15: Encoding Object|https://spec.openapis.org/oas/latest#encoding-object>

=item *

L<v3.2.0 §4.14.5.1: Encoding By Name|https://spec.openapis.org/oas/latest#encoding-by-name>

=item *

L<OpenAPI Media Type Registry: Forms: Ordered name-value pairs|https://spec.openapis.org/registry/media-type/forms>

=back

Other multipart media-types are deserialized to an array, one item per part. See:

=over 4

=item *

L<v3.2.0 §4.14.5.2: Encoding By Position|https://spec.openapis.org/oas/latest#encoding-by-position>

=item *

L<OpenAPI Media Type Registry: Sequential Multipart: Multipart subtypes with unnamed parts|https://spec.openapis.org/registry/media-type/sequential_multipart>

=back

Multipart headers are always deserialized as an array of hashrefs, one hashref per part.

Nested multipart messages are also supported. Deserialized body content is presented as nested
arrays or objects of the multipart parts; deserialized headers are presented as nested hashrefs,
where the hashref keys correspond to the indices of the nested parts. This looks a bit weird when
exploded out into perl-style data structures, but the JSON pointers are intuitive, as it allows one
to pretend that the data structure is both a hashref and an arrayref at the same time. For example:

This deserialized body content, consisting of two multipart/form-data parts inside a
multipart/form-data message which itself has two parts:

  {
    alpha => {
      a => '1',
      b => '2',
    },
    beta => {
      x => '7',
      y => '8',
    },
  }

..will have its body headers deserialized as:

  [
    {
      'Content-Type' => 'multipart/form-data; boundary=XXXXX',
      'Content-Disposition' => 'form-data; name="alpha"',
      0 => { 'Content-Disposition' => 'form-data; name="a"' },
      1 => { 'Content-Disposition' => 'form-data; name="b"' },
    },
    {
      'Content-Type' => 'multipart/form-data; boundary=XXXXX',
      'Content-Disposition' => 'form-data; name="beta"',
      0 => { 'Content-Disposition' => 'form-data; name="x"' },
      1 => { 'Content-Disposition' => 'form-data; name="y"' },
    },
  ]

When flattened to a hashref of JSON pointers => values via
L<JSON::Schema::Modern::Utilities/jsonp_elements>, all the locations and values returned in
L<JSON::Schema::Modern::Result/data> are:

  {
    '/request/body/content/alpha/a'                 => '1',
    '/request/body/content/alpha/b'                 => '2',
    '/request/body/content/beta/x'                  => '7',
    '/request/body/content/beta/y'                  => '8',
    '/request/body/header/0/Content-Type'           => 'multipart/form-data; boundary=XXXXX',
    '/request/body/header/0/Content-Disposition'    => 'form-data; name="alpha"',
    '/request/body/header/0/0/Content-Disposition'  => 'form-data; name="a"',
    '/request/body/header/0/1/Content-Disposition'  => 'form-data; name="b"',
    '/request/body/header/1/Content-Type'           => 'multipart/form-data; boundary=XXXXX',
    '/request/body/header/1/Content-Disposition'    => 'form-data; name="beta"',
    '/request/body/header/1/0/Content-Disposition'  => 'form-data; name="x"',
    '/request/body/header/1/1/Content-Disposition'  => 'form-data; name="y"',
  }

You can access the result data via JSON pointers with L<JSON::Schema::Modern::Utilities/jsonp_get>.

=head1 LIMITATIONS

=head2 HTTP Support Libraries

All message parsing and manipulation is done using L<Mojolicious> objects (L<Mojo::Message::Request> and
L<Mojo::Message::Response>). If messages of other types are passed, conversion is done on a
best-effort basis, but since different implementations have different levels of adherence to the RFC
specs, some validation errors may occur e.g. if a certain required header is missing on the
original. For best results in validating real messages from the network, parse them directly into
Mojolicious messages (see L<Mojo::Message/parse>).

=head2 Use of Parameter Definitions

Parameter deserialization is performed with the assumption that the request URI has been correctly
percent-encoded. Failing to encode certain characters that are also used as delimiters for the
specific L<parameter style|https://spec.openapis.org/oas/latest#style-values> being used, or
encoding characters that are not canonically required to be encoded according to
L<RFC3986 §2.1|https://www.rfc-editor.org/rfc/rfc3986#section-2.1>, may result in the message not
being correctly deserialized nor parameter values correctly extracted.

Caution is advised when using non-default settings with parameters, as certain combinations of
characters in string data will not serialize well with certain delimiters.  The default settings
for C<path> and C<query> parameters (C<style: simple> and C<explode: false>, and C<style: form> and
C<explode: true>, respectively) are safe to use; for C<header> parameters, unencoded C<,> should be
avoided in arrays and objects, and for C<cookie> parameters, always use C<style: cookie> with
C<explode: true>. Since the allowed syntax of a C<Cookie> header is quite limited, see L<EXAMPLES>
below for an example of how to encode arbitrary characters or data structures into a cookie.

=head2 Querystring parameters

The use of media-type encoding in C<in: querystring> parameters (see
L<https://spec.openapis.org/oas/latest#parameter-locations>)
requires the raw string value of the query portion to be preserved in the request URL; directly
accessing the URL's query parameters in your application can cause can cause request data to become
normalized according to C<application/x-www-form-urlencoded> rules and some data may be lost,
resulting in the data being unparsable for OpenAPI validation. To avoid this, do not
use these constructs in your Mojolicious application in those situations (instead use the more
specific C<< $c->req->body_params >> or C<< $c->stash >> to access non-query parameters):

=over 4

=item *

C<param>, C<every_param>, C<params>, C<query_params> on C<< $c->req >>

=item *

C<param>, C<every_param>, C<params> on C<$c>

=back

=head2 Unimplemented sections of the specification

=over 4

=item *

The use of C<$ref> within a path-item object is only allowed when not adjacent to any other path-item properties (C<parameters>, C<servers>, request methods)

=item *

The C<Authorization> header is not verified against any security schemes specified in the OpenAPI description. This may in future be implemented via plugins for each security scheme implementation.

=item *

Message generation from deserialized values is not yet handled, but is coming soon.

=back

=head1 EXAMPLES

=head2 Transporting arbitrary data in a cookie

Include C<< validate_content_schemas => 1 >> in the constructor arguments for C<OpenAPI::Modern>.

Use this parameter definition for the cookie:

  parameters:
    - in: cookie
      name: token
      content:
        text/plain:
          schema:
            contentEncoding: base64
            contentMediaType: application/json
            contentSchema:
              type: object
              required: [ a, b ]
              additionalProperties:
                type: integer

In the client, encode your data with JSON and then base64, and use that as the Cookie value:

  my $encoded_token = MIME::Base64::encode_base64url(encode_json({ a => 1, b => 2 }));
  $request->headers->append(cookie => $encoded_token);

This will generate a header like: C<< Cookie: token=eyJhIjoxLCJiIjoyfQ >>

To decode the cookie on the server side:

  my $result = $openapi->validate_request($request);
  my $token = $result->data->{request}{header}{Cookie}{token};

Which will be the value: C<< { a => 1, b => 2 } >>

=head1 SEE ALSO

=for stopwords WHATWG

=over 4

=item *

L<Mojolicious::Plugin::OpenAPI::Modern>

=item *

L<Test::Mojo::Role::OpenAPI::Modern>

=item *

L<JSON::Schema::Modern::Document::OpenAPI>

=item *

L<JSON::Schema::Modern>

=item *

L<https://json-schema.org>

=item *

L<https://www.openapis.org>

=item *

L<https://learn.openapis.org>

=item *

L<https://spec.openapis.org/oas/v3.0>

=item *

L<https://spec.openapis.org/oas/v3.1>

=item *

L<https://spec.openapis.org/oas/v3.2>

=item *

L<https://spec.openapis.org/oas>

=item *

L<RFC9110: HTTP Semantics|https://datatracker.ietf.org/doc/html/rfc9110>

=item *

L<RFC9112: HTTP/1.1|https://datatracker.ietf.org/doc/html/rfc9112>

=item *

L<RFC3986: Uniform Resource Identifier (URI): Generic Syntax|https://datatracker.ietf.org/doc/html/rfc3986>

=item *

L<RFC6265: HTTP State Management Mechanism|https://datatracker.ietf.org/doc/html/rfc6265>

=item *

L<RFC6570: URI Template|https://datatracker.ietf.org/doc/html/rfc6570>

=item *

L<Web Hypertext Application Technology Working Group (WHATWG): application/x-www-form-urlencoded|https://url.spec.whatwg.org/#application/x-www-form-urlencoded>

=item *

L<RFC7578: Returning Values from Forms: multipart/form-data|https://datatracker.ietf.org/doc/html/rfc7578>

=item *

L<RFC2046 §5.1: Multipart Media Type|https://www.rfc-editor.org/info/rfc2046/#section-5.1>

=back

=head1 GIVING THANKS

=for stopwords MetaCPAN GitHub

If you found this module to be useful, please show your appreciation by
adding a +1 in L<MetaCPAN|https://metacpan.org/dist/OpenAPI-Modern>
and a star in L<GitHub|https://github.com/karenetheridge/OpenAPI-Modern>.

=head1 SUPPORT

Bugs may be submitted through L<https://github.com/karenetheridge/OpenAPI-Modern/issues>.

I am also usually active on irc, as 'ether' at C<irc.perl.org> and C<irc.libera.chat>.

=for stopwords OpenAPI

You can also find me on the L<JSON Schema Slack server|https://json-schema.slack.com> and L<OpenAPI
Slack server|https://open-api.slack.com>, which are also great resources for finding help.

=head1 AUTHOR

Karen Etheridge <ether@cpan.org>

=head1 COPYRIGHT AND LICENCE

This software is copyright (c) 2021 by Karen Etheridge.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

Some schema files have their own licence, in share/oas/LICENSE.

=cut
