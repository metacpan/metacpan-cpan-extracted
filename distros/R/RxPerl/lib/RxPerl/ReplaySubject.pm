package RxPerl::ReplaySubject;

use strict;
use warnings;

use base 'RxPerl::Subject';

use Scalar::Util 'weaken';
use Time::HiRes 'time';

our $VERSION = "v6.31.0";

sub _on_subscribe {
    my ($self, $subscriber) = @_;

    $self->_remove_expired;

    if (defined $subscriber->{next}) {
        # copy the list, in case the subscriber emits into this subject
        $subscriber->{next}->($_->[0]) foreach @{[ @{ $self->{_replay_values} } ]};
    }
}

sub _on_subscribe_closed {
    _on_subscribe(@_);
}

sub new {
    my ($class, $replay_size, $window_time) = @_;

    $replay_size = 1 if defined $replay_size and $replay_size < 1;

    my $self = $class->SUPER::new();

    $self->{_replay_values} = [];
    $self->{_window_time} = $window_time;

    weaken(my $w_self = $self);
    my $next_orig = $self->{next};
    $self->{next} = sub {
        if ($w_self) {
            push @{$w_self->{_replay_values}}, [$_[0], time] unless $w_self->{_closed};
            splice @{$w_self->{_replay_values}}, 0, -$replay_size if defined $replay_size;
            $w_self->_remove_expired;
        }
        $next_orig->($_[0]);
    };

    bless $self, $class;
}

sub _remove_expired {
    my ($self) = @_;

    defined $self->{_window_time} or return;

    my $oldest_allowed = time - $self->{_window_time};
    my $values = $self->{_replay_values};
    shift @$values while @$values and $values->[0][1] < $oldest_allowed;
}

1;
