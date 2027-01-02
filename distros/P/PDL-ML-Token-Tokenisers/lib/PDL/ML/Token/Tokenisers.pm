package PDL::ML::Token::Tokenisers;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use JSON::MaybeXS qw(decode_json);
use PDL::Core ();
use PDL::Lite ();

our $VERSION = '0.016';

sub new {
    my ($class, %args) = @_;
    my $vocab  = $args{vocab}  || {};
    my $merges = $args{merges} || [];
    my $unk_id = $args{unk_id} // ($vocab->{'<unk>'} // $vocab->{'[UNK]'} // 0);

    my %id_to_tok = reverse %{$vocab};
    my %merge_rank;
    for my $i (0 .. $#{$merges}) {
        my $m = $merges->[$i];
        my $key = ref($m) eq 'ARRAY' ? join(' ', @{$m}) : $m;
        $merge_rank{$key} = $i;
    }

    return bless {
        vocab      => $vocab,
        id_to_tok  => \%id_to_tok,
        merge_rank => \%merge_rank,
        unk_id     => $unk_id,
    }, $class;
}

sub load {
    my ($class, $file) = @_;
    return $class->from_file($file);
}

sub from_file {
    my ($class, $file) = @_;
    croak 'Filename required' unless defined $file;
    open my $fh, '<:encoding(UTF-8)', $file or croak "Cannot open '$file': $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $data = decode_json($raw);
    my $model = $data->{model} || $data;
    return $class->new(
        vocab  => $model->{vocab}  || {},
        merges => $model->{merges} || [],
    );
}

sub _bpe_word {
    my ($self, $word) = @_;
    my @syms = split //, $word;
    return @syms if @syms <= 1 || !%{ $self->{merge_rank} };

    while (@syms > 1) {
        my ($best_rank, $best_idx);
        for my $i (0 .. $#syms - 1) {
            my $pair = $syms[$i] . ' ' . $syms[$i + 1];
            my $rank = $self->{merge_rank}{$pair};
            if (defined $rank && (!defined $best_rank || $rank < $best_rank)) {
                $best_rank = $rank;
                $best_idx  = $i;
            }
        }
        last unless defined $best_idx;
        splice @syms, $best_idx, 2, $syms[$best_idx] . $syms[$best_idx + 1];
    }
    return @syms;
}

sub encode {
    my ($self, $text, $type) = @_;
    $text = '' unless defined $text;
    $type = PDL::indx() unless defined $type;
    my @ids;
    my $vocab = $self->{vocab};
    for my $word (split /\s+/, $text) {
        next unless length $word;
        if (exists $vocab->{$word}) {
            push @ids, $vocab->{$word};
        } else {
            for my $piece ($self->_bpe_word($word)) {
                push @ids, exists($vocab->{$piece}) ? $vocab->{$piece} : $self->{unk_id};
            }
        }
    }
    return PDL::Core::pdl($type, \@ids);
}

