package PerCUDA::Array;
use v5.40;
use B             ();
use Carp          ();
use Scalar::Util  qw(blessed looks_like_number);
use PerCUDA::Data qw(is_ndarray ndarray_has_type pdl_type type_name);

our @CARP_NOT = qw(PerCUDA::Engine PerCUDA::Engine::GPU PerCUDA::Engine::Perl PerCUDA::Data);

# An array that stays with an engine between runs: in device memory for the
# gpu engine, as a nested array already converted to its type for the perl
# engine. Created by PerCUDA->array; passed to run in place of an array.

sub _new ($class, %args) {
    return bless {%args}, $class;    # engine, type, dims, and buffer (gpu) or data (perl)
}

sub type   ($self) { return type_name($self->{type}) }
sub dims   ($self) { return [ @{ $self->{dims} } ] }
sub engine ($self) { return $self->{engine} }

# Copies the contents back: a new nested array, or into the given nested
# array or ndarray (which must have the matching type), like run does for
# returned arrays.
sub get ($self, %args) {
    my $into = $args{into};
    if (defined $into) {
        if (is_ndarray($into)) {
            Carp::croak('PerCUDA: into must have the matching type (an '
                    . $self->type
                    . ' array needs a '
                    . pdl_type($self->{type})
                    . ' ndarray, not a '
                    . $into->type . ' one)')
                unless ndarray_has_type($into, $self->{type});

            # only an empty ndarray is reshaped: reshaping a view would detach
            # it from its parent, and the contents would be lost silently
            my @have = reverse $into->dims;
            Carp::croak('PerCUDA: into must have the dims of the array ['
                    . join(', ', @{ $self->{dims} })
                    . '] or be empty, not ['
                    . join(', ', @have) . ']')
                if $into->nelem && join(',', @have) ne join(',', @{ $self->{dims} });
        }
        else {
            Carp::croak('PerCUDA: into must be a nested array reference or an ndarray of the matching type')
                unless ref $into eq 'ARRAY';
        }
    }
    return $self->{owner}->array_get($self, $into);
}

# Replaces the contents in place with a nested array or ndarray of the same
# shape, converted like the data of PerCUDA->array.
sub set ($self, $data) {
    Carp::croak('PerCUDA: set needs a nested array or ndarray') unless ref $data;
    my (undef, $dims) = $self->{owner}->array_shape($data, undef);
    Carp::croak("PerCUDA: set needs an array of dims [@{ $self->{dims} }], not [@$dims]")
        unless "@$dims" eq "@{ $self->{dims} }";
    $self->{owner}->array_set($self, $data);
    return $self;
}

# Sets every element to $value (converted to the array's type).
sub fill ($self, $value) {
    Carp::croak('PerCUDA: fill needs a number') unless defined $value && !ref $value && looks_like_number($value);

    # A number on both engines, not a string like "1.50". Arithmetic would
    # turn -0.0 into 0 (perl multiplies zeros as integers), so only a string
    # is converted by it, and a zero keeps the sign it was written with.
    my $number = $value;
    if (B::svref_2object(\$value)->FLAGS & B::SVp_POK()) {
        $number = 0 + $value;
        $number = unpack 'd', pack 'Q', 1 << 63 if $number == 0 && $value =~ /\A\s*-/;
    }
    $self->{owner}->array_fill($self, $number);
    return $self;
}

# Copies the contents of another array of the same engine, type and dims.
sub copy_from ($self, $from) {
    Carp::croak('PerCUDA: copy_from needs a PerCUDA::Array') unless blessed $from && $from->isa(__PACKAGE__);
    return $self if $from == $self;
    Carp::croak("PerCUDA: cannot copy a $from->{engine} array to a $self->{engine} array")
        if $from->{engine} ne $self->{engine};
    Carp::croak('PerCUDA: cannot copy a ' . $from->type . ' array to a ' . $self->type . ' array')
        if $from->{type} ne $self->{type};
    Carp::croak("PerCUDA: cannot copy an array of dims [@{ $from->{dims} }] to one of dims [@{ $self->{dims} }]")
        if "@{ $from->{dims} }" ne "@{ $self->{dims} }";
    $self->{owner}->array_copy($self, $from);
    return $self;
}

