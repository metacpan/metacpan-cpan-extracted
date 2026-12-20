package PDL::ML::Transformers::AutoConfig;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use JSON::PP qw(decode_json);

our $VERSION = '0.001';

sub from_pretrained {
    my ($class, $dir_or_file) = @_;
    croak 'model directory or config.json path required' unless defined $dir_or_file && length $dir_or_file;
    my $path = -d $dir_or_file ? File::Spec->catfile($dir_or_file, 'config.json') : $dir_or_file;
    open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $data = decode_json($raw);
    return bless $data, $class;
}

sub model_type        { $_[0]->{model_type} }
sub hidden_size       { $_[0]->{hidden_size} }
sub num_hidden_layers { $_[0]->{num_hidden_layers} }
sub vocab_size        { $_[0]->{vocab_size} }

1;