sub decode {
    my ($self, $ids_pdl) = @_;
    my @ids = ref($ids_pdl) && eval { $ids_pdl->isa('PDL') }
        ? $ids_pdl->list
        : (ref($ids_pdl) eq 'ARRAY' ? @{$ids_pdl} : ());
    my @pieces = map { $self->{id_to_tok}{$_} // '' } @ids;
    return join(' ', grep { length } @pieces);
}

sub vocab_size {
    my ($self) = @_;
    return scalar keys %{ $self->{vocab} };
}

1;

__END__

=head1 NAME

PDL::ML::Token::Tokenisers - Pure-Perl BPE and HuggingFace tokenizer.json support for PDL

=head1 SYNOPSIS

    use PDL::ML::Token::Tokenisers;

    my $tok = PDL::ML::Token::Tokenisers->from_file('tokenizer.json');
    my $ids = $tok->encode('hello world');   # PDL indx ndarray
    my $txt = $tok->decode($ids);

=head1 DESCRIPTION

C<PDL::ML::Token::Tokenisers> provides BPE tokenization and HuggingFace C<tokenizer.json>
loading in pure Perl, encoding text directly into L<PDL> token-ID
ndarrays for downstream inference in L<PDL::Torch>, L<PDL::ONNX>, or L<PDL::GGML>.

=head1 TUTORIAL

This tutorial shows how to build a BPE tokenizer from an in-memory vocabulary
and merge table (or load a HuggingFace C<tokenizer.json> with C<from_file>),
encode text into a 1-D L<PDL> token-ID ndarray, and decode it back to
text.

    use strict;
    use warnings;
    use PDL;
    use PDL::ML::Token::Tokenisers;

    # 1. Construct a BPE tokenizer with vocabulary and merge rules
    my $tok = PDL::ML::Token::Tokenisers->new(
        vocab => {
            '<unk>' => 0,
            'h'     => 1,
            'e'     => 2,
            'l'     => 3,
            'o'     => 4,
            'he'    => 5,
            'll'    => 6,
            'hell'  => 7,
            'hello' => 8,
            'world' => 9,
            'pdl'   => 10,
        },
        merges => [ 'h e', 'l l', 'he ll', 'hell o' ],
    );

    printf "Vocab size: %d\n", $tok->vocab_size;

    # 2. Encode text into a 1-D PDL ndarray
    my $ids = $tok->encode('hello pdl world');
    print "Token IDs: $ids\n";

    # 3. Decode back to text
    my $decoded = $tok->decode($ids);
    print "Decoded: $decoded\n";

    # 4. Or load directly from a HuggingFace tokenizer.json file:
    # my $hf_tok = PDL::ML::Token::Tokenisers->from_file('tokenizer.json');

See C<examples/quickstart.pl> in the distribution for a runnable version of this
tutorial.

=head1 METHODS

=head2 new

=for ref

Make a tokenizer from a vocabulary and merge rules.

=for usage

    my $tok = PDL::ML::Token::Tokenisers->new(
        vocab  => { '<unk>' => 0, h => 1, i => 2, hi => 3 },
        merges => [ 'h i' ],
        unk_id => 0,
    );

C<merges> is in order of priority, and each rule is a string as above or an
arrayref of the two parts. C<unk_id> is the ID for unknown text. The default is
that of C<< <unk> >> or C<[UNK]> in the vocabulary, or else 0.

=head2 from_file

=for ref

Make a tokenizer from a Hugging Face tokenizer.json file.

=for usage

    my $tok = PDL::ML::Token::Tokenisers->from_file('tokenizer.json');

Only the vocabulary and the merge rules are used. The file's normalizer,
pre-tokenizer, decoder, and special tokens are not, so the IDs can differ from
those of the original tokenizer.

=head2 load

=for ref

Make a tokenizer from a file, like from_file.

=for usage

    my $tok = PDL::ML::Token::Tokenisers->load('tokenizer.json');

=head2 encode

=for ref

Turn text into a 1-D ndarray of token IDs.

=for usage

    my $ids = $tok->encode('hello world');
    my $ids = $tok->encode('hello world', long);

The text is split at white space, which is not kept. The ndarray has the type
C<indx>, or the one given.

=head2 decode

=for ref

Turn token IDs back into text.

=for usage

    my $text = $tok->decode($ids);

Takes an ndarray or an arrayref. The tokens are joined with spaces, and unknown
IDs are left out.

=head2 vocab_size

=for ref

Return the number of tokens in the vocabulary.

=for usage

    my $n = $tok->vocab_size;

=head1 TYPES

Returns 1-D token-ID ndarrays of type C<indx>, or of the type given to L</encode>.

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Token::Tokenisers> (Pure-Perl BPE and HuggingFace tokenizer.json support for PDL).

=head2 load

=for ref

C<load> in L<PDL::ML::Token::Tokenisers> (Pure-Perl BPE and HuggingFace tokenizer.json support for PDL).

=head2 from_file

=for ref

C<from_file> in L<PDL::ML::Token::Tokenisers> (Pure-Perl BPE and HuggingFace tokenizer.json support for PDL).

=head2 encode

=for ref

C<encode> in L<PDL::ML::Token::Tokenisers> (Pure-Perl BPE and HuggingFace tokenizer.json support for PDL).

=head2 decode

=for ref

C<decode> in L<PDL::ML::Token::Tokenisers> (Pure-Perl BPE and HuggingFace tokenizer.json support for PDL).

=head2 vocab_size

=for ref

C<vocab_size> in L<PDL::ML::Token::Tokenisers> (Pure-Perl BPE and HuggingFace tokenizer.json support for PDL).

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
