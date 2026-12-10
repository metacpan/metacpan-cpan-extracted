#!/usr/bin/env perl
# ABSTRACT: OpenAPI engines read their operations from the right Langertha::Spec class, loaded lazily

use strict;
use warnings;

use Test2::Bundle::More;
use FindBin;
use Module::Runtime qw( use_module );
use Path::Tiny qw( path );

# Every request an OpenAPI engine builds is routed by its operationId table
# (method, path, content type). The engines read it from a generated
# Langertha::Spec::* class instead of parsing their YAML spec through
# OpenAPI::Modern at runtime, which costs seconds. Role::OpenAPI names that
# class through one overridable openapi_spec_class (k433); the class is loaded
# on first use, never when the engine module compiles. A consumer that names
# no spec class still gets the YAML path.

my %spec_for = (
  'Langertha::Engine::Mistral'  => 'Langertha::Spec::Mistral',
  'Langertha::Engine::Ollama'   => 'Langertha::Spec::Ollama',
  'Langertha::Engine::LMStudio' => 'Langertha::Spec::LMStudio',
);
my $default_spec = 'Langertha::Spec::OpenAI';

my $engine_dir = path($FindBin::Bin)->parent->child( 'lib', 'Langertha', 'Engine' );
my @engines = sort map { 'Langertha::Engine::' . $_->basename('.pm') }
  $engine_dir->children(qr/\.pm\z/);

use_module($_) for @engines;
my @openapi_engines = grep { $_->does('Langertha::Role::OpenAPI') } @engines;

subtest 'loading the engine modules loads no spec class' => sub {
  my @loaded = grep { m{\ALangertha/Spec/} } keys %INC;
  is_deeply( \@loaded, [], 'no Langertha::Spec::* in %INC after loading every engine' );
  ok( scalar @openapi_engines >= 20, scalar(@openapi_engines) . ' engines compose Role::OpenAPI' );
};

subtest 'each engine routes through its own spec class' => sub {
  for my $class (@openapi_engines) {
    my $engine = eval { $class->new( api_key => 'test', url => 'http://127.0.0.1:9/v1' ) };
    unless ($engine) {
      fail("$class constructs with api_key + url");
      diag $@;
      next;
    }
    my $want = $spec_for{$class} // $default_spec;
    my $got  = $engine->openapi_operations;
    is( $got, use_module($want)->data, "$class: operations are $want->data" );
    ok( !$engine->has_openapi, "$class: the YAML spec is not parsed" );
  }
};

subtest 'a subclass swaps the spec by overriding openapi_spec_class' => sub {
  {
    package Local::OpenAIWithMistralSpec;
    use Moose;
    extends 'Langertha::Engine::OpenAI';
    sub openapi_spec_class { 'Langertha::Spec::Mistral' }
    __PACKAGE__->meta->make_immutable;
  }
  my $engine = Local::OpenAIWithMistralSpec->new( api_key => 'test' );
  is( $engine->openapi_operations, Langertha::Spec::Mistral->data,
    'the overridden class is the one read' );
};

subtest 'no spec class: operations come from the YAML spec' => sub {
  {
    package Local::YamlOnlyEngine;
    use Moose;
    extends 'Langertha::Engine::Remote';
    with 'Langertha::Role::OpenAPI';
    sub openapi_file { yaml => Path::Tiny::path($FindBin::Bin)->child( 'data', 'openapi_minimal.yaml' )->stringify }
    __PACKAGE__->meta->make_immutable;
  }
  my $engine = Local::YamlOnlyEngine->new( url => 'http://127.0.0.1:9/v1' );
  my $operations = $engine->openapi_operations;
  ok( $engine->has_openapi, 'the YAML spec was parsed through OpenAPI::Modern' );

  # Known defect, older than k433: the YAML path reads the document with
  # get('/'), and Mojo::JSON::Pointer resolves '/' to the member named '' rather
  # than the root, so the table comes back empty. No engine in the distribution
  # takes this path (each names a spec class); a third-party consumer would.
  todo 'the YAML path reads get("/"), not the document root (k437)' => sub {
    is_deeply(
      $operations,
      {
        server_url => 'https://minimal.test.invalid/v1',
        operations => {
          listThings      => { method => 'GET',  path => '/things' },
          createThing     => { method => 'POST', path => '/things', content_type => 'application/json' },
          uploadThingFile => { method => 'PUT',  path => '/things/{id}/file', content_type => 'multipart/form-data' },
        },
      },
      'operations parsed from the YAML spec',
    );
    is_deeply(
      [ eval { $engine->get_operation('createThing') } ],
      [ 'POST', 'http://127.0.0.1:9/v1/things', 'application/json' ],
      'get_operation resolves against the engine url',
    );
  };
};

done_testing;
