package PDL::ML::Transformers::AutoProcessor;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::ML::Transformers::AutoTokenizer;

our $VERSION = '0.003';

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

<<<<<<< HEAD
=pod

=head1 FUNCTIONS
=======
__END__

=head1 NAME

PDL::ML::Transformers::AutoProcessor - Prepare text and images for a model

=head1 METHODS
>>>>>>> upstream/main

=head2 new

=for ref

<<<<<<< HEAD
C<new> in L<PDL::ML::Transformers::AutoProcessor> (PDL::ML::Transformers::AutoProcessor public interface).
=======
Make a processor from a tokenizer and an image coderef.

=for usage

    my $processor = PDL::ML::Transformers::AutoProcessor->new(
        tokenizer       => $tokenizer,
        image_transform => sub { my ($images) = @_; ... },
    );
>>>>>>> upstream/main

=head2 from_pretrained

=for ref

<<<<<<< HEAD
C<from_pretrained> in L<PDL::ML::Transformers::AutoProcessor> (PDL::ML::Transformers::AutoProcessor public interface).
=======
Make a processor for a model directory.

=for usage

    my $processor = PDL::ML::Transformers::AutoProcessor->from_pretrained($dir);

Uses L<PDL::ML::Transformers::AutoTokenizer>, and has no tokenizer if that fails.
Without C<image_transform>, images are normalized for SigLIP if
L<PDL::ML::Vision::Transforms> is installed. The model's own image settings are
not read.
>>>>>>> upstream/main

=head2 process

=for ref

<<<<<<< HEAD
C<process> in L<PDL::ML::Transformers::AutoProcessor> (PDL::ML::Transformers::AutoProcessor public interface).
=======
Turn text and images into model input.

=for usage

    my $input = $processor->process(text => $text, images => $images);

Returns a hashref with C<input_ids> for the text and C<pixel_values> for the
images. A key is left out if there is no input or no way to process it.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.
>>>>>>> upstream/main

=cut
