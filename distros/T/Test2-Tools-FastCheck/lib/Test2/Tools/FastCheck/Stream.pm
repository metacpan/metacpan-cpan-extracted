package Test2::Tools::FastCheck::Stream;

use v5.36;

# Lazy sequence of candidates, replaces the iterators used by fast-check
# (src/utils/iterator.ts).
#
# A stream is a blessed code reference: each call returns the next item, or undef
# once exhausted. Items are always references (mostly Value instances), so undef
# is never ambiguous.

sub new ($class, $next) { bless $next, $class }

sub next ($self) { scalar $self->() }

sub nil ($class) {
    return $class->new(sub { undef });
}

sub of ($class, @items) {
    my $index = 0;
    return $class->new(sub { $index < @items ? $items[ $index++ ] : undef });
}

# The producer is only called when requesting the first item
sub lazy ($class, $producer) {
    my $stream;
    return $class->new(sub {
        if (!$stream) {
            $stream   = $producer->();
            $producer = undef;
        }

        return scalar $stream->();
    });
}

sub join_all ($class, @streams) {
    return $class->new(sub {
        while (@streams) {
            my $item = $streams[0]->();
            return $item if defined $item;
            shift @streams;
        }

        return undef;
    });
}

sub map ($self, $mapper) {
    return __PACKAGE__->new(sub {
        my $item = $self->();
        return defined $item ? scalar $mapper->($item) : undef;
    });
}

sub filter ($self, $predicate) {
    return __PACKAGE__->new(sub {
        while (defined(my $item = $self->())) {
            return $item if $predicate->($item);
        }

        return undef;
    });
}

sub drop ($self, $count) {
    return __PACKAGE__->new(sub {
        while ($count > 0) {
            --$count;
            defined $self->() or $count = 0, return undef;
        }

        return scalar $self->();
    });
}

sub take ($self, $count) {
    return __PACKAGE__->new(sub { $count-- > 0 ? scalar $self->() : undef });
}

sub to_list ($self) {
    my @items;

    while (defined(my $item = $self->())) {
        push @items, $item;
    }

    return @items;
}

1;
