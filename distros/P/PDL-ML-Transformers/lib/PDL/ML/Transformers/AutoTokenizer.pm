package PDL::ML::Transformers::AutoTokenizer;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;

our $VERSION = '0.001';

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
