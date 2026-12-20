package PDL::ML::Transformers::AutoProcessor;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML::Transformers::AutoTokenizer;

our $VERSION = '0.001';

sub new {
    my ($class, %args) = @_;
    return bless {
        tokenizer       => $args{tokenizer},
        image_transform => $args{image_transform},
    }, $class;
}

sub from_pretrained {
    my ($class, $dir, %opts) = @_;
    my $tok = eval { PDL::ML::Transformers::AutoTokenizer->from_pretrained($dir) };
    my $img_fn = $opts{image_transform};
    if (!$img_fn && eval { require PDL::ML::Vision::Transforms; 1 }) {
        $img_fn = PDL::ML::Vision::Transforms::compose(
            sub { PDL::ML::Vision::Transforms::to_tensor($_[0]) },
            sub { PDL::ML::Vision::Transforms::siglip_normalize($_[0]) },
        );
    }
    return $class->new(tokenizer => $tok, image_transform => $img_fn);
}

sub process {
    my ($self, %args) = @_;
    my %out;
    if (defined $args{text} && $self->{tokenizer}) {
        $out{input_ids} = $self->{tokenizer}->encode($args{text});
    }
    if (defined $args{images} && $self->{image_transform}) {
        $out{pixel_values} = $self->{image_transform}->($args{images});
    }
    return \%out;
}

1;