# A new array on the same engine with a copy of the contents.
sub clone ($self) {
    my $copy = $self->{owner}->make_array(undef, [ @{ $self->{dims} } ], scalar @{ $self->{dims} }, $self->{type});
    return $copy->copy_from($self);
}

# Reductions over every element, in the same order on both engines (see
# PerCUDA::Reduce). sum of an int array is exact (64-bit); min and max ignore
# nan unless every element is nan; argmin and argmax return the index of the
# first minimum or maximum, outermost first.
sub sum    ($self) { return ($self->_reduce('sum'))[0] }
sub min    ($self) { return ($self->_reduce('min'))[0] }
sub max    ($self) { return ($self->_reduce('max'))[0] }
sub argmin ($self) { return $self->_index(($self->_reduce('argmin'))[1]) }
sub argmax ($self) { return $self->_index(($self->_reduce('argmax'))[1]) }

sub _reduce ($self, $op) { return $self->{owner}->reduce($self, $op) }

sub _index ($self, $flat) {
    return undef if $flat < 0;    ## no critic (ProhibitExplicitReturnUndef)
    my @index;
    for my $dim (reverse @{ $self->{dims} }) {
        unshift @index, $flat % $dim;
        $flat = int($flat / $dim);
    }
    return \@index;
}

1;
__END__

=encoding utf-8

=head1 NAME

PerCUDA::Array - Array kept with an engine between runs

=head1 SYNOPSIS

    my $cur  = $runner->array($board, type => 'int');
    my $next = $runner->array(type => 'int', dims => [ 1024, 1024 ]);
    for (1 .. 1000) {
        $runner->run($cur, $next);
        ($cur, $next) = ($next, $cur);
    }
    my $final = $cur->get;

=head1 DESCRIPTION

Created by C<< $runner->array >> (see L<PerCUDA/METHODS>, also for how runs
use it) or C<PerCUDA::array>.

=head1 METHODS

=over 4

=item C<< $array->get >>, C<< $array->get(into => $nested_or_ndarray) >>

Copies the contents back to Perl, as a new nested array or into the given
nested array or ndarray. An ndarray must have the matching type (C<long> for
C<int>, C<float>, C<double>) and either the array's dims or no elements (an
empty ndarray is reshaped), or C<get> dies; a view (a slice, a transposed
ndarray) is filled in place, so its parent changes.

=item C<< $array->set($nested_or_ndarray) >>

Replaces the contents with a nested array or ndarray of the same dims,
converted as by C<< $runner->array >>. Runners that use the array see the new
contents at their next run. Returns the array. A nested array must be
rectangular (a ragged one dies, naming the row), and an ndarray must not hold
PDL bad values, which are not supported.

=item C<< $array->fill($value) >>

Sets every element to C<$value>, converted to the array's type (truncated
for C<int>, rounded for C<float>). Returns the array, so that
C<< $runner->array(dims => [ 512, 512 ])->fill(1) >> makes an array of ones.

=item C<< $array->copy_from($other) >>

Copies the contents of another array of the same engine, type and dims; on
the GPU the copy stays on the device. Returns the array.

=item C<< $array->clone >>

A new array on the same engine with a copy of the contents.

On the GPU, C<fill>, C<copy_from> and C<clone> are queued like kernel runs
and return without waiting; C<set> returns once the driver has taken the
data. Everything is done in order, so the next run or C<get> sees the result.

=item C<< $array->sum >>, C<< $array->min >>, C<< $array->max >>, C<< $array->argmin >>, C<< $array->argmax >>

Reductions over every element, computed by the engine that holds the array
in a fixed order (see C<< $runner->array >> in L<PerCUDA/METHODS>).

=item C<< $array->type >>, C<< $array->dims >>, C<< $array->engine >>

Its type (C<int>, C<float> or C<double>), dimensions (outermost first) and engine
(C<gpu> or C<perl>).

=back

=cut
