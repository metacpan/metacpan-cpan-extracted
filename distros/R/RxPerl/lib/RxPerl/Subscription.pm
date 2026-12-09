package RxPerl::Subscription;
use strict;
use warnings;

use Hash::Ordered;
use Scalar::Util 'blessed', 'reftype', 'weaken';

our $VERSION = "v6.31.0";

sub new {
    my ($class) = @_;

    my $self = {
        # the 'subrefs' key will be created later
        closed => 0,
        subscribers => [],
    };

    bless $self, $class;
}

sub _execute_item {
    my ($self, $item) = @_;

    if (! defined $item) {
        return undef;
    } elsif (ref $item ne '') {
        if (reftype $item eq 'CODE') {
            $item->();
        }
        elsif (defined blessed($item) and $item->isa('RxPerl::Subscription')) {
            $item->unsubscribe unless $item eq $self;
        }
        elsif (reftype $item eq 'ARRAY' and not defined blessed($item)) {
            $self->_execute_item($_) foreach @$item;
            @$item = ();
        }
        elsif (reftype $item eq 'REF') {
            # ref to ::Subscription object
            $self->_execute_item($$item);
            $$item = undef;
        }
        elsif (reftype $item eq 'SCALAR') {
            # ref to undef, or some other invalid construct
            return undef;
        }
        elsif (reftype $item eq 'HASH' and not defined blessed($item)) {
            $self->_execute_item([values %$item]);
            %$item = ();
        }
    }
}

sub _add_to_subscribers {
    my ($self, $subscriber) = @_;

    my $subscribers = $self->{subscribers};

    # forget subscribers that no longer exist (splice keeps the remaining references weak)
    for (my $i = $#$subscribers; $i >= 0; $i--) {
        splice @$subscribers, $i, 1 if !defined $subscribers->[$i];
    }

    push @$subscribers, $subscriber;

    weaken($subscribers->[-1]);

    # wrap 'complete' and 'error' of first subscriber
    if (@$subscribers == 1) {
        foreach (qw/ error complete /) {
            # wrap with 'unsubscribe'
            my $orig_fn = $subscriber->{$_};
            $subscriber->{$_} = sub {
                $orig_fn->(@_) if defined $orig_fn;
                $self->unsubscribe;
            }
        }
    }
}

sub _cleanup_base_subrefs {
    my ($self) = @_;

    my $subrefs = $self->{subrefs} or return;

    foreach my $key ($subrefs->keys) {
        my $item = $subrefs->get($key);
        if (defined blessed($item) and $item->isa('RxPerl::Subscription') and $item->{closed}) {
            $subrefs->delete($key);
        }
    }
}

sub add {
    my ($self, @subrefs) = @_;

    # filter out any non-refs
    @subrefs = grep ref ne '', @subrefs;

    if (! $self->{closed}) {
        $self->_cleanup_base_subrefs;
        my $subrefs = $self->{subrefs} //= Hash::Ordered->new;
        $subrefs->set("$_", $_) foreach @subrefs;
    } else {
        $self->_execute_item(\@subrefs);
    }
}

sub unsubscribe {
    my ($self) = @_;

    return if $self->{closed}++;

    # no need for 'of' (or any other observable) to check 'closed status' anymore
    foreach my $subscriber (@{ $self->{subscribers} }) {
        delete @$subscriber{qw/ next error complete /} if defined $subscriber;
    }

    $self->{subscribers} = [];

    my $subrefs = delete $self->{subrefs} or return;
    $self->_execute_item([$subrefs->values]);
}

1;
