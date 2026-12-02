use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::ML::Hub;

my $dir = tempdir(CLEANUP => 1);

{
  package MockHTTP;
  sub new { bless {}, shift }
  sub mirror {
    my ($self, $url, $dest, $opts) = @_;
    open my $fh, '>', $dest or die $!;
    print {$fh} "MOCK:$url";
    close $fh;
    return { success => 1, status => 200, reason => 'OK' };
  }
}

my $hub = PDL::ML::Hub->new(cache_dir => $dir, http => MockHTTP->new);

subtest 'URI parsing and URL resolution' => sub {
  my $k = $hub->parse_uri('kaggle://google/gemma-2/pyTorch/gemma-2-2b/config.json');
  is $k->{provider}, 'kaggle', 'kaggle provider';
  like $hub->resolve_url($k), qr{kaggle\.com/api/v1/models/google/gemma-2/pyTorch/gemma-2-2b/1/download/config\.json}, 'kaggle URL';

  my $g = $hub->parse_uri('gs://my-bucket/models/weights.safetensors');
  is $g->{provider}, 'gcs', 'gcs provider';
  is $hub->resolve_url($g), 'https://storage.googleapis.com/my-bucket/models/weights.safetensors', 'gcs URL';

  my $h = $hub->parse_uri('hf://org/model@v1/model.gguf');
  is $h->{provider}, 'huggingface', 'hf provider';
  is $hub->resolve_url($h), 'https://huggingface.co/org/model/resolve/v1/model.gguf', 'hf URL';
};

subtest 'fetch and local cache' => sub {
  my $path = $hub->fetch('gs://my-bucket/models/test.gguf');
  ok -f $path, 'fetched file exists in cache';
  open my $fh, '<', $path or die $!;
  my $body = do { local $/; <$fh> };
  close $fh;
  like $body, qr{MOCK:https://storage\.googleapis\.com/my-bucket/models/test\.gguf}, 'fetched content matches';
};

done_testing;
