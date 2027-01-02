package PDL::ML::Hub;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use HTTP::Tiny;
use MIME::Base64 qw(encode_base64);

our $VERSION = '0.016';

sub new {
  my ($class, %args) = @_;
  my $cache_dir = $args{cache_dir}
    || $ENV{PDL_ML_HUB_CACHE}
    || File::Spec->catdir($ENV{XDG_CACHE_HOME} || File::Spec->catdir($ENV{HOME} || '/tmp', '.cache'), 'pdl-ml-hub');
  return bless {
    cache_dir => $cache_dir,
    http      => $args{http} || HTTP::Tiny->new(agent => "PDL-ML-Hub/$VERSION", verify_SSL => 1),
  }, $class;
}

sub cache_dir { $_[0]->{cache_dir} }

sub parse_uri {
  my ($self, $uri) = @_;
  croak 'URI required' unless defined $uri && length $uri;

  if ($uri =~ m{^kaggle://([^/]+)/([^/]+)/([^/]+)/([^/]+)(?:/(.+))?$}) {
    return { provider => 'kaggle', owner => $1, model => $2, framework => $3, variation => $4, file => $5 || '' };
  }
  if ($uri =~ m{^gs://([^/]+)/(.+)$}) {
    return { provider => 'gcs', bucket => $1, object => $2 };
  }
  if ($uri =~ m{^hf://([^/]+/[^/]+?)(?:\@([^/]+))?/(.+)$}) {
    return { provider => 'huggingface', repo => $1, revision => $2 || 'main', file => $3 };
  }
  if ($uri =~ m{^oci://([^/]+)/(.+)$}) {
    return { provider => 'oci', registry => $1, ref => $2 };
  }
  if ($uri =~ m{^file:(?://)?(.+)$}i) {
    return { provider => 'file', path => $1 };
  }
  if ($uri =~ m{^https?://}) {
    return { provider => 'http', url => $uri };
  }
  croak "Unsupported model hub URI: $uri";
}

sub resolve_url {
  my ($self, $uri) = @_;
  my $p = ref($uri) eq 'HASH' ? $uri : $self->parse_uri($uri);
  if ($p->{provider} eq 'kaggle') {
    my $base = "https://www.kaggle.com/api/v1/models/$p->{owner}/$p->{model}/$p->{framework}/$p->{variation}/1/download";
    return $p->{file} ? "$base/$p->{file}" : $base;
  }
  if ($p->{provider} eq 'gcs') {
    return "https://storage.googleapis.com/$p->{bucket}/$p->{object}";
  }
  if ($p->{provider} eq 'huggingface') {
    return "https://huggingface.co/$p->{repo}/resolve/$p->{revision}/$p->{file}";
  }
  if ($p->{provider} eq 'file') {
    return $p->{path};
  }
  if ($p->{provider} eq 'http') {
    return $p->{url};
  }
  croak "resolve_url not supported directly for provider '$p->{provider}'";
}

sub auth_headers {
  my ($self, $provider) = @_;
  my %h;
  if ($provider eq 'kaggle' && $ENV{KAGGLE_USERNAME} && $ENV{KAGGLE_KEY}) {
    my $tok = encode_base64("$ENV{KAGGLE_USERNAME}:$ENV{KAGGLE_KEY}", '');
    $h{Authorization} = "Basic $tok";
  } elsif ($provider eq 'huggingface' && $ENV{HF_TOKEN}) {
    $h{Authorization} = "Bearer $ENV{HF_TOKEN}";
  } elsif ($provider eq 'gcs' && $ENV{GCS_ACCESS_TOKEN}) {
    $h{Authorization} = "Bearer $ENV{GCS_ACCESS_TOKEN}";
  }
  return \%h;
}

sub _validate_segment {
  my ($seg) = @_;
  croak 'Invalid empty path segment in model hub URI'
    if !defined $seg || !length $seg;
  croak 'Invalid path segment containing NUL or backslash'
    if $seg =~ /[\0\\]/;
  croak "Path traversal segment '$seg' not allowed in model hub URI"
    if $seg eq '.' || $seg eq '..' || $seg =~ m{^/} || $seg =~ m{^[A-Za-z]:};
  return $seg;
}

sub cache_path {
  my ($self, $uri) = @_;
  my $p = ref($uri) eq 'HASH' ? $uri : $self->parse_uri($uri);
  my @parts;
  if ($p->{provider} eq 'kaggle') {
    my @file_parts = length($p->{file}) ? split(m{/}, $p->{file}, -1) : ('archive.tar.gz');
    @parts = ('kaggle', $p->{owner}, $p->{model}, $p->{framework}, $p->{variation}, @file_parts);
  } elsif ($p->{provider} eq 'gcs') {
    @parts = ('gcs', $p->{bucket}, split(m{/}, $p->{object}, -1));
  } elsif ($p->{provider} eq 'huggingface') {
    @parts = ('hf', split(m{/}, $p->{repo}, -1), $p->{revision}, split(m{/}, $p->{file}, -1));
  } else {
    my $raw = ref($uri) eq 'HASH' ? ($p->{url} // '') : $uri;
    (my $safe = $raw) =~ s{[^A-Za-z0-9._-]+}{_}g;
    @parts = ('http', $safe || 'download');
  }
  _validate_segment($_) for @parts;
  return File::Spec->catfile($self->{cache_dir}, @parts);
}

sub fetch {
  my ($self, $uri, %opts) = @_;
  if (!ref($self)) {
    if ($self eq __PACKAGE__) {
      $self = $self->new();
    } else {
      unshift @_, $uri if defined $uri;
      $uri  = $self;
      $self = __PACKAGE__->new();
    }
  }
  my $parsed = $self->parse_uri($uri);
  if ($parsed->{provider} eq 'file') {
    croak "Local file not found for URI '$uri'" unless -e $parsed->{path};
    return $parsed->{path};
  }
  my $dest = $opts{dest} || $self->cache_path($parsed);
  return $dest if -f $dest && !$opts{force};

  my $dest_dir = dirname($dest);
  make_path($dest_dir);
  if (!$opts{dest}) {
    make_path($self->{cache_dir});
    my $abs_cache = abs_path($self->{cache_dir});
    my $abs_dir   = abs_path($dest_dir);
    croak "Resolved cache path '$abs_dir' escapes cache_dir '$abs_cache'"
      unless defined $abs_cache && defined $abs_dir
          && ($abs_dir eq $abs_cache || index($abs_dir, "$abs_cache/") == 0 || index($abs_dir, "$abs_cache\\") == 0);
  }
  my $url     = $self->resolve_url($parsed);
  my $headers = $self->auth_headers($parsed->{provider});
  my $res     = $self->{http}->mirror($url, $dest, { headers => $headers });
  croak "Failed to fetch $uri ($url): $res->{status} $res->{reason}"
    unless $res->{success};
  return $dest;
}

1;

__END__

=head1 NAME

PDL::ML::Hub - Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL

=head1 SYNOPSIS

    use PDL::ML::Hub;
    my $hub = PDL::ML::Hub->new;
    my $path = $hub->fetch('kaggle://google/gemma-2/pyTorch/gemma-2-2b/model.safetensors');
    my $gcs  = $hub->fetch('gs://my-models/gemma2-nvfp4/weights.safetensors');

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head2 cache_dir

=for ref

C<cache_dir> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head2 parse_uri

=for ref

C<parse_uri> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head2 resolve_url

=for ref

C<resolve_url> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head2 auth_headers

=for ref

C<auth_headers> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head2 cache_path

=for ref

C<cache_path> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head2 fetch

=for ref

C<fetch> in L<PDL::ML::Hub> (Provider-agnostic ML model hub client (Kaggle Models, GCS/Vertex AI, OCI, HuggingFace) for PDL).

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC.
This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
