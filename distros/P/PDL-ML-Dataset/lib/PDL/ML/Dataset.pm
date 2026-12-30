package PDL::ML::Dataset;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use JSON::PP qw(decode_json);
use PDL::Lite;
use Scalar::Util qw(blessed);

our @EXPORT_OK = qw(
    stratified_split
    time_series_split
    group_split
    class_weights
);


our %LOADERS;

sub register_loader {
    my ($class, $format, $coderef) = @_;
    croak 'format name required' unless defined $format && length $format;
    croak 'loader coderef required' unless ref($coderef) eq 'CODE';
    $LOADERS{lc $format} = $coderef;
    return 1;
}

sub from_format {
    my ($class, $format, @args) = @_;
    my $loader = $LOADERS{lc($format // '')}
        or croak "Unknown dataset format '$format'; registered: " . join(', ', sort keys %LOADERS);
    return $loader->($class, @args);
}

our $VERSION = '0.003';

sub _new_from_factory {
    my ($class, $factory) = @_;
    return bless {
        _factory => $factory,
    }, $class;
}

sub from_rows {
    my ($class, $rows) = @_;
    croak 'rows arrayref required' unless ref($rows) eq 'ARRAY';
    return $class->_new_from_factory(sub {
        my $i = 0;
        my $n = scalar(@$rows);
        return sub {
            return undef if $i >= $n;
            return $rows->[$i++];
        };
    });
}

sub from_dataframe {
    my ($class, $df) = @_;
    croak 'PDL::ML::DataFrame object required' unless blessed($df) && $df->can('nrows') && $df->can('row');
    return $class->_new_from_factory(sub {
        my $i = 0;
        my $n = $df->nrows;
        return sub {
            return undef if $i >= $n;
            return $df->row($i++);
        };
    });
}

sub from_jsonl {
    my ($class, $paths) = @_;
    my @files = ref($paths) eq 'ARRAY' ? @$paths : ($paths);
    croak 'At least one JSONL path required' unless @files;
    for my $f (@files) {
        croak "JSONL file not found: $f" unless defined $f && -f $f;
    }
    return $class->_new_from_factory(sub {
        my $fi = 0;
        my $fh;
        return sub {
            while (1) {
                if (!$fh) {
                    return undef if $fi >= scalar(@files);
                    open $fh, '<:raw', $files[$fi++] or croak "Cannot open JSONL shard: $!";
                }
                while (my $line = <$fh>) {
                    next unless $line =~ /\S/;
                    return decode_json($line);
                }
                close $fh;
                $fh = undef;
            }
        };
    });
}

sub from_parquet {
    my ($class, $paths, %opts) = @_;
    my @files = ref($paths) eq 'ARRAY' ? @$paths : ($paths);
    croak 'At least one Parquet path required' unless @files;
    require PDL::IO::Arrow;
    my $batch_size = $opts{batch_size} // 4096;
    my $columns    = $opts{columns};

    return $class->_new_from_factory(sub {
        my $fi = 0;
        my ($stream, $batch, $row_idx, $batch_len, @col_names);
        return sub {
            while (1) {
                if ($batch && $row_idx < $batch_len) {
                    my %row;
                    for my $c (@col_names) {
                        my $v = $batch->{$c};
                        $row{$c} = (blessed($v) && $v->isa('PDL')) ? $v->at($row_idx) : $v->[$row_idx];
                    }
                    $row_idx++;
                    return \%row;
                }
                $batch = undef;
                if (!$stream) {
                    return undef if $fi >= scalar(@files);
                    $stream = PDL::IO::Arrow::open_parquet_stream(
                        $files[$fi++],
                        batch_size => $batch_size,
                        ($columns ? (columns => $columns) : ()),
                    );
                }
                $batch = $stream->next_batch;
                if (!$batch) {
                    $stream->close;
                    $stream = undef;
                    next;
                }
                @col_names = sort keys %$batch;
                my $first = $batch->{ $col_names[0] };
                $batch_len = (blessed($first) && $first->isa('PDL')) ? $first->dim(0) : scalar(@$first);
                $row_idx   = 0;
            }
        };
    });
}

sub iter {
    my ($self) = @_;
    return $self->{_factory}->();
}

sub map {
    my ($self, $fn) = @_;
    croak 'map requires a coderef' unless ref($fn) eq 'CODE';
    my $parent = $self->{_factory};
    return ref($self)->_new_from_factory(sub {
        my $it = $parent->();
        return sub {
            my $item = $it->();
            return undef unless defined $item;
            return $fn->($item);
        };
    });
}

sub filter {
    my ($self, $pred) = @_;
    croak 'filter requires a coderef' unless ref($pred) eq 'CODE';
    my $parent = $self->{_factory};
    return ref($self)->_new_from_factory(sub {
        my $it = $parent->();
        return sub {
            while (defined(my $item = $it->())) {
                return $item if $pred->($item);
            }
            return undef;
        };
    });
}

sub skip {
    my ($self, $n) = @_;
    $n //= 0;
    my $parent = $self->{_factory};
    return ref($self)->_new_from_factory(sub {
        my $it      = $parent->();
        my $skipped = 0;
        return sub {
            while ($skipped < $n) {
                my $item = $it->();
                return undef unless defined $item;
                $skipped++;
            }
            return $it->();
        };
    });
}

sub take {
    my ($self, $n) = @_;
    $n //= 0;
    my $parent = $self->{_factory};
    return ref($self)->_new_from_factory(sub {
        my $it    = $parent->();
        my $count = 0;
        return sub {
            return undef if $count >= $n;
            my $item = $it->();
            return undef unless defined $item;
            $count++;
            return $item;
        };
    });
}

# Deterministic reservoir shuffle with bounded memory (O(buffer_size))
sub shuffle {
    my ($self, %opts) = @_;
    my $buf_size = $opts{buffer_size} // 1024;
    croak 'positive buffer_size required' unless $buf_size > 0;
    my $seed   = $opts{seed};
    my $parent = $self->{_factory};

    return ref($self)->_new_from_factory(sub {
        srand($seed) if defined $seed;
        my $it  = $parent->();
        my @buf;
        my $eof = 0;
        return sub {
            while (!$eof && scalar(@buf) < $buf_size) {
                my $item = $it->();
                if (defined $item) {
                    push @buf, $item;
                } else {
                    $eof = 1;
                }
            }
            return undef unless @buf;
            my $pick = int(rand(scalar(@buf)));
            my $out  = $buf[$pick];
            if (!$eof) {
                my $next = $it->();
                if (defined $next) {
                    $buf[$pick] = $next;
                } else {
                    $eof = 1;
                    splice(@buf, $pick, 1);
                }
            } else {
                splice(@buf, $pick, 1);
            }
            return $out;
        };
    });
}

sub to_array {
    my ($self) = @_;
    my $it = $self->iter;
    my @out;
    while (defined(my $item = $it->())) {
        push @out, $item;
    }
    return \@out;
}

sub from_array {
    my ($class, @args) = @_;
    return $class->from_rows(@args);
}

__PACKAGE__->register_loader('array',   sub { my ($c, @a) = @_; $c->from_array(@a) });
__PACKAGE__->register_loader('jsonl',   sub { my ($c, @a) = @_; $c->from_jsonl(@a) });
__PACKAGE__->register_loader('parquet', sub { my ($c, @a) = @_; $c->from_parquet(@a) });

sub _make_rng {
    my ($seed) = @_;
    my $state = (defined $seed ? int($seed) : 42) & 0xFFFFFFFF;
    $state = 0x6D2B79F5 if $state == 0;
    return sub {
        $state ^= (($state << 13) & 0xFFFFFFFF);
        $state ^= ($state >> 17);
        $state ^= (($state << 5) & 0xFFFFFFFF);
        $state &= 0xFFFFFFFF;
        return $state;
    };
}

sub _fisher_yates_shuffle {
    my ($arr, $rng) = @_;
    for (my $i = $#$arr; $i > 0; $i--) {
        my $j = $rng->() % ($i + 1);
        @{$arr}[ $i, $j ] = @{$arr}[ $j, $i ];
    }
    return $arr;
}

sub _sample_count {
    my ($X, $name) = @_;
    $name //= 'X';
    if (blessed($X) && $X->isa('PDL')) {
        croak "$name must have at least 1 dimension" if $X->ndims < 1;
        return $X->ndims == 1 ? $X->dim(0) : $X->dim(1);
    }
    if (ref($X) eq 'ARRAY') {
        return scalar(@$X);
    }
    croak "$name must be a PDL ndarray or arrayref";
}

sub _extract_1d_values {
    my ($v, $name) = @_;
    $name //= 'y';
    if (blessed($v) && $v->isa('PDL')) {
        croak "$name must be a 1D PDL ndarray" unless $v->ndims == 1;
        croak "$name contains BAD values"
            if $v->badflag && $v->ngood < $v->nelem;
        my @vals = $v->list;
        return \@vals;
    }
    if (ref($v) eq 'ARRAY') {
        for my $el (@$v) {
            croak "$name contains undefined values" unless defined $el;
        }
        return [ @$v ];
    }
    croak "$name must be a 1D PDL ndarray or arrayref";
}

sub stratified_split {
    my ($X, $y, %opts) = @_;
    my $n_x  = _sample_count($X, 'X');
    my $y_ar = _extract_1d_values($y, 'y');
    my $n_y  = scalar(@$y_ar);
    croak 'X and y must be non-empty' if $n_y == 0;
    croak 'X and y must have the same number of samples' if $n_x != $n_y;

    my $test_size = exists $opts{test_size} ? $opts{test_size} : 0.2;
    my $val_size  = exists $opts{val_size}  ? $opts{val_size}  : 0;
    my $seed      = exists $opts{seed}      ? $opts{seed}      : 42;

    croak 'test_size must be > 0'
        unless defined $test_size && $test_size > 0;
    croak 'val_size must be >= 0'
        unless defined $val_size && $val_size >= 0;
    croak 'test_size + val_size must be < 1'
        unless ($test_size + $val_size) < 1;

    my %by_class;
    for my $i (0 .. $n_y - 1) {
        push @{ $by_class{ $y_ar->[$i] } }, $i;
    }

    my $rng         = _make_rng($seed);
    my $need_splits = $val_size > 0 ? 3 : 2;
    my (@train_idx, @val_idx, @test_idx);

    for my $cls (sort keys %by_class) {
        my @idx   = @{ $by_class{$cls} };
        my $count = scalar(@idx);
        croak "stratified_split: class '$cls' has only $count sample(s), need at least $need_splits"
            if $count < $need_splits;

        _fisher_yates_shuffle(\@idx, $rng);

        my $test_count = int($count * $test_size + 0.5);
        $test_count = 1 if $test_count < 1;

        my $val_count = 0;
        if ($val_size > 0) {
            $val_count = int($count * $val_size + 0.5);
            $val_count = 1 if $val_count < 1;
            while ($test_count + $val_count > $count - 1) {
                if ($test_count >= $val_count && $test_count > 1) {
                    $test_count--;
                } elsif ($val_count > 1) {
                    $val_count--;
                } else {
                    last;
                }
            }
        } else {
            $test_count = $count - 1 if $test_count > $count - 1;
        }

        push @test_idx, @idx[ 0 .. $test_count - 1 ];
        if ($val_size > 0) {
            push @val_idx,   @idx[ $test_count .. $test_count + $val_count - 1 ];
            push @train_idx, @idx[ $test_count + $val_count .. $count - 1 ];
        } else {
            push @train_idx, @idx[ $test_count .. $count - 1 ];
        }
    }

    _fisher_yates_shuffle(\@train_idx, $rng);
    _fisher_yates_shuffle(\@test_idx,  $rng);
    if ($val_size > 0) {
        _fisher_yates_shuffle(\@val_idx, $rng);
        return (\@train_idx, \@val_idx, \@test_idx);
    }
    return (\@train_idx, \@test_idx);
}

sub time_series_split {
    my ($X, $y, %opts) = @_;
    my $n_x  = _sample_count($X, 'X');
    my $y_ar = _extract_1d_values($y, 'y');
    my $n    = scalar(@$y_ar);
    croak 'X and y must be non-empty' if $n == 0;
    croak 'X and y must have the same number of samples' if $n_x != $n;

    my $n_splits       = exists $opts{n_splits}       ? $opts{n_splits}       : 5;
    my $gap            = exists $opts{gap}            ? $opts{gap}            : 0;
    my $max_train_size = $opts{max_train_size};

    croak 'n_splits must be an integer >= 1'
        unless defined $n_splits && $n_splits =~ /\A\d+\z/ && $n_splits >= 1;
    croak 'gap must be an integer >= 0'
        unless defined $gap && $gap =~ /\A\d+\z/ && $gap >= 0;
    if (defined $max_train_size) {
        croak 'max_train_size must be an integer >= 1'
            unless $max_train_size =~ /\A\d+\z/ && $max_train_size >= 1;
    }

    my $test_size = int($n / ($n_splits + 1));
    croak "time_series_split: too few samples ($n) for n_splits=$n_splits"
        if $test_size < 1;

    my @folds;
    for my $k (0 .. $n_splits - 1) {
        my $test_start = $n - ($n_splits - $k) * $test_size;
        my $test_end   = $test_start + $test_size - 1;
        my $train_end  = $test_start - $gap - 1;
        croak "time_series_split: gap=$gap leaves empty training fold at split $k"
            if $train_end < 0;
        my $train_start = defined $max_train_size
            ? ($train_end - $max_train_size + 1)
            : 0;
        $train_start = 0 if $train_start < 0;
        push @folds, {
            train => [ $train_start .. $train_end ],
            test  => [ $test_start .. $test_end ],
        };
    }
    return \@folds;
}

sub group_split {
    my ($X, $y, $groups, %opts) = @_;
    my $n_x  = _sample_count($X, 'X');
    my $y_ar = _extract_1d_values($y, 'y');
    my $g_ar = _extract_1d_values($groups, 'groups');
    my $n    = scalar(@$y_ar);
    croak 'X, y, and groups must be non-empty' if $n == 0;
    croak 'X, y, and groups must have the same number of samples'
        if $n_x != $n || scalar(@$g_ar) != $n;

    my $n_splits = exists $opts{n_splits} ? $opts{n_splits} : 5;
    my $seed     = exists $opts{seed}     ? $opts{seed}     : 42;
    croak 'n_splits must be an integer >= 2'
        unless defined $n_splits && $n_splits =~ /\A\d+\z/ && $n_splits >= 2;

    my %by_group;
    for my $i (0 .. $n - 1) {
        push @{ $by_group{ $g_ar->[$i] } }, $i;
    }

    my @unique_groups = sort keys %by_group;
    croak sprintf(
        'group_split: only %d distinct group(s) available for n_splits=%d',
        scalar(@unique_groups), $n_splits,
    ) if scalar(@unique_groups) < $n_splits;

    my $rng = _make_rng($seed);
    _fisher_yates_shuffle(\@unique_groups, $rng);

    my @fold_tests = map { [] } 1 .. $n_splits;
    my @fold_sizes = (0) x $n_splits;
    for my $g (@unique_groups) {
        my $best = 0;
        for my $f (1 .. $n_splits - 1) {
            $best = $f if $fold_sizes[$f] < $fold_sizes[$best];
        }
        push @{ $fold_tests[$best] }, @{ $by_group{$g} };
        $fold_sizes[$best] += scalar(@{ $by_group{$g} });
    }

    my @folds;
    for my $f (0 .. $n_splits - 1) {
        my %in_test = map { $_ => 1 } @{ $fold_tests[$f] };
        my @test    = sort { $a <=> $b } @{ $fold_tests[$f] };
        my @train   = grep { !$in_test{$_} } 0 .. $n - 1;
        push @folds, {
            train => \@train,
            test  => \@test,
        };
    }
    return \@folds;
}

sub class_weights {
    my ($y, %opts) = @_;
    my $y_ar = _extract_1d_values($y, 'y');
    my $n    = scalar(@$y_ar);
    croak 'class_weights: y must be non-empty' if $n == 0;

    my %counts;
    for my $cls (@$y_ar) {
        $counts{$cls}++;
    }
    my $n_classes = scalar(keys %counts);
    my %weights;
    for my $cls (keys %counts) {
        $weights{$cls} = $n / ($n_classes * $counts{$cls});
    }
    return \%weights;
}

1;

__END__

=head1 NAME

PDL::ML::Dataset - Multi-shard streaming datasets, DataFrames, and DataLoaders for PDL::ML

=head1 SYNOPSIS

    use PDL::ML::Dataset;
    use PDL::ML::DataLoader;

    my $ds = PDL::ML::Dataset->from_jsonl([ 'shard0.jsonl', 'shard1.jsonl' ])
        ->filter(sub { length($_[0]->{text}) > 0 })
        ->shuffle(buffer_size => 1024, seed => 42);

    my $loader = PDL::ML::DataLoader->new(dataset => $ds, batch_size => 32);
    while (my $batch = $loader->next_batch) { ... }

=head1 METHODS

A dataset is a recipe for a series of items, and nothing is read until the items
are. Methods such as L</map> return a new dataset and leave the old one as it
was. An item can be anything except C<undef>, which marks the end.

=head2 from_array

=for ref

Make a dataset from an arrayref of items.

=for usage

    my $ds = PDL::ML::Dataset->from_array([ { x => 1 }, { x => 2 } ]);

=head2 from_rows

=for ref

Make a dataset from an arrayref of items, like from_array.

=for usage

    my $ds = PDL::ML::Dataset->from_rows(\@rows);

=head2 from_dataframe

=for ref

Make a dataset from the rows of a PDL::ML::DataFrame.

=for usage

    my $ds = PDL::ML::Dataset->from_dataframe($df);

=head2 from_jsonl

=for ref

Make a dataset from files with one JSON value per line.

=for usage

    my $ds = PDL::ML::Dataset->from_jsonl($file);
    my $ds = PDL::ML::Dataset->from_jsonl([ 'shard0.jsonl', 'shard1.jsonl' ]);

The files are read in order, one line at a time.

=head2 from_parquet

=for ref

Make a dataset from the rows of Parquet files.

=for usage

    my $ds = PDL::ML::Dataset->from_parquet(\@files, columns => [ 'text' ], batch_size => 4096);

Each item is a hashref by column name. C<columns> limits which ones are read, and
C<batch_size> sets how many rows are in memory at a time. Needs
L<PDL::IO::Arrow>.

=head2 from_format

=for ref

Make a dataset with the loader registered for a format.

=for usage

    my $ds = PDL::ML::Dataset->from_format('jsonl', $file);

The formats C<array>, C<jsonl>, and C<parquet> are built in. The remaining
arguments go to the loader.

=head2 register_loader

=for ref

Add a format for from_format.

=for usage

    PDL::ML::Dataset->register_loader(csv => sub { my ($class, @args) = @_; ... });

The coderef returns a dataset. Format names are not case-sensitive.

=head2 iter

=for ref

Return an iterator over the items.

=for usage

    my $next = $ds->iter;
    while (defined(my $item = $next->())) { ... }

Each call starts again from the beginning.

=head2 map

=for ref

Change every item with a coderef.

=for usage

    my $lengths = $ds->map(sub { length $_[0]->{text} });

=head2 filter

=for ref

Keep only the items for which a coderef returns true.

=for usage

    my $not_empty = $ds->filter(sub { length $_[0]->{text} });

=head2 skip

=for ref

Leave out the first items.

=for usage

    my $rest = $ds->skip(100);

=head2 take

=for ref

Keep only the first items.

=for usage

    my $first = $ds->take(100);

=head2 shuffle

=for ref

Put the items in random order, using limited memory.

=for usage

    my $shuffled = $ds->shuffle(buffer_size => 1024, seed => 42);

Each item is picked at random from a buffer of C<buffer_size> items, 1024 by
default. A buffer smaller than the dataset gives only a partial shuffle. With
C<seed> the order is the same every time. The seed is set with C<srand>, so it
affects other users of C<rand> in the program.

=head2 to_array

=for ref

Read all the items into an arrayref.

=for usage

    my $items = $ds->to_array;

=head1 FUNCTIONS

The following dataset splitting and class-weighting helpers are exportable on
demand via C<@EXPORT_OK>. 2D feature ndarrays follow PDL column-major layout
C<(n_features, n_samples)>.

=head2 stratified_split

=for ref

Split sample indices into stratified train/test or train/val/test subsets.

=for usage

    my ($train, $test)       = stratified_split($X, $y, test_size => 0.2, seed => 42);
    my ($train, $val, $test) = stratified_split($X, $y, test_size => 0.2, val_size => 0.1, seed => 42);

Preserves class proportions using a local deterministic 32-bit PRNG (does not
mutate global C<srand>). Guarantees at least one sample per class in each
requested split and croaks if any class has too few samples.

=head2 time_series_split

=for ref

Generate chronological expanding- or rolling-window cross-validation folds.

=for usage

    my $folds = time_series_split($X, $y, n_splits => 5, gap => 0, max_train_size => undef);

Returns an arrayref of C<{ train =E<gt> \@idx, test =E<gt> \@idx }> hashrefs
with strictly chronological ordering and no future leakage.

=head2 group_split

=for ref

Generate group-aware K-fold splits keeping all samples of each group together.

=for usage

    my $folds = group_split($X, $y, $groups, n_splits => 5, seed => 42);

Uses balanced group assignment with a local deterministic 32-bit PRNG so
unbalanced group sizes do not produce empty folds. Returns an arrayref of
C<{ train =E<gt> \@idx, test =E<gt> \@idx }> hashrefs.

=head2 class_weights

=for ref

Compute balanced inverse-frequency class weights for imbalanced labels.

=for usage

    my $weights = class_weights($y);

Returns a hashref C<{ $class =E<gt> $weight }> where each weight is
C<N / (n_classes * count_c)>. Croaks on empty or BAD label ndarrays.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
