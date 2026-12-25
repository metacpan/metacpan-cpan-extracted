package PDL::ML::Gateway;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(encode_json decode_json);

our $VERSION = '0.016';

sub new {
  my ($class, %args) = @_;
  return bless {
    nodes => $args{nodes} || [],
  }, $class;
}

sub add_node {
  my ($self, %node) = @_;
  croak 'node name and url required' unless $node{name} && $node{url};
  $node{healthy}  //= 1;
  $node{priority} //= 10;
  $node{models}   //= [];
  $node{dtypes}   //= [];
  $node{provider} //= 'openai';
  $node{headers}  //= {};
  push @{ $self->{nodes} }, \%node;
  return \%node;
}

sub nodes { @{ $_[0]->{nodes} } }

sub list_models {
  my ($self) = @_;
  my %seen;
  my @out;
  for my $n (@{ $self->{nodes} }) {
    next unless $n->{healthy};
    for my $m (@{ $n->{models} }) {
      next if $seen{$m}++;
      push @out, { id => $m, object => 'model', owned_by => $n->{name} };
    }
  }
  return { object => 'list', data => \@out };
}

sub select_nodes {
  my ($self, %req) = @_;
  my $model = $req{model} // '';
  my $dtype = $req{dtype};

  my @cands = grep {
    $_->{healthy}
      && ( !length($model) || !@{ $_->{models} } || grep { $_ eq $model } @{ $_->{models} } )
      && ( !$dtype         || grep { $_ eq $dtype } @{ $_->{dtypes} } )
  } @{ $self->{nodes} };

  @cands = sort {
    ($a->{priority} <=> $b->{priority})
      || (($b->{free_vram_gb} || 0) <=> ($a->{free_vram_gb} || 0))
  } @cands;
  return @cands;
}

sub select_node {
  my ($self, %req) = @_;
  my @cands = $self->select_nodes(%req);
  return $cands[0];
}

sub build_mojo_app {
  my ($self) = @_;
  require Mojolicious;
  my $app = Mojolicious->new;
  my $r   = $app->routes;
  my $gw  = $self;

  $r->get('/health' => sub {
    my ($c) = @_;
    $c->render(json => { status => 'ok', nodes => scalar($gw->nodes) });
  });

  $r->get('/v1/models' => sub {
    my ($c) = @_;
    $c->render(json => $gw->list_models);
  });

  for my $ep ('/v1/chat/completions', '/v1/completions', '/v1/embeddings') {
    $r->post($ep => sub {
      my ($c) = @_;
      my $body  = $c->req->json || {};
      my $node  = $gw->select_node(model => $body->{model}, dtype => $body->{dtype});
      return $c->render(status => 503, json => { error => { message => "No healthy backend for model '$body->{model}'" } })
        unless $node;

      $c->render_later;
      my $target = $node->{url} . $ep;
      $c->ua->post_p($target => json => $body)->then(sub {
        my ($tx) = @_;
        $c->res->headers->content_type($tx->result->headers->content_type || 'application/json');
        $c->render(status => $tx->result->code, data => $tx->result->body);
      })->catch(sub {
        my ($err) = @_;
        $c->render(status => 502, json => { error => { message => "Backend $node->{name} error: $err" } });
      });
    });
  }

  return $app;
}

1;

__END__

=head1 NAME

PDL::ML::Gateway - Mojolicious heterogeneous LLM proxy and capability-aware router

=head1 SYNOPSIS

    use PDL::ML::Gateway;
    my $gw = PDL::ML::Gateway->new;
    $gw->add_node(name => 'thor', url => 'http://thor:8000', models => ['gemma-27b'], dtypes => ['nvfp4'], priority => 1, free_vram_gb => 96);
    $gw->add_node(name => 'orin-1', url => 'http://orin1:8000', models => ['gemma-9b'], dtypes => ['fp16'], priority => 2, free_vram_gb => 32);
    my $app = $gw->build_mojo_app;

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
