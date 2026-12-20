package PDL::ML::DataLoader;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Scalar::Util qw(blessed looks_like_number);
use PDL::LiteF;
use PDL::ML::Dataset;

our $VERSION = '0.001';

sub new {
    my ($class, %args) = @_;
    my $ds = $args{dataset} // croak 'dataset is required';
    if (blessed($ds) && $ds->isa('PDL::ML::DataFrame')) {
        $ds = PDL::ML::Dataset->from_dataframe($ds);
    }
    croak 'dataset must implement iter()' unless blessed($ds) && $ds->can('iter');

    my $batch_size = $args{batch_size} // 32;
    croak 'positive batch_size required' unless $batch_size > 0;

    if ($args{shuffle}) {
        $ds = $ds->shuffle(
            buffer_size => ($args{buffer_size} // ($batch_size * 16)),
            (defined $args{seed} ? (seed => $args{seed}) : ()),
        );
    }

    my $self = bless {
        dataset    => $ds,
        batch_size => $batch_size,
        drop_last  => $args{drop_last} ? 1 : 0,
        pad_id     => $args{pad_id} // 0,
        collate_fn => $args{collate_fn},
        _iter      => undef,
    }, $class;
    $self->reset;
    return $self;
}

sub reset {
    my ($self) = @_;
    $self->{_iter} = $self->{dataset}->iter;
    return $self;
}

sub _default_collate {
    my ($self, $items) = @_;
    return $items unless @$items && ref($items->[0]) eq 'HASH';

    my %out;
    my @keys = sort keys %{ $items->[0] };
    for my $k (@keys) {
        my @vals = map { $_->{$k} } @$items;
        my $all_pdl = List::Util::all { blessed($_) && $_->isa('PDL') } @vals;

        if ($all_pdl) {
            my @first_dims = $vals[0]->dims;
            my $same_shape = 1;
            for my $v (@vals[1 .. $#vals]) {
                my @d = $v->dims;
                if (scalar(@d) != scalar(@first_dims)
                    || grep { $d[$_] != $first_dims[$_] } (0 .. $#d)) {
                    $same_shape = 0;
                    last;
                }
            }
            if ($same_shape) {
                $out{$k} = @vals == 1
                    ? $vals[0]->dummy($vals[0]->ndims, 1)->sever
                    : PDL::cat(@vals)->sever;
            } elsif (scalar(@first_dims) == 1) {
                # Variable-length 1-D sequences (e.g. token IDs): right-pad + emit attention_mask
                my $max_len = 0;
                for my $v (@vals) {
                    $max_len = $v->dim(0) if $v->dim(0) > $max_len;
                }
                my $bsz    = scalar(@vals);
                my $padded = zeroes($vals[0]->type, $max_len, $bsz) + $self->{pad_id};
                my $mask   = zeroes(byte, $max_len, $bsz);
                for my $b (0 .. ($bsz - 1)) {
                    my $len = $vals[$b]->dim(0);
                    next if $len == 0;
                    $padded->slice([ 0, $len - 1 ], "($b)") .= $vals[$b];
                    $mask->slice([ 0, $len - 1 ], "($b)")   .= 1;
                }
                $out{$k} = $padded->sever;
                my $mask_key = ($k eq 'input_ids') ? 'attention_mask' : "${k}_mask";
                $out{$mask_key} = $mask->sever unless exists $out{$mask_key};
            } else {
                $out{$k} = \@vals;
            }
            next;
        }

        my $all_num = 1;
        for my $v (@vals) {
            if (!defined $v || ref($v) || !looks_like_number($v)) {
                $all_num = 0;
                last;
            }
        }
        $out{$k} = $all_num ? float(\@vals) : \@vals;
    }
    return \%out;
}

sub next_batch {
    my ($self) = @_;
    my @items;
    while (scalar(@items) < $self->{batch_size}) {
        my $item = $self->{_iter}->();
        last unless defined $item;
        push @items, $item;
    }
    return undef unless @items;
    return undef if $self->{drop_last} && scalar(@items) < $self->{batch_size};
    return $self->{collate_fn}
        ? $self->{collate_fn}->(\@items)
        : $self->_default_collate(\@items);
}

1;

__END__

=head1 NAME

PDL::ML::DataLoader - Mini-batch iterator with PDL stacking and token-sequence padding

=head1 SYNOPSIS

  use PDL::ML::Dataset;
  use PDL::ML::DataLoader;

  my $ds     = PDL::ML::Dataset->from_array([ { x => pdl([1, 2]) }, { x => pdl([3, 4]) } ]);
  my $loader = PDL::ML::DataLoader->new(dataset => $ds, batch_size => 2);
  while (my $batch = $loader->next_batch) {
      # $batch->{x} is a stacked PDL ndarray
  }

=head1 STATUS

This module is experimental; its API may change as the PDL::ML ecosystem evolves.

=head1 DESCRIPTION

Iterates over a L<PDL::ML::Dataset> or L<PDL::ML::DataFrame> in fixed-size
mini-batches, stacking equal-shape L<PDL> ndarrays along the batch dimension
and right-padding variable-length 1-D token-ID ndarrays while emitting
C<attention_mask>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
