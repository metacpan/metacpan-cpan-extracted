package PDL::ML::RAG::VectorStore;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use HTTP::Tiny;
use JSON::PP qw(encode_json decode_json);
use Scalar::Util qw(blessed);
use PDL::LiteF;
use PDL::ML::RAG qw(normalize_vec);

our $VERSION = '0.018';

sub new {
    my ($class, %args) = @_;
    my $backend = $args{backend} // 'memory';
    croak "Unknown VectorStore backend '$backend'"
        unless $backend eq 'memory' || $backend eq 'faiss' || $backend eq 'qdrant';
    my $self = bless {
        backend         => $backend,
        vector_size     => $args{vector_size}     // 384,
        host            => $args{host}            // '127.0.0.1',
        port            => $args{port}            // 6333,
        collection_name => $args{collection_name} // 'pdl_rag',
        http            => $args{http}            // HTTP::Tiny->new(timeout => 10),
        docs            => [],
        vecs            => [],
        faiss_index     => undef,
    }, $class;

    if ($backend eq 'faiss') {
        require PDL::ML::Vector::FAISS;
        $self->{faiss_index} = PDL::ML::Vector::FAISS::flat_ip($self->{vector_size});
    }
    return $self;
}

sub _to_pdl {
    my ($v) = @_;
    return (blessed($v) && $v->isa('PDL')) ? $v->float : float($v);
}

sub upsert {
    my ($self, $points) = @_;
    return 1 unless $points && @$points;

    if ($self->{backend} eq 'faiss') {
        my @vecs;
        for my $pt (@$points) {
            push @vecs, normalize_vec(_to_pdl($pt->{vector}));
            push @{ $self->{docs} }, { id => $pt->{id}, payload => $pt->{payload} // {} };
        }
        my $mat = @vecs == 1 ? $vecs[0]->dummy(1, 1) : PDL::cat(@vecs);
        $self->{faiss_index}->add($mat);
        return 1;
    }

    if ($self->{backend} eq 'memory') {
        for my $pt (@$points) {
            push @{ $self->{vecs} }, normalize_vec(_to_pdl($pt->{vector}));
            push @{ $self->{docs} }, { id => $pt->{id}, payload => $pt->{payload} // {} };
        }
        return 1;
    }

    if ($self->{backend} eq 'qdrant') {
        my @norm = map {
            my $v = normalize_vec(_to_pdl($_->{vector}));
            { id => $_->{id}, vector => [ $v->list ], payload => $_->{payload} // {} };
        } @$points;
        my $url = sprintf('http://%s:%d/collections/%s/points', $self->{host}, $self->{port}, $self->{collection_name});
        my $res = $self->{http}->put($url, {
            headers => { 'Content-Type' => 'application/json' },
            content => encode_json({ points => \@norm }),
        });
        croak 'Qdrant upsert failed: ' . $res->{status} . ' ' . $res->{reason} unless $res->{success};
        return 1;
    }

    croak "Unknown VectorStore backend '$self->{backend}'";
}

sub search {
    my ($self, $vector, %opts) = @_;
    my $limit = $opts{limit} // 5;
    my $q     = normalize_vec(_to_pdl($vector));

    if ($self->{backend} eq 'faiss') {
        my $docs = $self->{docs};
        return [] unless @$docs;
        my $k = $limit > scalar(@$docs) ? scalar(@$docs) : $limit;
        my ($scores, $indices) = $self->{faiss_index}->search($q->dummy(1, 1), $k);
        my @s = $scores->list;
        my @i = $indices->list;
        my @out;
        for my $pos (0 .. $#i) {
            next if $i[$pos] < 0 || $i[$pos] >= scalar(@$docs);
            push @out, {
                id      => $docs->[$i[$pos]]{id},
                score   => $s[$pos],
                payload => $docs->[$i[$pos]]{payload},
            };
        }
        return \@out;
    }

    if ($self->{backend} eq 'memory') {
        my $docs = $self->{docs};
        return [] unless @$docs;
        my @scored;
        for my $idx (0 .. $#$docs) {
            my $score = ($q * $self->{vecs}[$idx])->sum->sclr;
            push @scored, {
                id      => $docs->[$idx]{id},
                score   => $score,
                payload => $docs->[$idx]{payload},
            };
        }
        @scored = sort { $b->{score} <=> $a->{score} } @scored;
        splice(@scored, $limit) if scalar(@scored) > $limit;
        return \@scored;
    }

    if ($self->{backend} eq 'qdrant') {
        my $url = sprintf('http://%s:%d/collections/%s/points/search', $self->{host}, $self->{port}, $self->{collection_name});
        my $res = $self->{http}->post($url, {
            headers => { 'Content-Type' => 'application/json' },
            content => encode_json({ vector => [ $q->list ], limit => $limit, with_payload => JSON::PP::true }),
        });
        croak 'Qdrant search failed: ' . $res->{status} . ' ' . $res->{reason} unless $res->{success};
        my $data = decode_json($res->{content});
        return $data->{result} // [];
    }

    croak "Unknown VectorStore backend '$self->{backend}'";
}

1;

=pod

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::RAG::VectorStore> (PDL::ML::RAG::VectorStore public interface).

=head2 upsert

=for ref

C<upsert> in L<PDL::ML::RAG::VectorStore> (PDL::ML::RAG::VectorStore public interface).

=head2 search

=for ref

C<search> in L<PDL::ML::RAG::VectorStore> (PDL::ML::RAG::VectorStore public interface).

=cut
