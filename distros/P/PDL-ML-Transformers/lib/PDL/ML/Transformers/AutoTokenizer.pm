package PDL::ML::Transformers::AutoTokenizer;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;

our $VERSION = '0.003';

sub from_pretrained {
    my ($class, $dir) = @_;
    croak 'model directory required' unless defined $dir && -d $dir;

    my $spm_model = File::Spec->catfile($dir, 'tokenizer.model');
    if (-f $spm_model) {
        require PDL::ML::Token::SentencePiece;
        return bless {
            backend   => 'sentencepiece',
            tokenizer => PDL::ML::Token::SentencePiece->new($spm_model),
            model_dir => $dir,
        }, $class;
    }

    my $tok_json = File::Spec->catfile($dir, 'tokenizer.json');
    if (-f $tok_json) {
        require PDL::ML::Token::Tokenisers;
        my $tok = PDL::ML::Token::Tokenisers->can('from_file')
            ? PDL::ML::Token::Tokenisers->from_file($tok_json)
            : PDL::ML::Token::Tokenisers->load($tok_json);
        return bless {
            backend   => 'tokenisers',
            tokenizer => $tok,
            model_dir => $dir,
        }, $class;
    }

    croak "No tokenizer.model or tokenizer.json found in $dir";
}

sub encode {
    my ($self, $text) = @_;
    return $self->{tokenizer}->encode($text);
}

sub decode {
    my ($self, $ids) = @_;
    return $self->{tokenizer}->decode($ids);
}

1;

<<<<<<< HEAD
=pod

=head1 FUNCTIONS
=======
__END__

=head1 NAME

PDL::ML::Transformers::AutoTokenizer - Load the right tokenizer for a model

=head1 METHODS
>>>>>>> upstream/main

=head2 from_pretrained

=for ref

<<<<<<< HEAD
C<from_pretrained> in L<PDL::ML::Transformers::AutoTokenizer> (PDL::ML::Transformers::AutoTokenizer public interface).
=======
Load the tokenizer from a model directory.

=for usage

    my $tokenizer = PDL::ML::Transformers::AutoTokenizer->from_pretrained($dir);

F<tokenizer.model> is read with L<PDL::ML::Token::SentencePiece>. If there is none,
F<tokenizer.json> is read with L<PDL::ML::Token::Tokenisers>. Dies if both are
missing.
>>>>>>> upstream/main

=head2 encode

=for ref

<<<<<<< HEAD
C<encode> in L<PDL::ML::Transformers::AutoTokenizer> (PDL::ML::Transformers::AutoTokenizer public interface).
=======
Turn text into an ndarray of token IDs.

=for usage

    my $ids = $tokenizer->encode($text);
>>>>>>> upstream/main

=head2 decode

=for ref

<<<<<<< HEAD
C<decode> in L<PDL::ML::Transformers::AutoTokenizer> (PDL::ML::Transformers::AutoTokenizer public interface).
=======
Turn token IDs back into text.

=for usage

    my $text = $tokenizer->decode($ids);

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.
>>>>>>> upstream/main

=cut
