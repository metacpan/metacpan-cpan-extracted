package PDL::ML::Dataset;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(decode_json);
use Scalar::Util qw(blessed);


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

our $VERSION = '0.002';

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

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
