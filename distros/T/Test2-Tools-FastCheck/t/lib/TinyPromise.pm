package TinyPromise;

use v5.36;

# The smallest promise, with its event loop: a queue

my @queue;

sub later ($code) {
    push @queue, $code;
    return;
}

sub new ($class) { bless { outcome => undef, callbacks => [] }, $class }

sub resolved ($class, @results) { $class->new->resolve(@results) }

sub rejected ($class, $error) { $class->new->reject($error) }

sub _settle ($self, @outcome) {
    return $self if $self->{outcome};

    $self->{outcome} = \@outcome;
    $self->then(@$_) for splice @{ $self->{callbacks} };

    return $self;
}

sub resolve ($self, @results) { $self->_settle(0, @results) }

sub reject ($self, $error) { $self->_settle(1, $error) }

sub then ($self, @callbacks) {
    my $outcome = $self->{outcome};

    if ($outcome) {
        my ($index, @values) = @$outcome;
        later(sub { $callbacks[$index]->(@values) });
    } else {
        push @{ $self->{callbacks} }, \@callbacks;
    }

    return;
}

sub wait_for ($self) {
    my @outcome;
    $self->then(sub (@values) { @outcome = (0, @values) }, sub ($error) { @outcome = (1, $error) });

    # What has been registered before gets called first, as with `await`
    while (!@outcome) {
        my $code = shift @queue // die "Never settled\n";
        $code->();
    }

    my ($is_failure, @values) = @outcome;
    die $values[0] if $is_failure;

    return $values[0];
}

1;
